# frozen_string_literal: true

module LibAV
  class VideoFrame
    attr_reader :width, :height, :data

    def initialize(width:, height:, data:)
      @width = Integer(width)
      @height = Integer(height)
      @data = data.to_str.b
    end

    def to_str
      data
    end

    def bytesize
      data.bytesize
    end
  end
end
