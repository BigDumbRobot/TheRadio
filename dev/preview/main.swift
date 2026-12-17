import AppKit
import SceneKit

let game = NSHomeDirectory() + "/Library/Application Support/Steam/steamapps/common/ProjectZomboid/Project Zomboid.app"
let out = CommandLine.arguments[1]
let mode = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "still"
guard let a = GameAssets.load(gameApp: game) else { print("no game assets"); exit(1) }
let stage = GifStage()
stage.setAssets(a)

var s = StageSettings()
s.ground = .wood
s.lighting = .golden
s.zoom = 1.05
s.lookHeight = 0.75

var p = Actor()
p.kind = .man; p.name = "Player"
p.skin = a.maleSkins.first ?? ""
p.hair = ["Fresh", "Short", "CrewCut"].first { n in a.maleHair.contains { $0.name == n } } ?? "Bald"
p.clip = a.clips(for: "Bob").first { $0.name == "Bob_EmoteSway" }?.id ?? ""
p.x = -0.35; p.z = 0.15
p.facing = s.effectiveYaw + 170
let outfitName = ProcessInfo.processInfo.environment["OUTFIT"] ?? "Generic02"
if let o = a.outfits.first(where: { $0.name == outfitName && !$0.female }) {
  for e in o.entries where e.probability >= 0.5 {
    if let item = a.clothingByGUID[e.guid] { p.clothes.append(WornItem(item: item.name)) }
  }
}
if ProcessInfo.processInfo.environment["LIST"] != nil { print(a.outfits.filter { !$0.female }.map(\.name).joined(separator: " ")) }
print("clip:", p.clip, "clothes:", p.clothes.map(\.item), "model:", a.models["RadioRed_Ground"] != nil)

var radio = Prop(name: "Radio", source: .file(URL(fileURLWithPath: "radio.obj")))
radio.x = 0.45; radio.z = -0.2; radio.y = 0; radio.facing = 45; radio.scale = 0.9

var texts: [TextOverlay] = []
var spans: [UUID: Span] = [:]
var shadow = TextOverlay(); shadow.text = "The Radio"; shadow.x = 0.508; shadow.y = 0.128; shadow.size = 0.14
shadow.color = RGB(0.08, 0.05, 0.03); shadow.outline = false
var title = shadow; title.id = UUID(); title.x = 0.5; title.y = 0.12; title.color = RGB(1, 0.85, 0.35)
texts.append(shadow); texts.append(title)

stage.apply(actors: [p], props: [radio], settings: s)
// The OBJ's texture isn't picked up by SceneKit: give the radio its red paint here.
let paint = NSImage(contentsOfFile: "RadioRed.png")
stage.scene.rootNode.childNode(withName: "prop:" + radio.id.uuidString, recursively: true)?.enumerateHierarchy { n, _ in
  if let g = n.geometry { g.materials = [Rig.material(paint)] }
  if let g = n.geometry { print("geom", n.name ?? "-", g.materials.count, g.sources.map { $0.semantic.rawValue }, "paint", paint != nil) }
}
let length = stage.loopLength(actors: [p])
print("loop", length)

// Notes rise from the radio and sway side to side, each on its own timeline lane.
let glyphs = ["♪", "♫", "♪", "♬"]
let colors = [RGB(1, 0.9, 0.4), RGB(0.55, 0.85, 1), RGB(1, 0.55, 0.7), RGB(0.6, 1, 0.6)]
let steps = 12
let origin = (x: Double(CommandLine.arguments.count > 3 ? Double(CommandLine.arguments[3])! : 0.72),
              y: Double(CommandLine.arguments.count > 4 ? Double(CommandLine.arguments[4])! : 0.70))
for n in 0..<glyphs.count {
  for k in 0..<steps {
    let f = Double(k) / Double(steps)                 // 0..1 along this note's rise
    var t = TextOverlay()
    t.text = glyphs[n]
    t.color = colors[n]
    t.size = 0.07 + 0.03 * sin(f * .pi)
    t.x = origin.x + 0.06 * sin(f * 2 * .pi + Double(n)) + Double(n % 2 == 0 ? 1 : -1) * 0.04 * f
    t.y = origin.y - 0.32 * f
    t.outline = true
    texts.append(t)
    let start = (Double(n) / Double(glyphs.count) + f) * length
    let a0 = start.truncatingRemainder(dividingBy: length)
    spans[t.id] = Span(start: a0, end: min(length, a0 + length / Double(steps)))
  }
}
stage.setTimeline(length: length, spans: spans, texts: texts)

if mode == "still" {
  stage.setPlaying(false); stage.seek(length * 0.3)
  guard let cg = stage.frame(size: 512) else { print("no frame"); exit(1) }
  try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
} else if mode == "poster" {
  stage.setPlaying(false); stage.seek(length * 0.3)
  guard let cg = stage.frame(size: 256) else { exit(1) }
  try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
} else {
  let r = try stage.exportGIF(to: URL(fileURLWithPath: out), size: 512, fps: 15, seconds: length, maxBytes: 1_000_000) { _ in }
  print("gif", r.bytes, "bytes", r.size, "px", r.fps, "fps", r.frames, "frames")
}
