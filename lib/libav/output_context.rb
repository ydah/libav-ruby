# frozen_string_literal: true

module LibAV
  class OutputContext
    attr_reader :pointer

    def initialize(path)
      @path = File.path(path)
      @pointer_holder = FFI::MemoryPointer.new(:pointer)
      result = Native.format.avformat_alloc_output_context2(
        @pointer_holder, nil, nil, @path
      )
      Native.check(result, "avformat_alloc_output_context2")
      @pointer = @pointer_holder.read_pointer
      raise EncodingError, "FFmpeg could not determine an output container for #{@path}" if @pointer.null?

      @io_open = false
      @header_written = false
      @trailer_written = false
    end

    def new_stream(codec)
      stream = Native.format.avformat_new_stream(pointer, codec)
      raise EncodingError, "avformat_new_stream returned NULL" if stream.null?

      stream
    end

    def global_header?
      (output_flags & Native::AVFMT_GLOBALHEADER) != 0
    end

    def open!
      open_io unless (output_flags & Native::AVFMT_NOFILE) != 0
      Native.check(Native.format.avformat_write_header(pointer, nil), "avformat_write_header")
      @header_written = true
    end

    def write_packet(packet, codec_time_base, stream)
      stream_time_base = Native::Layout.read_rational(stream, :stream, :time_base)
      Native.codec.av_packet_rescale_ts(
        packet, Native.rational(codec_time_base), Native.rational(stream_time_base)
      )
      stream_index = Native::Layout.read_int(stream, :stream, :index)
      Native::Layout.write_int(packet, :packet, :stream_index, stream_index)
      Native.check(
        Native.format.av_interleaved_write_frame(pointer, packet),
        "av_interleaved_write_frame"
      )
    end

    def close
      return if @closed

      error = write_trailer
      io_error = close_io
      error ||= io_error
      Native.format.avformat_free_context(pointer) if pointer && !pointer.null?
      @pointer = nil
      @closed = true
      raise error if error
    end

    private

    def output_flags
      output_format = Native::Layout.read_pointer(pointer, :format_context, :oformat)
      Native::Layout.read_int(output_format, :output_format, :flags)
    end

    def open_io
      pb = Native::Layout.field_pointer(pointer, :format_context, :pb)
      Native.check(Native.format.avio_open(pb, @path, Native::AVIO_FLAG_WRITE), "avio_open")
      @io_open = true
    end

    def write_trailer
      return unless @header_written
      return if @trailer_written

      result = Native.format.av_write_trailer(pointer)
      @trailer_written = true
      NativeError.new(result, "av_write_trailer") if result.negative?
    end

    def close_io
      return unless @io_open

      pb = Native::Layout.field_pointer(pointer, :format_context, :pb)
      result = Native.format.avio_closep(pb)
      @io_open = false
      NativeError.new(result, "avio_closep") if result.negative?
    end
  end
end
