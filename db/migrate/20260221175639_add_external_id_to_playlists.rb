class AddExternalIdToPlaylists < ActiveRecord::Migration[7.1]
  def change
    add_column :playlists, :external_id, :integer
    add_index :playlists, [:station_id, :external_id], unique: true, where: 'external_id IS NOT NULL'
  end
end
