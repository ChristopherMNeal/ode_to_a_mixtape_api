# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

# Rescrapes download URLs for playlists that previously had more than 2 download
# links on their page (which were truncated by the old download_url_1/download_url_2
# columns). Now that we use a download_urls array column, this task fetches the
# full set of download URLs from each playlist's page.
#
# Usage:
#   rake scrape:rescrape_download_urls                     # Process up to 50 playlists
#   rake scrape:rescrape_download_urls LIMIT=100           # Process up to 100
#   rake scrape:rescrape_download_urls THROTTLE_SECS=1     # Throttle between requests
#   rake scrape:rescrape_download_urls DRY_RUN=true        # Report without saving

namespace :scrape do
  desc 'Rescrape download URLs for playlists known to have had more than 2 links.'
  task rescrape_download_urls: :environment do
    limit = ENV.fetch('LIMIT', 50).to_i
    throttle_secs = ENV.fetch('THROTTLE_SECS', '0.5').to_f
    dry_run = ENV.fetch('DRY_RUN', 'false') == 'true'

    titles_file = Rails.root.join('tmp', 'titles_with_extra_downloads.txt')

    # Build the titles list from log files if not already extracted
    unless File.exist?(titles_file)
      log_dir = Rails.root.join('log')
      titles = Dir.glob(log_dir.join('*.log')).flat_map do |log_file|
        File.readlines(log_file).filter_map do |line|
          line[/download URLs found for (.+)/, 1]&.strip
        end
      end.uniq.sort

      File.write(titles_file, titles.join("\n") + "\n")
      puts "Extracted #{titles.size} unique titles from log files."
    end

    titles = File.readlines(titles_file).map(&:strip).reject(&:empty?)
    playlists = Playlist.where(title: titles)
                        .where.not(playlist_url: nil)
                        .where('array_length(download_urls, 1) IS NULL OR array_length(download_urls, 1) <= 2')
                        .order(:id)

    puts "Playlists to rescrape: #{playlists.count}"
    puts "Processing up to #{limit} with #{throttle_secs}s throttle"
    puts dry_run ? 'Mode: DRY RUN' : 'Mode: SCRAPE'
    puts

    batch = playlists.limit(limit)
    http_client = HttpClient.new
    rate_limiter = RateLimiter.new(base_delay: throttle_secs)

    stats = { updated: 0, unchanged: 0, errors: 0 }

    batch.each do |playlist|
      begin
        page = http_client.get(playlist.playlist_url, rate_limiter)

        unless page
          puts "  [ERROR]     #{playlist.playlist_url} — could not fetch"
          stats[:errors] += 1
          next
        end

        new_urls = page.css('a.player').pluck('href')

        if new_urls.size <= playlist.download_urls.size
          puts "  [UNCHANGED] #{playlist.title.truncate(50)} — #{new_urls.size} URLs (had #{playlist.download_urls.size})"
          stats[:unchanged] += 1
          next
        end

        puts "  [UPDATE]    #{playlist.title.truncate(50)} — #{playlist.download_urls.size} → #{new_urls.size} URLs"

        unless dry_run
          playlist.update!(download_urls: new_urls)
        end

        stats[:updated] += 1

      rescue StandardError => e
        puts "  [ERROR]     #{playlist.title.truncate(50)} — #{e.message}"
        stats[:errors] += 1
      end
    end

    puts
    puts '--- Results ---'
    puts "Updated: #{stats[:updated]}"
    puts "Unchanged: #{stats[:unchanged]}"
    puts "Errors: #{stats[:errors]}"
    remaining = playlists.count - limit
    puts "Remaining: #{remaining}" if remaining.positive?
  end
end
