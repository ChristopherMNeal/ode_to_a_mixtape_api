# frozen_string_literal: true

# Server-rendered search UI. Separate from the JSON API (ActionController::API
# can't render views). No sessions in api_only mode, so no CSRF tokens; the play
# action only exists on the home instance (LAN/tailnet), see HomeAssistant.enabled?.
class PlaylistsController < ActionController::Base # rubocop:disable Rails/ApplicationController -- that one is ActionController::API
  skip_forgery_protection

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
