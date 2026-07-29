# frozen_string_literal: true

module LibAV
  class VideoFrame
    attr_reader :width, :height, :data, :pts

    def initialize(width:, height:, data:, pts: nil)
      @width = Integer(width)
      @height = Integer(height)
      @data = data.to_str
      @data = @data.dup unless @data.encoding == Encoding::BINARY
      @data.force_encoding(Encoding::BINARY)
      @pts = pts
    end

    def to_str
      data
    end

    def bytesize
      data.bytesize
    end
  end
end
