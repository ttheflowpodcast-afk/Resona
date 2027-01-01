@preconcurrency import AVFoundation
import Foundation

enum AudioStream {
  // Single-channel Float32 PCM. Synchronous read loop runs on the inference actor.
  static func chunks(asset: AVAsset, track: AVAssetTrack, consume: ([Float], Int64) throws -> Void)
    throws
  {
    let reader = try AVAssetReader(asset: asset)
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw ResonaError.incompatible }
    reader.add(output)
    guard reader.startReading() else { throw ResonaError.incompatible }
    defer { reader.cancelReading() }
    var pending = [Float]()
    let size = 160000
    var first: Int64 = 0
    while true {
      try Task.checkCancellation()
      let more = try autoreleasepool { () throws -> Bool in
        guard let sample = output.copyNextSampleBuffer() else { return false }
        guard let block = CMSampleBufferGetDataBuffer(sample) else {
          throw ResonaError.incompatible
        }
        let bytes = CMBlockBufferGetDataLength(block)
        guard bytes > 0, bytes % 4 == 0, bytes <= 4 * 480000 else { throw ResonaError.incompatible }
        let pts = CMTimeConvertScale(
          CMSampleBufferGetPresentationTimeStamp(sample), timescale: 16000,
          method: .roundHalfAwayFromZero)
        guard pts.isNumeric, abs(Double(pts.value)) < 1e12 else { throw ResonaError.invalidTime }
        if pending.isEmpty { first = pts.value }
        if abs(first + Int64(pending.count) - pts.value) > 1 {
          if pending.count > 1 { try consume(pending, max(0, first) / 16) }
          pending.removeAll(keepingCapacity: true)
          first = pts.value
        }
        var values = [Float](repeating: 0, count: bytes / 4)
        let status = values.withUnsafeMutableBytes { buf in
          CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: bytes, destination: buf.baseAddress!)
        }
        guard status == kCMBlockBufferNoErr else { throw ResonaError.incompatible }
        pending.append(contentsOf: values)
        while pending.count >= size {
          try consume(Array(pending.prefix(size)), max(0, first) / 16)
          first += Int64(size)
          pending.removeFirst(size)
        }
        return true
      }
      if !more { break }
    }
    guard reader.status == .completed else { throw ResonaError.incompatible }
    if pending.count > 1 { try consume(pending, max(0, first) / 16) }
  }
}
