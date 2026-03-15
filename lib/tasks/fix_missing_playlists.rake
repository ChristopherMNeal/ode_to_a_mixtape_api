# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

namespace :fix do
  desc 'Detect and optionally scrape missing playlists (gaps in air_date history). ' \
       'SCRAPE=true to scrape, BROADCAST_ID=<id> to limit to one broadcast.'
  task missing_playlists: :environment do
    scrape = ENV.fetch('SCRAPE', 'false') == 'true'
    broadcast_id = ENV.fetch('BROADCAST_ID', nil)
    throttle_secs = ENV.fetch('THROTTLE_SECS', 0).to_i
    parallel_workers = ENV.fetch('PARALLEL_WORKERS', 4).to_i

    scope = Broadcast.active
                     .where.not(frequency_in_days: nil)
                     .where('(SELECT COUNT(*) FROM playlists WHERE playlists.broadcast_id = broadcasts.id) >= 2')
    scope = scope.where(id: broadcast_id) if broadcast_id

    puts scrape ? "Mode: SCRAPE (will attempt to fill gaps)" : "Mode: DRY RUN (report only, use SCRAPE=true to fill gaps)"
    puts ""

    total_gaps = 0
    broadcasts_with_gaps = 0

    scope.find_each do |broadcast|
      playlists = broadcast.playlists.where.not(air_date: nil).order(:air_date).pluck(:air_date)
      next if playlists.size < 2

      tolerance = (broadcast.frequency_in_days * 1.5).ceil
      gaps = []

      playlists.each_cons(2) do |prev_date, next_date|
        day_diff = ((next_date - prev_date) / 1.day).round
        next unless day_diff > tolerance

        gaps << { from: prev_date, to: next_date, days: day_diff }
      end

      next if gaps.empty?

      broadcasts_with_gaps += 1
      total_gaps += gaps.size

      puts "#{broadcast.title} (id: #{broadcast.id}, frequency: every #{broadcast.frequency_in_days} days)"
      gaps.each do |gap|
        expected = (gap[:days] / broadcast.frequency_in_days.to_f).round - 1
        puts "  Gap: #{gap[:from]} → #{gap[:to]} (#{gap[:days]} days, ~#{expected} missing)"
      end

      if scrape
        gaps.each do |gap|
          puts "  Scraping gap #{gap[:from]} → #{gap[:to]}..."
          begin
            ScrapeBroadcasts.new(
              broadcast, gap[:from].to_date.to_s, gap[:to].to_date.to_s,
              throttle_secs: throttle_secs, parallel_workers: parallel_workers
            ).call
          rescue StandardError => e
            puts "  Error scraping gap: #{e.message}"
            ScrapeLogger.log "fix:missing_playlists error for broadcast #{broadcast.id}: #{e.message}"
          end
        end
      end

      puts ""
    end

    puts "Summary: #{broadcasts_with_gaps} broadcast(s) with #{total_gaps} gap(s) found."
  end
end
