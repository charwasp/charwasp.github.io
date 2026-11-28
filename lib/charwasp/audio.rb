class CharWasP::Audio
	attr_reader :id, :download_hash, :plain_hash, :url

	def initialize row
		@id = row.fetch(:asset_id)
		@download_hash = row.fetch(:download_md5)
		@plain_hash = row.fetch(:plain_md5)
		@plain_size = row.fetch(:plain_size)
		@download_size = row.fetch(:download_size)
		@key_id = row.fetch(:key_id)
		@version = row.fetch(:format_version)
		settings = CharWasP.upstream_manifest.fetch(:audio).fetch(:assets).fetch(row.fetch(:asset_type).to_sym)
		raise 'Inconsistent audio metadata' unless @key_id == settings.fetch(:keyId) && @version == settings.fetch(:formatVersion)
		@encrypted = !@version.zero?
		name = CharWasP::Protocol.filename(@download_hash) + settings.fetch(:extension)
		@url = File.join CharWasP.package_url, settings.fetch(:directory), name
	end

	def descriptor_url
		"#{CharWasP.site_url}/info/audio/#@id.json"
	end

	def descriptor
		data = { url:, size: @download_size, plainSize: @plain_size }
		if @encrypted
			c = CharWasP::Protocol.config.fetch(:audio)
			data[:encryption] = c.slice(:magic, :version, :header_size, :chunk_size, :tag_size, :nonce_offset, :nonce_size).merge(
				key: Base64.strict_encode64(CharWasP::Protocol.audio_key(@id)), asset_id: @id, key_id: @key_id
			)
		end
		data
	end

	def local_path
		path = File.join 'download', 'audio', @download_hash
		unless File.exist?(path) && Digest::MD5.file(path).hexdigest == @download_hash
			bytes = CharWasP.download url
			raise 'Audio checksum mismatch' unless bytes.bytesize == @download_size && Digest::MD5.hexdigest(bytes) == @download_hash
			FileUtils.mkdir_p File.dirname(path)
			File.binwrite path, bytes
		end
		path
	end

	def decode raw
		return raw unless @encrypted
		c = CharWasP::Protocol.config.fetch(:audio)
		header_size, chunk_size, tag_size = c.values_at :header_size, :chunk_size, :tag_size
		raise 'Truncated audio' unless raw.bytesize == @download_size && raw.bytesize >= header_size
		magic, version, flags, size, key_id, asset_id, block_size, plain_size, chunks = raw.unpack 'a4S<S<L<L<Q<L<Q<L<'
		expected_chunks = (@plain_size + chunk_size - 1) / chunk_size
		raise 'Invalid audio header' unless magic == c.fetch(:magic) && version == c.fetch(:version) && flags.zero? && size == header_size && key_id == @key_id && asset_id == @id && block_size == chunk_size && plain_size == @plain_size && chunks == expected_chunks
		header = raw[0, header_size]
		pos = header_size
		plain = ''.b
		chunks.times do |i|
			size = [chunk_size, @plain_size - plain.bytesize].min
			nonce = header[c.fetch(:nonce_offset), c.fetch(:nonce_size)] + [i].pack('N')
			aad = header + [i, size].pack('NN')
			plain << CharWasP::Protocol.decrypt_gcm(CharWasP::Protocol.audio_key(@id), nonce, raw[pos, size], raw[pos + size, tag_size], aad)
			pos += size + tag_size
		end
		raise 'Invalid decoded audio' unless pos == raw.bytesize && Digest::MD5.hexdigest(plain) == @plain_hash
		plain
	end
end
