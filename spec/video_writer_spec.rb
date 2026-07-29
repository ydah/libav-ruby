# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"

RSpec.describe LibAV::VideoWriter do
  def rgba_frame(width, height, red, green, blue)
    [red, green, blue, 255].pack("C4") * (width * height)
  end

  def probe(path)
    output, error, status = Open3.capture3(
      "ffprobe", "-v", "error", "-show_streams", "-of", "json", path
    )
    raise error unless status.success?

    JSON.parse(output).fetch("streams")
  end

  it "encodes packed RGBA frames into an MP4 video" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "sync.mp4")
      described_class.open(path, width: 64, height: 48, fps: 30, codec: :h264) do |writer|
        6.times { |index| writer << rgba_frame(64, 48, index * 30, 20, 200) }
      end

      stream = probe(path).find { |candidate| candidate.fetch("codec_type") == "video" }
      expect(stream).to include("width" => 64, "height" => 48)
      expect(stream.fetch("nb_frames").to_i).to eq(6)
    end
  end

  it "accepts dimensioned frames and rejects mismatched data" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "validation.mp4")
      writer = described_class.open(path, width: 16, height: 16, fps: 24)

      expect do
        writer << {width: 8, height: 16, data: rgba_frame(8, 16, 0, 0, 0)}
      end.to raise_error(ArgumentError, /dimensions/)
      expect { writer << "short" }.to raise_error(ArgumentError, /1024 bytes/)
      writer.close
    end
  end

  it "accepts RGBA u8 Texel images and rejects incompatible image layouts" do
    require "texel"

    Dir.mktmpdir do |directory|
      path = File.join(directory, "texel.mp4")
      writer = described_class.open(path, width: 16, height: 16, fps: 24)
      image = Texel::Image.new(
        width: 16, height: 16, channels: 4, dtype: :u8,
        color_space: :srgb, data: rgba_frame(16, 16, 10, 20, 30)
      )
      writer << image

      incompatible = Texel::Image.new(
        width: 16, height: 16, channels: 1, dtype: :f32,
        color_space: :linear, data: ([0.5].pack("e") * (16 * 16))
      )
      expect { writer << incompatible }.to raise_error(ArgumentError, /4 RGBA channels/)
      writer.close
    end
  end

  it "encodes through the bounded asynchronous queue" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "async.mp4")
      writer = described_class.open(path, width: 32, height: 24, fps: 24)
      writer.async = true
      8.times { |index| writer << rgba_frame(32, 24, 10, index * 20, 80) }
      writer.close

      stream = probe(path).find { |candidate| candidate.fetch("codec_type") == "video" }
      expect(stream.fetch("nb_frames").to_i).to eq(8)
    end
  end

  it "releases native resources when flushing fails" do
    Dir.mktmpdir do |directory|
      writer = described_class.open(
        File.join(directory, "cleanup.mp4"), width: 16, height: 16, fps: 24
      )
      encoder = writer.instance_variable_get(:@encoder)
      output = writer.instance_variable_get(:@output)
      allow(encoder).to receive(:flush).and_raise(LibAV::EncodingError, "flush failed")
      expect(output).to receive(:close).and_call_original
      expect(encoder).to receive(:close).and_call_original

      expect { writer.close }.to raise_error(LibAV::EncodingError, "flush failed")
      expect(writer).to be_closed
    end
  end

  it "closes an output containing zero frames" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "empty.mp4")
      writer = described_class.open(path, width: 16, height: 16, fps: 24)

      expect { writer.close }.not_to raise_error
      expect { writer.close }.not_to raise_error
      expect(File.size(path)).to be_positive
      expect(probe(path)).to be_empty
    end
  end

  it "rejects excessive dimensions before native frame allocation" do
    Dir.mktmpdir do |directory|
      expect do
        described_class.open(
          File.join(directory, "too-wide.mp4"),
          width: LibAV::VideoEncoder::MAX_DIMENSION + 1, height: 16, fps: 24
        )
      end.to raise_error(ArgumentError, /width/)

      expect do
        described_class.open(
          File.join(directory, "too-many-pixels.mp4"),
          width: LibAV::VideoEncoder::MAX_DIMENSION,
          height: LibAV::VideoEncoder::MAX_DIMENSION,
          fps: 24
        )
      end.to raise_error(ArgumentError, /pixel limit/)
    end
  end

  it "falls back to the codec ID when named encoders are unavailable" do
    allow(LibAV::Native.codec).to receive(:avcodec_find_encoder_by_name)
      .and_return(FFI::Pointer::NULL)

    Dir.mktmpdir do |directory|
      path = File.join(directory, "fallback.mp4")
      described_class.open(path, width: 16, height: 16, fps: 24) do |writer|
        writer << rgba_frame(16, 16, 30, 60, 90)
      end

      stream = probe(path).find { |candidate| candidate.fetch("codec_type") == "video" }
      expect(stream.fetch("nb_frames").to_i).to eq(1)
    end
  end
end
