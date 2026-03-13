# frozen_string_literal: true

require 'faraday'
require 'faraday/retry'

# Implements a persistent HTTP client for scraping
class HttpClient
  attr_reader :client

  def initialize(options = {})
    @etags = {} # Store ETags for conditional requests
    
    @client = Faraday.new do |conn|
      conn.request :retry, 
        max: options[:max_retries] || 3,
        interval: 0.5, 
        interval_randomness: 0.5,
        backoff_factor: 2
      
      # Set timeout values
      conn.options.timeout = options[:timeout] || 30
      conn.options.open_timeout = options[:open_timeout] || 10

      # Set realistic headers to avoid being blocked
      conn.headers = {
        'User-Agent' => 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.124 Safari/537.36',
        'Accept' => 'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8',
        'Accept-Language' => 'en-US,en;q=0.5'
      }

      conn.adapter Faraday.default_adapter
    end
  end

  def get(url, rate_limiter = nil, force_refresh: false)
    @cache ||= ContentCache.new
    @monitor ||= ScrapeMonitor.instance
    
    # Track if we get a cache hit
    is_cache_hit = false
    
    # Use fetch to potentially get from cache or make a real request
    html_content = @cache.fetch(url, force: force_refresh) do |cache_status|
      # If cache_status is :hit, we got a cache hit
      is_cache_hit = (cache_status == :hit)
      
      # Add ETag header if we have one stored for this URL
      headers = {}
      headers['If-None-Match'] = @etags[url] if @etags[url] && !force_refresh
      
      # Make the request with appropriate rate limiting
      response = if rate_limiter
                   rate_limiter.throttle { client.get(url, headers) }
                 else
                   client.get(url, headers)
                 end
      
      # Handle different response statuses
      case response.status
      when 200
        # Store ETag for future requests
        @etags[url] = response.headers['ETag'] if response.headers['ETag']
        # Return the raw body to be cached, not the parsed Nokogiri document
        response.body
      when 304
        # Not modified, return nil to indicate cache should be used
        is_cache_hit = true
        nil
      else
        raise "HTTP Error: #{response.status}"
      end
    end
    
    # Record request success and cache status
    @monitor.record_request(success: true, cached: is_cache_hit) if html_content
    
    # Convert the raw HTML string to Nokogiri document only after retrieving from cache
    html_content ? Nokogiri::HTML(html_content) : nil
  end
end
