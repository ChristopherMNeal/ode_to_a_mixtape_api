# Running on the home server

_Planned Nov 3, 2026. Not deployed yet; waiting on the hardware._

The app's home is an always-on OptiPlex 7010 Micro on the house LAN: a Debian `apps` VM under
Proxmox. The server-wide plan (Proxmox layout, Home Assistant, Jellyfin, the voice-journal job) is
in `~/dev/home-assistant-etc/SERVER.md`. This file covers the app.

```
apps VM (home, source of truth)               Hetzner VPS (optional, public)
  web   Rails: /api/v1 + search UI    nightly    web only, read-only copy
  cron  supercronic -> scrape tasks   pg_dump    no cron, no HA, no local mp3s
  db    postgres:16 accessory        -------->
  /srv/mixtape-audio  edited mp3s
     |
     | REST: media_player.play_media
     v
Home Assistant -> Google / Sonos speakers
```

## Done (Nov 3)

- **Search UI** at `/` (`PlaylistsController`, `app/views/playlists/`). Searches playlist titles,
  show titles, artists and songs, newest first, capped at 100 results. Trigram GIN indexes
  (`20261103120000_add_trigram_search_indexes`) take it from about 5 s to under 1 s on the full DB.
- **Play on a speaker**: `POST /playlists/:id/play` with `entity_id`. It sends the first
  `download_urls` mp3 to Home Assistant (`app/models/home_assistant.rb`). The dropdown only appears
  when `HA_URL` and `HA_TOKEN` are set.

Try locally: `HA_URL=http://homeassistant.local HA_TOKEN=… bin/rails s`. This HA install serves
on port 80, not 8123. Create the token under HA → Profile → Security → Long-lived access tokens.

## Step 1: deploy to the OptiPlex

`config/deploy.yml` is still the DigitalOcean template. Change:

- `image`: `christophermneal/ode-to-a-mixtape-api` (same Docker Hub account as the party planner),
  and `registry.username: christophermneal`
- `servers`: the `apps` VM's LAN IP for `web`, plus a `cron` role on the same host:
  ```yaml
  servers:
    web:
      hosts: [<APPS_IP>]
    cron:
      hosts: [<APPS_IP>]
      cmd: supercronic /rails/config/crontab
      proxy: false
  ```
- `proxy`: `ssl: false`, and drop `host`, since this is LAN/tailnet only
- `accessories.db.host`: `<APPS_IP>`
- `env.clear.HA_URL`: HA's **IP**, e.g. `http://192.168.86.x`. Containers can't resolve
  `homeassistant.local` (mDNS). Add `HA_TOKEN` to `env.secret` and `.kamal/secrets`.

Add `supercronic` to the `Dockerfile` (a single static binary from its GitHub releases). Then add
`config/crontab`, copied from the real Mac crontab, which is the source of truth. The `whenever`
gem was never in use:

```
0 */4 * * * cd /rails && bin/rake scrape:find_missing_xray_broadcasts scrape:missing_xray_broadcasts LIMIT=50 THROTTLE_SECS=2 --silent
0 3 * * 0   cd /rails && bin/rake scrape:broadcast_titles STATION_ID=1 --silent
```

Then:

```sh
kamal setup                                   # boots db accessory, web, cron
pg_dump -Fc -U postgres -h localhost ode_to_a_mixtape_api_development > mixtape.dump
kamal accessory exec db --interactive "pg_restore --clean --if-exists --no-owner -U ode_to_a_mixtape_api -d ode_to_a_mixtape_api_production" < mixtape.dump
# (or scp the dump to the VM and docker exec there if piping stdin through kamal is awkward)
```

Check that `kamal app logs -r cron` shows a scrape run. Then delete the two scrape lines from the
Mac's `crontab -e` so the two machines don't both scrape.

## Step 2: local "music only" copies (home only)

For about 200 hand-picked shows, keep an edited copy with the DJ talk removed, served over the LAN.

- **Storage**: by naming convention, `/srv/mixtape-audio/<playlist_id>.mp3`, so no schema change is
  needed. Mount it in the `web` role (`volumes: ["/srv/mixtape-audio:/rails/public/audio"]`) and
  Rails' static file server publishes it at `/audio/<id>.mp3`. Production needs
  `RAILS_SERVE_STATIC_FILES=1` or `public_file_server.enabled`.
- **Playback**: in `PlaylistsController#play`, prefer the local file when it exists. Send HA a URL
  built from a LAN base (`LOCAL_AUDIO_BASE_URL=http://<APPS_IP>`), not `request.base_url`. If you
  opened the page over Tailscale, that would be a 100.x address the speakers can't reach. Then
  fall back to the CDN URL.
- **Making them**: `lib/tasks/audio.rake`, `audio:prepare PLAYLIST_ID=…`. It downloads every
  segment, concatenates them with ffmpeg, finds talk vs music with **inaSpeechSegmenter**, cuts the
  talk spans, and writes `<id>.mp3`. Run it with `kamal app exec` or as a batch role, and expect
  days of background work for all 200.
  - Not Silero VAD (the journal's trimmer): it flags sung vocals as speech, so it would cut songs.
  - Not Demucs: stem separation strips vocals out of songs, which is the wrong job, and it's far
    slower.
  - The image needs ffmpeg and Python for the segmenter, so a separate `audio` image or role keeps
    the web image small.
- **Multi-part shows**: a local copy is one concatenated file, so it sidesteps the segment problem
  below.

## Step 3: segment queueing (only if it gets annoying)

Most shows have several mp3 segments. `play` only sends the first, because Google Cast through HA
queues poorly. If that matters, install **Music Assistant** (HA add-on) and enqueue every segment
through its `music_assistant.play_media` action instead.

## Step 4: public read-only copy on Hetzner (optional)

The party planner's VPS (`157.90.227.25`) already runs kamal-proxy, so this app can sit beside it.

- `config/deploy.public.yml` (Kamal destination, `kamal deploy -d public`): `web` role only, no
  `cron`, no `HA_*`, `proxy.ssl: true` with a real hostname, and a small Postgres accessory.
- Nightly on the OptiPlex: `pg_dump -Fc` the production DB, then `scp` it and `pg_restore --clean`
  on the VPS. About 500 MB, fine for a small box. The home side pushes; the VPS never connects
  into the house.
- With `HA_URL` unset, the play dropdown hides itself. With no `/audio` volume, only CDN audio is
  shown.
