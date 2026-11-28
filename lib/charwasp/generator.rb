class CharWasP::Generator
	include CharWasP::Logger
	include CharWasP::Minifier

	def initialize
		@template_cache = {}
	end

	def generate
		generate_public
		generate_signature
		generate_info
		generate_music
		generate_news
		generate_music_details
		generate_course
		generate_course_details
		generate_queen
		generate_audio
	end

	def generate_public
		info 'Generating hardcoded pages'
		FileUtils.rm_r 'dist' if Dir.exist? 'dist'
		Dir.glob 'public/**/*' do |path|
			next if path.include? '/.'
			target = path.sub /^public/, 'dist'
			if Dir.exist? path
				FileUtils.mkdir_p target
				next
			end
			FileUtils.mkdir_p File.dirname target
			if path.end_with? '.js'
				File.write target, min_js(File.read path)
			elsif path.end_with? '.css'
				File.write target, min_css(File.read path)
			elsif path.end_with? '.html'
				File.write target, min_html(File.read path)
			elsif path.end_with? '.svg'
				File.write target, min_svg(File.read path)
			else
				FileUtils.cp path, target
			end
		end
	end

	def generate_signature
		File.write 'dist/master.sig', CharWasP.master_signature
	end

	def generate_info
		info 'Generating info page'
		FileUtils.mkdir_p 'dist/info'
		write_html 'info', 'info/index.html'
	end

	def generate_music
		info 'Generating music list'
		music_list = CharWasP.db.each_music.to_a
		write_html 'music', 'info/music.html', src_dir: 'music', music_list:
	end

	def generate_news
		info 'Generating news list'
		news_list = CharWasP.db.each_news.to_a
		write_html('news', 'info/news.html', src_dir: 'news', news_list:)
		write_plain 'news-rss', 'info/news-rss.xml', news_list:
	end

	def generate_music_details
		info 'Generating music details'
		FileUtils.mkdir_p 'dist/info/cwp-music'
		CharWasP.db.each_music.with_progress(total: CharWasP.db.music_count).each do |music|
			if ENV['CHARWASP_DONT_LOAD_CHARTS'] != '1'
				music.load_actual_charts
				File.open("dist/info/cwp-music/#{music.id}.cwpm", 'wb') { music.write _1 }
			end
			write_html 'music-details', "info/music/#{music.id}.html", music:
		end
	end

	def generate_course
		info 'Generating course list'
		course_versions = CharWasP.db.each_course.group_by(&:sub_name).map do |name, courses|
			CharWasP::Course::Version.new name, courses
		end
		write_html 'course', 'info/course.html', src_dir: 'course', course_versions:
	end

	def generate_course_details
		info 'Generating course details'
		CharWasP.db.each_course do |course|
			write_html 'course-details', "info/course/#{course.id}.html", course:
		end
	end

	def generate_queen
		info "Generating Queen's room"
		write_html 'queen', 'info/queen.html', src_dir: 'queen', stages: CharWasP.db.each_queen_stage.to_a
	end

	def generate_audio
		info 'Generating audio descriptors'
		CharWasP.db.audio_assets.each do |asset|
			write "info/audio/#{asset.id}.json", JSON.generate(asset.descriptor)
		end
	end

	def template path, src_dir: nil, **payload
		liquid = @template_cache[path] ||= Liquid::Template.parse File.read File.join 'template', path + '.liquid'
		if src_dir
			payload[:scripts] = Dir.glob(File.join 'src', src_dir, '*.js').map { File.read _1 }
			payload[:stylesheets] = Dir.glob(File.join 'src', src_dir, '*.css').map { File.read _1 }
		end
		payload[:github_repo_url] = ENV['CHARWASP_GITHUB_REPO_URL']
		payload[:site_url] = CharWasP.site_url
		payload[:unknown_tap_count] = CharWasP::Protocol.config.fetch(:unknown).fetch(:tap_count)
		liquid.render! payload.transform_keys &:to_s
	end

	def write_plain template_path, path, **payload
		content = template template_path, base: base(path), path:, **payload
		write path, content
	end

	def write_html template_path, path, **payload
		content = min_html template template_path, base: base(path), path:, **payload
		write path, content
	end

	def write path, content
		path = File.join 'dist', path
		FileUtils.mkdir_p File.dirname path
		File.write path, content
	end

	def base path
		n = path.count ?/
		n.zero? ? '.' : Array.new(n, '..').join(?/)
	end
end
