class CharWasP::NoteDecoder
	def self.decode id, raw
		new.decode id, raw
	end

	def decode id, raw
		c = CharWasP::Protocol.config.fetch(:note)
		raise 'Invalid chart envelope' unless raw.bytesize >= c.fetch(:header_size) + 16
		magic, version, flags, header_size, key_id, chart_id = raw.unpack 'a4S<S<L<L<Q<'
		raise 'Unsupported chart envelope' unless magic == c.fetch(:magic) && version == c.fetch(:version) && flags.zero? && header_size == c.fetch(:header_size) && key_id == c.fetch(:key_id) && chart_id == id
		size = raw[c.fetch(:size_offset), 4].unpack1 'L<'
		raise 'Invalid chart size' unless size <= c.fetch(:max_size) && raw.bytesize == header_size + size + 16
		root = CharWasP::Protocol.key 'NOTE'
		auth_key = OpenSSL::HMAC.digest 'SHA256', root, c.fetch(:auth_label)
		stream_key = OpenSSL::HMAC.digest 'SHA256', root, c.fetch(:stream_label)
		plain = CharWasP::Protocol.decrypt_gcm auth_key,
			raw[c.fetch(:auth_nonce_offset), c.fetch(:auth_nonce_size)], raw[header_size, size], raw[-16, 16], raw[0, header_size]
		cipher = OpenSSL::Cipher.new 'aes-256-ctr'
		cipher.decrypt
		cipher.key = stream_key
		cipher.iv = raw[c.fetch(:stream_nonce_offset), c.fetch(:stream_nonce_size)].ljust(16, "\0")
		plain = cipher.update(plain) + cipher.final
		magic, version, flags, header_size, plain_size, packed_size, count, pattern_count, string_count, checksum = plain.unpack 'a4S<S<L<L<L<L<S<S<L<'
		raise 'Unsupported chart payload' unless magic == c.fetch(:payload_magic) && version == c.fetch(:payload_version) && header_size == c.fetch(:payload_header_size) && [0, 1].include?(flags)
		raise 'Invalid chart payload size' unless plain_size <= c.fetch(:max_size) && packed_size == plain.bytesize - header_size
		@data = if flags == 1
			# Limit expansion even if a corrupt payload advertises a small size.
			output = ''.b
			Zlib::Inflate.new.tap do |inflater|
				begin
					inflater.inflate(plain[header_size..]) do |chunk|
						output << chunk
						raise 'Chart expansion limit exceeded' if output.bytesize > plain_size
					end
				ensure
					inflater.close
				end
			end
			output
		else
			plain[header_size..]
		end
		raise 'Invalid chart payload checksum' unless @data.bytesize == plain_size && Zlib.crc32(@data) == checksum
		@pos = 0
		bpm, delay, default_pattern, reserved, directory, reserved2 = take(24).unpack 'El<S<S<L<L<'
		raise 'Invalid chart metadata' unless bpm.positive? && bpm.finite? && reserved.zero? && reserved2.zero?
		patterns = Array.new(pattern_count) { [signed, signed] }
		strings = Array.new(string_count) { take(unsigned).force_encoding('UTF-8') }
		measure = 0
		notes = Array.new(count) do
			tag = take(1).unpack1 'C'
			type = c.fetch(:types).fetch((tag & 0x7f).to_s.to_sym).to_sym
			pattern = tag & 0x80 == 0 ? default_pattern : unsigned
			tracks, subdivisions = patterns.fetch pattern
			raise 'Invalid chart pattern' unless tracks.positive? && subdivisions.positive?
			measure += signed
			track, subdivision = signed, signed
			args = case type
			when :directory, :music then [strings.fetch(unsigned)]
			when :bpm_change, :speed, :wide_tap then [take(8).unpack1('E')]
			when :tap then []
			when :wide_hold_begin, :wide_hold_middle, :wide_hold_end then [signed, take(8).unpack1('E')]
			else [signed]
			end
			[measure, tracks, subdivisions, track, subdivision, type, *args]
		end
		raise 'Trailing chart payload' unless @pos == @data.bytesize
		{ info: { bpm:, delay:, dir: strings.fetch(directory) }, notes: }
	end

	def take size
		raise 'Truncated chart payload' if size.negative? || @pos + size > @data.bytesize
		@data[@pos, size].tap { @pos += size }
	end

	def unsigned
		value = 0
		10.times do |i|
			byte = take(1).unpack1 'C'
			value |= (byte & 0x7f) << (7 * i)
			return value if byte < 0x80
		end
		raise 'Invalid variable length integer'
	end

	def signed
		value = unsigned
		(value >> 1) ^ -(value & 1)
	end
end
