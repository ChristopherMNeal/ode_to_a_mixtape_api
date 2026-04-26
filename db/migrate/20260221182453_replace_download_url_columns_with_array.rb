class ReplaceDownloadUrlColumnsWithArray < ActiveRecord::Migration[7.1]
  def up
    add_column :playlists, :download_urls, :string, array: true, default: []

    execute <<-SQL.squish
      UPDATE playlists
      SET download_urls = ARRAY(
        SELECT unnest
        FROM unnest(ARRAY[download_url_1, download_url_2])
        WHERE unnest IS NOT NULL AND unnest != ''
      )
    SQL

    remove_column :playlists, :download_url_1
    remove_column :playlists, :download_url_2
  end

  def down
    add_column :playlists, :download_url_1, :string
    add_column :playlists, :download_url_2, :string

    execute <<-SQL.squish
      UPDATE playlists
      SET download_url_1 = download_urls[1],
          download_url_2 = download_urls[2]
    SQL

    remove_column :playlists, :download_urls
  end
end
