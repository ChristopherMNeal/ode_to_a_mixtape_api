# frozen_string_literal: true

# Speeds up ILIKE '%q%' search in PlaylistsController#search.
class AddTrigramSearchIndexes < ActiveRecord::Migration[7.1]
  def change
    add_index :songs, :title, using: :gin, opclass: :gin_trgm_ops, name: 'index_songs_on_title_trgm'
    add_index :artists, :name, using: :gin, opclass: :gin_trgm_ops, name: 'index_artists_on_name_trgm'
    add_index :playlists, :title, using: :gin, opclass: :gin_trgm_ops, name: 'index_playlists_on_title_trgm'
    add_index :broadcasts, :title, using: :gin, opclass: :gin_trgm_ops, name: 'index_broadcasts_on_title_trgm'
  end
end
