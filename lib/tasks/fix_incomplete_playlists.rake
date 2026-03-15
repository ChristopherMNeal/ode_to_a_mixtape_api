# frozen_string_literal: true

namespace :fix do
  desc 'Re-process playlists where PlaylistImport track count exceeds PlaylistsSong count (one-time fix)'
  task incomplete_playlists: :environment do
    # Compare track counts in SQL to avoid loading scraped_data into Ruby
    incomplete_playlists = Playlist
      .joins(:playlist_import)
      .left_joins(:playlists_songs)
      .where("jsonb_array_length(playlist_imports.scraped_data) > 0")
      .group("playlists.id, playlist_imports.scraped_data")
      .having("COUNT(playlists_songs.id) < jsonb_array_length(playlist_imports.scraped_data)")
      .select("playlists.id")

    total = incomplete_playlists.length
    puts "Found #{total} playlists with missing songs"

    fixed = 0
    errors = 0

    start_time = Time.now
    Playlist.where(id: incomplete_playlists).find_each do |playlist|
      playlist.create_records_from_tracks_hash
      fixed += 1
      if ((fixed + errors) % 100).zero?
        estimated_eta = Time.now + ((Time.now - start_time) / (fixed + errors)) * (total - (fixed + errors))
        puts "  [#{fixed + errors}/#{total}] Fixed #{playlist} (ETA: #{estimated_eta.strftime('%Y-%m-%d %H:%M:%S')})"
      end
    rescue StandardError => e
      errors += 1
      puts "  Error for #{playlist}: #{e.message}"
    end

    puts "Done. Fixed: #{fixed}, Errors: #{errors}"
  end
end
