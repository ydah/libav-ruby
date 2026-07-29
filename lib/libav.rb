# frozen_string_literal: true

require_relative "libav/version"
require_relative "libav/errors"
require_relative "libav/native"
require_relative "libav/video_frame"
require_relative "libav/video_writer"
require_relative "libav/video_reader"

module LibAV
  class << self
    attr_accessor :logger

    def native_versions
      Native.versions.dup
    end
  end
end

LibAV::Native.load!
