@preconcurrency import AVFoundation
import CoreML
import Foundation
import ResonaDSP

// Interleaved float stereo, timestamped in output sample units.
enum StereoStream {
  static func read(
    asset: AVAsset, track: AVAssetTrack, rate: Int32, block: Int,
    consume: ([Float], Int64) throws -> Void
  ) throws {
    let reader = try AVAssetReader(asset: asset)
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2,
      AVLinearPCMBitDepthKey: 32, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw ResonaError.incompatible }
    reader.add(output)
    guard reader.startReading() else { throw ResonaError.incompatible }
    defer { reader.cancelReading() }
    var next: Int64 = 0
    var pending = [Float]()
    pending.reserveCapacity(block * 2)
    func append(_ samples: ArraySlice<Float>) throws {
      var remaining = samples
      while !remaining.isEmpty {
        try Task.checkCancellation()
        let take = min(block * 2 - pending.count, remaining.count)
        pending.append(contentsOf: remaining.prefix(take))
        remaining = remaining.dropFirst(take)
        if pending.count == block * 2 {
          try consume(pending, next)
          next += Int64(block)
          pending.removeAll(keepingCapacity: true)
        }
      }
    }
    while true {
      let hasData = try autoreleasepool { () throws -> Bool in
        guard let sample = output.copyNextSampleBuffer() else { return false }
        guard let data = CMSampleBufferGetDataBuffer(sample) else { throw ResonaError.incompatible }
        let size = CMBlockBufferGetDataLength(data)
        guard size > 0, size % 8 == 0, size <= 4_000_000 else { throw ResonaError.incompatible }
        let pts = CMTimeConvertScale(
          CMSampleBufferGetPresentationTimeStamp(sample), timescale: rate,
          method: .roundHalfAwayFromZero)
        guard pts.isNumeric, abs(Double(pts.value)) < 1e12 else { throw ResonaError.invalidTime }
        var gap = pts.value - next - Int64(pending.count / 2)
        if gap > 1 {
          guard gap <= Int64(rate) * 36000 else { throw ResonaError.invalidTime }
          let zeros = Array(repeating: Float.zero, count: block * 2)
          while gap > 0 {
            let n = min(Int(gap), block)
            try append(zeros.prefix(2 * n))
            gap -= Int64(n)
          }
        }
        var x = [Float](repeating: 0, count: size / 4)
        let result = x.withUnsafeMutableBytes {
          CMBlockBufferCopyDataBytes(
            data, atOffset: 0, dataLength: size, destination: $0.baseAddress!)
        }
        guard result == kCMBlockBufferNoErr else { throw ResonaError.incompatible }
        try append(x.dropFirst(gap < -1 ? min(x.count, Int(-gap) * 2) : 0))
        return true
      }
      if !hasData { break }
    }
    guard reader.status == .completed else { throw ResonaError.incompatible }
    if !pending.isEmpty { try consume(pending, next) }
  }

  static func sink(url: URL, rate: Int, lossless: Bool) throws -> AVAudioFile {
    var settings: [String: Any] = [
      AVFormatIDKey: lossless ? kAudioFormatAppleLossless : kAudioFormatMPEG4AAC,
      AVNumberOfChannelsKey: 2, AVSampleRateKey: rate,
    ]
    if lossless {
      settings[AVEncoderBitDepthHintKey] = 24
    } else {
      settings[AVEncoderBitRateKey] = 128000
    }
    return try AVAudioFile(
      forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
  }
  static func write(_ channels: [[Float]], to file: AVAudioFile) throws {
    guard channels.count == 2, channels[0].count == channels[1].count, !channels[0].isEmpty,
      let pcm = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(channels[0].count)),
      let ptr = pcm.floatChannelData
    else { throw ResonaError.incompatible }
    pcm.frameLength = pcm.frameCapacity
    for i in 0..<2 {
      channels[i].withUnsafeBufferPointer { ptr[i].update(from: $0.baseAddress!, count: $0.count) }
    }
    try file.write(from: pcm)
  }
}

struct DialogueSeparator {
  let model: MLModel
  func window(_ wave: [Float]) throws -> [Float] {
    let n = 4 * 2048 * 64
    var magnitude = [Float](repeating: 0, count: n)
    guard resona_demucs_analysis(wave, wave.count, &magnitude, n) == 0 else {
      throw ResonaError.incompatible
    }
    let output = try model.predictArrays(
      ["wave": .floats(wave, [1, 2, 65536]), "magnitude": .floats(magnitude, [1, 4, 2048, 64])],
      ["spectrum": [1, 4, 2048, 64], "timeBranch": [1, 2, 65536]])
    var voice = [Float](repeating: 0, count: 131072)
    guard let z = output["spectrum"], let x = output["timeBranch"],
      resona_demucs_inverse(z, z.count, x, x.count, &voice, 131072) == 0
    else { throw ResonaError.incompatible }
    return voice
  }
  func separate(
    asset: AVAsset, track: AVAssetTrack, voice: URL, background: URL, progress: (Int) -> Void
  ) throws {
    let vocal = try StereoStream.sink(url: voice, rate: 44100, lossless: true)
    let bed = try StereoStream.sink(url: background, rate: 44100, lossless: true)
    defer {
      vocal.close()
      bed.close()
    }
    let hop = 57344
    let overlap = 8192
    var buffer = [Float]()
    var last = [[Float]]()
    var blocks = 0
    func output(_ length: Int) throws {
      try autoreleasepool {
        var wave = [Float](repeating: 0, count: 131072)
        for j in 0..<min(buffer.count / 2, 65536) {
          wave[j] = buffer[2 * j]
          wave[j + 65536] = buffer[2 * j + 1]
        }
        let modelVoice = try window(wave)
        var speech = [[Float]]()
        var residual = [[Float]]()
        var tail = [[Float]]()
        for channel in 0..<2 {
          let offset = channel * 65536
          var values = Array(modelVoice[offset..<offset + length])
          if !last.isEmpty {
            for i in 0..<min(overlap, length) {
              let t = Float(i) / Float(overlap - 1)
              values[i] = last[channel][i] * (1 - t) + values[i] * t
            }
          }
          speech.append(values)
          residual.append(values.indices.map { wave[offset + $0] - values[$0] })
          tail.append(Array(modelVoice[offset + hop..<offset + 65536]))
        }
        try StereoStream.write(speech, to: vocal)
        try StereoStream.write(residual, to: bed)
        last = tail
        buffer.removeFirst(length * 2)
        blocks += 1
        progress(blocks)
      }
    }
    try StereoStream.read(asset: asset, track: track, rate: 44100, block: hop) { samples, _ in
      buffer += samples
      while buffer.count >= 131072 { try output(hop) }
    }
    if !buffer.isEmpty { try output(buffer.count / 2) }
  }
}
