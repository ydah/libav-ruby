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
end
