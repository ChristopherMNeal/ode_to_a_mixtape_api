namespace :heroku do
  desc 'Export essential data that fits in Heroku free tier (under 10,000 rows)'
  task export_essential: :environment do
    limit_rows = ENV.fetch('LIMIT_ROWS', 9_000).to_i
    broadcast_id = ENV.fetch('BROADCAST_ID', 0).to_i

    if broadcast_id <= 0
      puts "Please set the BROADCAST_ID environment variable to the ID of the broadcast you want to export data for."
      return
    end
    if limit_rows <= 0
      puts "Please set the LIMIT_ROWS environment variable to a positive integer."
      return
    end

    puts "Creating essential data export for Heroku free tier..."
    
    # First, get playlist IDs that meet our criteria (10+ songs, not reruns)
    playlist_ids_with_enough_songs = Playlist.joins(:songs)
        .where(broadcast_id: broadcast_id, original_playlist_id: nil)
        .group('playlists.id')
        .having('COUNT(songs.id) >= ?', 10)
        .pluck('playlists.id')
    
    puts "Found #{playlist_ids_with_enough_songs.count} playlists with 10+ songs for broadcast #{broadcast_id}"
    
    # Now get the actual playlist objects, ordered and limited
    scoped_playlists = Playlist.where(id: playlist_ids_with_enough_songs)
                              .order(air_date: :desc)
                              .limit(limit_rows)
    
    scoped_playlist_count = scoped_playlists.count
    puts "Selected #{scoped_playlist_count} most recent playlists"
    limit_rows = scoped_playlistsl.count if limit_rows > scoped_playlist_count
    
    # Get unique artists, songs, albums from these playlists
    playlist_song_ids = PlaylistsSong.where(playlist: scoped_playlists).pluck(:song_id).uniq
    recent_songs = Song.where(id: playlist_song_ids)
    recent_artist_ids = recent_songs.pluck(:artist_id).uniq
    recent_artists = Artist.where(id: recent_artist_ids)
    
    # Get albums for these songs
    album_song_ids = AlbumsSong.where(song_id: playlist_song_ids).pluck(:album_id).uniq
    recent_albums = Album.where(id: album_song_ids)
    
    # Get record labels for these albums
    recent_label_ids = recent_albums.pluck(:record_label_id).compact.uniq
    recent_labels = RecordLabel.where(id: recent_label_ids)
    
    # Get broadcasts for these playlists (should just be the one we specified)
    recent_broadcast_ids = scoped_playlists.pluck(:broadcast_id).uniq
    recent_broadcasts = Broadcast.where(id: recent_broadcast_ids)
    
    # Calculate total rows
    playlist_songs_count = PlaylistsSong.where(playlist: scoped_playlists).count
    album_songs_count = AlbumsSong.where(song_id: playlist_song_ids, album_id: recent_albums.pluck(:id)).count
    
    total_rows = [
      1, # stations
      recent_broadcasts.count,
      scoped_playlist_count,
      recent_songs.count,
      recent_artists.count,
      recent_albums.count,
      recent_labels.count,
      playlist_songs_count,
      album_songs_count
    ].sum
    
    puts "=== DATA SUMMARY ==="
    puts "Stations: 1"
    puts "Broadcasts: #{recent_broadcasts.count}"
    puts "Playlists: #{scoped_playlist_count}"
    puts "Songs: #{recent_songs.count}"
    puts "Artists: #{recent_artists.count}"
    puts "Albums: #{recent_albums.count}"
    puts "Record Labels: #{recent_labels.count}"
    puts "Playlist-Song relationships: #{playlist_songs_count}"
    puts "Album-Song relationships: #{album_songs_count}"
    puts "Total estimated rows: #{total_rows}"

    if total_rows > 9500
      puts "WARNING: This might exceed Heroku's free tier limit!"
      puts "Consider reducing the playlist limit or upgrading to Basic plan."
      puts "Current limit: #{limit_rows} playlists, estimated rows: #{total_rows}"
      
      # Calculate a better limit
      ratio = total_rows.to_f / scoped_playlist_count
      recommended_limit = (9000 / ratio).floor
      puts "Recommended playlist limit: #{recommended_limit}"
      return
    end

    puts "Playlists:\n  - #{scoped_playlists.pluck(:title).join("\n  - ")}"
    # Prompt to continue
    puts "\nPress Enter to continue or Ctrl+C to cancel."
    STDIN.gets
    puts "Generating db/heroku_essential_seeds.rb..."
    
    File.open("db/heroku_essential_seeds.rb", "w") do |file|
      file.puts "# Essential data for Heroku (#{total_rows} estimated rows)"
      file.puts "# Generated for broadcast ID #{broadcast_id} with #{scoped_playlist_count} playlists"
      file.puts "puts 'Loading essential data...'"
      
      # Stations (1 record)
      file.puts "\n# === STATIONS ==="
      Station.all.each do |station|
        attrs = station.attributes.except('id', 'created_at', 'updated_at')
        file.puts "station = Station.find_or_create_by!(name: #{station.name.inspect}) do |s|"
        attrs.each { |k, v| file.puts "  s.#{k} = #{v.inspect}" }
        file.puts "end"
      end
      
      # Record Labels
      file.puts "\n# === RECORD LABELS (#{recent_labels.count}) ==="
      recent_labels.each do |label|
        attrs = label.attributes.except('id', 'created_at', 'updated_at')
        file.puts "RecordLabel.find_or_create_by!(#{attrs.inspect})"
      end
      
      # Artists
      file.puts "\n# === ARTISTS (#{recent_artists.count}) ==="
      recent_artists.each do |artist|
        attrs = artist.attributes.except('id', 'created_at', 'updated_at')
        file.puts "Artist.find_or_create_by!(#{attrs.inspect})"
      end
      
      # Broadcasts
      file.puts "\n# === BROADCASTS (#{recent_broadcasts.count}) ==="
      recent_broadcasts.each do |broadcast|
        attrs = broadcast.attributes.except('id', 'created_at', 'updated_at', 'station_id', 'dj_id')
        file.puts "broadcast = Broadcast.find_or_create_by!(url: #{broadcast.url.inspect}) do |b|"
        file.puts "  b.station = station"
        attrs.each { |k, v| file.puts "  b.#{k} = #{v.inspect}" if v }
        file.puts "end"
      end
      
      # Albums
      file.puts "\n# === ALBUMS (#{recent_albums.count}) ==="
      recent_albums.each do |album|
        attrs = album.attributes.except('id', 'created_at', 'updated_at', 'artist_id', 'record_label_id', 'genre_id')
        artist_ref = "Artist.find_by!(normalized_name: #{album.artist.normalized_name.inspect})"
        label_ref = album.record_label ? "RecordLabel.find_by!(normalized_name: #{album.record_label.normalized_name.inspect})" : "nil"
        
        file.puts "album = Album.find_or_create_by!(normalized_title: #{album.normalized_title.inspect}, artist: #{artist_ref}) do |a|"
        attrs.each { |k, v| file.puts "  a.#{k} = #{v.inspect}" if v }
        file.puts "  a.record_label = #{label_ref}" if album.record_label
        file.puts "end"
      end
      
      # Songs
      file.puts "\n# === SONGS (#{recent_songs.count}) ==="
      recent_songs.each do |song|
        attrs = song.attributes.except('id', 'created_at', 'updated_at', 'artist_id', 'genre_id')
        artist_ref = "Artist.find_by!(normalized_name: #{song.artist.normalized_name.inspect})"
        
        file.puts "song = Song.find_or_create_by!(normalized_title: #{song.normalized_title.inspect}, artist: #{artist_ref}) do |s|"
        attrs.each { |k, v| file.puts "  s.#{k} = #{v.inspect}" if v }
        file.puts "end"
      end
      
      # Playlists
      file.puts "\n# === PLAYLISTS (#{scoped_playlist_count}) ==="
      scoped_playlists.each do |playlist|
        attrs = playlist.attributes.except('id', 'created_at', 'updated_at', 'station_id', 'broadcast_id', 'original_playlist_id')
        broadcast_ref = "Broadcast.find_by!(url: #{playlist.broadcast.url.inspect})"
        
        file.puts "playlist = Playlist.find_or_create_by!(playlist_url: #{playlist.playlist_url.inspect}) do |p|"
        file.puts "  p.station = station"
        file.puts "  p.broadcast = #{broadcast_ref}"
        attrs.each { |k, v| file.puts "  p.#{k} = #{v.inspect}" if v }
        file.puts "end"
      end
      
      # Playlist Songs relationships
      file.puts "\n# === PLAYLIST SONGS ==="
      playlist_songs = PlaylistsSong.where(playlist: scoped_playlists).includes(:playlist, :song)
      file.puts "# Creating #{playlist_songs.count} playlist-song relationships..."
      
      playlist_songs.each do |ps|
        file.puts "begin"
        file.puts "  playlist = Playlist.find_by!(playlist_url: #{ps.playlist.playlist_url.inspect})"
        file.puts "  song = Song.find_by!(normalized_title: #{ps.song.normalized_title.inspect}, artist: Artist.find_by!(normalized_name: #{ps.song.artist.normalized_name.inspect}))"
        file.puts "  PlaylistsSong.find_or_create_by!(playlist: playlist, song: song) do |ps_record|"
        file.puts "    ps_record.position = #{ps.position.inspect}"
        file.puts "    ps_record.air_date = #{ps.air_date.inspect}"
        file.puts "  end"
        file.puts "rescue => e"
        file.puts "  puts \"Skipping playlist_song: \#{e.message}\""
        file.puts "end"
      end
      
      # Album Songs relationships
      file.puts "\n# === ALBUM SONGS ==="
      album_songs = AlbumsSong.where(song_id: playlist_song_ids, album_id: recent_albums.pluck(:id))
      file.puts "# Creating #{album_songs.count} album-song relationships..."
      
      album_songs.each do |as|
        file.puts "begin"
        file.puts "  album = Album.find_by!(normalized_title: #{as.album.normalized_title.inspect}, artist: Artist.find_by!(normalized_name: #{as.album.artist.normalized_name.inspect}))"
        file.puts "  song = Song.find_by!(normalized_title: #{as.song.normalized_title.inspect}, artist: Artist.find_by!(normalized_name: #{as.song.artist.normalized_name.inspect}))"
        file.puts "  AlbumsSong.find_or_create_by!(album: album, song: song, track_number: #{as.track_number.inspect})"
        file.puts "rescue => e"
        file.puts "  puts \"Skipping album_song: \#{e.message}\""
        file.puts "end"
      end
      
      file.puts "\nputs 'Essential data loaded successfully!'"
      file.puts "puts \"Loaded: \#{Station.count} stations, \#{Broadcast.count} broadcasts, \#{Playlist.count} playlists, \#{Song.count} songs, \#{Artist.count} artists\""
    end
    
    puts "Created db/heroku_essential_seeds.rb"
    puts "This contains #{scoped_playlist_count} playlists from broadcast #{broadcast_id} with 10+ songs each."
    puts "Total estimated rows: #{total_rows}"
  end
end