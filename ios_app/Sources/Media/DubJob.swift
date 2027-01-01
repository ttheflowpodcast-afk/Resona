@preconcurrency import AVFoundation
import CryptoKit
import Foundation

struct DubJob: Sendable {
  let source: URL
  let stems: URL
  let scratch: URL
  var voice: URL { stems.appendingPathComponent("speech.m4a") }
  var background: URL { stems.appendingPathComponent("background.m4a") }
  var mix: URL { scratch.appendingPathComponent("mix.m4a") }
  func clip(_ cue: Cue) -> URL { scratch.appendingPathComponent(cue.id.uuidString + ".pcm") }
  private static func hash(_ file: URL) throws -> String {
    let f = try FileHandle(forReadingFrom: file)
    defer { try? f.close() }
    var hash = SHA256()
    while let bytes = try f.read(upToCount: 1 << 20), !bytes.isEmpty {
      try Task.checkCancellation()
      hash.update(data: bytes)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }
  init(source: URL, project: UUID, model: URL, gpu: Bool) throws {
    self.source = source
    let name = try Self.hash(source) + "-" + model.lastPathComponent + (gpu ? "-all" : "-ne")
    stems = URL.applicationSupportDirectory.appendingPathComponent(
      "Intermediates/" + project.uuidString + "/" + name, isDirectory: true)
    scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
  }
  func prepare(model: URL, gpu: Bool, progress: @Sendable (Action, Int) -> Void) async throws {
    let marker = stems.appendingPathComponent("complete")
    if let text = try? String(contentsOf: marker, encoding: .utf8),
      let a = try? Self.hash(voice), let b = try? Self.hash(background), text == a + b
    {
      return
    }
    let asset = AVURLAsset(url: source)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first,
      (try await asset.loadTracks(withMediaType: .video).first) != nil
    else { throw ResonaError.incompatible }
    let manager = FileManager.default
    try manager.createDirectory(at: stems, withIntermediateDirectories: true)
    for url in [voice, background, marker] where manager.fileExists(atPath: url.path) {
      try manager.removeItem(at: url)
    }
    let baseline = try ModelFactory.footprint()
    try autoreleasepool {
      let separator = DialogueSeparator(
        model: try ModelFactory.load("HDemucs", at: model, gpu: gpu))
      try separator.separate(asset: asset, track: track, voice: voice, background: background) {
        progress(.separate, $0)
      }
    }
    let text = try Self.hash(voice) + Self.hash(background)
    try text.write(to: marker, atomically: true, encoding: .utf8)
    try await ModelFactory.recover(to: baseline)
  }
  func store(_ values: [Float], cue: Cue) throws {
    try values.withUnsafeBytes {
      try Data($0).write(to: clip(cue), options: [.atomic, .completeFileProtection])
    }
  }
  func load(_ cue: Cue) throws -> [Float] {
    let data = try Data(contentsOf: clip(cue))
    guard data.count > 0, data.count <= 384 * 256 * 4, data.count % 4 == 0 else {
      throw ResonaError.invalidCue
    }
    var x = Array(repeating: Float.zero, count: data.count / 4)
    _ = x.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    guard x.allSatisfy(\.isFinite) else { throw ResonaError.invalidCue }
    return x
  }
  func render(
    _ doc: ProjectDocument, using tts: URL, conditioning: URL?, gpu: Bool, artifacts: ArtifactStore,
    progress: @Sendable (Action, Int) -> Void
  ) async throws -> URL {
    let speakers = try doc.verifiedSpeakers()
    let cues = doc.cues.filter { cue in cue.speaker.flatMap { speakers[$0]?.choice } != .excluded }
      .sorted { $0.start < $1.start }
    guard !cues.isEmpty else { throw ResonaError.noSpeech }
    let baseline = try ModelFactory.footprint()
    try autoreleasepool {
      let generator = try ArabicVoice(at: tts, gpu: gpu)
      for (i, cue) in cues.enumerated() {
        try Task.checkCancellation()
        let hint = try ArabicPhones.checkedHint(cue)
        let key = try JSONEncoder().encode([hint, String(cue.end), "tiny-voca-1"])
        let data: Data = try artifacts.memo(
          .synthesize, model: tts, language: 50272, offset: cue.start, input: key
        ) {
          let values = try autoreleasepool { try generator.generate(cue) }
          return values.withUnsafeBytes { Data($0) }
        }
        try data.write(to: clip(cue), options: [.atomic, .completeFileProtection])
        progress(.synthesize, i + 1)
      }
    }
    try await ModelFactory.recover(to: baseline)
    let used = Set(cues.compactMap(\.speaker))
    if let conditioning {
      try autoreleasepool {
        let tone = try VoiceIdentity(folder: conditioning, gpu: gpu)
        let speech = try SpeakerAudio(voice)
        for speaker in speakers.values
        where used.contains(speaker.id) && speaker.choice == .authorized {
          try Task.checkCancellation()
          let target = try tone.authorizedTarget(speaker: speaker, document: doc, audio: speech)
          for cue in cues where cue.speaker == speaker.id {
            try autoreleasepool {
              let changed = try tone.convert(load(cue), to: target)
              try store(DubAudio.fit(changed, slot: DubAudio.slot(cue)), cue: cue)
            }
          }
        }
      }
      try await ModelFactory.recover(to: baseline)
    } else if speakers.values.contains(where: { used.contains($0.id) && $0.choice == .authorized })
    {
      throw ResonaError.missingModel
    }
    let asset = AVURLAsset(url: background)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
      throw ResonaError.incompatible
    }
    try autoreleasepool {
      let file = try StereoStream.sink(url: mix, rate: 24000, lossless: false)
      defer { file.close() }
      var index = 0
      var active = [DialogueMixer.Line]()
      var mixers = [DialogueMixer(), DialogueMixer()]
      var last: Int64 = 0
      try StereoStream.read(asset: asset, track: track, rate: 24000, block: 24000) {
        samples, base in
        last = base + Int64(samples.count / 2)
        active.removeAll { $0.start + Int64($0.samples.count) <= base }
        while index < cues.count && cues[index].start * 24 < last {
          guard active.count < 32 else { throw ResonaError.tooLong }
          active.append(.init(start: cues[index].start * 24, samples: try load(cues[index])))
          index += 1
        }
        var channels = [[Float]]()
        for ch in 0..<2 {
          let bed = stride(from: ch, to: samples.count, by: 2).map { samples[$0] }
          channels.append(try mixers[ch].mix(start: base, background: bed, lines: active))
        }
        try StereoStream.write(channels, to: file)
        progress(.mix, Int(last / 24000))
      }
      guard index == cues.count, active.allSatisfy({ $0.start + Int64($0.samples.count) <= last })
      else { throw ResonaError.invalidTime }
    }
    try FileManager.default.createDirectory(
      at: ProjectDocument.exports, withIntermediateDirectories: true)
    let final = ProjectDocument.exports.appendingPathComponent(UUID().uuidString + ".mov")
    let pending = scratch.appendingPathComponent("export.mov")
    progress(.mux, 0)
    try await MediaMux.write(source: source, mix: mix, output: pending)
    try Task.checkCancellation()
    try FileManager.default.moveItem(at: pending, to: final)
    progress(.mux, 1)
    return final
  }
}
