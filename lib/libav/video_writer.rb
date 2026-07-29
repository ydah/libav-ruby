# frozen_string_literal: true

require "thread"
require_relative "output_context"
require_relative "video_encoder"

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
      raise ArgumentError, "audio tracks are not implemented yet" if audio

      @width = Integer(width)
      @height = Integer(height)
      @output = OutputContext.new(path)
      @encoder = VideoEncoder.new(
        @output, width: @width, height: @height, fps:, **options
      )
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

    def close
      return if @closed

      error = nil
      begin
        stop_worker if async
        raise_worker_error!
        @mutex.synchronize { @encoder.flush }
      rescue StandardError => caught
        error = caught
      ensure
        error ||= close_resources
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
      end
      error
    end
  end
end
