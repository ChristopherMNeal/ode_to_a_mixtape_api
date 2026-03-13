# frozen_string_literal: true

require 'digest'
require 'fileutils'

# Provides caching functionality for scraped content
class ContentCache
  def initialize(options = {})
    @cache_dir = options[:cache_dir] || Rails.root.join('tmp', 'scrape_cache')
    @ttl = options[:ttl] || 86400 # Default TTL: 1 day in seconds
    
    # Ensure cache directory exists
    FileUtils.mkdir_p(@cache_dir) unless File.directory?(@cache_dir)
  end

  def fetch(url, force: false, &block)
    cache_key = cache_key_for(url)
    cache_path = File.join(@cache_dir, cache_key)
    
    # Check if we have a valid cache entry
    cache_hit = !force && File.exist?(cache_path) && !cache_expired?(cache_path)
    
    if cache_hit
      # This is a cache hit
      ScrapeLogger.log("Cache HIT for #{url}") if ENV['DEBUG_CACHE'] == 'true'
      content = load_from_cache(cache_path)
      yield(:hit) if block_given?
      content
    else
      # This requires a new request
      ScrapeLogger.log("Cache MISS for #{url}") if ENV['DEBUG_CACHE'] == 'true'
      content = yield(:miss)
      save_to_cache(cache_path, content) if content
      content
    end
  end

  def clear_expired
    Dir.glob(File.join(@cache_dir, '*')).each do |file|
      File.delete(file) if cache_expired?(file)
    end
  end

  def clear_all
    FileUtils.rm_rf(Dir.glob(File.join(@cache_dir, '*')))
  end

  private

  def cache_key_for(url)
    Digest::SHA256.hexdigest(url)
  end

  def cache_expired?(path)
    (Time.now - File.mtime(path)) > @ttl
  end

  def load_from_cache(path)
    Marshal.load(File.binread(path))
  end

  def save_to_cache(path, content)
    File.binwrite(path, Marshal.dump(content))
  rescue => e
    # If caching fails, just log the error but don't halt the process
    ScrapeLogger.log("Failed to cache content: #{e.message}")
  end
end
