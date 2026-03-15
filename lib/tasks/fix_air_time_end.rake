# frozen_string_literal: true

namespace :fix do
  desc 'Recalculate air_time_end for all broadcasts with playlists (one-time fix)'
  task air_time_end: :environment do
    broadcasts = Broadcast.joins(playlists: :playlists_songs).distinct
    total = broadcasts.count
    updated = 0
    errors = 0

    puts "Recalculating air_time_end for #{total} broadcasts..."

    broadcasts.find_each.with_index(1) do |broadcast, index|
      BroadcastMetadataExtractor.new(broadcast).update_air_time_end
      updated += 1
      puts "  [#{index}/#{total}] Updated #{broadcast.title}" if (index % 25).zero? || index == total
    rescue StandardError => e
      errors += 1
      puts "  [#{index}/#{total}] Error for #{broadcast.title}: #{e.message}"
    end

    puts "Done. Updated: #{updated}, Errors: #{errors}"
  end
end
