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

  describe 'browsing without a query' do
    def titles_for(params)
      get(root_path, params:)
      ['Late Night Tape', 'Morning Show'].select { |title| response.body.include?(title) }
    end

    it 'filters by show name' do
      playlist.broadcast.update!(title: 'Night Moves')
      expect(titles_for(broadcast: 'Night Moves')).to eq(['Late Night Tape'])
    end

    it 'filters by station name' do
      expect(titles_for(station: other.station.name)).to eq(['Morning Show'])
    end

    it 'filters by whole days of air_date, open-ended on either side' do
      playlist.update!(air_date: Time.utc(2024, 3, 1, 22))
      other.update!(air_date: Time.utc(2024, 3, 2))
      expect(titles_for(from: '2024-03-01', to: '2024-03-01')).to eq(['Late Night Tape'])
      expect(titles_for(from: '2024-03-02')).to eq(['Morning Show'])
      expect(titles_for(to: '2024-03-01')).to eq(['Late Night Tape'])
    end

    it 'narrows a search' do
      expect(titles_for(q: 'tape', station: other.station.name)).to be_empty
    end

    it 'ignores a malformed date' do
      expect(titles_for(from: 'nope', to: '2024-13-45')).to be_empty
      expect(response).to have_http_status(:ok)
    end
  end

  it 'shows tracks and audio' do
    get playlist_path(playlist)
    expect(response.body).to include('Broadcast Hiss - Static Lullaby', 'https://cdn.example/a.mp3')
  end
end
