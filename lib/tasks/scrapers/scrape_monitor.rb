# frozen_string_literal: true

require 'singleton'

# Monitors and reports on scraper status and errors
class ScrapeMonitor
  include Singleton
  attr_reader :stats

  def initialize
    reset_stats
  end

  def reset_stats
    @stats = {
      started_at: Time.now,
      total_requests: 0,
      successful_requests: 0,
      failed_requests: 0,
      cached_responses: 0,
      total_broadcasts: 0,
      completed_broadcasts: 0,
      failed_broadcasts: [],
      errors: {}
    }
  end

  def record_request(success:, cached: false)
    @stats[:total_requests] += 1
    
    if success
      @stats[:successful_requests] += 1
      @stats[:cached_responses] += 1 if cached
    else
      @stats[:failed_requests] += 1
    end
  end

  def record_error(error, broadcast = nil)
    error_key = error.class.name
    @stats[:errors][error_key] ||= { count: 0, examples: [] }
    @stats[:errors][error_key][:count] += 1

    # Store up to 5 examples of each error type
    if @stats[:errors][error_key][:examples].size < 5
      example = {
        message: error.message,
        trace: error.backtrace&.first(5),
        time: Time.now
      }
      example[:broadcast] = broadcast.title if broadcast
      @stats[:errors][error_key][:examples] << example
    end

    # Track failed broadcasts
    if broadcast && !@stats[:failed_broadcasts].include?(broadcast.id)
      @stats[:failed_broadcasts] << broadcast.id
    end
  end

  def start_broadcast
    @stats[:total_broadcasts] += 1
  end

  def complete_broadcast
    @stats[:completed_broadcasts] += 1
  end

  def generate_report
    duration = Time.now - @stats[:started_at]
    
    report = {
      duration_seconds: duration.to_i,
      duration_formatted: format_duration(duration),
      success_rate: (@stats[:successful_requests].to_f / @stats[:total_requests] * 100).round(1),
      cache_hit_rate: (@stats[:cached_responses].to_f / @stats[:successful_requests] * 100).round(1),
      broadcast_completion_rate: (@stats[:completed_broadcasts].to_f / @stats[:total_broadcasts] * 100).round(1),
      **@stats
    }

    # Write detailed report to log
    ScrapeLogger.log("========== SCRAPE REPORT ==========")
    ScrapeLogger.log("Duration: #{report[:duration_formatted]}")
    ScrapeLogger.log("Requests: #{report[:total_requests]} total, #{report[:successful_requests]} successful (#{report[:success_rate]}%)")
    ScrapeLogger.log("Cache: #{report[:cached_responses]} hits (#{report[:cache_hit_rate]}% of successful)")
    ScrapeLogger.log("Broadcasts: #{report[:completed_broadcasts]}/#{report[:total_broadcasts]} completed (#{report[:broadcast_completion_rate]}%)")
    
    if @stats[:errors].any?
      ScrapeLogger.log("\nErrors:")
      @stats[:errors].each do |error_type, data|
        ScrapeLogger.log("  #{error_type}: #{data[:count]} occurrences")
        data[:examples].first(3).each do |example|
          ScrapeLogger.log("    - #{example[:message]}")
        end
      end
    end
    
    ScrapeLogger.log("====================================")
    
    report
  end

  private

  def format_duration(total_seconds)
    hours = (total_seconds / 3600).to_i
    minutes = ((total_seconds % 3600) / 60).to_i
    seconds = (total_seconds % 60).to_i
    
    if hours.positive?
      format("%02d:%02d:%02d", hours, minutes, seconds)
    else
      format("%02d:%02d", minutes, seconds)
    end
  end
end
