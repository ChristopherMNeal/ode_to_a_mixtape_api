# frozen_string_literal: true

# Implements rate limiting with exponential backoff for scraping
class RateLimiter
  attr_reader :base_delay, :max_delay, :jitter_factor, :consecutive_errors

  def initialize(base_delay: 1, max_delay: 60, jitter_factor: 0.25)
    @base_delay = base_delay
    @max_delay = max_delay
    @jitter_factor = jitter_factor
    @consecutive_errors = 0
    @last_request_time = Time.now - base_delay
  end

  def throttle
    # Calculate wait time based on base_delay and time since last request
    wait_time = [0, base_delay - (Time.now - @last_request_time)].max
    
    # Add jitter to prevent synchronized requests
    jitter = rand * jitter_factor * wait_time
    
    # Sleep if needed
    sleep(wait_time + jitter) if wait_time.positive?
    
    # Update last request time
    @last_request_time = Time.now
    
    result = yield
    # Reset error count on success
    @consecutive_errors = 0
    result
  rescue StandardError => e
    # Implement exponential backoff on failure
    @consecutive_errors += 1
    backoff_delay = [base_delay * (2**consecutive_errors), max_delay].min
    
    ScrapeLogger.log("Request failed, backing off for #{backoff_delay.round(2)} seconds: #{e.message}")
    sleep(backoff_delay)
    retry if consecutive_errors < 5 # Maximum 5 retries
    
    ScrapeLogger.log("Max retries reached, giving up: #{e.message}")
    raise
  end
end
