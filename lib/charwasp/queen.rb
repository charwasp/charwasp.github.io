class CharWasP::QueenStage < Liquid::Drop
	attr_reader :id, :chart, :pressure, :jewels, :prerequisites, :requirement, :joiner

	def initialize row
		@id = row.fetch(:id)
		@chart = CharWasP.db.find_chart @id
		raise "Missing room chart #@id" unless @chart
		@pressure = row.fetch(:initial_pressure_level)
		@jewels = row.fetch(:ticket)
		@prerequisites = row.fetch(:condition_parameter_1).split(';').map do |id|
			if row[:condition_type] == 1
				chart = CharWasP.db.find_chart(id.to_i)
				{ 'id' => chart.music.id, 'name' => "#{chart.music.name} #{chart.difficulty.to_s.sub('_plus', '+').upcase}", 'room_id' => chart.id }
			else
				music = CharWasP.db.find_music(id.to_i)
				{ 'id' => music.id, 'name' => music.name }
			end
		end
		@requirement = case row[:condition_type]
		when 0 then 'Available immediately'
		when 1 then "Clear in Queen's room"
		when 3 then 'Clear prerequisite songs'
		else raise 'Unsupported room condition'
		end
		@joiner = row[:operation_type] == 1 ? 'and' : 'or'
	end
end
