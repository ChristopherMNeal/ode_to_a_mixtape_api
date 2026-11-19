# frozen_string_literal: true

# Server-rendered search UI. Separate from the JSON API (ActionController::API
# can't render views). The play action only works on the home instance (LAN), see
# HomeAssistant.enabled?. No sessions in api_only mode, so no CSRF tokens:
# refuse_cross_site guards play instead.
class PlaylistsController < ActionController::Base # rubocop:disable Rails/ApplicationController -- that one is ActionController::API
  skip_forgery_protection
  before_action :refuse_cross_site, only: :play

  def index
    @query = params[:q].to_s.strip
    @playlists = @query.present? ? search(@query) : Playlist.none
  end

  def show
    @playlist = Playlist.includes(:broadcast, :station).find(params[:id])
    @tracks = @playlist.print_songs
    @speakers = speakers
  end

  def play # rubocop:disable Metrics/AbcSize
    playlist = Playlist.find(params[:id])
    # ponytail: first segment only; queue the rest via Music Assistant if multi-segment shows matter
    url = playlist.download_urls.compact_blank.first
    return redirect_to playlist_path(playlist, msg: 'No audio') unless url && HomeAssistant.enabled?

    HomeAssistant.play(params.require(:entity_id), url)
    redirect_to playlist_path(playlist, msg: 'Playing')
  rescue Faraday::Error => e
    redirect_to playlist_path(playlist, msg: "Home Assistant error: #{e.message}")
  end

  private

  # Browsers send Origin on every POST, over plain http too, so a form on another site's page
  # can't make a speaker play. Tools like curl send none and are let through. Pair it with
  # proxy.hosts in config/deploy.yml: a DNS-rebinding page's Origin would otherwise match.
  def refuse_cross_site
    origin = request.headers['Origin']
    head :forbidden if origin && origin != request.base_url
  end

  def search(query) # rubocop:disable Metrics/AbcSize,Metrics/MethodLength
    q = "%#{Playlist.sanitize_sql_like(query)}%"
    # UNION of single-table ILIKEs so each one can use its trigram index (an OR across joins can't)
    ids = [
      Playlist.where('playlists.title ILIKE ?', q).select('playlists.id'),
      Playlist.joins(:broadcast).where('broadcasts.title ILIKE ?', q).select('playlists.id'),
      PlaylistsSong.joins(:song).where('songs.title ILIKE ?', q).select(:playlist_id),
      PlaylistsSong.joins(song: :artist).where('artists.name ILIKE ?', q).select(:playlist_id)
    ].map(&:to_sql).join(' UNION ')
    Playlist.includes(:broadcast)
            .where(original_playlist_id: nil)
            .where("playlists.id IN (#{ids})")
            .order(air_date: :desc)
            .limit(100)
  end

  def speakers
    HomeAssistant.enabled? ? HomeAssistant.speakers : []
  rescue Faraday::Error
    []
  end
end
