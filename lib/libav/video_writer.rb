# frozen_string_literal: true

require "thread"
require_relative "output_context"
require_relative "video_encoder"
require_relative "audio_encoder"

module LibAV
  class VideoWriter
    ASYNC_STOP = Object.new.freeze
    QUEUE_DEPTH = 4

    attr_reader :width, :height

    def self.open(path, **options)
      writer = new(path, **options)
      return writer unless block_given?

      begin
        yield writer
      ensure
        writer.close
      end
    end

    def initialize(path, width:, height:, fps:, async: false, audio: nil, **options)
      @path = File.path(path)
      @width = Integer(width)
      @height = Integer(height)
      @output = OutputContext.new(@path)
      @encoder = VideoEncoder.new(
        @output, width: @width, height: @height, fps:, **options
      )
      @audio_encoder = AudioEncoder.new(@output, **audio_options(audio)) if audio
      @output.open!
      @mutex = Mutex.new
      self.async = async
    rescue StandardError
      close_resources
      raise
    end

    def <<(frame)
      push(frame)
    end

    def push(frame)
      raise_if_unavailable!
      rgba = normalize_frame(frame)
      @async ? enqueue(rgba) : encode(rgba)
      self
    end

    def async
      @async == true
    end

    def async=(enabled)
      enabled = !!enabled
      return enabled if enabled == async
      raise ClosedError, "video writer is closed" if @closed
      raise ArgumentError, "async mode cannot be disabled after it has started" unless enabled

      @queue = SizedQueue.new(QUEUE_DEPTH)
      @async = true
      @worker = Thread.new { worker_loop }
      enabled
    end

    def push_audio(pcm_f32_interleaved)
      raise_if_unavailable!
      raise Error, "this writer has no audio track" unless @audio_encoder

      @mutex.synchronize { @audio_encoder.push(pcm_f32_interleaved) }
      self
    end

    def close
      return if @closed

      error = nil
      begin
        stop_worker if async
        raise_worker_error!
        @mutex.synchronize do
          @encoder.flush
          @audio_encoder&.flush
        end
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

    def normalize_frame(frame)
      frame_width, frame_height, data = frame_parts(frame)
      frame_width ||= width
      frame_height ||= height
      raise ArgumentError, "frame dimensions must be #{width}x#{height}" unless
        frame_width == width && frame_height == height
      validate_pixel_metadata(frame)

      data = data.to_str.b
      expected = width * height * 4
      raise ArgumentError, "RGBA frame must contain #{expected} bytes, got #{data.bytesize}" unless
        data.bytesize == expected

      data.dup
    rescue NoMethodError, TypeError
      raise ArgumentError, "frame must provide packed RGBA bytes"
    end

    def frame_parts(frame)
      return [nil, nil, frame] if frame.respond_to?(:to_str)
      if frame.respond_to?(:to_hash)
        hash = frame.to_hash
        return [
          hash[:width] || hash["width"],
          hash[:height] || hash["height"],
          hash[:data] || hash["data"]
        ]
      end
      return [frame.width, frame.height, frame.data] if
        frame.respond_to?(:width) && frame.respond_to?(:height) && frame.respond_to?(:data)

      [nil, nil, nil]
    end

    def validate_pixel_metadata(frame)
      return unless frame.respond_to?(:channels) || frame.respond_to?(:dtype)

      channels = frame.channels if frame.respond_to?(:channels)
      dtype = frame.dtype if frame.respond_to?(:dtype)
      raise ArgumentError, "image frames must have 4 RGBA channels" unless channels.nil? || channels == 4
      raise ArgumentError, "image frames must use :u8 components" unless dtype.nil? || dtype.to_sym == :u8
    end

    def encode(rgba)
      @mutex.synchronize { @encoder.encode(rgba) }
    end

    def enqueue(rgba)
      loop do
        raise_worker_error!
        @queue.push(rgba, true)
        break
      rescue ThreadError
        Thread.pass
      end
    end

    def stop_worker
      enqueue(ASYNC_STOP)
      @worker.join
    end

    def worker_loop
      loop do
        frame = @queue.pop
        break if frame.equal?(ASYNC_STOP)

        encode(frame)
      end
    rescue StandardError => error
      @worker_error = error
    end

    def raise_if_unavailable!
      raise ClosedError, "video writer is closed" if @closed

      raise_worker_error!
    end

    def raise_worker_error!
      raise @worker_error if @worker_error
    end

    def close_resources
      error = nil
      begin
        @output&.close
      rescue StandardError => caught
        error = caught
      ensure
        @encoder&.close
        @audio_encoder&.close
      end
      error
    end

    def audio_options(audio)
      if audio.respond_to?(:transform_keys)
        options = audio.transform_keys(&:to_sym)
        options[:codec] ||= :opus if File.extname(@path).downcase == ".webm"
        return options
      end

      raise ArgumentError, "audio must be a Hash of encoder options"
    end
  end
end
