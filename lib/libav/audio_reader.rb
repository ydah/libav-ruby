# frozen_string_literal: true

module LibAV
  class AudioReader
    attr_reader :sample_rate, :channels, :duration

    def self.open(path)
      reader = new(path)
      return reader unless block_given?

      begin
        yield reader
      ensure
        reader.close
      end
    end

    def initialize(path)
      @path = File.path(path)
      @format_holder = FFI::MemoryPointer.new(:pointer)
      Native.check(
        Native.format.avformat_open_input(@format_holder, @path, nil, nil),
        "avformat_open_input"
      )
      @format_context = @format_holder.read_pointer
      Native.check(
        Native.format.avformat_find_stream_info(@format_context, nil),
        "avformat_find_stream_info"
      )
      open_audio_stream
      allocate_decode_state
      load_metadata
      reset_decode_state
    rescue StandardError
      close
      raise
    end

    def read_frame
      raise ClosedError, "audio reader is closed" if closed?

      loop do
        return unless receive_next_frame

        frame = convert_frame
        next if before_seek_target?(frame)

        frame = trim_to_seek_target(frame)
        next if frame.samples.zero?

        @seek_target = nil
        return frame
      end
    end

    def read_samples
      read_frame&.data
    end

    def each_frame
      return enum_for(__method__) unless block_given?

      while (frame = read_frame)
        yield frame, frame.pts
      end
      self
    end

    def each_chunk
      return enum_for(__method__) unless block_given?

      each_frame { |frame, pts| yield frame.data, pts }
      self
    end

    def seek(seconds)
      raise ClosedError, "audio reader is closed" if closed?

      seconds = Float(seconds)
      raise ArgumentError, "seek time must be nonnegative" if seconds.negative? || !seconds.finite?

      timestamp = (seconds / @time_base).round
      Native.check(
        Native.format.av_seek_frame(
          @format_context, @stream_index, timestamp, Native::AVSEEK_FLAG_BACKWARD
        ),
        "av_seek_frame"
      )
      Native.codec.avcodec_flush_buffers(@codec_context)
      Native.util.av_frame_unref(@frame)
      Native.codec.av_packet_unref(@packet)
      free_swr
      @conversion_signature = nil
      reset_decode_state
      @seek_target = seconds
      self
    end

    def close
      return if closed?

      free_swr
      Native.util.av_channel_layout_uninit(@output_layout) if @output_layout
      free_pointer(@frame, :av_frame_free, Native.util)
      free_pointer(@packet, :av_packet_free, Native.codec)
      free_pointer(@codec_context, :avcodec_free_context, Native.codec)
      if @format_context && !@format_context.null?
        @format_holder.write_pointer(@format_context)
        Native.format.avformat_close_input(@format_holder)
      end
      @format_context = @codec_context = @frame = @packet = @swr = nil
      @closed = true
      nil
    end

    def closed?
      @closed == true
    end

    private

    def open_audio_stream
      decoder_holder = FFI::MemoryPointer.new(:pointer)
      @stream_index = Native.format.av_find_best_stream(
        @format_context, Native::AVMEDIA_TYPE_AUDIO, -1, -1, decoder_holder, 0
      )
      Native.check(@stream_index, "av_find_best_stream(audio)")
      decoder = decoder_holder.read_pointer
      raise Error, "FFmpeg did not return an audio decoder" if decoder.null?

      @stream = stream_at(@stream_index)
      @codec_context = Native.codec.avcodec_alloc_context3(decoder)
      raise Error, "avcodec_alloc_context3 returned NULL" if @codec_context.null?

      parameters = Native::Layout.read_pointer(@stream, :stream, :codecpar)
      Native.check(
        Native.codec.avcodec_parameters_to_context(@codec_context, parameters),
        "avcodec_parameters_to_context(audio)"
      )
      Native.check(
        Native.codec.avcodec_open2(@codec_context, decoder, nil),
        "avcodec_open2(audio)"
      )
    end

    def allocate_decode_state
      @frame = Native.util.av_frame_alloc
      @packet = Native.codec.av_packet_alloc
      raise Error, "failed to allocate an audio AVFrame or AVPacket" if
        @frame.null? || @packet.null?

      @destination_data = FFI::MemoryPointer.new(:pointer)
    end

    def load_metadata
      @sample_rate = Native::Layout.read_int(@codec_context, :codec_context, :sample_rate)
      context_layout = Native::Layout.field_pointer(@codec_context, :codec_context, :ch_layout)
      @channels = context_layout.get_int32(4)
      raise Error, "invalid audio metadata: #{@sample_rate} Hz, #{@channels} channels" unless
        @sample_rate.positive? && @channels.positive?

      @time_base = Native::Layout.read_rational(@stream, :stream, :time_base)
      stream_duration = Native::Layout.read_int64(@stream, :stream, :duration)
      @duration = if valid_timestamp?(stream_duration)
                    stream_duration * @time_base
                  else
                    format_duration
                  end
      @output_layout = FFI::MemoryPointer.new(:char, Native::AV_CHANNEL_LAYOUT_SIZE, true)
      Native.util.av_channel_layout_default(@output_layout, @channels)
    end

    def receive_next_frame
      loop do
        result = Native.codec.avcodec_receive_frame(@codec_context, @frame)
        return true if result.zero?
        return false if result == Native::AVERROR_EOF

        Native.check(result, "avcodec_receive_frame(audio)") unless
          result == Native::AVERROR_EAGAIN
        return false unless feed_decoder
      end
    end

    def feed_decoder
      if @input_eof
        return true if send_flush_packet

        return false
      end

      loop do
        result = Native.format.av_read_frame(@format_context, @packet)
        if result == Native::AVERROR_EOF
          @input_eof = true
          return send_flush_packet
        end
        Native.check(result, "av_read_frame")

        packet_stream = Native::Layout.read_int(@packet, :packet, :stream_index)
        if packet_stream == @stream_index
          begin
            Native.check(
              Native.codec.avcodec_send_packet(@codec_context, @packet),
              "avcodec_send_packet(audio)"
            )
          ensure
            Native.codec.av_packet_unref(@packet)
          end
          return true
        end
        Native.codec.av_packet_unref(@packet)
      end
    end

    def send_flush_packet
      return false if @flush_sent

      result = Native.codec.avcodec_send_packet(@codec_context, nil)
      Native.check(result, "avcodec_send_packet(audio flush)") unless result == Native::AVERROR_EOF
      @flush_sent = true
      true
    end

    def convert_frame
      samples = Native::Layout.read_int(@frame, :frame, :nb_samples)
      frame_format = Native::Layout.read_int(@frame, :frame, :format)
      input_rate = Native::Layout.read_int(@frame, :frame, :sample_rate)
      input_rate = @sample_rate unless input_rate.positive?
      input_layout = Native::Layout.field_pointer(@frame, :frame, :ch_layout)
      input_layout = Native::Layout.field_pointer(
        @codec_context, :codec_context, :ch_layout
      ) unless input_layout.get_int32(4).positive?
      prepare_conversion(frame_format, input_rate, input_layout)

      capacity = samples + Native.resample.swr_get_delay(@swr, input_rate)
      capacity = samples if capacity < samples
      destination = FFI::MemoryPointer.new(:float, capacity * @channels)
      @destination_data.put_pointer(0, destination)
      converted = Native.resample.swr_convert(
        @swr, @destination_data, capacity,
        Native::Layout.read_pointer(@frame, :frame, :extended_data), samples
      )
      Native.check(converted, "swr_convert(audio decode)")

      timestamp = Native::Layout.read_int64(@frame, :frame, :best_effort_timestamp)
      timestamp = Native::Layout.read_int64(@frame, :frame, :pts) unless valid_timestamp?(timestamp)
      pts = valid_timestamp?(timestamp) ? timestamp * @time_base : nil
      byte_size = converted * @channels * FFI.type_size(:float)
      AudioFrame.new(
        sample_rate: @sample_rate, channels: @channels, samples: converted,
        data: destination.read_string_length(byte_size), pts:
      )
    end

    def prepare_conversion(frame_format, input_rate, input_layout)
      signature = [frame_format, input_rate, input_layout.get_int32(4)]
      return if signature == @conversion_signature

      free_swr
      holder = FFI::MemoryPointer.new(:pointer)
      Native.check(
        Native.resample.swr_alloc_set_opts2(
          holder,
          @output_layout, Native::AV_SAMPLE_FMT_FLT, @sample_rate,
          input_layout, frame_format, input_rate,
          0, nil
        ),
        "swr_alloc_set_opts2(audio decode)"
      )
      @swr = holder.read_pointer
      raise Error, "swr_alloc_set_opts2 returned NULL" if @swr.null?

      Native.check(Native.resample.swr_init(@swr), "swr_init(audio decode)")
      @conversion_signature = signature
    end

    def before_seek_target?(frame)
      return false unless @seek_target && frame.pts

      frame.pts + frame.duration <= @seek_target
    end

    def trim_to_seek_target(frame)
      return frame unless @seek_target && frame.pts && frame.pts < @seek_target

      skipped_samples = ((@seek_target - frame.pts) * sample_rate).ceil
      skipped_samples = [skipped_samples, frame.samples].min
      remaining_samples = frame.samples - skipped_samples
      byte_offset = skipped_samples * channels * FFI.type_size(:float)
      AudioFrame.new(
        sample_rate:, channels:, samples: remaining_samples,
        data: frame.data.byteslice(byte_offset..),
        pts: frame.pts + Rational(skipped_samples, sample_rate)
      )
    end

    def reset_decode_state
      @input_eof = false
      @flush_sent = false
    end

    def stream_at(index)
      streams = Native::Layout.read_pointer(@format_context, :format_context, :streams)
      streams.get_pointer(index * FFI.type_size(:pointer))
    end

    def format_duration
      value = Native::Layout.read_int64(@format_context, :format_context, :duration)
      return unless valid_timestamp?(value)

      Rational(value, Native::AV_TIME_BASE)
    end

    def valid_timestamp?(value)
      value && value != Native::AV_NOPTS_VALUE && value >= 0
    end

    def free_swr
      return unless @swr && !@swr.null?

      holder = FFI::MemoryPointer.new(:pointer)
      holder.write_pointer(@swr)
      Native.resample.swr_free(holder)
      @swr = nil
    end

    def free_pointer(pointer, function, library)
      return unless pointer && !pointer.null?

      holder = FFI::MemoryPointer.new(:pointer)
      holder.write_pointer(pointer)
      library.public_send(function, holder)
    end
  end
end
