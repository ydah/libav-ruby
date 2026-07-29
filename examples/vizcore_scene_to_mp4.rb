# frozen_string_literal: true

require "libav"
require "texel"
require "vizcore"
require "vizcore/config"
require "vizcore/renderer"

scene_path = ARGV.fetch(0) do
  abort "Usage: ruby examples/vizcore_scene_to_mp4.rb SCENE.rb [OUTPUT.mp4]"
end
output = ARGV[1] || "vizcore.mp4"
width = Integer(ENV.fetch("WIDTH", 1_280))
height = Integer(ENV.fetch("HEIGHT", 720))
fps = Integer(ENV.fetch("FPS", 60))
frame_count = Integer(ENV.fetch("FRAMES", fps * 5))

config = Vizcore::Config.new(scene_file: scene_path, audio_source: :dummy)
source = Vizcore::Renderer::SceneFrameSource.new(config:, frame_rate: fps)
renderer = Vizcore::Renderer::SnapshotRenderer.new(width:, height:)

begin
  source.start
  LibAV::VideoWriter.open(
    output, width:, height:, fps:, codec: :h264,
    preset: "medium", crf: 18, async: true
  ) do |writer|
    frame_count.times do
      frame = source.capture
      png = renderer.render(
        scene: frame.fetch(:scene), audio: frame.fetch(:audio)
      )
      writer << Texel.load(png, channels: 4, dtype: :u8)
    end
  end
ensure
  source.stop
end

puts output
