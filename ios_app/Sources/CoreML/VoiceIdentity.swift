@preconcurrency import AVFoundation
import CoreML
import Foundation
import ResonaDSP

struct SpeakerAudio {
  let file: AVAudioFile
  init(_ url: URL) throws {
    file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    guard file.processingFormat.channelCount == 2, file.processingFormat.sampleRate == 44100 else {
      throw ResonaError.incompatible
    }
  }
  // Speaker tracking and cloning use distinct reads. No reference survives this job.
  func samples(_ cue: Cue, reference: Bool) throws -> [Float] {
    guard cue.start >= 0, cue.end > cue.start, cue.end < 3_600_000_000_000 else {
      throw ResonaError.invalidTime
    }
    let n = Int(min(3000, cue.end - cue.start) * 441 / 10)
    guard n >= 2, !reference || n == 132300 else { throw ResonaError.unauthorized }
    let start = (cue.start + cue.end) * 441 / 20 - Int64(n / 2)
    guard start >= 0, start < file.length,
      let buffer = AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(n)),
      let pcm = buffer.floatChannelData
    else { throw ResonaError.incompatible }
    file.framePosition = start
    try file.read(into: buffer, frameCount: AVAudioFrameCount(n))
    let count = Int(buffer.frameLength)
    guard count > 1, !reference || count == n else { throw ResonaError.unauthorized }
    var mono = [Float](repeating: 0, count: 132300)
    var energy: Double = 0
    var clipped = 0
    for i in 0..<count {
      let s = (pcm[0][i] + pcm[1][i]) * 0.5
      if abs(s) > 0.995 { clipped += 1 }
      mono[i] = s
      energy += Double(s * s)
    }
    if reference && (energy / Double(count) < 0.0001 || clipped > count / 1000) {
      throw ResonaError.unauthorized
    }
    if count < mono.count { for i in count..<mono.count { mono[i] = mono[i % count] } }
    return mono
  }
}

struct VoiceIdentity {
  static func analyze(
    _ document: inout ProjectDocument, source: URL, model: MLModel, progress: (Int) -> Void
  ) throws {
    let audio = try SpeakerAudio(source)
    var tracker = SpeakerTracker()
    var speakers = [Speaker]()
    for i in document.cues.indices {
      try Task.checkCancellation()
      try autoreleasepool {
        let cue = document.cues[i]
        let samples = try SampleRate.convert(
          audio.samples(cue, reference: false), from: 44100, to: 16000)
        var features = [Float](repeating: 0, count: 301 * 80)
        guard resona_speaker(samples, samples.count, &features, 301 * 80) == 0 else {
          throw ResonaError.incompatible
        }
        let embedding = try model.run(
          ["features": .floats(features, [1, 301, 80])], output: "embedding"
        ).flatten([1, 1, 192])
        let match = try tracker.identify(embedding)
        if !speakers.contains(where: { $0.id == match.id }) {
          speakers.append(Speaker(id: match.id, label: String(speakers.count + 1)))
        }
        document.cues[i].speaker = match.id
        document.cues[i].uncertain = match.uncertain || cue.end - cue.start < 1000
        progress(i + 1)
      }
    }
    document.speakers = speakers
  }

  let reference: MLModel
  let flow: MLModel
  let vocoder: MLModel
  init(folder: URL, gpu: Bool) throws {
    reference = try ModelFactory.load("ToneReference", at: folder, gpu: gpu)
    flow = try ModelFactory.load("ToneFlow", at: folder, gpu: gpu)
    vocoder = try ModelFactory.load("ToneVocoder", at: folder, gpu: gpu)
  }
  private func conditioning(_ wave: [Float]) throws -> [Float] {
    guard wave.count >= 640 else { throw ResonaError.noSpeech }
    var clipped = Array(wave.prefix(65536))
    while clipped.count < 65536 { clipped += wave.prefix(65536 - clipped.count) }
    var spec = [Float](repeating: 0, count: 256 * 513)
    guard resona_tone_spectrum(clipped, 65536, &spec, 256 * 513) == 0 else {
      throw ResonaError.incompatible
    }
    return try reference.run(["reference": .floats(spec, [1, 256, 513])], output: "conditioning")
      .flatten([1, 256])
  }
  func authorizedTarget(speaker: Speaker, document: ProjectDocument, audio: SpeakerAudio) throws
    -> [Float]
  {
    guard speaker.choice == .authorized,
      let cue = document.cues.first(where: { $0.id == speaker.reference }),
      cue.speaker == speaker.id, document.cleanReference(cue)
    else { throw ResonaError.unauthorized }
    let source = try audio.samples(cue, reference: true)
    return try conditioning(SampleRate.convert(source, from: 44100, to: 22050))
  }
  func convert(_ samples: [Float], to target: [Float]) throws -> [Float] {
    let wave = try SampleRate.convert(samples, from: 24000, to: 22050)
    let source = try conditioning(wave)
    var out = [Float](repeating: 0, count: wave.count)
    let width = 32768
    let overlap = 4096
    var start = 0
    while start < wave.count {
      try Task.checkCancellation()
      let count = min(width, wave.count - start)
      try autoreleasepool {
        var input = Array(wave[start..<(start + count)])
        input += Array(repeating: 0, count: width - count)
        var spectrum = [Float](repeating: 0, count: 513 * 128)
        guard resona_tone_spectrum(input, width, &spectrum, 513 * 128) == 0 else {
          throw ResonaError.incompatible
        }
        let latent = try flow.run(
          [
            "spectrum": .floats(spectrum, [1, 513, 128]), "source": .floats(source, [1, 256, 1]),
            "target": .floats(target, [1, 256, 1]),
            "noise": .floats(Array(repeating: 0, count: 192 * 128), [1, 192, 128]),
          ], output: "latent")
        let audio = try vocoder.run(["latent": latent], output: "audio").flatten([1, 1, 32768])
        for i in 0..<count {
          let t = start == 0 ? 1 : min(1, Float(i) / Float(overlap - 1))
          out[start + i] = out[start + i] * (1 - t) + audio[i] * t
        }
      }
      if start + count == wave.count { break }
      start += width - overlap
    }
    let converted = try SampleRate.convert(out, from: 22050, to: 24000)
    guard abs(converted.count - samples.count) <= 1 else { throw ResonaError.invalidTime }
    return Array((converted + [0]).prefix(samples.count))
  }
}
