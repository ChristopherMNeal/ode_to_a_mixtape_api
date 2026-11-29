# frozen_string_literal: true

# Server-rendered search UI. Separate from the JSON API (ActionController::API
# can't render views). The play action only works on the home instance, see
# HomeAssistant.enabled?, and only for visitors inside the house (home_request?): the public
# hostname reaches this same app. No sessions in api_only mode, so no CSRF tokens:
# refuse_cross_site guards play against other sites' pages.
class PlaylistsController < ActionController::Base # rubocop:disable Rails/ApplicationController -- that one is ActionController::API
  skip_forgery_protection
  layout 'application' # only found by name through a controller called ApplicationController
  before_action :refuse_outside, :refuse_cross_site, only: :play

  def index # rubocop:disable Metrics/AbcSize
    @query = params[:q].to_s.strip
    @from = date_param(:from)
    @to = date_param(:to)
    @stations = Station.order(:name).pluck(:name)
    @broadcasts = Broadcast.distinct.order(:title).pluck(:title)
    @playlists = browse if [@query, @from, @to, params[:station], params[:broadcast]].any?(&:present?)
  end

  def show
    @playlist = Playlist.includes(:broadcast, :station).find(params[:id])
    @tracks = @playlist.print_songs
    @speakers = home_request? ? speakers : []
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

  # The house's own devices have private addresses; anyone else came in over the internet.
  # remote_ip reads kamal-proxy's X-Forwarded-For (proxy.forward_headers in config/deploy.yml).
  # Without that header every request would look like it came from the proxy's private address.
  def home_request?
    ip = IPAddr.new(request.remote_ip)
    ip.private? || ip.loopback?
  end

  def refuse_outside
    head :forbidden unless home_request?
  end

  # Browsers send Origin on every POST, over plain http too, so a form on another site's page
  # can't make a speaker play. Tools like curl send none and are let through. Pair it with
  # proxy.hosts in config/deploy.yml: a DNS-rebinding page's Origin would otherwise match.
  def refuse_cross_site
    origin = request.headers['Origin']
    head :forbidden if origin && origin != request.base_url
  end

  # air_date holds the station's wall-clock time labeled UTC, so whole UTC days are the right bounds.
  def browse # rubocop:disable Metrics/AbcSize,Metrics/CyclomaticComplexity
    playlists = Playlist.includes(:broadcast).where(original_playlist_id: nil)
    playlists = playlists.where("playlists.id IN (#{search_ids(@query)})") if @query.present?
    playlists = playlists.where(air_date: @from&.beginning_of_day..@to&.end_of_day) if @from || @to
    playlists = playlists.where(station: Station.where(name: params[:station])) if params[:station].present?
    playlists = playlists.where(broadcast: Broadcast.where(title: params[:broadcast])) if params[:broadcast].present?
    playlists.order(air_date: :desc).limit(100)
  end

  def date_param(key)
    Date.iso8601(params[key].to_s) if params[key].present?
  rescue Date::Error
    nil
  end

  def search_ids(query)
    q = "%#{Playlist.sanitize_sql_like(query)}%"
    # UNION of single-table ILIKEs so each one can use its trigram index (an OR across joins can't)
    [
      Playlist.where('playlists.title ILIKE ?', q).select('playlists.id'),
      Playlist.joins(:broadcast).where('broadcasts.title ILIKE ?', q).select('playlists.id'),
      PlaylistsSong.joins(:song).where('songs.title ILIKE ?', q).select(:playlist_id),
      PlaylistsSong.joins(song: :artist).where('artists.name ILIKE ?', q).select(:playlist_id)
    ].map(&:to_sql).join(' UNION ')
  end

  def speakers
    HomeAssistant.enabled? ? HomeAssistant.speakers : []
  rescue Faraday::Error
    []
  end
end
