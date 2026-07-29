# frozen_string_literal: true

RSpec.describe LibAV::Native do
  describe ".check" do
    it "returns nonnegative result codes" do
      expect(described_class.check(0, "operation")).to eq(0)
    end

    it "raises a NativeError containing the FFmpeg message" do
      expect { described_class.check(-22, "operation") }
        .to raise_error(LibAV::NativeError, /operation: .* \(-22\)/)
    end
  end

  describe LibAV::Native::Layout do
    it "reads and writes integers, timestamps, pointers, and rationals" do
      context = FFI::MemoryPointer.new(:char, 1_024, true)
      frame = FFI::MemoryPointer.new(:char, 1_024, true)
      stream = FFI::MemoryPointer.new(:char, 1_024, true)
      target = FFI::MemoryPointer.new(:char, 1)

      described_class.write_int(context, :codec_context, :width, 640)
      described_class.write_int64(frame, :frame, :pts, 42)
      described_class.write_pointer(context, :format_context, :pb, target)
      described_class.write_rational(stream, :stream, :time_base, Rational(1, 60))

      expect(described_class.read_int(context, :codec_context, :width)).to eq(640)
      expect(described_class.read_int64(frame, :frame, :pts)).to eq(42)
      expect(described_class.read_pointer(context, :format_context, :pb)).to eq(target)
      expect(described_class.read_rational(stream, :stream, :time_base)).to eq(Rational(1, 60))
    end
  end
end
