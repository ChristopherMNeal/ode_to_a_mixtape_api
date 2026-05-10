# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

# Finds XRAY.fm broadcast IDs that exist on the site but are missing from the database.
#
# How it works:
#   1. Extracts all broadcast numbers from playlist_url in the database
#   2. Computes the missing numbers between 1 and the max known ID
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

namespace :scrape do
  desc 'Find XRAY.fm broadcast IDs that exist on the site but are not in the database.'
  task find_missing_xray_broadcasts: :environment do
    limit = ENV.fetch('LIMIT', 500).to_i
    throttle_secs = ENV.fetch('THROTTLE_SECS', '0.3').to_f
    reset = ENV.fetch('RESET', 'false') == 'true'

    station = Station.find_by(base_url: 'https://xray.fm')
    abort 'XRAY.fm station not found in database' unless station

    state_file = Rails.root.join('tmp', 'missing_xray_broadcasts_state.json')
    output_file = Rails.root.join('tmp', 'missing_xray_broadcasts_found.txt')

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

    # All candidate IDs we haven't checked yet
    missing_candidates = (1..max_id).to_a - known_ids.to_a - checked_set.to_a
    puts "Unchecked candidate IDs: #{missing_candidates.size}"
    puts "Checking up to #{limit} IDs with #{throttle_secs}s throttle..."
    puts

    to_check = missing_candidates.first(limit)
    new_found = 0
    checked_this_run = 0

    to_check.each_with_index do |broadcast_num, idx|
      url = "https://xray.fm/broadcasts/#{broadcast_num}"

      response = Net::HTTP.get_response(URI(url))
      checked_set.add(broadcast_num)
      checked_this_run += 1

      if response.code == '200'
        found_ids << broadcast_num
        new_found += 1
        puts "  [FOUND]   #{url}"
        File.open(output_file, 'a') { |f| f.puts broadcast_num }
      elsif response.code == '302'
        # Redirect — broadcast doesn't exist, skip silently
      else
        puts "  [#{response.code}]  #{url}"
      end

      # Progress update every 50 checks
      if (checked_this_run % 50).zero?
        puts "  ... checked #{checked_this_run}/#{to_check.size}, found #{new_found} so far"
        save_state(state_file, checked_set, found_ids)
      end

      sleep(throttle_secs) if throttle_secs.positive?
    end

    # Save final state
    save_state(state_file, checked_set, found_ids)

    puts
    puts "--- Results ---"
    puts "Checked this run: #{checked_this_run}"
    puts "Found this run: #{new_found}"
    puts "Total checked (all runs): #{checked_set.size}"
    puts "Total found (all runs): #{found_ids.size}"
    puts "Remaining unchecked: #{missing_candidates.size - checked_this_run}"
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
