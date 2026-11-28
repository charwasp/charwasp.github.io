require 'json'
require 'net/http'
require 'digest'
require 'fileutils'

require 'dotenv/load'
require 'openssl'
require 'open3'
require 'zlib'
require 'set'
require 'stringio'
require 'sqlite3'
require 'liquid'
require 'minify_html'
require 'base64'
require 'wahwah'

begin
	require 'tqdm'
rescue LoadError
	Enumerable.define_method(:with_progress) { |*args, **opts| self }
end

module CharWasP
end

require 'charwasp/logger'
require 'charwasp/minifier'
require 'charwasp/protocol'
require 'charwasp/audio'
require 'charwasp/note_decoder'
require 'charwasp/database'
require 'charwasp/music'
require 'charwasp/chart'
require 'charwasp/news'
require 'charwasp/course'
require 'charwasp/queen'
require 'charwasp/generator'
require 'charwasp/streaming_source'
require 'charwasp/liquid_extensions'

class << CharWasP
	include CharWasP::Logger
	attr_reader :package_url, :assets, :db, :site_url

	def download url
		response = Net::HTTP.get_response URI(url)
		raise "Upstream download failed (HTTP #{response.code})" unless response.is_a? Net::HTTPSuccess
		response.body
	end

	def manifest
		info 'Downloading manifest'
		JSON.parse download(ENV.fetch('CHARWASP_MANIFEST_URL')), symbolize_names: true
	end

	def fetch_upstream
		@manifest = manifest
		@package_url = @manifest.fetch(:packageUrl).sub(%r{^http://}, 'https://').sub(%r{/$}, '').freeze
		@assets = @manifest.fetch(:assets).transform_keys(&:to_s).freeze
	end

	def upstream_manifest
		@manifest
	end

	def master_signature
		@assets.fetch(@manifest.fetch(:masterDatabase).fetch(:path)).fetch(:md5)
	end

	def init_db
		@db = CharWasP::Database.new
		@db.init
	end

	def run
		@site_url = ENV['CHARWASP_SITE_URL']&.sub(%r{/$}, '')
		fetch_upstream
		init_db
		CharWasP::Generator.new.generate
	end
end
