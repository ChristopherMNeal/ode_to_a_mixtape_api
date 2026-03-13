# frozen_string_literal: true

require 'date'
require 'parallel'
require_relative 'scrapers/broadcast_index_scraper'
require_relative 'scrapers/broadcast_page_scraper'
require_relative 'scrapers/broadcast_metadata_extractor'
require_relative 'scrapers/playlist_parser'
require_relative 'scrapers/http_client'
require_relative 'scrapers/rate_limiter'
require_relative 'scrapers/content_cache'
require_relative 'scrapers/scrape_monitor'

# Main coordinator for the broadcast scraping process.
#
# This class orchestrates the scraping process using specialized component classes:
# - BroadcastIndexScraper: Handles scraping the broadcast index pages
# - BroadcastPageScraper: Handles scraping individual broadcast pages
# - BroadcastMetadataExtractor: Extracts metadata about broadcasts (air times, DJ info)
# - PlaylistParser: Creates and updates playlist records
#
# Usage: ScrapeBroadcasts.new.call(broadcast, start_date, end_date)
# start_date and end_date are inclusive. If you want to scrape a single broadcast, set both to the broadcast date.
# Start date and end date are optional.
# If no start date is provided, the most recent playlist date in the database is used.
# If no playlists are in the database, the start date is set to 1901-12-12, the date of the first radio broadcast.
# If no end date is provided, all broadcasts after the start date are scraped.
class ScrapeBroadcasts
  attr_accessor :throttle_secs,
                :broadcast,
                :start_date,
                :end_date,
                :parallel_workers

  def initialize(broadcast, start_date = nil, end_date = nil, throttle_secs: 0, parallel_workers: 0)
    @throttle_secs = throttle_secs || 0
    @broadcast = broadcast
    @start_date = get_start_date(start_date)
    @end_date = end_date
    @parallel_workers = parallel_workers.to_i
  end

  def call
    scrape_broadcasts
  end

  # Accessor methods for the component classes
  def index_scraper
    @index_scraper ||= BroadcastIndexScraper.new(broadcast, throttle_secs)
  end

  def page_scraper
    @page_scraper ||= BroadcastPageScraper.new(broadcast, throttle_secs)
  end

  def metadata_extractor
    @metadata_extractor ||= BroadcastMetadataExtractor.new(broadcast)
  end

  def playlist_parser
    @playlist_parser ||= PlaylistParser.new(broadcast)
  end
  
  def monitor
    @monitor ||= ScrapeMonitor.instance
  end

  # Methods for backward compatibility with tests
  def find_start_date_page_number(base_url, broadcast_name_for_url)
    index_scraper.find_start_date_page_number(broadcast_name_for_url, start_date)
  end

  def open_broadcasts_index_page(base_url, broadcast_name_for_url, page_number)
    index_scraper.open_broadcasts_index_page(broadcast_name_for_url, page_number)
  end

  private

  def scrape_broadcasts
    monitor.reset_stats
    monitor.start_broadcast
    
    scrape_logger "Scraping broadcast: #{broadcast.title}, start date: #{start_date}, end date: #{end_date || 'none'}"

    base_url = broadcast.station.base_url
    broadcast_name_for_url = broadcast.url.split('/').last

    # First page to update broadcast metadata
    first_page = index_scraper.open_broadcasts_index_page(broadcast_name_for_url, 1)
    metadata_extractor.update_broadcast_details(first_page) if first_page

    # Find the starting page number based on requested start date
    page_number = index_scraper.find_start_date_page_number(broadcast_name_for_url, start_date)

    # Process each page of broadcasts, starting from the found page
    loop do
      # Get the page
      paginated_broadcast_index = index_scraper.open_broadcasts_index_page(broadcast_name_for_url, page_number)
      break unless paginated_broadcast_index

      scrape_logger "Loaded paginated broadcast page #{page_number}"

      # Get each broadcast on the page
      broadcast_divs = paginated_broadcast_index.css('div.broadcasts-container div.broadcast')

      # Reverse the order of the broadcasts so we can start from the oldest playlist
      broadcasts_to_process = broadcast_divs.reverse.map do |broadcast_div|
        # Extract broadcast details
        broadcast_date = index_scraper.parse_broadcast_date(broadcast_div)
        
        # Check if this broadcast should be processed
        next nil if (end_date && broadcast_date > end_date) || (broadcast_date <= start_date)
        
        parsed_url = broadcast_div.css('div.title a').attribute('href').value
        broadcast_show_url = base_url + parsed_url
        title = broadcast_div.css('div.title a').text.strip
        
        {
          date: broadcast_date,
          url: broadcast_show_url,
          title: title,
          parsed_url: parsed_url
        }
      end.compact
      
      # Process broadcasts either sequentially or in parallel
      process_broadcasts_collection(broadcasts_to_process, base_url)

      # Move to the previous page (pages are in reverse chronological order)
      break if page_number == 1

      page_number -= 1
    end

    # Update broadcast end time and last scraped timestamp
    metadata_extractor.update_air_time_end
    broadcast.update(last_scraped_at: Time.zone.now)
    
    # Complete the monitoring and generate a report
    monitor.complete_broadcast
    monitor.generate_report
    
    scrape_logger("Finished scraping broadcast: #{broadcast.title}\n\n")
  end

  def get_start_date(start_date)
    # if no start date is provided, find the date of the most recent broadcast in the database to start from
    if start_date.is_a?(Date)
      start_date.beginning_of_day
    elsif !start_date.nil?
      Date.parse(start_date).beginning_of_day
    elsif broadcast.playlists.present?
      broadcast.playlists.maximum(:air_date)
    else
      Date.new(1901, 12, 12)
    end
  rescue Date::Error => e
    scrape_logger "Invalid start date: #{start_date}"
    raise e
  end

  def process_broadcasts_collection(broadcasts_to_process, base_url)
    if parallel_workers > 0 && broadcasts_to_process.size > 1
      scrape_logger("Processing #{broadcasts_to_process.size} broadcasts in parallel with #{parallel_workers} workers")
      
      # Use the Parallel gem to process broadcasts in parallel
      Parallel.each(broadcasts_to_process, in_threads: parallel_workers) do |broadcast_info|
        process_single_broadcast(broadcast_info)
      end
    else
      # Process broadcasts sequentially
      broadcasts_to_process.each do |broadcast_info|
        process_single_broadcast(broadcast_info)
      end
    end
  end
  
  def process_single_broadcast(broadcast_info)
    date = broadcast_info[:date]
    url = broadcast_info[:url]
    title = broadcast_info[:title]
    parsed_url = broadcast_info[:parsed_url]
    
    begin
      # Log what we're processing
      scrape_logger "  Processing: #{broadcast.title}: #{date.strftime('%I:%M%p, %m-%d-%Y')} " \
                    "- #{title} from #{parsed_url}"
      
      # For each thread, we need thread-local instances of our scrapers and parsers
      page_scraper_instance = page_scraper
      playlist_parser_instance = playlist_parser
      
      # Get and process the broadcast show page
      broadcast_show_page = page_scraper_instance.open_url(url)
      return unless broadcast_show_page

      # Extract track data
      tracks_hash_array = page_scraper_instance.parse_tracks(broadcast_show_page)
      
      # Create the playlist record first so it persists even if song creation fails.
      # This ensures failed playlists can be retried via the scraped_data in PlaylistImport.
      ActiveRecord::Base.connection_pool.with_connection do
        playlist = playlist_parser_instance.find_or_create_playlist(
          date, title, url, broadcast_show_page, tracks_hash_array
        )
        playlist.create_records_from_tracks_hash
      end
      
      # Record success in the monitor
      monitor.record_request(success: true)
      
    rescue StandardError => e
      # Record failure in the monitor
      monitor.record_error(e, broadcast)
      scrape_logger "  Error processing broadcast: #{e.message}"
    end
  end

  def scrape_logger(message)
    ScrapeLogger.log(message)
  end
end
