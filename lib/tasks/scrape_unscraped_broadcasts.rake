# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

# Usage: rake scrape:unscraped_broadcasts [BROADCAST_COUNT=5] [THROTTLE_SECS=1] [PARALLEL_WORKERS=4] [SEQUENTIAL=true|false]
namespace :scrape do
  desc 'Scrape a specified number of previously unscraped broadcasts.'
  task unscraped_broadcasts: :environment do
    # load broadcasts in case one was added?
    # be rake scrape:broadcast_titles STATION_ID=1

    throttle_secs = ENV.fetch('THROTTLE_SECS', 0).to_i
    parallel_workers = ENV.fetch('PARALLEL_WORKERS', 4).to_i
    broadcast_count = ENV.fetch('BROADCAST_COUNT', 1)
    # If SEQUENTIAL=true, process broadcasts one by one; otherwise process them in parallel
    sequential = ENV.fetch('SEQUENTIAL', 'false') == 'true'
    
    # Temporary addition of priority list for Xray.fm
    priority_list = Broadcast.active.where(
      last_scraped_at: nil,
      id: [58, 70, 86, 87, 90, 91, 93, 94, 95, 96, 118, 128, 132, 136, 137, 142, 148, 160, 169, 172, 177, 185, 202, 218,
           220, 226, 232, 251]
    )
    unscraped_broadcasts = priority_list.empty? ? Broadcast.active.where(last_scraped_at: nil) : priority_list
    if broadcast_count == 'all' || broadcast_count.to_i > unscraped_broadcasts.count
      broadcast_count = unscraped_broadcasts.count
    end

    start_time = Time.now
    
    broadcasts_to_process = unscraped_broadcasts.limit(broadcast_count).order(:created_at)
    
    puts "Scraping #{broadcast_count} unscraped broadcasts"
    puts "  - Throttle: #{throttle_secs} seconds"
    puts "  - Mode: #{sequential ? 'Sequential' : 'Parallel'}"
    puts "  - Parallel workers: #{sequential ? 'N/A' : parallel_workers}"
    
    ScrapeLogger.log <<~MSG
      Scraping #{broadcast_count} unscraped broadcasts from task unscraped_broadcast
        - throttle_secs: #{throttle_secs}
        - parallel_workers: #{sequential ? 'N/A' : parallel_workers}
        - mode: #{sequential ? 'Sequential' : 'Parallel'}
    MSG
    
    if sequential
      # Process broadcasts sequentially (original behavior)
      broadcasts_to_process.each do |broadcast|
        ScrapeBroadcasts.new(broadcast, throttle_secs: throttle_secs).call
      end
    else
      # Use the parallelization feature
      broadcasts_to_process.each do |broadcast|
        ScrapeBroadcasts.new(broadcast, throttle_secs: throttle_secs, parallel_workers: parallel_workers).call
      end
    end
    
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
