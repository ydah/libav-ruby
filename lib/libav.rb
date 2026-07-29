# frozen_string_literal: true

require "logger"
require_relative "libav/version"
require_relative "libav/errors"
require_relative "libav/native"
require_relative "libav/video_frame"
require_relative "libav/texel_support"
require_relative "libav/video_writer"
require_relative "libav/video_reader"
require_relative "libav/audio_frame"
require_relative "libav/audio_writer"
require_relative "libav/audio_reader"

module LibAV
  class << self
    attr_accessor :logger
    attr_reader :log_level

    def native_versions
      Native.versions.dup
    end

    def log_level=(level)
      Native.log_level = level
      @log_level = level.respond_to?(:to_sym) ? level.to_sym : level
    end
  end
end

LibAV::Native.load!
LibAV.logger = Logger.new($stderr)
LibAV.logger.level = Logger::WARN
LibAV.log_level = :warn
LibAV::Native.install_log_callback!
