# frozen_string_literal: true

module LibAV
  class AudioFrame
    attr_reader :sample_rate, :channels, :samples, :data, :pts

    def initialize(sample_rate:, channels:, samples:, data:, pts: nil)
      @sample_rate = Integer(sample_rate)
      @channels = Integer(channels)
      @samples = Integer(samples)
      @data = data.to_str
      @data = @data.dup unless @data.encoding == Encoding::BINARY
      @data.force_encoding(Encoding::BINARY)
      @pts = pts
    end

    def to_str
      data
    end

    def duration
      Rational(samples, sample_rate)
    end
  end
end
