# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"
require "fftw3"

RSpec.describe "audio encoding and decoding" do
  SAMPLE_RATE = 48_000
  CHANNELS = 2

  def sine_wave(samples, frequency: 440.0)
    Array.new(samples * CHANNELS) do |index|
      Math.sin(2 * Math::PI * frequency * (index / CHANNELS) / SAMPLE_RATE) * 0.2
    end
  end

  def streams(path)
    output, error, status = Open3.capture3(
      "ffprobe", "-v", "error", "-show_streams", "-of", "json", path
    )
    raise error unless status.success?

    JSON.parse(output).fetch("streams")
  end

  def fft_peak(samples, sample_rate:, size: 4_096)
    input = FFTW3::AlignedMemory.new(size, type: :real)
    output = FFTW3::AlignedMemory.new((size / 2) + 1, type: :complex)
    windowed = samples.first(size).each_with_index.map do |sample, index|
      sample * 0.5 * (1.0 - Math.cos(2.0 * Math::PI * index / (size - 1)))
    end
    input.write(windowed)
    plan = FFTW3::Plan.dft_r2c_1d(size, input, output, flags: [:estimate])
    plan.execute
    peak_bin = output.read.each_with_index.drop(1).max_by { |value, _index| value.abs }.last
    peak_bin * sample_rate.to_f / size
  ensure
    plan&.destroy!
    input&.free!
    output&.free!
  end

  it "round-trips f32 PCM through AudioWriter and AudioReader" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "tone.wav")
      source = sine_wave(4_800)

      LibAV::AudioWriter.open(path, sample_rate: SAMPLE_RATE, channels: CHANNELS) do |writer|
        writer << source.first(1_554)
        writer << source.drop(1_554)
      end

      frames = LibAV::AudioReader.open(path) do |reader|
        expect(reader.sample_rate).to eq(SAMPLE_RATE)
        expect(reader.channels).to eq(CHANNELS)
        expect(reader.duration).to eq(Rational(1, 10))
        reader.each_frame.to_a
      end
      decoded = frames.flat_map { |frame, _pts| frame.data.unpack("e*") }
      expect(decoded.length).to eq(source.length)
      [0, 1, 1_000, decoded.length - 1].each do |index|
        expect(decoded[index]).to be_within(1e-6).of(source[index])
      end
    end
  end

  it "muxes AAC alongside video" do
    Dir.mktmpdir do |directory|
      path = File.join(directory, "with-audio.mp4")
      pcm = sine_wave(9_600).pack("e*")
      video_frame = [30, 60, 120, 255].pack("C4") * (32 * 24)

      LibAV::VideoWriter.open(
        path, width: 32, height: 24, fps: 20, preset: "ultrafast", async: true,
        audio: {codec: :aac, sample_rate: SAMPLE_RATE, channels: CHANNELS}
      ) do |writer|
        writer.push_audio(pcm.byteslice(0, 12_000))
        4.times { writer << video_frame }
        writer.push_audio(pcm.byteslice(12_000..))
      end

      types = streams(path).to_h { |stream| [stream.fetch("codec_type"), stream] }
      expect(types.fetch("video")).to include("width" => 32, "height" => 24)
      expect(types.fetch("audio")).to include(
        "codec_name" => "aac", "sample_rate" => SAMPLE_RATE.to_s, "channels" => CHANNELS
      )

      LibAV::AudioReader.open(path) do |reader|
        decoded = reader.each_frame.flat_map { |frame, _pts| frame.data.unpack("e*") }
        expect(decoded.length).to be >= 4_096 * CHANNELS
        left_channel = decoded.each_slice(CHANNELS).map(&:first)
        expect(fft_peak(left_channel, sample_rate: reader.sample_rate))
          .to be_within(15.0).of(440.0)
      end
    end
  end

  it "rejects partial interleaved samples" do
    Dir.mktmpdir do |directory|
      writer = LibAV::AudioWriter.open(
        File.join(directory, "invalid.wav"),
        sample_rate: SAMPLE_RATE, channels: CHANNELS
      )
      expect { writer << "\0".b * 5 }.to raise_error(ArgumentError, /complete 2-channel/)
      writer.close
    end
  end

  it "round-trips Opus in WebM when libopus is available" do
    opus = LibAV::Native.codec.avcodec_find_encoder_by_name("libopus")
    skip "libopus encoder is unavailable" if opus.null?

    Dir.mktmpdir do |directory|
      path = File.join(directory, "tone.webm")
      LibAV::AudioWriter.open(
        path, codec: :opus, sample_rate: SAMPLE_RATE, channels: CHANNELS
      ) { |writer| writer << sine_wave(9_600) }

      decoded_samples = LibAV::AudioReader.open(path) do |reader|
        reader.each_frame.sum { |frame, _pts| frame.samples }
      end
      expect(decoded_samples).to eq(9_600)
    end
  end

  it "falls back to the audio codec ID when name lookup is unavailable" do
    allow(LibAV::Native.codec).to receive(:avcodec_find_encoder_by_name)
      .and_return(FFI::Pointer::NULL)

    Dir.mktmpdir do |directory|
      path = File.join(directory, "fallback.wav")
      LibAV::AudioWriter.open(path, sample_rate: SAMPLE_RATE, channels: CHANNELS) do |writer|
        writer << sine_wave(1_024)
      end

      expect(LibAV::AudioReader.open(path) { |reader| reader.each_frame.sum { |frame, _| frame.samples } })
        .to eq(1_024)
    end
  end
end
