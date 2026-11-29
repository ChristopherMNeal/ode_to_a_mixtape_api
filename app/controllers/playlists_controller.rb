# frozen_string_literal: true

# Server-rendered search UI. Separate from the JSON API (ActionController::API
# can't render views). Read-only; no sessions in api_only mode, so no CSRF tokens either.
class PlaylistsController < ActionController::Base # rubocop:disable Rails/ApplicationController -- that one is ActionController::API
  skip_forgery_protection
  layout 'application' # only found by name through a controller called ApplicationController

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
  end

  private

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
end
