require 'minitest/autorun'
require 'minitest/mock'
require 'charwasp'

class ProtocolTest < Minitest::Test
	def setup
		@key = OpenSSL::Random.random_bytes 32
	end

	def encrypt_gcm key, iv, plaintext, aad = ''
		cipher = OpenSSL::Cipher.new 'aes-256-gcm'
		cipher.encrypt
		cipher.key = key
		cipher.iv = iv
		cipher.auth_data = aad
		[cipher.update(plaintext) + cipher.final, cipher.auth_tag]
	end

	def test_password_authentication
		config = { password: { nonce_size: 12, tag_size: 16 } }
		nonce = OpenSSL::Random.random_bytes 12
		password = OpenSSL::Random.random_bytes(32).unpack1 'H*'
		ciphertext, tag = encrypt_gcm @key, nonce, password
		CharWasP::Protocol.stub :config, config do
			CharWasP::Protocol.stub :key, @key do
				assert_equal password, CharWasP::Protocol.database_password(Base64.strict_encode64(nonce + ciphertext + tag))
				tag.setbyte(0, tag.getbyte(0) ^ 1)
				assert_raises(OpenSSL::Cipher::CipherError) { CharWasP::Protocol.database_password(Base64.strict_encode64(nonce + ciphertext + tag)) }
			end
		end
	end

	def chart_fixture
		# These signatures, identifiers and keys are synthetic, never client data.
		c = { magic: 'OUTR', version: 9, key_id: 7, header_size: 56,
			stream_nonce_offset: 24, stream_nonce_size: 8, auth_nonce_offset: 40, auth_nonce_size: 12,
			size_offset: 52, payload_magic: 'INNR', payload_version: 8, payload_header_size: 32,
			max_size: 4096, stream_label: 'example-stream', auth_label: 'example-auth',
			types: { '1': 'music', '70': 'long_drag_begin', '71': 'long_drag_middle', '72': 'long_drag_end' } }
		# One pattern, one string, music event and three continuous-chain points.
		body = [120.0, 0, 0, 0, 0, 0].pack('El<S<S<L<L<') + [8, 8, 3].pack('C*') + 'bgm'
		body << [1, 0, 0, 0, 0, 70, 0, 0, 0, 2, 71, 0, 2, 2, 2, 72, 0, 4, 4, 2].pack('C*')
		compressed = Zlib.deflate body
		inner = [c[:payload_magic], c[:payload_version], 1, c[:payload_header_size], body.bytesize, compressed.bytesize, 4, 1, 1, Zlib.crc32(body)].pack('a4S<S<L<L<L<L<S<S<L<') + compressed
		stream_nonce = OpenSSL::Random.random_bytes 8
		auth_nonce = OpenSSL::Random.random_bytes 12
		stream = OpenSSL::Cipher.new 'aes-256-ctr'
		stream.encrypt
		stream.key = OpenSSL::HMAC.digest 'SHA256', @key, c[:stream_label]
		stream.iv = stream_nonce + "\0" * 8
		inner = stream.update(inner) + stream.final
		header = [c[:magic], c[:version], 0, c[:header_size], c[:key_id], 5].pack('a4S<S<L<L<Q<') + stream_nonce + "\0" * 8 + auth_nonce + [inner.bytesize].pack('L<')
		auth_key = OpenSSL::HMAC.digest 'SHA256', @key, c[:auth_label]
		ciphertext, tag = encrypt_gcm auth_key, auth_nonce, inner, header
		[{ note: c, charter: '', comments: '' }, header + ciphertext + tag]
	end

	def test_binary_charts_keep_continuous_chain_groups
		config, raw = chart_fixture
		CharWasP::Protocol.stub :config, config do
			CharWasP::Protocol.stub :key, @key do
				data = CharWasP::NoteDecoder.decode 5, raw
				chart = CharWasP::ActualChart.new data
				assert_equal %i[long_drag_begin long_drag_middle long_drag_end], chart.notes.map { _1[:type] }
				assert_equal [1, 1, 0], chart.notes.map { _1[:next] }
				output = StringIO.new ''.b
				assert_equal chart.write(output), output.size
				assert_equal 'CWPC', output.string[0, 4]
				assert_equal 2, output.string.getbyte(4)
			end
		end
	end

	def test_binary_chart_identity_and_authentication
		config, raw = chart_fixture
		CharWasP::Protocol.stub :config, config do
			CharWasP::Protocol.stub :key, @key do
				assert_raises(RuntimeError) { CharWasP::NoteDecoder.decode 6, raw }
				raw.setbyte(raw.bytesize - 1, raw.getbyte(raw.bytesize - 1) ^ 1)
				assert_raises(OpenSSL::Cipher::CipherError) { CharWasP::NoteDecoder.decode 5, raw }
			end
		end
	end

	def test_download_filename_uses_external_mapping
		config = { filename: { alphabet: '0123456789abcdef', permutation_offset: 0, permutation_step: 1, mask_offset: 0, mask_step: 0 } }
		CharWasP::Protocol.stub :config, config do
			input = Digest::MD5.hexdigest 'example'
			assert_equal input, CharWasP::Protocol.filename(input)
			assert_raises(RuntimeError) { CharWasP::Protocol.filename('invalid') }
		end
	end
end
