# Running on the home server

_Deployed Nov 19, 2026._

The app lives on **marquee-moon**, the always-on OptiPlex 7010 Micro on the house LAN: Debian 13 on
the bare metal at `192.168.86.53` (the Proxmox/VM plan was dropped on Nov 15). The server-wide
notes (Jellyfin, the voice-journal job, the My Passport backups) are in
`~/dev/home-assistant-etc/SERVER.md`. This file covers the app.

```
marquee-moon (home, source of truth)          Hetzner VPS (optional, public)
  web   Rails: /api/v1 + search UI    nightly    web only, read-only copy
  cron  supercronic -> scrape tasks   pg_dump    no cron, no HA, no local mp3s
  db    postgres:17 accessory        -------->
  /srv/mixtape-state   scraper progress
  /srv/backups/mixtape nightly dumps
     |
     | REST: media_player.play_media
     v
Home Assistant (the Pi, 192.168.86.35) -> Google / Sonos speakers
```

## Done

**Nov 3: search UI** at `/` (`PlaylistsController`, `app/views/playlists/`). It searches playlist
titles, show titles, artists and songs, newest first, capped at 100 results. Trigram GIN indexes
(`20261103120000_add_trigram_search_indexes`) take it from about 5 s to under 1 s on the full DB.
**Play on a speaker**: `POST /playlists/:id/play` with `entity_id` sends the first `download_urls`
mp3 to Home Assistant (`app/models/home_assistant.rb`). The dropdown only appears when `HA_URL`
and `HA_TOKEN` are set.

Try locally: `HA_URL=http://homeassistant.local HA_TOKEN=… bin/rails s`. This HA install serves
on port 80, not 8123.

**Nov 19: deployed.** Open **http://marquee-moon.local/**, or **http://192.168.86.53/** on a phone
(Android often can't resolve `.local`). Any other name gets a 404, on purpose (see *Security*).
**Nov 28: also public** at **https://mixtape.welcometothepartypal.com**: search and listen in the
browser, but no "Play on" (see *Security*). It goes CNAME → `partypal-home.duckdns.org` → the
house's Google Fiber IP → OnHub port forward → this kamal-proxy. The DNS, port forward and Nord
routing are shared with Jellyfin and written up in the home-assistant repo's SERVER.md (*Outside
access*).

| Piece | How |
|---|---|
| `web` role | Puma, 2 workers, behind kamal-proxy. Plain http on port 80 for the LAN names, https (Let's Encrypt) for the public one: `ssl: true` with `ssl_redirect: false` |
| `cron` role | the same image running supercronic on `config/crontab`. Times are **UTC**: scrapes at 00/04/08/12/16/20, broadcast titles on Sundays at 09:00 |
| `db` accessory | `postgres:17`. Data in `~/ode-to-a-mixtape-api-db/data` on the server, published only on the server's own `127.0.0.1:5432` |
| Scraper progress | `/srv/mixtape-state` on the server, mounted at `/rails/storage`. The state files moved from `tmp/` to `storage/` so a deploy doesn't reset them |
| Backups | server crontab, 02:30: `pg_dump -Fc` to `/srv/backups/mixtape/<date>.dump`, two weeks kept. The Mac copies them to the My Passport when it's plugged in (SERVER.md) |
| Secrets | `.kamal/secrets` reads `~/.mixtape_secret_key_base`, `~/.mixtape_postgres_password` and `~/.mixtape_ha_token` on the Mac (all `chmod 600`). The HA token is the app's own, *Ode to a Mixtape (marquee-moon)* under HA → Profile → Security, so it can be revoked without touching `~/.ha_token` |
| Image | `christophermneal/ode-to-a-mixtape-api` on Docker Hub (public, like the repo). **Built on the server** by Kamal's remote builder, so the Mac's CPU stays out of it. The builder stays up as the `buildx_buildkit_kamal-remote-…` container, which holds the build cache |

### Deploying

```sh
git commit …                # Kamal builds from a clean clone of HEAD: uncommitted changes are left out
bundle exec kamal deploy    # turn NordVPN off on the Mac first: it blocks the LAN
```

```sh
bundle exec kamal app logs -r cron    # scrape runs
bundle exec kamal app exec -r web --reuse -i 'bin/rails console'
bundle exec kamal app exec -r cron --reuse 'bin/rake scrape:find_missing_xray_broadcasts scrape:missing_xray_broadcasts LIMIT=5'
ssh marquee-moon.local docker exec -it ode-to-a-mixtape-api-db psql -U ode_to_a_mixtape_api ode_to_a_mixtape_api_production
```

The Mac's dev DB (docker-compose `postgres_container`) is now only a dev copy. To refresh it, `scp`
a dump from `/srv/backups/mixtape/` and `pg_restore --clean --if-exists --no-owner` it.

### Security

The app has no logins: anyone can search, but **only the house can play** (Nov 28, when it went
public). Three things guard play:

- **`play` and the speaker list need a private client IP** (`home_request?`). `remote_ip` comes
  from kamal-proxy's `X-Forwarded-For`, so **`proxy.forward_headers: true` is load-bearing**. With
  ssl on, kamal-proxy drops that header by default, and then every request would come from the
  proxy's own 172.18.x address and count as home. A spoofed `X-Forwarded-For: 192.168.…` doesn't
  help: kamal-proxy appends the real client, and Rails reads from the right. The spec
  *when the visitor is outside the house* covers both. Before this, play's only guard was the
  `Origin` check below, which `curl` walks straight past. That was fine on a LAN, not on the internet

- **`play` checks `Origin`.** The app has no sessions, so there's no CSRF token. Browsers send
  `Origin` on every POST, over plain http too, so a form on another site's page gets a 403.
  (`Sec-Fetch-Site` would be simpler, but browsers only send it over https.)
- **kamal-proxy answers only to `marquee-moon.local`, `192.168.86.53`** and, since Nov 28,
  `mixtape.welcometothepartypal.com` (`proxy.hosts`). A DNS-rebinding page reaches the server
  under its own hostname, so it gets a 404 instead of a same-origin view of the app.
- ⚠️ **The app still holds `HA_TOKEN` while facing the internet.** A Rails bug that leaked env
  would leak a Home Assistant token. If HA allows it, make the app's token belong to a
  **non-admin** HA user. Step 4's separate Hetzner copy, with no token at all, remains the
  stricter option.

### What it took (Nov 19)

- **Plain http needed `FORCE_SSL=false`.** `production.rb` forced SSL, which redirects every
  request, `/up` included, so kamal-proxy's health check could never pass. It defaults to on, for
  a future public copy
- **No `config/master.key` exists**, and nothing reads credentials, so the app gets
  `SECRET_KEY_BASE` instead of `RAILS_MASTER_KEY`
- **`postgres:17`, not 16**: the Mac's `pg_dump` is 17.5, and an older `pg_restore` can't read a
  newer dump. Pinned, because the 18 image moved its data directory
- **`WEB_CONCURRENCY: 2`**: `puma.rb` otherwise starts one worker per physical core, 14 here
- **Kamal connects as `christopherneal`**, not root (`ssh.user`). That user is in the `docker`
  group, which is all Kamal needs
- **The DB came from the Mac** (84 MB `pg_dump -Fc`, `pg_restore --clean --if-exists --no-owner`
  through `ssh … docker exec -i`, then `db:environment:set`, because the dump says
  `development`). Counts matched: 62,251 playlists, 412,148 songs. The Mac's newest playlist was
  from **Nov 3**, so nothing had been added since; the server's runs catch up
- **The first push took 28 minutes**, because the server's NordVPN was on (~0.5 MB/s up through
  it, ~15 MB/s without). Later deploys only push the app layers: about 6 minutes, mostly the build
