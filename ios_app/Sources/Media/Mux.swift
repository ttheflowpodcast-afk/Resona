@preconcurrency import AVFoundation
import Foundation

enum MediaMux {
  static func write(source: URL, mix: URL, output: URL) async throws {
    let video = AVURLAsset(url: source)
    let audio = AVURLAsset(url: mix)
    guard let v = try await video.loadTracks(withMediaType: .video).first,
      let a = try await audio.loadTracks(withMediaType: .audio).first,
      let vf = try await v.load(.formatDescriptions).first,
      let af = try await a.load(.formatDescriptions).first
    else { throw ResonaError.incompatible }
    let transform = try await v.load(.preferredTransform)
    let videoReader = try AVAssetReader(asset: video)
    let audioReader = try AVAssetReader(asset: audio)
    let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
    let tracks = [
      AVAssetReaderTrackOutput(track: v, outputSettings: nil),
      AVAssetReaderTrackOutput(track: a, outputSettings: nil),
    ]
    let inputs = [
      AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: vf),
      AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: af),
    ]
    inputs[0].transform = transform
    let readers = [videoReader, audioReader]
    var complete = false
    defer {
      if !complete {
        for reader in readers where reader.status == .reading { reader.cancelReading() }
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: output)
      }
    }
    for i in 0...1 {
      tracks[i].alwaysCopiesSampleData = false
      inputs[i].expectsMediaDataInRealTime = false
      guard readers[i].canAdd(tracks[i]), writer.canAdd(inputs[i]) else {
        throw ResonaError.incompatible
      }
      readers[i].add(tracks[i])
      writer.add(inputs[i])
      guard readers[i].startReading() else { throw ResonaError.incompatible }
    }
    guard writer.startWriting() else { throw ResonaError.incompatible }
    writer.startSession(atSourceTime: .zero)
    var ended = [false, false]
    var last = ContinuousClock.now
    while !ended.allSatisfy({ $0 }) {
      try Task.checkCancellation()
      guard writer.status == .writing else { throw ResonaError.incompatible }
      var moved = false
      for i in 0...1 where !ended[i] && inputs[i].isReadyForMoreMediaData {
        try autoreleasepool {
          if let buffer = tracks[i].copyNextSampleBuffer() {
            guard inputs[i].append(buffer) else { throw ResonaError.incompatible }
          } else {
            guard readers[i].status == .completed else { throw ResonaError.incompatible }
            inputs[i].markAsFinished()
            ended[i] = true
          }
        }
        moved = true
      }
      if moved {
        last = .now
      } else {
        guard last.duration(to: .now) < .seconds(30) else { throw ResonaError.incompatible }
        try await Task.sleep(for: .milliseconds(2))
      }
    }
    await writer.finishWriting()
    guard writer.status == .completed else { throw ResonaError.incompatible }
    complete = true
  }
}
