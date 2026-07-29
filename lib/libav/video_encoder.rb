# frozen_string_literal: true

module LibAV
  class VideoEncoder
    CODECS = {
      h264: %w[libx264 h264],
      hevc: %w[libx265 hevc],
      vp9: %w[libvpx-vp9 vp9],
      prores: %w[prores_ks prores_aw prores],
      png: %w[png]
    }.freeze
    CODEC_IDS = {
      h264: 27,
      png: 61,
      prores: 147,
      vp9: 167,
      hevc: 173
    }.freeze
    CRF_CODECS = %i[h264 hevc vp9].freeze
    PRESET_CODECS = %i[h264 hevc].freeze
    DEFAULT_PIXEL_FORMATS = {
      png: :rgba,
      prores: :yuv422p10le
    }.freeze
    PIXEL_FORMAT_ALIASES = {
      prores: {
        "rgba" => "yuva444p10le",
        "yuv444p" => "yuv444p10le"
      }
    }.freeze
    MAX_DIMENSION = 32_768
    MAX_PIXELS = 134_217_728

    attr_reader :stream, :time_base

    def initialize(output, width:, height:, fps:, codec: :h264, bitrate: nil, crf: 18,
                   preset: "medium", pixel_format: nil, gop: nil, **codec_options)
      @output = output
      @width = dimension(width, :width)
      @height = dimension(height, :height)
      validate_pixel_count!
      @fps = positive_rational(fps, :fps)
      @codec_name = codec.to_sym
      @time_base = Rational(@fps.denominator, @fps.numerator)
      @pixel_format = normalize_pixel_format(pixel_format)
      validate_subsampled_dimensions!

      @codec, @named_encoder = find_encoder
      @stream = output.new_stream(@codec)
      @context = Native.codec.avcodec_alloc_context3(@codec)
      raise EncodingError, "avcodec_alloc_context3 returned NULL" if @context.null?

      configure_context(bitrate:, gop:)
      configure_private_options(crf:, preset:, codec_options:)
      open_context
      allocate_conversion
      @frame_index = 0
    rescue StandardError
      close
      raise
    end

    def encode(rgba)
      raise ClosedError, "video encoder is closed" if @closed

      Native.check(Native.util.av_frame_make_writable(@frame), "av_frame_make_writable")
      source = FFI::MemoryPointer.from_string(rgba)
      @source_data.put_pointer(0, source)
      scaled = Native.scale.sws_scale(
        @scale, @source_data, @source_stride, 0, @height,
        Native::Layout.field_pointer(@frame, :frame, :data),
        Native::Layout.field_pointer(@frame, :frame, :linesize)
      )
      Native.check(scaled, "sws_scale(video encode)") if scaled.negative?
      raise EncodingError, "sws_scale converted #{scaled} rows, expected #{@height}" unless scaled == @height

      Native::Layout.write_int64(@frame, :frame, :pts, @frame_index)
      Native::Layout.write_int64(@frame, :frame, :duration, 1)
      @frame_index += 1
      send_frame(@frame)
    end

    def flush
      return if @flushed || @closed

      send_frame(nil)
      @flushed = true
    end

    def close
      return if @closed

      Native.scale.sws_freeContext(@scale) if @scale && !@scale.null?
      free_pointer(@frame, :av_frame_free)
      free_pointer(@packet, :av_packet_free, Native.codec)
      free_pointer(@context, :avcodec_free_context, Native.codec)
      @scale = @frame = @packet = @context = nil
      @closed = true
    end

    private

    def configure_context(bitrate:, gop:)
      pixel_format = Native.util.av_get_pix_fmt(@pixel_format)
      raise ArgumentError, "unknown pixel format: #{@pixel_format}" if pixel_format.negative?

      Native::Layout.write_int(@context, :codec_context, :width, @width)
      Native::Layout.write_int(@context, :codec_context, :height, @height)
      Native::Layout.write_int(@context, :codec_context, :pix_fmt, pixel_format)
      Native::Layout.write_int(@context, :codec_context, :gop_size, gop || default_gop)
      Native::Layout.write_rational(@context, :codec_context, :time_base, time_base)
      Native::Layout.write_rational(@context, :codec_context, :framerate, @fps)
      Native::Layout.write_int64(@context, :codec_context, :bit_rate, bitrate) if bitrate
      Native::Layout.write_rational(stream, :stream, :time_base, time_base)

      return unless @output.global_header?

      flags = Native::Layout.read_int(@context, :codec_context, :flags)
      Native::Layout.write_int(
        @context, :codec_context, :flags, flags | Native::AV_CODEC_FLAG_GLOBAL_HEADER
      )
    end

    def configure_private_options(crf:, preset:, codec_options:)
      private_data = Native::Layout.read_pointer(@context, :codec_context, :priv_data)
      set_option(private_data, "crf", crf) if
        @named_encoder && CRF_CODECS.include?(@codec_name) && !crf.nil?
      set_option(private_data, "preset", preset) if
        @named_encoder && PRESET_CODECS.include?(@codec_name) && !preset.nil?
      codec_options.each { |name, value| set_option(private_data, name, value) }
    end

    def open_context
      Native.check(Native.codec.avcodec_open2(@context, @codec, nil), "avcodec_open2")
      codec_parameters = Native::Layout.read_pointer(stream, :stream, :codecpar)
      Native.check(
        Native.codec.avcodec_parameters_from_context(codec_parameters, @context),
        "avcodec_parameters_from_context"
      )
    end

    def allocate_conversion
      @frame = Native.util.av_frame_alloc
      @packet = Native.codec.av_packet_alloc
      raise EncodingError, "failed to allocate an AVFrame or AVPacket" if @frame.null? || @packet.null?

      Native::Layout.write_int(@frame, :frame, :format,
                               Native::Layout.read_int(@context, :codec_context, :pix_fmt))
      Native::Layout.write_int(@frame, :frame, :width, @width)
      Native::Layout.write_int(@frame, :frame, :height, @height)
      Native.check(Native.util.av_frame_get_buffer(@frame, 0), "av_frame_get_buffer")

      @scale = Native.scale.sws_getContext(
        @width, @height, Native.util.av_get_pix_fmt("rgba"),
        @width, @height, Native::Layout.read_int(@context, :codec_context, :pix_fmt),
        Native::SWS_BICUBIC, nil, nil, nil
      )
      raise EncodingError, "sws_getContext returned NULL" if @scale.null?

      @source_data = FFI::MemoryPointer.new(:pointer)
      @source_stride = FFI::MemoryPointer.new(:int)
      @source_stride.write_int(@width * 4)
    end

    def send_frame(frame)
      result = Native.codec.avcodec_send_frame(@context, frame)
      drain_packets if result == Native::AVERROR_EAGAIN
      result = Native.codec.avcodec_send_frame(@context, frame) if result == Native::AVERROR_EAGAIN
      Native.check(result, "avcodec_send_frame")
      drain_packets
    end

    def drain_packets
      loop do
        result = Native.codec.avcodec_receive_packet(@context, @packet)
        break if Native.control_flow?(result)

        Native.check(result, "avcodec_receive_packet")
        begin
          packet_duration = Native::Layout.read_int64(@packet, :packet, :duration)
          Native::Layout.write_int64(@packet, :packet, :duration, 1) unless packet_duration.positive?
          @output.write_packet(@packet, time_base, stream)
        ensure
          Native.codec.av_packet_unref(@packet)
        end
      end
    end

    def find_encoder
      names = CODECS.fetch(@codec_name) do
        raise ArgumentError, "unsupported video codec: #{@codec_name.inspect}"
      end
      names.each do |name|
        encoder = Native.codec.avcodec_find_encoder_by_name(name)
        return [encoder, true] unless encoder.null?
      end
      encoder = Native.codec.avcodec_find_encoder(CODEC_IDS.fetch(@codec_name))
      return [encoder, false] unless encoder.null?

      raise EncodingError, "FFmpeg does not provide a #{names.join(" or ")} encoder"
    end

    def set_option(target, name, value)
      raise ArgumentError, "#{@codec_name} encoder does not accept private options" if target.null?

      option_name = name.to_s.tr("_", "-")
      Native.check(
        Native.util.av_opt_set(target, option_name, value.to_s, 0),
        "av_opt_set(#{option_name})"
      )
    end

    def dimension(value, name)
      value = Integer(value)
      return value if value.positive? && value <= MAX_DIMENSION

      raise ArgumentError, "#{name} must be between 1 and #{MAX_DIMENSION}"
    end

    def positive_rational(value, name)
      value = value.to_r
      return value if value.positive?

      raise ArgumentError, "#{name} must be positive"
    end

    def validate_subsampled_dimensions!
      return unless @pixel_format == "yuv420p"
      return if @width.even? && @height.even?

      raise ArgumentError, "yuv420p requires even width and height"
    end

    def normalize_pixel_format(pixel_format)
      requested = (pixel_format || DEFAULT_PIXEL_FORMATS.fetch(@codec_name, :yuv420p)).to_s
      PIXEL_FORMAT_ALIASES.fetch(@codec_name, {}).fetch(requested, requested)
    end

    def validate_pixel_count!
      return if @width * @height <= MAX_PIXELS

      raise ArgumentError, "frame dimensions exceed the #{MAX_PIXELS}-pixel limit"
    end

    def default_gop
      [(@fps * 2).round, 1].max
    end

    def free_pointer(pointer, function, library = Native.util)
      return unless pointer && !pointer.null?

      holder = FFI::MemoryPointer.new(:pointer)
      holder.write_pointer(pointer)
      library.public_send(function, holder)
    end
  end
end
