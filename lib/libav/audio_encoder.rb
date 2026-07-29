# frozen_string_literal: true

module LibAV
  class AudioEncoder
    CODECS = {
      aac: %w[aac],
      opus: %w[libopus opus],
      pcm_f32le: %w[pcm_f32le]
    }.freeze
    SAMPLE_FORMATS = {
      aac: "fltp",
      opus: "flt",
      pcm_f32le: "flt"
    }.freeze
    CHANNEL_LAYOUT_SIZE = 24
    DEFAULT_FRAME_SIZE = 1_024

    attr_reader :stream, :time_base, :sample_rate, :channels

    def initialize(output, codec: :aac, sample_rate: 48_000, channels: 2,
                   bitrate: 192_000, **)
      @output = output
      @codec_name = codec.to_sym
      @sample_rate = positive_integer(sample_rate, :sample_rate)
      @channels = positive_integer(channels, :channels)
      raise ArgumentError, "channels must be between 1 and 64" if @channels > 64

      @time_base = Rational(1, @sample_rate)
      @codec = find_encoder
      @stream = output.new_stream(@codec)
      @context = Native.codec.avcodec_alloc_context3(@codec)
      raise EncodingError, "avcodec_alloc_context3 returned NULL" if @context.null?

      configure_context(bitrate)
      open_context
      allocate_conversion
      @pending = String.new(encoding: Encoding::BINARY)
      @sample_index = 0
    rescue StandardError
      close
      raise
    end

    def push(pcm)
      raise ClosedError, "audio encoder is closed" if @closed

      bytes = normalize_pcm(pcm)
      @pending << bytes
      encode_complete_frames
      self
    end

    def flush
      return if @flushed || @closed

      encode_pending
      send_frame(nil)
      @flushed = true
    end

    def close
      return if @closed

      free_swr
      Native.util.av_channel_layout_uninit(@input_layout) if @input_layout
      free_pointer(@frame, :av_frame_free, Native.util)
      free_pointer(@packet, :av_packet_free, Native.codec)
      free_pointer(@context, :avcodec_free_context, Native.codec)
      @frame = @packet = @context = @swr = nil
      @closed = true
    end

    private

    def configure_context(bitrate)
      sample_format = Native.util.av_get_sample_fmt(SAMPLE_FORMATS.fetch(@codec_name))
      Native::Layout.write_int(@context, :codec_context, :sample_rate, @sample_rate)
      Native::Layout.write_int(@context, :codec_context, :sample_fmt, sample_format)
      Native::Layout.write_int64(@context, :codec_context, :bit_rate, Integer(bitrate)) if bitrate
      Native::Layout.write_rational(@context, :codec_context, :time_base, time_base)
      Native.util.av_channel_layout_default(
        Native::Layout.field_pointer(@context, :codec_context, :ch_layout), @channels
      )
      Native::Layout.write_rational(stream, :stream, :time_base, time_base)

      return unless @output.global_header?

      flags = Native::Layout.read_int(@context, :codec_context, :flags)
      Native::Layout.write_int(
        @context, :codec_context, :flags, flags | Native::AV_CODEC_FLAG_GLOBAL_HEADER
      )
    end

    def open_context
      Native.check(Native.codec.avcodec_open2(@context, @codec, nil), "avcodec_open2(audio)")
      parameters = Native::Layout.read_pointer(stream, :stream, :codecpar)
      Native.check(
        Native.codec.avcodec_parameters_from_context(parameters, @context),
        "avcodec_parameters_from_context(audio)"
      )
      reported_size = Native::Layout.read_int(@context, :codec_context, :frame_size)
      @variable_frames = reported_size.zero?
      @frame_capacity = @variable_frames ? DEFAULT_FRAME_SIZE : reported_size
    end

    def allocate_conversion
      @frame = Native.util.av_frame_alloc
      @packet = Native.codec.av_packet_alloc
      raise EncodingError, "failed to allocate an audio AVFrame or AVPacket" if
        @frame.null? || @packet.null?

      sample_format = Native::Layout.read_int(@context, :codec_context, :sample_fmt)
      Native::Layout.write_int(@frame, :frame, :format, sample_format)
      Native::Layout.write_int(@frame, :frame, :sample_rate, @sample_rate)
      Native::Layout.write_int(@frame, :frame, :nb_samples, @frame_capacity)
      Native.util.av_channel_layout_default(
        Native::Layout.field_pointer(@frame, :frame, :ch_layout), @channels
      )
      Native.check(Native.util.av_frame_get_buffer(@frame, 0), "av_frame_get_buffer(audio)")

      @input_layout = FFI::MemoryPointer.new(:char, CHANNEL_LAYOUT_SIZE, true)
      Native.util.av_channel_layout_default(@input_layout, @channels)
      swr_holder = FFI::MemoryPointer.new(:pointer)
      result = Native.resample.swr_alloc_set_opts2(
        swr_holder,
        Native::Layout.field_pointer(@context, :codec_context, :ch_layout),
        sample_format, @sample_rate,
        @input_layout, Native::AV_SAMPLE_FMT_FLT, @sample_rate,
        0, nil
      )
      Native.check(result, "swr_alloc_set_opts2")
      @swr = swr_holder.read_pointer
      raise EncodingError, "swr_alloc_set_opts2 returned NULL" if @swr.null?

      Native.check(Native.resample.swr_init(@swr), "swr_init")
      @input_data = FFI::MemoryPointer.new(:pointer)
    end

    def encode_complete_frames
      bytes_per_frame = @frame_capacity * @channels * FFI.type_size(:float)
      while @pending.bytesize >= bytes_per_frame
        chunk = @pending.byteslice(0, bytes_per_frame)
        @pending = @pending.byteslice(bytes_per_frame..) || String.new(encoding: Encoding::BINARY)
        encode_samples(chunk, @frame_capacity)
      end
    end

    def encode_pending
      return if @pending.empty?

      samples = @pending.bytesize / (@channels * FFI.type_size(:float))
      if @variable_frames
        encode_samples(@pending, samples)
      else
        padding = (@frame_capacity - samples) * @channels * FFI.type_size(:float)
        encode_samples(@pending + ("\0".b * padding), @frame_capacity)
      end
      @pending.clear
    end

    def encode_samples(bytes, samples)
      Native.check(Native.util.av_frame_make_writable(@frame), "av_frame_make_writable(audio)")
      source = FFI::MemoryPointer.from_string(bytes)
      @input_data.put_pointer(0, source)
      converted = Native.resample.swr_convert(
        @swr,
        Native::Layout.read_pointer(@frame, :frame, :extended_data),
        @frame_capacity,
        @input_data,
        samples
      )
      Native.check(converted, "swr_convert")
      return if converted.zero?

      Native::Layout.write_int(@frame, :frame, :nb_samples, converted)
      Native::Layout.write_int64(@frame, :frame, :pts, @sample_index)
      Native::Layout.write_int64(@frame, :frame, :duration, converted)
      @sample_index += converted
      send_frame(@frame)
    end

    def send_frame(frame)
      result = Native.codec.avcodec_send_frame(@context, frame)
      drain_packets if result == Native::AVERROR_EAGAIN
      result = Native.codec.avcodec_send_frame(@context, frame) if result == Native::AVERROR_EAGAIN
      Native.check(result, "avcodec_send_frame(audio)")
      drain_packets
    end

    def drain_packets
      loop do
        result = Native.codec.avcodec_receive_packet(@context, @packet)
        break if Native.control_flow?(result)

        Native.check(result, "avcodec_receive_packet(audio)")
        begin
          duration = Native::Layout.read_int64(@packet, :packet, :duration)
          Native::Layout.write_int64(@packet, :packet, :duration, @frame_capacity) unless
            duration.positive?
          @output.write_packet(@packet, time_base, stream)
        ensure
          Native.codec.av_packet_unref(@packet)
        end
      end
    end

    def normalize_pcm(pcm)
      bytes = if pcm.is_a?(Array)
                pcm.pack("e*")
              else
                pcm.to_str.b
              end
      alignment = @channels * FFI.type_size(:float)
      raise ArgumentError, "PCM data must contain complete #{@channels}-channel f32 samples" unless
        (bytes.bytesize % alignment).zero?

      bytes.dup
    rescue NoMethodError, TypeError
      raise ArgumentError, "PCM must be packed f32 data or an Array of samples"
    end

    def find_encoder
      names = CODECS.fetch(@codec_name) do
        raise ArgumentError, "unsupported audio codec: #{@codec_name.inspect}"
      end
      names.each do |name|
        encoder = Native.codec.avcodec_find_encoder_by_name(name)
        return encoder unless encoder.null?
      end
      raise EncodingError, "FFmpeg does not provide a #{names.join(" or ")} encoder"
    end

    def positive_integer(value, name)
      value = Integer(value)
      return value if value.positive?

      raise ArgumentError, "#{name} must be positive"
    end

    def free_swr
      return unless @swr && !@swr.null?

      holder = FFI::MemoryPointer.new(:pointer)
      holder.write_pointer(@swr)
      Native.resample.swr_free(holder)
    end

    def free_pointer(pointer, function, library)
      return unless pointer && !pointer.null?

      holder = FFI::MemoryPointer.new(:pointer)
      holder.write_pointer(pointer)
      library.public_send(function, holder)
    end
  end
end
