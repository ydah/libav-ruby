# frozen_string_literal: true

require "fileutils"
require "open3"
require "optparse"
require "rbconfig"
require "tmpdir"

TYPE_NAMES = {
  "AVOutputFormat" => :output_format,
  "AVFormatContext" => :format_context,
  "AVStream" => :stream,
  "AVCodecContext" => :codec_context,
  "AVFrame" => :frame,
  "AVPacket" => :packet
}.freeze

options = {}
OptionParser.new do |parser|
  parser.banner = "Usage: ruby native/generate_layout.rb [options]"
  parser.on("--codec-major MAJOR", Integer, "libavcodec major (60 or 61)") do |value|
    options[:major] = value
  end
  parser.on("--include DIRECTORY", "FFmpeg include directory") do |value|
    options[:include] = File.expand_path(value)
  end
  parser.on("--output FILE", "Ruby layout file to write") do |value|
    options[:output] = File.expand_path(value)
  end
  parser.on("--verify", "verify that the existing layout matches the native headers") do
    options[:verify] = true
  end
end.parse!

major = options.fetch(:major) { abort "missing --codec-major" }
abort "codec major must be 60 or 61" unless [60, 61].include?(major)
include_directory = options.fetch(:include) { abort "missing --include" }
output = options.fetch(
  :output,
  File.expand_path("../lib/libav/native/v#{major}/layout.rb", __dir__)
)
probe = File.expand_path("abi_probe.c", __dir__)
compiler = ENV.fetch("CC", RbConfig::CONFIG.fetch("CC", "cc"))

raw = Dir.mktmpdir("libav-abi") do |directory|
  binary = File.join(directory, "abi_probe")
  command = [compiler, "-I#{include_directory}", probe, "-o", binary]
  _stdout, stderr, status = Open3.capture3(*command)
  abort "ABI probe compilation failed:\n#{stderr}" unless status.success?

  stdout, run_stderr, run_status = Open3.capture3(binary)
  abort "ABI probe failed:\n#{run_stderr}" unless run_status.success?

  stdout
end

metadata = {}
values = Hash.new { |hash, key| hash[key] = {} }
raw.each_line do |line|
  name, offset = line.strip.split("=", 2)
  unless name.include?(".")
    metadata[name] = Integer(offset)
    next
  end

  native_type, field = name.split(".", 2)
  type = TYPE_NAMES.fetch(native_type)
  values[type][field.to_sym] = Integer(offset)
end
abort "ABI probe requires 64-bit pointers" unless metadata.fetch("pointer_size") == 8
abort "unexpected AVChannelLayout size" unless metadata.fetch("channel_layout_size") == 24

body = values.map do |type, fields|
  entries = fields.map { |field, offset| "#{field}: #{offset}" }.join(", ")
  "        #{type}: {#{entries}}"
end.join(",\n")

source = <<~RUBY
  # frozen_string_literal: true

  module LibAV
    module Native
      module Layout
        V#{major} = {
  #{body}
        }.freeze
      end
    end
  end
RUBY

if options[:verify]
  load output
  generated = LibAV::Native::Layout.const_get(:"V#{major}")
  expected = values.transform_values(&:to_h).to_h
  abort "ABI layout mismatch: regenerate #{output}" unless generated == expected

  puts "ABI layout verified: #{output}"
else
  FileUtils.mkdir_p(File.dirname(output))
  File.write(output, source)
  puts output
end