- **Verified**: search answers in ~0.3 s, a request for any other Host gets a 404, a cross-site
  POST to `play` gets a 403, a playlist page lists all 9 HA speakers, and a `LIMIT=5` scrape run
  found 4 new broadcasts and saved its progress to `/srv/mixtape-state`

### Known scraper bug

Older broadcasts with no episode title fail with `Validation failed: Title can't be blank`. They're
recorded under `errors` in `scrape_missing_xray_state.json` and never retried, even ones with a
tracklist (broadcast 5749, *Today's Good News*, 41 tracks). It also slows the catch-up: the
found list is processed oldest first, 50 per run, so the 4 new broadcasts found on Nov 19 come
after ~100 old ones. Fix: fall back to the show title and air date when the episode title is
blank, then re-queue the errored IDs.

## Step 2: local "music only" copies (home only)

For about 200 hand-picked shows, keep an edited copy with the DJ talk removed, served over the LAN.

- **Storage**: by naming convention, `/srv/mixtape-audio/<playlist_id>.mp3`, so no schema change is
  needed. Mount it in the `web` role (`volumes: ["/srv/mixtape-audio:/rails/public/audio"]`) and
  Rails' static file server publishes it at `/audio/<id>.mp3`. Production needs
  `RAILS_SERVE_STATIC_FILES=1` or `public_file_server.enabled`.
- **Playback**: in `PlaylistsController#play`, prefer the local file when it exists. Send HA a URL
  built from `LOCAL_AUDIO_BASE_URL=http://192.168.86.53`, not `request.base_url`: Google speakers
  can't resolve `marquee-moon.local`. Then fall back to the CDN URL.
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

> **Nov 28: the home instance went public instead** (see *Security*): same app, play limited to
> private IPs. This step is still the stricter route if the HA token shouldn't face the internet.

The party planner's VPS (`157.90.227.25`) already runs kamal-proxy, so this app can sit beside it.

- `config/deploy.public.yml` (Kamal destination, `kamal deploy -d public`): `web` role only, no
  `cron`, no `HA_*`, `proxy.ssl: true` with a real hostname, and a small Postgres accessory.
  `FORCE_SSL` left unset, so it defaults to on.
- The nightly dumps already exist: `scp` the newest from `/srv/backups/mixtape/` and
  `pg_restore --clean` it on the VPS, from a cron line on marquee-moon. About 85 MB, fine for a
  small box. The home side pushes; the VPS never connects into the house.
- With `HA_URL` unset, the play dropdown hides itself. With no `/audio` volume, only CDN audio is
  shown.
