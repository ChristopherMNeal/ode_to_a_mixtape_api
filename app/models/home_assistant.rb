# frozen_string_literal: true

# Thin client for the Home Assistant REST API. Enabled only when HA_URL and
# HA_TOKEN are set (the home instance); the public copy leaves them unset.
module HomeAssistant
  module_function

  def enabled?
    ENV['HA_URL'].present? && ENV['HA_TOKEN'].present?
  end

  def speakers
    connection.get('/api/states').body
              .select { |s| s['entity_id'].start_with?('media_player.') }
              .map { |s| [s.dig('attributes', 'friendly_name') || s['entity_id'], s['entity_id']] }
              .sort
  end

  def play(entity_id, url)
    connection.post('/api/services/media_player/play_media',
                    { entity_id:, media_content_id: url, media_content_type: 'music' })
  end

  def connection
    Faraday.new(ENV.fetch('HA_URL'), headers: { 'Authorization' => "Bearer #{ENV.fetch('HA_TOKEN')}" }) do |f|
      f.request :json
      f.response :json
      f.response :raise_error
      f.options.timeout = 5
    end
  end
end
