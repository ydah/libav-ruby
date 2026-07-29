# frozen_string_literal: true

require "libav"

width = 640
height = 360
frame_count = 120

LibAV::VideoWriter.open(
  ARGV.fetch(0, "gradient.mp4"),
  width:,
  height:,
  fps: 60,
  codec: :h264,
  crf: 18,
  preset: "medium"
) do |writer|
  frame_count.times do |index|
    red = index * 255 / (frame_count - 1)
    pixel = [red, 80, 255 - red, 255].pack("C4")
    writer << pixel * (width * height)
  end
end
