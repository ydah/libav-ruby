# frozen_string_literal: true

require_relative "output_context"
require_relative "audio_encoder"

module LibAV
  class AudioWriter
    DEFAULT_CODECS = {
      ".wav" => :pcm_f32le,
      ".webm" => :opus,
      ".opus" => :opus,
      ".ogg" => :opus
    }.freeze

    attr_reader :sample_rate, :channels

    def self.open(path, **options)
      writer = new(path, **options)
      return writer unless block_given?

      begin
        yield writer
      ensure
        writer.close
      end
    end

    def initialize(path, codec: nil, **options)
      @output = OutputContext.new(path)
      codec ||= DEFAULT_CODECS.fetch(File.extname(File.path(path)).downcase, :aac)
      @encoder = AudioEncoder.new(@output, codec:, **options)
      @sample_rate = @encoder.sample_rate
      @channels = @encoder.channels
      @output.open!
    rescue StandardError
      close_resources
      raise
    end

    def <<(pcm_f32_interleaved)
      push(pcm_f32_interleaved)
    end

    def push(pcm_f32_interleaved)
      raise ClosedError, "audio writer is closed" if closed?

      @encoder.push(pcm_f32_interleaved)
      self
    end

    def close
      return if closed?

      error = nil
      begin
        @encoder.flush
      rescue StandardError => caught
        error = caught
      ensure
        cleanup_error = close_resources
        error ||= cleanup_error
        @closed = true
      end
      raise error if error

      nil
    end

    def closed?
      @closed == true
    end

    private

    def close_resources
      error = nil
      begin
        @output&.close
      rescue StandardError => caught
        error = caught
      ensure
        @encoder&.close
      end
      error
    end
  end
end
