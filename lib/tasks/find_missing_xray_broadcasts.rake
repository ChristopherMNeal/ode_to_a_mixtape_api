# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

# Finds XRAY.fm broadcast IDs that exist on the site but are missing from the database.
#
# How it works:
#   1. Extracts all broadcast numbers from playlist_url in the database
#   2. Looks ahead past the max known ID for new broadcasts, then computes
#      the missing numbers between 1 and the max known ID
#   3. Checks each missing number by hitting https://xray.fm/broadcasts/<id>
#   4. A 200 response means the broadcast exists and is missing from our DB
#   5. A 302 (redirect) means the page doesn't exist — skip it
#   6. Saves progress to a state file so subsequent runs resume where you left off
#
# Usage:
#   rake scrape:find_missing_xray_broadcasts                    # Check up to 500 missing IDs
#   rake scrape:find_missing_xray_broadcasts LIMIT=100          # Check up to 100 missing IDs
#   rake scrape:find_missing_xray_broadcasts RESET=true         # Clear progress and start over
#   rake scrape:find_missing_xray_broadcasts THROTTLE_SECS=0.5  # Delay between requests
#   rake scrape:find_missing_xray_broadcasts LOOKAHEAD_MISSES=20 # Stop lookahead after 20 consecutive misses

namespace :scrape do
  desc 'Find XRAY.fm broadcast IDs that exist on the site but are not in the database.'
  task find_missing_xray_broadcasts: :environment do
    limit = ENV.fetch('LIMIT', 500).to_i
    throttle_secs = ENV.fetch('THROTTLE_SECS', '0.3').to_f
    reset = ENV.fetch('RESET', 'false') == 'true'

    station = Station.find_by(base_url: 'https://xray.fm')
    abort 'XRAY.fm station not found in database' unless station

    state_file = Rails.root.join('storage', 'missing_xray_broadcasts_state.json')
    output_file = Rails.root.join('storage', 'missing_xray_broadcasts_found.txt')

    # Load or initialize state
    if reset || !File.exist?(state_file)
      state = { 'checked' => [], 'found' => [] }
      File.delete(state_file) if File.exist?(state_file)
      File.delete(output_file) if reset && File.exist?(output_file)
      puts 'Starting fresh scan.'
    else
      state = JSON.parse(File.read(state_file))
      puts "Resuming scan. Previously checked: #{state['checked'].size}, found: #{state['found'].size}"
    end

    FileUtils.touch(output_file) # so scrape:missing_xray_broadcasts can run even before anything is found
    checked_set = Set.new(state['checked'])
    found_ids = state['found'].dup

    # Build the set of known broadcast numbers from the database
    known_ids = Set.new(
      Playlist.where(station_id: station.id)
              .where.not(external_id: nil)
              .pluck(:external_id)
    )

    max_id = known_ids.max
    puts "Known broadcast IDs in DB: #{known_ids.size}"
    puts "Max broadcast ID: #{max_id}"

    new_found = 0
    checked_this_run = 0

    check_id = lambda do |broadcast_num|
      url = "https://xray.fm/broadcasts/#{broadcast_num}"
      response = Net::HTTP.get_response(URI(url))
      checked_this_run += 1

      if response.code == '200'
        checked_set.add(broadcast_num)
        found_ids << broadcast_num
        new_found += 1
        puts "  [FOUND]   #{url}"
        File.open(output_file, 'a') { |f| f.puts broadcast_num }
      elsif response.code != '302' # 302 = broadcast doesn't exist
        puts "  [#{response.code}]  #{url}"
      end
      sleep(throttle_secs) if throttle_secs.positive?
      response.code
    end

    # Look ahead past max_id for new broadcasts, stopping after LOOKAHEAD_MISSES consecutive misses.
    # Misses aren't saved as checked: those IDs may not exist yet. Once max_id passes them,
    # they become gap candidates below and get checked once.
    lookahead_misses = ENV.fetch('LOOKAHEAD_MISSES', 20).to_i
    misses = 0
    broadcast_num = max_id
    while misses < lookahead_misses && checked_this_run < limit
      broadcast_num += 1
      next misses = 0 if checked_set.include?(broadcast_num) # found earlier, not scraped yet

      misses = check_id.call(broadcast_num) == '200' ? 0 : misses + 1
    end
    puts "Lookahead checked #{checked_this_run} IDs above #{max_id}, found #{new_found}"

    # All candidate gap IDs we haven't checked yet
    missing_candidates = (1..max_id).to_a - known_ids.to_a - checked_set.to_a
    puts "Unchecked candidate IDs: #{missing_candidates.size}"
    puts "Checking up to #{limit - checked_this_run} IDs with #{throttle_secs}s throttle..."
    puts

    to_check = missing_candidates.first(limit - checked_this_run)
    gap_checked = 0

    to_check.each do |broadcast_num|
      checked_set.add(broadcast_num)
      check_id.call(broadcast_num)
      gap_checked += 1

      # Progress update every 50 checks
      if (gap_checked % 50).zero?
        puts "  ... checked #{gap_checked}/#{to_check.size}, found #{new_found} so far"
        save_state(state_file, checked_set, found_ids)
      end
    end

    # Save final state
    save_state(state_file, checked_set, found_ids)

    puts
    puts "--- Results ---"
    puts "Checked this run: #{checked_this_run}"
    puts "Found this run: #{new_found}"
    puts "Total checked (all runs): #{checked_set.size}"
    puts "Total found (all runs): #{found_ids.size}"
    puts "Remaining unchecked: #{missing_candidates.size - gap_checked}"
    puts
    puts "State saved to: #{state_file}"
    puts "Found IDs appended to: #{output_file}" if found_ids.any?
  end
end

def save_state(state_file, checked_set, found_ids)
  File.write(state_file, JSON.generate({
    'checked' => checked_set.to_a,
    'found' => found_ids,
    'updated_at' => Time.now.iso8601
  }))
end
