# frozen_string_literal: true

require "tmpdir"

RSpec.describe LibAV::VideoReader do
  WIDTH = 64
  HEIGHT = 48
  FRAME_RATE = 10
  FRAME_COUNT = 12

  def rgba_frame(index)
    [index * 18, 30, 180, 255].pack("C4") * (WIDTH * HEIGHT)
  end

  def create_video(path)
    LibAV::VideoWriter.open(
      path, width: WIDTH, height: HEIGHT, fps: FRAME_RATE,
      codec: :h264, preset: "ultrafast", crf: 10
    ) do |writer|
      FRAME_COUNT.times { |index| writer << rgba_frame(index) }
    end
  end

  def center_pixel(frame)
    offset = ((HEIGHT / 2) * WIDTH + (WIDTH / 2)) * 4
    frame.data.byteslice(offset, 4).unpack("C4")
  end

  it "decodes video frames with metadata and timestamps" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "roundtrip.mp4")
      create_video(path)

      described_class.open(path) do |reader|
        expect(reader.width).to eq(WIDTH)
        expect(reader.height).to eq(HEIGHT)
        expect(reader.fps).to eq(Rational(FRAME_RATE, 1))
        expect(reader.frame_count).to eq(FRAME_COUNT)

        frames = reader.each_frame.to_a
        expect(frames.length).to eq(FRAME_COUNT)
        frames.each_with_index do |(frame, pts), index|
          red, green, blue, alpha = center_pixel(frame)
          expect(red).to be_within(5).of(index * 18)
          expect(green).to be_within(5).of(30)
          expect(blue).to be_within(5).of(180)
          expect(alpha).to eq(255)
          expect(pts).to eq(Rational(index, FRAME_RATE))
        end
      end
    end
  end

  it "seeks backward and discards frames before the target time" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "seek.mp4")
      create_video(path)
      reader = described_class.open(path)

      frame = reader.seek(0.65).read_frame
      expect(frame.pts).to be >= 0.65
      expect(frame.pts).to be < 0.8
      reader.close
    end
  end

  it "can reuse the same decoded String" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "reuse.mp4")
      create_video(path)
      reader = described_class.open(path)
      reader.reuse_buffer = true

      first_data = reader.read_frame.data
      second_data = reader.read_frame.data
      expect(second_data).to equal(first_data)
      reader.close
    end
  end
end
