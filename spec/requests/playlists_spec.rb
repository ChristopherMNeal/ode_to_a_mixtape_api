# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Playlists UI', type: :request do
  let!(:artist) { create(:artist, name: 'Broadcast Hiss') }
  let!(:song) { create(:song, artist:, title: 'Static Lullaby') }
  let!(:playlist) do
    create(:playlist, title: 'Late Night Tape', download_urls: ['https://cdn.example/a.mp3'])
  end
  let!(:other) { create(:playlist, title: 'Morning Show') }

  before { create(:playlists_song, playlist:, song:) }

  it 'finds playlists by artist name' do
    get root_path, params: { q: 'hiss' }
    expect(response.body).to include('Late Night Tape')
    expect(response.body).not_to include('Morning Show')
  end

  it 'finds playlists by title and escapes LIKE wildcards' do
    get root_path, params: { q: 'late night' }
    expect(response.body).to include('Late Night Tape')
    get root_path, params: { q: '%' }
    expect(response.body).not_to include('Late Night Tape')
  end

  it 'shows tracks and audio' do
    get playlist_path(playlist)
    expect(response.body).to include('Broadcast Hiss - Static Lullaby', 'https://cdn.example/a.mp3')
  end

  it 'sends the first segment to Home Assistant' do
    allow(HomeAssistant).to receive_messages(enabled?: true, play: nil)
    post play_playlist_path(playlist), params: { entity_id: 'media_player.kitchen' },
                                       headers: { 'Origin' => 'http://www.example.com' }
    expect(HomeAssistant).to have_received(:play).with('media_player.kitchen', 'https://cdn.example/a.mp3')
    expect(response).to redirect_to(playlist_path(playlist, msg: 'Playing'))
  end

  it 'refuses a play sent from another site' do
    allow(HomeAssistant).to receive_messages(enabled?: true, play: nil)
    post play_playlist_path(playlist), params: { entity_id: 'media_player.kitchen' },
                                       headers: { 'Origin' => 'http://evil.example' }
    expect(response).to have_http_status(:forbidden)
    expect(HomeAssistant).not_to have_received(:play)
  end
end
