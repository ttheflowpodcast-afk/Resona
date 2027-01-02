@preconcurrency import AVFoundation
import CoreML
import Foundation

actor StagedFullRAMOrchestrator {
  static let shared = StagedFullRAMOrchestrator()
  private let cache = ModelDownloadAndSingleCacheManager()
  private var owner: UUID?
  func install(_ files: [URL], gpu: Bool) throws {
    guard owner == nil else { throw ResonaError.incompatible }
    let catalog = try ModelRegistry.bundled()
    let selected = try PackSelection.resolve(
      files, trusted: ModelRegistry.trustedBytes(),
      names: Set(catalog.packs.map(\.name)))
    for file in selected {
      guard let pack = catalog.packs.first(where: { $0.name == file.lastPathComponent }) else {
        throw ResonaError.invalidPack
      }
      try cache.install(file, pack: pack, gpu: gpu)
    }
  }
  func remove(_ pack: ModelRegistry.Pack) throws {
    guard owner == nil else { throw ResonaError.incompatible }
    try FileManager.default.removeItem(at: cache.directory(pack))
  }
  private func folder(_ role: String) throws -> URL {
    guard let pack = try ModelRegistry.bundled().packs.first(where: { $0.role == role }),
      cache.installed(pack)
    else { throw ResonaError.missingModel }
    try ModelFactory.check(pack.bytes)
    return cache.directory(pack)
  }

  func run(
    _ snapshot: ProjectDocument, job: UUID, target: UUID?, gpu: Bool,
    preparing: @Sendable (String) -> Void = { _ in },
    progress: @Sendable (Action, Int) -> Void
  ) async throws -> ProjectDocument {
    guard owner == nil else { throw ResonaError.incompatible }
    owner = job
    defer { owner = nil }
    let required = try snapshot.requiredRoles(for: target)
    let packs = try ModelRegistry.bundled().packs.filter { required.contains($0.role) }
    guard packs.count == required.count else { throw ResonaError.missingModel }
    try cache.prepare(packs, gpu: gpu, progress: preparing)
    try Task.checkCancellation()
    for role in required.sorted() { _ = try folder(role) }
    let nodes = try snapshot.graph.plan(target: target)
    let supported: Set<Action> =
      snapshot.isDub
      ? Set(Action.allCases) : [.srt, .video, .audio, .vad, .recognize, .translate, .captions]
    guard nodes.allSatisfy({ supported.contains($0.action) }) else {
      throw ResonaError.incompatible
    }
    var result = snapshot
    let artifacts = try ArtifactStore(project: snapshot.id, gpu: gpu)
    let actions = nodes.map(\.action)
    let translate =
      actions.contains(.translate)
      && (result.cues.isEmpty || result.cues.contains { $0.translation == nil })
    if translate { _ = try folder("mt") }
    var dub: DubJob?
    var scoped: URL?
    defer {
      scoped?.stopAccessingSecurityScopedResource()
      if let dub { try? FileManager.default.removeItem(at: dub.scratch) }
    }
    if actions.contains(.separate) {
      guard let bookmark = snapshot.mediaBookmark else { throw ResonaError.invalidCue }
      var stale = false
      let url = try URL(
        resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
      if url.startAccessingSecurityScopedResource() { scoped = url }
      if result.cues.isEmpty {
        _ = try folder("vad")
        _ = try folder("asr")
      }
      if actions.contains(.diarize), result.speakers == nil { _ = try folder("speaker") }
      let separator = try folder("separation")
      let plan = try DubJob(source: url, project: snapshot.id, model: separator, gpu: gpu)
      dub = plan
      try await plan.prepare(model: separator, gpu: gpu, progress: progress)
    }
    if actions.contains(.recognize) && result.cues.isEmpty {
      let vadURL = try folder("vad")
      _ = try folder("asr")
      guard let bookmark = snapshot.mediaBookmark else { throw ResonaError.invalidCue }
      var stale = false
      let url = try URL(
        resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      let asset = AVURLAsset(url: dub?.voice ?? url)
      guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
        throw ResonaError.incompatible
      }
      let baseline = try ModelFactory.footprint()
      var voiced = Set<Int64>()
      try autoreleasepool {
        let detector = SpeechDetector(
          model: try ModelFactory.load("Silero16", at: vadURL, gpu: gpu))
        var processed = 0
        try AudioStream.chunks(asset: asset, track: track) { pcm, time in
          let speech = try artifacts.memo(
            .vad, model: vadURL, language: 0, offset: time, input: pcm.withUnsafeBytes { Data($0) }
          ) {
            try detector.containsSpeech(pcm)
          }
          if speech { voiced.insert(time) }
          processed += 1
          progress(.vad, processed)
        }
      }
      guard !voiced.isEmpty else { throw ResonaError.noSpeech }
      try await ModelFactory.recover(to: baseline)
      let asrURL = try folder("asr")
      try autoreleasepool {
        let asr = try Recognizer(at: asrURL, gpu: gpu)
        try AudioStream.chunks(asset: asset, track: track) { pcm, time in
          if voiced.contains(time) {
            let chunk: [Cue] = try artifacts.memo(
              .recognize, model: asrURL, language: snapshot.language, offset: time,
              input: pcm.withUnsafeBytes { Data($0) }
            ) {
              try asr.recognize(pcm, start: time, language: snapshot.language)
            }
            result.cues += chunk
            progress(.recognize, result.cues.count)
          }
        }
      }
      try await ModelFactory.recover(to: baseline)
    }
    guard !result.cues.isEmpty else { throw ResonaError.noSpeech }
    if let dub, actions.contains(.diarize), result.speakers == nil {
      let baseline = try ModelFactory.footprint()
      try autoreleasepool {
        let model = try ModelFactory.load("ECAPA", at: folder("speaker"), gpu: gpu)
        try VoiceIdentity.analyze(&result, source: dub.voice, model: model) {
          progress(.diarize, $0)
        }
      }
      try await ModelFactory.recover(to: baseline)
    }
    if translate {
      let baseline = try ModelFactory.footprint()
      guard snapshot.language == 50259 else { throw ResonaError.incompatible }
      try autoreleasepool {
        let mtURL = try folder("mt")
        let translator = try Translator(at: mtURL, gpu: gpu)
        for i in result.cues.indices where result.cues[i].translation == nil {
          try Task.checkCancellation()
          let cue = result.cues[i]
          let translated: String = try artifacts.memo(
            .translate, model: mtURL, language: snapshot.language, offset: cue.start,
            input: Data(cue.text.utf8)
          ) {
            try autoreleasepool { try translator.translate(cue.text) }
          }
          result.cues[i].translation = translated
          progress(.translate, i + 1)
        }
      }
      if dub != nil { try await ModelFactory.recover(to: baseline) }
    }
    if let dub, actions.contains(.mux), snapshot.speakers != nil {
      let conditioning =
        try result.requiredRoles(for: target).contains("voice") ? folder("voice") : nil
      let movie = try await dub.render(
        result, using: folder("tts"), conditioning: conditioning, gpu: gpu, artifacts: artifacts,
        progress: progress)
      result.movieName = movie.lastPathComponent
    }
    if actions.contains(.captions) { _ = try SRT.encode(result.cues) }
    result.revision += 1
    return result
  }
}
