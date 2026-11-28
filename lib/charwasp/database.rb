class CharWasP::Database
	include CharWasP::Logger

	attr_reader :secrets, :has_chaos, :has_non_chaos
	attr_reader :unlocks, :unknown_stages, :durations, :streaming_sources

	def init
		init_params
		download_and_decrypt_if_needed
		init_db
		init_unknown_stages
		init_secrets
		init_has_chaos
		init_unlocks
		init_music_additional_data
	end

	def init_params
		@master = CharWasP.upstream_manifest.fetch(:masterDatabase)
		@asset_key = @master.fetch(:path)
		@download_md5 = CharWasP.master_signature
		@download_path = File.join 'download', 'master.encrypted'
		@database_path = File.join 'download', 'master.db'
	end

	def download_and_decrypt_if_needed
		FileUtils.mkdir_p 'download'
		unless File.exist?(@download_path) && Digest::MD5.file(@download_path).hexdigest == @download_md5
			info 'Downloading master database'
			bytes = CharWasP.download File.join(CharWasP.package_url, @asset_key)
			raise 'Master database checksum mismatch' unless Digest::MD5.hexdigest(bytes) == @download_md5
			File.binwrite @download_path, bytes
		end
		# Export every time: cached plaintext must never outlive a password/protocol change.
		request = { input: @download_path, output: @database_path + '.tmp', key: CharWasP::Protocol.database_password(@master.fetch(:encryptedPassword)) }
		_, _, status = Open3.capture3 ENV.fetch('PYTHON', 'python3'), File.join(__dir__, 'decrypt_database.py'), stdin_data: JSON.generate(request)
		raise 'Database decryption failed' unless status.success?
		FileUtils.mv request[:output], @database_path
	end

	def init_db
		info 'Loading master database'
		@db = SQLite3::Database.new @database_path, readonly: true, results_as_hash: true
		@audio_assets = @db.execute('SELECT * FROM music_asset').to_h do |row|
			[row['asset_id'], CharWasP::Audio.new(row.transform_keys(&:to_sym))]
		end
		@audio_refs = @db.execute('SELECT * FROM music_asset_ref').to_h do |row|
			[[row['music_id'], row['asset_type'], row['difficulty']], @audio_assets.fetch(row['asset_id'])]
		end
	end

	def audio_for music_id, type, difficulty = -1
		@audio_refs[[music_id, type.to_s, difficulty]] || @audio_refs.fetch([music_id, type.to_s, -1])
	end

	def audio_assets
		@audio_assets.values
	end

	def init_secrets
		@secrets = Set[]
		@db.execute 'SELECT music_id, param1 FROM unknown' do |row|
			@secrets.add row['music_id']
		end
		@db.execute <<~SQL do |row|
			SELECT id FROM music m WHERE EXISTS (
				SELECT id FROM note n WHERE n.id IN (
					m.note_id_1, m.note_id_2, m.note_id_3, m.note_id_4, m.note_id_5
				) AND EXISTS (
					SELECT 1 FROM unlock WHERE note_id = n.id AND music_param1 IN (SELECT id FROM music)
				) AND NOT EXISTS (
					SELECT 1 FROM unlock WHERE note_id = n.id AND music_param1 == m.id
				)
			)
		SQL
			@secrets.add row['id']
		end
	end

	def init_has_chaos
		@has_chaos = {}
		@has_non_chaos = {}
		@db.execute <<~SQL do |row|
			SELECT m1.id AS id1, m2.id AS id2 FROM music m1 JOIN music m2 ON m1.hash == m2.hash WHERE (
				m1.id != m2.id AND m1.chaos == 0 AND m2.chaos == 1
			)
		SQL
			@has_chaos[row['id1']] = row['id2']
			@has_non_chaos[row['id2']] = row['id1']
		end
	end

	def init_unlocks
		@unlocks = Hash.new { |h, k| h[k] = [] }
		@db.execute 'SELECT * FROM unlock' do |row|
			row.transform_keys! &:to_sym

			music = case row[:music_range]
			when 1 then find_music row[:music_param1]
			when 2 then :any
			when 4 then find_course row[:music_param1]
			end
			range_type = %i[_ difficulty level][row[:note_range]]
			range = row[:note_param1]..row[:note_param2]
			requirement_type = %i[_ play rank state][row[:status_type]]
			requirement = case requirement_type
			when :rank then %w[_ D C B A S S+][row[:status_param1]]
			when :state then %w[_ Failed Clear HC FC AP][row[:status_param1]]
			end
			count = row[:count]

			@unlocks[row[:note_id]].push({
				music:, range_type:, range:,
				requirement_type:, requirement:, count:
			})
		end
	end

	def init_unknown_stages
		@unknown_stages = Hash.new { |h, k| h[k] = [] }
		@db.execute 'SELECT * FROM unknown' do |row|
			row.transform_keys! &:to_sym
			@unknown_stages[row[:music_id].to_i] = case row[:condition_type]
			when 2
				row[:param1].split(?;).map { find_music _1.to_i }
			when 4
				[4, find_music(CharWasP::Protocol.config.fetch(:unknown).fetch(:music_id))]
			end
		end
	end

	def init_music_additional_data
		data = File.exist?('data/music.json') ? JSON.load_file('data/music.json', create_additions: true) : {}
		data.transform_keys! &:to_i
		data.each_value { _1.transform_keys! &:to_sym }
		init_durations data
		init_streaming_sources data
		File.write 'data/music.json', JSON.pretty_generate(data, indent: ?\t) + ?\n
	end

	def init_durations data
		@durations = {}
		@db.execute 'SELECT id, hash FROM music' do |row|
			id = row['id']
			if data[id]&.[] :duration
				@durations[id] = data[id][:duration]
				next
			end
			audio = audio_for id, :bgm
			File.open audio.local_path, 'rb' do |file|
				@durations[id] = WahWah.open(StringIO.new(audio.decode(file.read))).duration
			end
			(data[id] ||= {})[:duration] = @durations[id]
		end
	end

	def init_streaming_sources data
		@streaming_sources = {}
		@db.execute 'SELECT id, artist, name FROM music' do |row|
			id = row['id']
			if data[id]&.key? :streaming_sources
				@streaming_sources[id] = data[id][:streaming_sources]
				next
			end
			info "Looking for a streaming source for music #{id}..."
			@streaming_sources[id] = CharWasP::StreamingSource.find "#{row['artist']} #{row['name']}", data[id]&.[](:duration)
			(data[id] ||= {})[:streaming_sources] = @streaming_sources[id]
		end
	end

	def each_music
		return enum_for :each_music unless block_given?
		@db.execute 'SELECT * FROM music' do |row|
			row.transform_keys! &:to_sym
			yield CharWasP::Music.new row
		end
	end

	def each_news
		return enum_for :each_news unless block_given?
		@db.execute 'SELECT * FROM notification ORDER BY date DESC' do |row|
			row.transform_keys! &:to_sym
			yield CharWasP::News.new row
		end
	end

	def find_music id
		@db.execute 'SELECT * FROM music WHERE id = ?', [id] do |row|
			row.transform_keys! &:to_sym
			return CharWasP::MusicBasic.new row
		end
	end

	def find_music_and_possibly_chart string
		_, name, _, diff_name = string.match(/^(.+?)( (EASY|NORMAL|HARD|EXTRA\+?|CHAOS\+?))?$/).to_a
		chaos = diff_name&.include?('CHAOS') ? 1 : 0
		diff_id = {
			'EASY' => 0, 'NORMAL' => 1, 'HARD' => 2,
			'EXTRA' => 3, 'EXTRA+' => 4, 'CHAOS' => 0, 'CHAOS+' => 1
		}[diff_name]
		@db.execute 'SELECT * FROM music WHERE name = ? AND chaos = ?', [name, chaos] do |row|
			row.transform_keys! &:to_sym
			music = CharWasP::Music.new row
			return [music, music.charts.find { _1.difficulty_id == diff_id }]
		end
		nil
	end

	def each_course
		return enum_for :each_course unless block_given?
		@db.execute 'SELECT * FROM course' do |row|
			row.transform_keys! &:to_sym
			yield CharWasP::Course.new row
		end
	end

	def find_course id
		@db.execute 'SELECT * FROM course WHERE id = ?', [id] do |row|
			row.transform_keys! &:to_sym
			return CharWasP::Course.new row
		end
		nil
	end

	def find_chart id
		@db.execute 'SELECT * FROM music WHERE ? IN (note_id_1, note_id_2, note_id_3, note_id_4, note_id_5)', [id] do |row|
			row.transform_keys! &:to_sym
			music = CharWasP::MusicBasic.new row
			return music.charts.find { _1.id == id }
		end
	end

	def find_actual_chart id
		@db.execute 'SELECT data_v2 FROM note WHERE id = ?', [id] do |row|
			return CharWasP::ActualChart.new CharWasP::NoteDecoder.decode(id, row['data_v2'])
		end
	end

	def each_queen_stage
		return enum_for :each_queen_stage unless block_given?
		@db.execute 'SELECT * FROM boss ORDER BY sort_order, id' do |row|
			yield CharWasP::QueenStage.new row.transform_keys(&:to_sym)
		end
	end

	def music_count
		@db.execute('SELECT COUNT(*) AS count FROM music') do |row|
			return row['count']
		end
		nil
	end
end
