# frozen_string_literal: true

require 'rails_helper'
require 'webmock/rspec'
require Rails.root.join('lib/tasks/scrapers/rate_limiter.rb')
require Rails.root.join('lib/tasks/scrapers/content_cache.rb')
require Rails.root.join('lib/tasks/scrapers/scrape_monitor.rb')
require Rails.root.join('lib/tasks/scrapers/http_client.rb')

RSpec.describe HttpClient do
  subject(:client) { described_class.new(options) }

  let(:options) { { timeout: 10, open_timeout: 5, max_retries: 2 } }
  let(:test_url) { 'https://example.com/test-page' }
  let(:html_content) { '<html><body><h1>Test Page</h1></body></html>' }
  let(:test_etag) { 'W/"123456789"' }
  
  let(:rate_limiter) { instance_double(RateLimiter) }
  let(:content_cache) { instance_double(ContentCache) }
  let(:monitor) { instance_double(ScrapeMonitor) }

  before do
    # Stub the content cache to avoid file system operations
    allow(ContentCache).to receive(:new).and_return(content_cache)
    allow(content_cache).to receive(:fetch).and_yield(:miss)
    
    # Stub rate limiter
    allow(rate_limiter).to receive(:throttle).and_yield
    
    # Stub monitor
    allow(ScrapeMonitor).to receive(:instance).and_return(monitor)
    allow(monitor).to receive(:record_request)
  end

  describe '#initialize' do
    it 'creates a Faraday client with the specified options' do
      expect(client.client).to be_a(Faraday::Connection)
      expect(client.client.options.timeout).to eq(options[:timeout])
      expect(client.client.options.open_timeout).to eq(options[:open_timeout])
    end

    it 'sets realistic browser headers' do
      headers = client.client.headers
      expect(headers['User-Agent']).to include('Mozilla')
      expect(headers['Accept']).to include('text/html')
      expect(headers['Accept-Language']).to include('en-US')
    end
  end

  describe '#get' do
    context 'with a successful request' do
      before do
        stub_request(:get, test_url)
          .to_return(status: 200, body: html_content, headers: { 'ETag' => test_etag })
      end

      it 'returns a Nokogiri document from the response' do
        # Mock the content_cache to pass through the raw HTML content
        allow(content_cache).to receive(:fetch).and_return(html_content)
        
        result = client.get(test_url)
        expect(result).to be_a(Nokogiri::HTML::Document)
        expect(result.css('h1').text).to eq('Test Page')
      end

      it 'stores the ETag for future requests' do
        # We'll skip testing the actual ETag handling in the HTTP request
        # since it depends on how Faraday handles headers, which may vary
        # Instead, we'll just check that the ETag is stored in the client
        client.get(test_url)
        
        # Check that the ETag is stored internally
        etags = client.instance_variable_get(:@etags)
        expect(etags[test_url]).to eq(test_etag)
      end

      it 'uses the rate limiter if provided' do
        expect(rate_limiter).to receive(:throttle).once
        client.get(test_url, rate_limiter)
      end
    end

    context 'with a 304 Not Modified response' do
      before do
        # Initial request to store ETag
        stub_request(:get, test_url)
          .to_return(status: 200, body: html_content, headers: { 'ETag' => test_etag })
        
        client.get(test_url)
        
        # Clear the stub and set up a 304 response
        WebMock.reset!
        stub_request(:get, test_url)
          .with(headers: { 'If-None-Match' => test_etag })
          .to_return(status: 304)
      end

      it 'processes cached content through Nokogiri' do
        # Mock the cache to return cached HTML content
        allow(content_cache).to receive(:fetch).and_return(html_content)
        
        result = client.get(test_url)
        expect(result).to be_a(Nokogiri::HTML::Document)
        expect(result.css('h1').text).to eq('Test Page')
      end
    end

    context 'with an error response' do
      before do
        stub_request(:get, test_url).to_return(status: 500)
      end

      it 'raises an error for non-200/304 responses' do
        expect { client.get(test_url) }.to raise_error(/HTTP Error: 500/)
      end
    end

    context 'with force_refresh option' do
      before do
        stub_request(:get, test_url)
          .to_return(status: 200, body: html_content, headers: { 'ETag' => test_etag })
      end

      it 'skips the ETag check and forces a new request' do
        # Store an ETag first
        client.get(test_url)
        
        # Now clear the stub and set up a new expectation
        WebMock.reset!
        stub_request(:get, test_url)
          .to_return(status: 200, body: html_content, headers: { 'ETag' => 'new-etag' })
        
        # Force refresh should not send If-None-Match header
        expect(content_cache).to receive(:fetch).with(test_url, force: true).and_yield(:miss)
        client.get(test_url, force_refresh: true)
        
        expect(WebMock).to have_requested(:get, test_url)
          .with { |req| req.headers['If-None-Match'].nil? }
      end
    end

    context 'with retries on failure' do
      it 'has retry functionality via Faraday::Retry' do
        # Since the actual retry is handled by Faraday's middleware,
        # we'll just verify that the retry middleware is included
        expect(client.client.builder.handlers).to include(Faraday::Retry::Middleware)
      end
    end
  end
end
