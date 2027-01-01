import Foundation
import ResonaDSP

enum SampleRate {
  static func convert(_ signal: [Float], from: UInt32, to: UInt32) throws -> [Float] {
    let supported: Set<UInt32> = [16000, 22050, 24000, 44100, 48000]
    guard supported.contains(from), supported.contains(to), (2...480000).contains(signal.count)
    else { throw ResonaError.incompatible }
    let n = (signal.count * Int(to) + Int(from) / 2) / Int(from)
    guard n <= 480000 else { throw ResonaError.tooLong }
    var out = Array(repeating: Float.zero, count: n)
    guard resona_resample(signal, signal.count, from, &out, n, to) == 0 else {
      throw ResonaError.incompatible
    }
    return out
  }
}
