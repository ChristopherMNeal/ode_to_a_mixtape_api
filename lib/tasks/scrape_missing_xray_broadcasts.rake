# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

# Scrapes orphaned XRAY.fm broadcast pages that exist on the site but aren't
# reachable from a show index page (because the show page was removed).
#
# Reads broadcast IDs from the finder task's output file, fetches each page,
# extracts the show slug to match to an existing Broadcast record (or creates
# a new inactive Broadcast if none exists), then uses the standard
# BroadcastPageScraper + PlaylistParser to create playlists.
#
# Pages without track data are still scraped for download URLs.
#
# Usage:
#   rake scrape:missing_xray_broadcasts                          # Process up to 50 IDs
#   rake scrape:missing_xray_broadcasts LIMIT=10                 # Process up to 10 IDs
#   rake scrape:missing_xray_broadcasts THROTTLE_SECS=1          # 1 second between requests
#   rake scrape:missing_xray_broadcasts DRY_RUN=true             # Report what would be scraped without saving
#   rake scrape:missing_xray_broadcasts RESET=true               # Clear progress and start over

namespace :scrape do
  desc 'Scrape orphaned XRAY.fm broadcast pages found by find_missing_xray_broadcasts.'
  task missing_xray_broadcasts: :environment do # rubocop:disable Metrics/BlockLength
    limit = ENV.fetch('LIMIT', 50).to_i
    throttle_secs = ENV.fetch('THROTTLE_SECS', '0.5').to_f
    dry_run = ENV.fetch('DRY_RUN', 'false') == 'true'
    reset = ENV.fetch('RESET', 'false') == 'true'

    station = Station.find_by(base_url: 'https://xray.fm')
    abort 'XRAY.fm station not found in database' unless station

    found_file = Rails.root.join('storage', 'missing_xray_broadcasts_found.txt')
    state_file = Rails.root.join('storage', 'scrape_missing_xray_state.json')

    abort "No found IDs file at #{found_file}. Run scrape:find_missing_xray_broadcasts first." unless File.exist?(found_file)

    # Load all found IDs
    all_found_ids = File.readlines(found_file).map(&:strip).reject(&:empty?).map(&:to_i).uniq.sort

    # Load or initialize state
    if reset || !File.exist?(state_file)
      state = { 'scraped' => [], 'skipped' => [], 'errors' => [], 'new_shows_created' => [] }
      File.delete(state_file) if File.exist?(state_file)
      puts 'Starting fresh scrape run.'
    else
      state = JSON.parse(File.read(state_file))
      puts "Resuming. Previously scraped: #{state['scraped'].size}, skipped: #{state['skipped'].size}, " \
           "errors: #{state['errors'].size}, new shows created: #{state.fetch('new_shows_created', []).size}"
    end

    already_processed = Set.new(state['scraped'] + state['skipped'] + state['errors'])

    # Also skip IDs we already have in the database
    existing_ids = Set.new(
      Playlist.where(station_id: station.id)
              .where.not(external_id: nil)
              .pluck(:external_id)
    )

    to_process = all_found_ids.reject { |id| already_processed.include?(id) || existing_ids.include?(id) }

    puts "Total found IDs: #{all_found_ids.size}"
    puts "Already processed/in DB: #{all_found_ids.size - to_process.size}"
    puts "Remaining to process: #{to_process.size}"
    puts "Processing up to #{limit} with #{throttle_secs}s throttle"
    puts dry_run ? 'Mode: DRY RUN' : 'Mode: SCRAPE'
    puts

    batch = to_process.first(limit)
    http_client = HttpClient.new
    rate_limiter = RateLimiter.new(base_delay: throttle_secs)

    stats = { scraped: 0, skipped: 0, errors: 0, new_shows: 0 }

    batch.each_with_index do |broadcast_num, idx|
      url = "https://xray.fm/broadcasts/#{broadcast_num}"

      begin
        page = http_client.get(url, rate_limiter)

        unless page
          puts "  [ERROR]    #{url} — could not fetch page"
          state['errors'] << broadcast_num
          stats[:errors] += 1
          next
        end

        # Extract show slug from the "back-to-show" link
        show_link = page.at_css('a.back-to-show')
        unless show_link
          puts "  [SKIP]     #{url} — no show link found on page"
          state['skipped'] << broadcast_num
          stats[:skipped] += 1
          next
        end

        # A deleted show's link is a bare "/shows/"
        show_slug = show_link['href'].to_s[%r{/shows/([^/?#]+)}, 1]
        if show_slug.nil? || show_slug.empty?
          puts "  [SKIP]     #{url} — empty show slug"
          state['skipped'] << broadcast_num
          stats[:skipped] += 1
          next
        end

        # Match to an existing Broadcast record, or create a new inactive one
        broadcast = Broadcast.where(station_id: station.id)
                             .where('url LIKE ?', "%/#{show_slug}")
                             .first

        new_show = false
        unless broadcast
          show_title = page.at_css('div.info h1, div.info .title')&.text&.strip || show_slug.tr('-', ' ').titleize
          show_url = "https://xray.fm/shows/#{show_slug}"

          if dry_run
            puts "  [NEW SHOW] #{url} — would create inactive broadcast: \"#{show_title}\" (#{show_slug})"
          else
            broadcast = Broadcast.create!(
              title: show_title,
              url: show_url,
              station_id: station.id,
              active: false
            )
            puts "  [NEW SHOW] #{url} — created inactive broadcast ##{broadcast.id}: \"#{show_title}\""
            state['new_shows_created'] << { 'broadcast_id' => broadcast.id, 'title' => show_title, 'slug' => show_slug }
          end
          new_show = true
          stats[:new_shows] += 1
        end

        # Extract the title and date from the page
        title_el = page.at_css('div.title h2') || page.at_css('div.info h2') || page.at_css('h2')
        title = title_el&.text&.strip || "Broadcast #{broadcast_num}"

        date_text = page.css('div.date').text.split(',').last&.strip
        air_date = begin
          DateTime.strptime(date_text, '%m-%d-%Y') if date_text&.match?(/\d{1,2}-\d{1,2}-\d{4}/)
        rescue Date::Error, ArgumentError
          nil
        end

        # Parse track data (may be empty — we still want download URLs)
        tracks_hash = broadcast ? BroadcastPageScraper.new(broadcast).parse_tracks(page) : []
        track_count = tracks_hash&.size || 0

        label = new_show ? '[NEW+SCRAPE]' : '[FOUND]     '
        puts "  #{label} #{url} — show: #{broadcast&.title || show_slug}, title: #{title.truncate(50)}, " \
             "date: #{air_date || 'unknown'}, tracks: #{track_count}"

        next if dry_run

        # Create the playlist using the standard pipeline
        playlist_parser = PlaylistParser.new(broadcast)
        playlist = playlist_parser.find_or_create_playlist(air_date, title, url, page, tracks_hash)
        playlist.create_records_from_tracks_hash if tracks_hash.present?

        state['scraped'] << broadcast_num
        stats[:scraped] += 1

      rescue StandardError => e
        puts "  [ERROR]    #{url} — #{e.message}"
        state['errors'] << broadcast_num
        stats[:errors] += 1
      end

      # Save state periodically
      save_missing_xray_state(state_file, state) if ((idx + 1) % 25).zero?
    end

    # Save final state
    save_missing_xray_state(state_file, state)

    puts
    puts '--- Results ---'
    puts "Scraped: #{stats[:scraped]}"
    puts "New shows created: #{stats[:new_shows]}"
    puts "Skipped (no show link): #{stats[:skipped]}"
    puts "Errors: #{stats[:errors]}"
    puts
    puts "State saved to: #{state_file}"
  end
end

def save_missing_xray_state(state_file, state)
  File.write(state_file, JSON.pretty_generate(state.merge('updated_at' => Time.now.iso8601)))
end
