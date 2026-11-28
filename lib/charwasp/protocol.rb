module CharWasP::Protocol
	module_function

	def config
		@config ||= JSON.parse ENV.fetch('CHARWASP_PROTOCOL'), symbolize_names: true
	end

	def key name
		value = ENV.fetch("CHARWASP_#{name}_KEY")
		raise "Invalid #{name.downcase} key" unless value.match?(/\A[\da-f]{64}\z/i)
		[value].pack 'H*'
	end

	def filename md5
		raise 'Invalid asset hash' unless md5&.match?(/\A[\da-f]{32}\z/i)
		c = config.fetch(:filename)
		md5.length.times.map do |i|
			pos = (c.fetch(:permutation_offset) + c.fetch(:permutation_step) * i) % md5.length
			mask = (c.fetch(:mask_offset) + c.fetch(:mask_step) * i) % c.fetch(:alphabet).length
			c.fetch(:alphabet)[md5[pos].to_i(16) ^ mask]
		end.join
	end

	def decrypt_gcm key, nonce, ciphertext, tag, aad = ''
		cipher = OpenSSL::Cipher.new 'aes-256-gcm'
		cipher.decrypt
		cipher.key = key
		cipher.iv = nonce
		cipher.auth_tag = tag
		cipher.auth_data = aad
		(ciphertext.empty? ? ''.b : cipher.update(ciphertext)) + cipher.final
	end

	def database_password encrypted
		c = config.fetch(:password)
		raw = Base64.strict_decode64 encrypted
		nonce_size, tag_size = c.values_at :nonce_size, :tag_size
		raise 'Invalid encrypted database password' if raw.bytesize <= nonce_size + tag_size
		password = decrypt_gcm key('DATABASE'), raw[0, nonce_size], raw[nonce_size...-tag_size], raw[-tag_size, tag_size]
		raise 'Invalid database password' unless password.match?(/\A[\da-f]{64}\z/i)
		password
	end

	def audio_key asset_id
		c = config.fetch(:audio)
		prk = OpenSSL::HMAC.digest 'SHA256', "\0" * 32, key('AUDIO')
		OpenSSL::HMAC.digest 'SHA256', prk, c.fetch(:label).b + [asset_id].pack('Q<') + "\1"
	end
end
