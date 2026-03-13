# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

# lib/tasks/scrape_broadcasts.rake
# Usage: rake scrape:broadcasts BROADCAST_ID=1 [START_DATE=YYYY-MM-DD] [END_DATE=YYYY-MM-DD] [THROTTLE_SECS=1] [PARALLEL_WORKERS=4]
namespace :scrape do
  desc 'Scrape all data from a broadcast show page and populate the database with it.'
  task broadcasts: :environment do
    broadcast_id = ENV.fetch('BROADCAST_ID', nil)
    start_date = ENV['START_DATE']
    end_date = ENV['END_DATE']
    throttle_secs = ENV.fetch('THROTTLE_SECS', 0).to_i
    parallel_workers = ENV.fetch('PARALLEL_WORKERS', 0).to_i

    broadcast = Broadcast.find(broadcast_id)
    
    puts "Scraping broadcast #{broadcast.title} (ID: #{broadcast_id})"
    puts "  - Start date: #{start_date || 'most recent playlist'}"
    puts "  - End date: #{end_date || 'all available'}"
    puts "  - Throttle: #{throttle_secs} seconds"
    puts "  - Parallel workers: #{parallel_workers > 0 ? parallel_workers : 'disabled (sequential)'}"
    
    start_time = Time.now
    ScrapeBroadcasts.new(broadcast, start_date, end_date, throttle_secs: throttle_secs, parallel_workers: parallel_workers).call
    duration = Time.now - start_time
    
    puts "Scraping complete in #{format_duration(duration)}"
  end
  
  private
  
  def format_duration(seconds)
    hours = (seconds / 3600).to_i
    minutes = ((seconds % 3600) / 60).to_i
    seconds = (seconds % 60).to_i
    
    if hours.positive?
      format("%d hour%s, %d minute%s, %d second%s", 
        hours, hours == 1 ? "" : "s", 
        minutes, minutes == 1 ? "" : "s", 
        seconds, seconds == 1 ? "" : "s")
    elsif minutes.positive?
      format("%d minute%s, %d second%s", 
        minutes, minutes == 1 ? "" : "s", 
        seconds, seconds == 1 ? "" : "s")
    else
      format("%d second%s", seconds, seconds == 1 ? "" : "s")
    end
  end
end
