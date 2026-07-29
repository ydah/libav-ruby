# frozen_string_literal: true

require "libav"
require "stagecraft"

width = Integer(ENV.fetch("WIDTH", 1_280))
height = Integer(ENV.fetch("HEIGHT", 720))
fps = Integer(ENV.fetch("FPS", 60))
frame_count = Integer(ENV.fetch("FRAMES", fps * 5))
output = ARGV.first || "stagecraft.mp4"

scene = Stagecraft::Scene.new
scene.background = "#10141d"
scene.add(Stagecraft::Lights::Ambient.new(intensity: 0.3))
sun = Stagecraft::Lights::Directional.new(intensity: 3.0)
sun.position.set(4, 7, 5)
scene.add(sun)

cube = Stagecraft::Mesh.new(
  Stagecraft::Geometries.box,
  Stagecraft::Materials::PBR.new(
    base_color: "#e91e63", roughness: 0.35, metallic: 0.15
  )
)
scene.add(cube)

camera = Stagecraft::Cameras::Perspective.new(
  fov: 55, aspect: width.to_f / height, near: 0.1, far: 200
)
camera.position.set(0, 2, 6)
renderer = Stagecraft::Renderer.offscreen(width:, height:, msaa: 4)

begin
  LibAV::VideoWriter.open(
    output, width:, height:, fps:, codec: :h264,
    preset: "medium", crf: 18, async: true
  ) do |writer|
    frame_count.times do
      cube.rotation.rotate_y!(1.0 / fps)
      writer << renderer.render(scene, camera).read_pixels
    end
  end
ensure
  renderer.dispose
end

puts output
