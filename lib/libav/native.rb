# frozen_string_literal: true

require "ffi"
require_relative "native/layout"

module LibAV
  module Native
    class RationalValue < FFI::Struct
      layout :numerator, :int,
             :denominator, :int
    end

    SUPPORTED = {
      60 => {avformat: 60, avutil: 58, swscale: 7, swresample: 4},
      61 => {avformat: 61, avutil: 59, swscale: 8, swresample: 5}
    }.freeze

    AVERROR_EOF = -541_478_725
    AVERROR_EAGAIN = -Errno::EAGAIN::Errno
    AV_NOPTS_VALUE = -(1 << 63)
    AV_TIME_BASE = 1_000_000
    AVIO_FLAG_WRITE = 2
    AVSEEK_FLAG_BACKWARD = 1
    AVFMT_NOFILE = 0x0001
    AVFMT_GLOBALHEADER = 0x0040
    AV_CODEC_FLAG_GLOBAL_HEADER = 1 << 22
    AVMEDIA_TYPE_VIDEO = 0
    AVMEDIA_TYPE_AUDIO = 1
    AV_CHANNEL_LAYOUT_SIZE = 24
    SWS_BICUBIC = 4
    AV_SAMPLE_FMT_FLT = 3
    LOG_LEVELS = {
      quiet: -8, panic: 0, fatal: 8, error: 16,
      warn: 24, info: 32, verbose: 40, debug: 48, trace: 56
    }.freeze

    COMPONENT_NAMES = {
      avcodec: "avcodec",
      avformat: "avformat",
      avutil: "avutil",
      swscale: "swscale",
      swresample: "swresample"
    }.freeze

    class << self
      attr_reader :codec, :format, :util, :scale, :resample, :layout, :versions

      def load!
        return if @loaded
        raise LoadError, "libav-ruby requires a 64-bit Ruby process" unless FFI.type_size(:pointer) == 8

        @codec = library(:avcodec, [61, 60], allow_unversioned: true)
        attach(@codec, :avcodec_version, [], :uint)
        codec_major = version_major(@codec.avcodec_version)
        expected = SUPPORTED[codec_major]
        raise unsupported_version(codec_major) unless expected

        @format = library(:avformat, [expected[:avformat]])
        @util = library(:avutil, [expected[:avutil]])
        @scale = library(:swscale, [expected[:swscale]])
        @resample = library(:swresample, [expected[:swresample]])
        bind_functions
        detect_versions(codec_major)
        validate_versions!(expected)
        @layout = Layout.for_codec_major(codec_major)
        @loaded = true
      rescue FFI::NotFoundError => e
        raise LoadError, "Unable to load FFmpeg shared libraries: #{e.message}. Install FFmpeg 6 or 7."
      end

      def check(code, operation = nil)
        raise NativeError.new(code, operation) if code.negative?

        code
      end

      def control_flow?(code)
        code == AVERROR_EAGAIN || code == AVERROR_EOF
      end

      def error_string(code)
        buffer = FFI::MemoryPointer.new(:char, 256)
        result = @util.av_strerror(code, buffer, buffer.size)
        return "FFmpeg error" if result.negative?

        buffer.read_string
      end

      def version_major(version)
        version >> 16
      end

      def rational(value)
        value = value.to_r
        RationalValue.new.tap do |rational|
          rational[:numerator] = value.numerator
          rational[:denominator] = value.denominator
        end
      end

      def log_level=(level)
        numeric = level.is_a?(Integer) ? level : LOG_LEVELS.fetch(level.to_sym) do
          raise ArgumentError, "unknown FFmpeg log level: #{level.inspect}"
        end
        @util.av_log_set_level(numeric)
      end

      def install_log_callback!
        return if @log_callback

        @log_callback = proc do |context, level, format, arguments|
          forward_log(context, level, format, arguments)
        rescue StandardError
          nil
        end
        @util.av_log_set_callback(@log_callback)
      end

      private

      def bind_functions
        bind_version_functions
        bind_util_functions
        bind_codec_functions
        bind_format_functions
        bind_scale_functions
        bind_resample_functions
      end

      def bind_version_functions
        attach(@format, :avformat_version, [], :uint)
        attach(@util, :avutil_version, [], :uint)
        attach(@scale, :swscale_version, [], :uint)
        attach(@resample, :swresample_version, [], :uint)
      end

      def bind_util_functions
        attach(@util, :av_strerror, %i[int pointer size_t], :int)
        attach(@util, :av_get_pix_fmt, [:string], :int)
        attach(@util, :av_get_sample_fmt, [:string], :int)
        attach(@util, :av_opt_set, %i[pointer string string int], :int)
        attach(@util, :av_opt_set_int, %i[pointer string int64 int], :int)
        attach(@util, :av_opt_set_q, %i[pointer string av_rational int], :int)
        attach(@util, :av_frame_alloc, [], :pointer)
        attach(@util, :av_frame_free, [:pointer], :void)
        attach(@util, :av_frame_get_buffer, %i[pointer int], :int)
        attach(@util, :av_frame_make_writable, [:pointer], :int)
        attach(@util, :av_frame_unref, [:pointer], :void)
        attach(@util, :av_audio_fifo_alloc, %i[int int int], :pointer)
        attach(@util, :av_audio_fifo_free, [:pointer], :void)
        attach(@util, :av_audio_fifo_realloc, %i[pointer int], :int)
        attach(@util, :av_audio_fifo_size, [:pointer], :int)
        attach(@util, :av_audio_fifo_write, %i[pointer pointer int], :int)
        attach(@util, :av_audio_fifo_read, %i[pointer pointer int], :int)
        attach(@util, :av_samples_alloc_array_and_samples,
               %i[pointer pointer int int int int], :int)
        attach(@util, :av_samples_set_silence, %i[pointer int int int int], :int)
        attach(@util, :av_freep, [:pointer], :void)
        attach(@util, :av_channel_layout_default, %i[pointer int], :void)
        attach(@util, :av_channel_layout_copy, %i[pointer pointer], :int)
        attach(@util, :av_channel_layout_uninit, [:pointer], :void)
        attach(@util, :av_log_set_level, [:int], :void)
        attach(@util, :av_log_format_line2,
               %i[pointer int string pointer pointer int pointer], :int)
        @util.callback(:libav_log_callback, %i[pointer int string pointer], :void)
        attach(@util, :av_log_set_callback, [:libav_log_callback], :void)
      end

      def bind_codec_functions
        attach(@codec, :avcodec_find_encoder, [:int], :pointer)
        attach(@codec, :avcodec_find_encoder_by_name, [:string], :pointer)
        attach(@codec, :avcodec_find_decoder, [:int], :pointer)
        attach(@codec, :avcodec_alloc_context3, [:pointer], :pointer)
        attach(@codec, :avcodec_free_context, [:pointer], :void)
        attach(@codec, :avcodec_open2, %i[pointer pointer pointer], :int, blocking: true)
        attach(@codec, :avcodec_parameters_from_context, %i[pointer pointer], :int)
        attach(@codec, :avcodec_parameters_to_context, %i[pointer pointer], :int)
        attach(@codec, :avcodec_send_frame, %i[pointer pointer], :int, blocking: true)
        attach(@codec, :avcodec_receive_packet, %i[pointer pointer], :int, blocking: true)
        attach(@codec, :avcodec_send_packet, %i[pointer pointer], :int, blocking: true)
        attach(@codec, :avcodec_receive_frame, %i[pointer pointer], :int, blocking: true)
        attach(@codec, :avcodec_flush_buffers, [:pointer], :void)
        attach(@codec, :av_packet_alloc, [], :pointer)
        attach(@codec, :av_packet_free, [:pointer], :void)
        attach(@codec, :av_packet_unref, [:pointer], :void)
        attach(@codec, :av_packet_rescale_ts, %i[pointer av_rational av_rational], :void)
      end

      def bind_format_functions
        attach(@format, :avformat_alloc_output_context2, %i[pointer pointer string string], :int)
        attach(@format, :avformat_new_stream, %i[pointer pointer], :pointer)
        attach(@format, :avformat_write_header, %i[pointer pointer], :int, blocking: true)
        attach(@format, :av_interleaved_write_frame, %i[pointer pointer], :int, blocking: true)
        attach(@format, :av_write_trailer, [:pointer], :int, blocking: true)
        attach(@format, :avformat_free_context, [:pointer], :void)
        attach(@format, :avio_open, %i[pointer string int], :int, blocking: true)
        attach(@format, :avio_closep, [:pointer], :int, blocking: true)
        attach(@format, :avformat_open_input, %i[pointer string pointer pointer], :int, blocking: true)
        attach(@format, :avformat_find_stream_info, %i[pointer pointer], :int, blocking: true)
        attach(@format, :av_find_best_stream, %i[pointer int int int pointer int], :int)
        attach(@format, :av_read_frame, %i[pointer pointer], :int, blocking: true)
        attach(@format, :av_seek_frame, %i[pointer int int64 int], :int, blocking: true)
        attach(@format, :avformat_close_input, [:pointer], :void)
      end

      def bind_scale_functions
        attach(@scale, :sws_getContext,
               %i[int int int int int int int pointer pointer pointer], :pointer)
        attach(@scale, :sws_scale, %i[pointer pointer pointer int int pointer pointer], :int,
               blocking: true)
        attach(@scale, :sws_freeContext, [:pointer], :void)
      end

      def bind_resample_functions
        attach(@resample, :swr_alloc_set_opts2,
               %i[pointer pointer int int pointer int int int pointer], :int)
        attach(@resample, :swr_init, [:pointer], :int)
        attach(@resample, :swr_convert, %i[pointer pointer int pointer int], :int, blocking: true)
        attach(@resample, :swr_get_delay, %i[pointer int64], :int64)
        attach(@resample, :swr_get_out_samples, %i[pointer int], :int)
        attach(@resample, :swr_free, [:pointer], :void)
      end

      def attach(library, name, arguments, returns, **options)
        library.attach_function(name, arguments, returns, options)
      end

      def library(component, majors, allow_unversioned: false)
        candidates = library_candidates(component, majors, allow_unversioned:)
        Module.new.tap do |library|
          library.extend(FFI::Library)
          library.typedef(RationalValue.by_value, :av_rational)
          library.ffi_lib(candidates)
        end
      end

      def library_candidates(component, majors, allow_unversioned:)
        base = COMPONENT_NAMES.fetch(component)
        names = majors.flat_map do |major|
          ["lib#{base}.#{major}.dylib", "lib#{base}.so.#{major}", "#{base}-#{major}.dll", "#{base}-#{major}"]
        end
        directories = library_directories
        names.concat(["lib#{base}.dylib", "lib#{base}.so", base]) if
          allow_unversioned || ENV["LIBAV_LIBRARY_PATH"]
        directories.flat_map { |directory| names.map { |name| File.join(directory, name) } } + names
      end

      def library_directories
        [
          ENV["LIBAV_LIBRARY_PATH"],
          "/opt/homebrew/opt/ffmpeg@7/lib",
          "/opt/homebrew/opt/ffmpeg@6/lib",
          "/usr/local/opt/ffmpeg@7/lib",
          "/usr/local/opt/ffmpeg@6/lib"
        ].compact
      end

      def detect_versions(codec_major)
        @versions = {
          avcodec: codec_major,
          avformat: version_major(@format.avformat_version),
          avutil: version_major(@util.avutil_version),
          swscale: version_major(@scale.swscale_version),
          swresample: version_major(@resample.swresample_version)
        }.freeze
      end

      def validate_versions!(expected)
        mismatches = expected.filter_map do |component, major|
          actual = @versions.fetch(component)
          "#{component}=#{actual} (expected #{major})" unless actual == major
        end
        return if mismatches.empty?

        raise LoadError, "Incompatible FFmpeg library set: #{mismatches.join(", ")}"
      end

      def unsupported_version(codec_major)
        LoadError.new(
          "Unsupported libavcodec major #{codec_major}; libav-ruby supports FFmpeg 6/7 " \
          "(libavcodec 60/61)"
        )
      end

      def forward_log(context, level, format, arguments)
        logger = LibAV.logger
        return unless logger

        buffer = FFI::MemoryPointer.new(:char, 2_048)
        prefix = FFI::MemoryPointer.new(:int)
        prefix.write_int(1)
        @util.av_log_format_line2(
          context, level, format, arguments, buffer, buffer.size, prefix
        )
        message = buffer.read_string.strip
        return if message.empty?

        logger.public_send(ruby_log_level(level), message)
      end

      def ruby_log_level(level)
        return :fatal if level <= LOG_LEVELS[:fatal]
        return :error if level <= LOG_LEVELS[:error]
        return :warn if level <= LOG_LEVELS[:warn]
        return :info if level <= LOG_LEVELS[:info]

        :debug
      end
    end
  end
end
