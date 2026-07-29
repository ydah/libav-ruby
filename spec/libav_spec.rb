# frozen_string_literal: true

RSpec.describe LibAV do
  it "has a version number" do
    expect(described_class::VERSION).to match(/\A\d+\.\d+\.\d+\z/)
  end

  it "provides the historical constant as an alias" do
    expect(Libav).to equal(described_class)
  end

  it "reports a supported, internally consistent FFmpeg library set" do
    codec_major = described_class.native_versions.fetch(:avcodec)

    expect(LibAV::Native::SUPPORTED).to include(codec_major)
    expect(described_class.native_versions)
      .to include(LibAV::Native::SUPPORTED.fetch(codec_major))
  end

  it "validates FFmpeg log levels" do
    expect { described_class.log_level = :unknown }.to raise_error(ArgumentError, /log level/)
    described_class.log_level = :warn
  end

  it "retains the native log callback for the process lifetime" do
    callback = LibAV::Native.instance_variable_get(:@log_callback)
    expect(callback).to be_a(Proc)

    GC.start
    expect(LibAV::Native.instance_variable_get(:@log_callback)).to equal(callback)
  end
end
