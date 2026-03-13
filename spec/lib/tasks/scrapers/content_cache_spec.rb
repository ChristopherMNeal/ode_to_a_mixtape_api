# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('lib/tasks/scrapers/content_cache.rb')

RSpec.describe ContentCache do
  subject(:cache) { described_class.new(options) }

  let(:test_dir) { Rails.root.join('tmp', 'test_cache') }
  let(:options) { { cache_dir: test_dir, ttl: 300 } }  # 5 minutes TTL for testing
  let(:test_url) { 'https://example.com/test-page' }
  let(:test_content) { '<html><body><h1>Test Content</h1></body></html>' }
  let(:cache_key) { Digest::SHA256.hexdigest(test_url) }
  let(:cache_path) { File.join(test_dir, cache_key) }

  before do
    # Create a clean test directory for each test
    FileUtils.rm_rf(test_dir) if File.exist?(test_dir)
    FileUtils.mkdir_p(test_dir)

    # Silence the logger
    allow(ScrapeLogger).to receive(:log)
  end

  after do
    # Clean up after tests
    FileUtils.rm_rf(test_dir) if File.exist?(test_dir)
  end

  describe '#initialize' do
    it 'creates the cache directory if it does not exist' do
      new_dir = Rails.root.join('tmp', 'new_cache_dir')
      described_class.new(cache_dir: new_dir)
      expect(File.directory?(new_dir)).to be true
      FileUtils.rm_rf(new_dir)
    end

    it 'uses default values when options are not provided' do
      default_dir = Rails.root.join('tmp', 'scrape_cache')
      allow(FileUtils).to receive(:mkdir_p)
      
      cache = described_class.new
      expect(cache.instance_variable_get(:@cache_dir)).to eq(default_dir)
      expect(cache.instance_variable_get(:@ttl)).to eq(86400)  # 1 day
    end
  end

  describe '#fetch' do
    context 'when cache is empty' do
      it 'yields to fetch new content' do
        yielded = false
        
        cache.fetch(test_url) do
          yielded = true
          test_content
        end
        
        expect(yielded).to be true
      end

      it 'saves the yielded content to the cache' do
        cache.fetch(test_url) { test_content }
        expect(File.exist?(cache_path)).to be true
      end

      it 'returns the yielded content' do
        result = cache.fetch(test_url) { test_content }
        expect(result).to eq(test_content)
      end
    end

    context 'when cache exists and is not expired' do
      before do
        # Manually create a cache file
        File.binwrite(cache_path, Marshal.dump(test_content))
      end

      it 'yields with :hit status' do
        status = nil
        
        cache.fetch(test_url) do |cache_status|
          status = cache_status
          'new content'
        end
        
        expect(status).to eq(:hit)
      end

      it 'returns the cached content' do
        result = cache.fetch(test_url) { 'new content' }
        expect(result).to eq(test_content)
      end
    end

    context 'when cache exists but is expired' do
      before do
        # Manually create a cache file
        File.binwrite(cache_path, Marshal.dump(test_content))
        
        # Make the file appear older than the TTL
        FileUtils.touch(cache_path, mtime: Time.now - options[:ttl] - 10)
      end

      it 'yields with :miss status' do
        status = nil
        
        cache.fetch(test_url) do |cache_status|
          status = cache_status
          'new content'
        end
        
        expect(status).to eq(:miss)
      end

      it 'updates the cache with new content' do
        new_content = 'updated content'
        cache.fetch(test_url) { new_content }
        
        # Read the updated cache
        result = Marshal.load(File.binread(cache_path))
        expect(result).to eq(new_content)
      end
    end

    context 'with force: true' do
      before do
        # Manually create a cache file
        File.binwrite(cache_path, Marshal.dump(test_content))
      end

      it 'yields to fetch new content even if cache exists' do
        yielded = false
        
        cache.fetch(test_url, force: true) do
          yielded = true
          'new content'
        end
        
        expect(yielded).to be true
      end
    end

    context 'when cache write fails' do
      it 'logs the error but returns the fetched content' do
        allow(File).to receive(:binwrite).and_raise(IOError.new('Test error'))
        expect(ScrapeLogger).to receive(:log).with(/Failed to cache content/)
        
        result = cache.fetch(test_url) { test_content }
        expect(result).to eq(test_content)
      end
    end
  end

  describe '#clear_expired' do
    before do
      # Create some cache files with different ages
      3.times do |i|
        url = "#{test_url}/#{i}"
        key = Digest::SHA256.hexdigest(url)
        path = File.join(test_dir, key)
        
        File.binwrite(path, Marshal.dump("content #{i}"))
        
        # Set mtime based on index
        FileUtils.touch(path, mtime: Time.now - (i * 200))
      end
    end

    it 'removes only expired cache files' do
      # Before clear, we should have 3 files
      expect(Dir.glob(File.join(test_dir, '*')).size).to eq(3)
      
      cache.clear_expired
      
      # After clear, we should have 2 files remaining (the first 2 are not expired)
      expect(Dir.glob(File.join(test_dir, '*')).size).to eq(2)
    end
  end

  describe '#clear_all' do
    before do
      # Create some cache files
      3.times do |i|
        url = "#{test_url}/#{i}"
        key = Digest::SHA256.hexdigest(url)
        path = File.join(test_dir, key)
        
        File.binwrite(path, Marshal.dump("content #{i}"))
      end
    end

    it 'removes all cache files' do
      # Before clear, we should have 3 files
      expect(Dir.glob(File.join(test_dir, '*')).size).to eq(3)
      
      cache.clear_all
      
      # After clear, we should have 0 files
      expect(Dir.glob(File.join(test_dir, '*')).size).to eq(0)
    end
  end
end
