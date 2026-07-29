# frozen_string_literal: true

require "tmpdir"

RSpec.describe "additional video codecs" do
  CODEC_WIDTH = 32
  CODEC_HEIGHT = 24

  def encoder_available?(*names)
    names.any? { |name| !LibAV::Native.codec.avcodec_find_encoder_by_name(name).null? }
  end

  def frame(red)
    [red, 70, 140, 255].pack("C4") * (CODEC_WIDTH * CODEC_HEIGHT)
  end

  it "writes lossless RGBA frames as a PNG sequence" do
    skip "PNG encoder is unavailable" unless encoder_available?("png")

    Dir.mktmpdir do |directory|
      pattern = File.join(directory, "frame-%02d.png")
      LibAV::VideoWriter.open(
        pattern, width: CODEC_WIDTH, height: CODEC_HEIGHT, fps: 24, codec: :png
      ) do |writer|
        writer << frame(10)
        writer << frame(200)
      end

      paths = Dir[File.join(directory, "*.png")].sort
      expect(paths.length).to eq(2)
      expect(paths.map { |path| File.binread(path, 8) }).to all(eq("\x89PNG\r\n\x1A\n".b))
      expect(
        paths.map do |path|
          LibAV::VideoReader.open(path) { |reader| reader.read_frame.data }
        end
      ).to eq([frame(10), frame(200)])
    end
  end

  it "writes and reads VP9 WebM" do
    skip "libvpx-vp9 encoder is unavailable" unless encoder_available?("libvpx-vp9", "vp9")

    Dir.mktmpdir do |directory|
      path = File.join(directory, "video.webm")
      LibAV::VideoWriter.open(
        path, width: CODEC_WIDTH, height: CODEC_HEIGHT, fps: 24, codec: :vp9,
        crf: 30, deadline: "realtime", cpu_used: 8
      ) { |writer| 3.times { |index| writer << frame(index * 50) } }

      expect(LibAV::VideoReader.open(path) { |reader| reader.each_frame.count }).to eq(3)
    end
  end

  it "chooses a compatible 10-bit pixel format for ProRes" do
    skip "ProRes encoder is unavailable" unless encoder_available?("prores_ks", "prores_aw", "prores")

    Dir.mktmpdir do |directory|
      path = File.join(directory, "video.mov")
      LibAV::VideoWriter.open(
        path, width: CODEC_WIDTH, height: CODEC_HEIGHT, fps: 24, codec: :prores
      ) { |writer| 2.times { |index| writer << frame(index * 100) } }

      expect(LibAV::VideoReader.open(path) { |reader| reader.each_frame.count }).to eq(2)
    end
  end
end
