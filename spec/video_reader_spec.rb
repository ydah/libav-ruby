# frozen_string_literal: true

require "tmpdir"

RSpec.describe LibAV::VideoReader do
  READER_WIDTH = 64
  READER_HEIGHT = 48
  READER_FRAME_RATE = 10
  READER_FRAME_COUNT = 12

  def rgba_frame(index)
    [index * 18, 30, 180, 255].pack("C4") * (READER_WIDTH * READER_HEIGHT)
  end

  def create_video(path)
    LibAV::VideoWriter.open(
      path, width: READER_WIDTH, height: READER_HEIGHT, fps: READER_FRAME_RATE,
      codec: :h264, preset: "ultrafast", crf: 10
    ) do |writer|
      READER_FRAME_COUNT.times { |index| writer << rgba_frame(index) }
    end
  end

  def center_pixel(frame)
    offset = ((READER_HEIGHT / 2) * READER_WIDTH + (READER_WIDTH / 2)) * 4
    frame.data.byteslice(offset, 4).unpack("C4")
  end

  it "decodes video frames with metadata and timestamps" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "roundtrip.mp4")
      create_video(path)

      described_class.open(path) do |reader|
        expect(reader.width).to eq(READER_WIDTH)
        expect(reader.height).to eq(READER_HEIGHT)
        expect(reader.fps).to eq(Rational(READER_FRAME_RATE, 1))
        expect(reader.frame_count).to eq(READER_FRAME_COUNT)

        frames = reader.each_frame.to_a
        expect(frames.length).to eq(READER_FRAME_COUNT)
        frames.each_with_index do |(frame, pts), index|
          red, green, blue, alpha = center_pixel(frame)
          expect(red).to be_within(5).of(index * 18)
          expect(green).to be_within(5).of(30)
          expect(blue).to be_within(5).of(180)
          expect(alpha).to eq(255)
          expect(pts).to eq(Rational(index, READER_FRAME_RATE))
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

  it "can return immutable Texel images for texture upload" do
    require "texel"

    Dir.mktmpdir do |directory|
      path = File.join(directory, "texel.mp4")
      create_video(path)

      described_class.open(path, frame_type: :texel) do |reader|
        frame, pts = reader.each_frame.first
        expect(frame).to be_a(Texel::Image)
        expect(frame).to have_attributes(
          width: READER_WIDTH, height: READER_HEIGHT,
          channels: 4, dtype: :u8, color_space: :srgb
        )
        expect(frame.data).to be_frozen
        expect(pts).to eq(0)
        expect { reader.reuse_buffer = true }.to raise_error(ArgumentError, /immutable/)
      end
    end
  end

  it "validates the requested frame type before opening input" do
    expect do
      described_class.new("does-not-matter.mp4", frame_type: :unknown)
    end.to raise_error(ArgumentError, /frame_type/)
  end
end
