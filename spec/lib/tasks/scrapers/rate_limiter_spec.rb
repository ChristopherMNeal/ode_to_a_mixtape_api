# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('lib/tasks/scrapers/rate_limiter.rb')

RSpec.describe RateLimiter do
  subject(:rate_limiter) { described_class.new(base_delay:, max_delay:, jitter_factor:) }

  let(:base_delay) { 0.1 }  # Small value for test speed
  let(:max_delay) { 1.0 }   # Small value for test speed
  let(:jitter_factor) { 0.1 }

  before do
    # Don't actually sleep in tests
    allow_any_instance_of(described_class).to receive(:sleep)
    allow(ScrapeLogger).to receive(:log)
  end

  describe '#initialize' do
    it 'sets up with default values' do
      limiter = described_class.new
      expect(limiter.base_delay).to eq(1)
      expect(limiter.max_delay).to eq(60)
      expect(limiter.jitter_factor).to be_between(0, 1)
    end

    it 'sets up with custom values' do
      expect(rate_limiter.base_delay).to eq(base_delay)
      expect(rate_limiter.max_delay).to eq(max_delay)
      expect(rate_limiter.jitter_factor).to eq(jitter_factor)
    end
  end

  describe '#throttle' do
    it 'yields to the given block' do
      result = rate_limiter.throttle { 'test result' }
      expect(result).to eq('test result')
    end

    it 'sleeps between consecutive calls' do
      expect(rate_limiter).to receive(:sleep).at_least(:once)
      2.times { rate_limiter.throttle { nil } }
    end

    it 'resets the error count on successful execution' do
      # First, simulate some errors to increase the count
      begin
        rate_limiter.throttle { raise StandardError }
      rescue StandardError
        # Ignore error
      end
      expect(rate_limiter.consecutive_errors).to be > 0

      # Then a successful call should reset it
      rate_limiter.throttle { 'success' }
      expect(rate_limiter.consecutive_errors).to eq(0)
    end

    context 'when an error occurs' do
      let(:error_message) { 'Test error' }
      let(:backoff_error) { StandardError.new(error_message) }

      it 'increments the consecutive error count' do
        # Since our implementation tries 5 times before giving up,
        # the error count will be 5 after failure
        original_count = rate_limiter.consecutive_errors
        
        begin
          rate_limiter.throttle { raise backoff_error }
        rescue StandardError
          # Ignore error
        end
        
        expect(rate_limiter.consecutive_errors).to eq(5)
      end

      it 'logs the error and implements backoff' do
        expect(ScrapeLogger).to receive(:log).with(/backing off/).at_least(:once)
        expect(rate_limiter).to receive(:sleep).at_least(:once)

        begin
          rate_limiter.throttle { raise backoff_error }
        rescue StandardError
          # Ignore error
        end
      end

      it 'retries up to 5 times before giving up' do
        # We expect 5 retries + original attempt = 6 total raises
        expect { 
          rate_limiter.throttle { raise backoff_error }
        }.to raise_error(StandardError, error_message)

        expect(rate_limiter.consecutive_errors).to eq(5)
      end

      it 'implements exponential backoff' do
        # Track backoff delays
        backoff_delays = []
        
        allow(rate_limiter).to receive(:sleep) do |delay|
          backoff_delays << delay if delay > base_delay
        end

        begin
          rate_limiter.throttle { raise backoff_error }
        rescue StandardError
          # Ignore error
        end

        # Backoff should increase exponentially
        expect(backoff_delays.size).to be > 0
        expect(backoff_delays.last).to be > backoff_delays.first if backoff_delays.size > 1
      end
    end
  end
end
