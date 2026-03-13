# frozen_string_literal: true

require './lib/tasks/scrape_broadcasts'

# Usage: rake scrape:all_active_broadcasts [THROTTLE_SECS=1] [PARALLEL_WORKERS=4] [HOURLY_BY_AIR_DAY=true|false] [SCRAPE_INACTIVE=true|false]
namespace :scrape do # rubocop:disable Metrics/BlockLength
  desc 'Scrape all data from all active broadcasts that have not been scraped in over 1 week.'
  task all_active_broadcasts: :environment do # rubocop:disable Metrics/BlockLength
    throttle_secs = ENV.fetch('THROTTLE_SECS', 0).to_i
    parallel_workers = ENV.fetch('PARALLEL_WORKERS', 4).to_i
    hourly_by_air_day = ENV.fetch('HOURLY_BY_AIR_DAY', 'false') == 'true'
    scrape_inactive_broadcasts = ENV.fetch('SCRAPE_INACTIVE', 'false') == 'true'

    # TODO: air_time_start and air_time_end are not always being populated. Need to fix that before this will work
    scope = scrape_inactive_broadcasts ? Broadcast.where(active: false) : Broadcast.active
    broadcasts =
      if hourly_by_air_day
        current_time = Time.zone.now
        current_day_number = current_time.wday
        # check that the last scrape was greater than the broadcast.frequency_in_days range
        # and that the broadcast finished within the past 90 minutes
        scope.where(air_day: current_day_number)
             .where(
               'air_time_end::time BETWEEN ? AND ?',
               (current_time - 90.minutes).strftime('%H:%M:%S'),
               current_time.strftime('%H:%M:%S')
             )
      else
        scope.where(last_scraped_at: ...1.week.ago)
      end

    error_count = 0
    start_time = Time.now
    
    puts "Scraping #{broadcasts.count} active broadcasts"
    puts "  - Throttle: #{throttle_secs} seconds"
    puts "  - Parallel workers: #{parallel_workers > 0 ? parallel_workers : 'disabled (sequential)'}"
    puts "  - Hourly by air day: #{hourly_by_air_day}"
    puts "  - Include inactive: #{scrape_inactive_broadcasts}"
    
    message = <<~MSG
      Scraping broadcasts #{broadcasts.pluck(:id)} from task all_active_broadcasts,
        - throttle_secs: #{throttle_secs},
        - parallel_workers: #{parallel_workers},
        - hourly_by_air_day: #{hourly_by_air_day}
    MSG
    ScrapeLogger.log message
    
    broadcasts.find_each do |broadcast|
      ScrapeBroadcasts.new(broadcast, throttle_secs: throttle_secs, parallel_workers: parallel_workers).call
    rescue StandardError => e
      error_count += 1
      break if error_count > 5

      ScrapeLogger.log "Failed to scrape broadcast #{broadcast.id}: #{e.message}"
      ScrapeLogger.log e.backtrace&.join("\n")
      sleep(3600) # Pause scraping speed for 1 hour
      next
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
