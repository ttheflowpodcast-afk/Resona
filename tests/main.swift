import Foundation
import ResonaDSP

func check(_ value: Bool, _ label: String) {
  precondition(value, label)
  print("PASS", label)
}
let data = Data(
  "\u{feff}1\r\n00:00:01,005 --> 00:00:03,020\r\nمرحبًا 123\r\nHello\r\n\r\n2\r\n01:00:00,000 --> 01:00:02,000\r\nنعم نعم"
    .utf8)
let cues = try SRT.decode(data)
let copy = try SRT.decode(SRT.encode(cues))
check(
  copy.map(\.text) == ["مرحبًا 123\nHello", "نعم نعم"] && copy[1].start == 3_600_000
    && copy[0].start == 1005, "Arabic / English SRT roundtrip")
check(
  (try? SRT.decode(Data("00:00:02,001 --> 00:00:02,000\nerror".utf8))) == nil,
  "reject reversed time")
check((try? SRT.decode(Data([0xff]))) == nil, "reject non UTF-8")
check(
  MemoryGate.admits(
    footprint: 560_000_000, available: 5_400_000_000, persistent: 4_000_000_000, transient: 0),
  "memory boundary")
check(
  !MemoryGate.admits(
    footprint: 560_000_000, available: 5_399_999_999, persistent: 4_000_000_000, transient: 0),
  "reserve")
check(
  !MemoryGate.admits(footprint: 1, available: .max, persistent: .max, transient: .max), "overflow")
let a: [Float] = [0, 0, 0]
let b: [Float] = [1, 1, 1]
var out = a
let result = resona_overlap(a, b, &out, 3)
check(result == 0 && out == [0, 0.5, 1], "Swift to Rust overlap")
let tone = (0..<16000).map { sin(2 * Float.pi * 220 * Float($0) / 16000) }
var stretched = [Float](repeating: 0, count: 17600)
let status = resona_wsola(tone, 16000, &stretched, 17600, nil, nil)
let crosses = zip(stretched, stretched.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
check(status == 0 && abs(crosses - 242) < 4, "Swift to Rust WSOLA pitch")
if let file = CommandLine.arguments.dropFirst().first {
  let vocab = try JSONDecoder().decode(
    MarianVocabulary.self, from: Data(contentsOf: URL(fileURLWithPath: file)))
  check(
    try vocab.encode("I did not buy three tickets.") == [4, 24, 405, 66, 6550, 628, 22456, 2, 0],
    "Marian source token parity")
  check(
    try vocab.decode([101, 35922, 2126, 31712, 0]) == "لم أشتري ثلاث تذاكر",
    "Marian Arabic decoding parity")
}
for template in [WorkflowGraph.Template.translateSRT, .subtitle, .dub] {
  let g = WorkflowGraph(template)
  check(try g.plan().count == g.nodes.count, "valid template " + template.rawValue)
  if template == .dub {
    check(
      try !g.plan(target: g.nodes.last!.id).contains { $0.action == .synthesize },
      "branch isolation")
  }
}
var graph = WorkflowGraph(.translateSRT)
graph.nodes[1].inputs = [Link(source: graph.nodes[1].id)]
check((try? graph.plan()) == nil, "reject graph cycle")
graph.nodes[1].inputs = [Link(source: graph.nodes[2].id)]
check((try? graph.plan()) == nil, "reject incompatible ports")
var doc = ProjectDocument(name: "fixture", graph: WorkflowGraph(.translateSRT), cues: cues)
var changed = cues[0]
changed.translation = "اختبار"
doc.edit(changed)
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try doc.save(in: folder)
var reopened = try JSONDecoder().decode(
  ProjectDocument.self,
  from: Data(contentsOf: folder.appendingPathComponent(doc.id.uuidString + ".json")))
reopened.undo()
check(reopened.cues[0].translation == nil, "undo after relaunch")
reopened.undo(redo: true)
check(reopened.cues[0].translation == "اختبار", "redo after relaunch")
try FileManager.default.removeItem(at: folder)
for format in Interchange.Format.allCases {
  let original = WorkflowGraph(.dub)
  let data = try Interchange.export(original, as: format)
  let restored = try Interchange.read(data)
  check(try Interchange.export(restored, as: format) == data, "ComfyUI roundtrip \(format)")
}
for payload in [
  #"{"1":{"class_type":"Resona.srt","inputs":{"path":"/private/secret"}}}"#,
  #"{"1":{"class_type":"Python","inputs":{}}}"#,
  #"{"1":{"class_type":"Resona.srt","inputs":{},"allowGPU":true}}"#,
  #"{"1":{"class_type":"Resona.translate","inputs":{"in_0":["1",0]}}}"#,
] {
  check((try? Interchange.read(Data(payload.utf8))) == nil, "reject unsafe graph")
}
let phones = try ArabicPhones("الْقِطَارُ مُتَأَخِّرٌ")
check(
  phones.ids == [
    1, 38, 41, 20, 24, 42, 29, 48, 25, 43, 3, 22, 43, 28, 41, 38, 41, 31, 31, 42, 25, 2,
  ], "Arabic model phoneme IDs")
check(
  phones.stress == [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0],
  "Arabic stress parity")
var pronounced = Cue(start: 0, end: 1800, text: "القطار متأخر")
pronounced.pronunciation = "الْقِطَارُ مُتَأَخِّرٌ"
check(
  try ArabicPhones.checkedHint(pronounced) == pronounced.pronunciation,
  "pronunciation separate from captions")
pronounced.pronunciation = "القطار سريع"
check((try? ArabicPhones.checkedHint(pronounced)) == nil, "reject changed meaning in pronunciation")
check(
  (try? ArabicPhones("Test ١٢")) == nil, "reject unsupported input without silently omitting words")
let excitation = DubAudio.excitation(count: 1024, seed: 42)
check(excitation == DubAudio.excitation(count: 1024, seed: 42), "repeatable excitation")
let sound = try DubAudio.render(
  pitch: [150, 160, 170, 180], harmonic: Array(repeating: 0, count: 392),
  noise: Array(repeating: 0, count: 144), excitation: excitation)
check(sound.count == 1024 && sound.allSatisfy(\.isFinite), "Swift to Rust waveform")
check(try DubAudio.fit(sound, slot: 900).count == 900, "fit to speech slot")
check((try? DubAudio.fit(sound, slot: 740)) == nil, "refuse excessive stretch")
var mix = DialogueMixer()
let lines = [
  DialogueMixer.Line(start: 100, samples: sound), DialogueMixer.Line(start: 400, samples: sound),
]
let bg = [Float](repeating: 0.05, count: 1800)
let combined = try mix.mix(start: 0, background: bg, lines: lines)
mix = DialogueMixer()
let firstChunk = try mix.mix(start: 0, background: Array(bg.prefix(638)), lines: lines)
let secondChunk = try mix.mix(start: 638, background: Array(bg.dropFirst(638)), lines: lines)
check(combined == firstChunk + secondChunk, "overlap mix invariant across chunk boundary")
check(
  combined.allSatisfy { abs($0) < 1 } && combined[0] == 0.05, "peak protection and initial silence")
var tracker = SpeakerTracker()
let ax: [Float] = [1] + Array(repeating: 0, count: 191)
let bx: [Float] = [0, 1] + Array(repeating: 0, count: 190)
let aID = try tracker.identify(ax).id
let bID = try tracker.identify(bx).id
check(
  try tracker.identify(ax).id == aID && aID != bID,
  "speaker A B A continuity on controlled embeddings")
var voiceDoc = ProjectDocument(
  name: "Synthetic", graph: WorkflowGraph(.dub),
  cues: [
    Cue(start: 0, end: 3500, text: "نعم", speaker: aID),
    Cue(start: 4000, end: 8000, text: "لا", speaker: bID),
  ])
voiceDoc.speakers = [Speaker(id: aID, label: "A"), Speaker(id: bID, label: "B")]
check((try? voiceDoc.verifiedSpeakers()) == nil, "no implicit generic voice")
try voiceDoc.updateVoice(id: aID, choice: .generic)
check(
  (try? voiceDoc.updateVoice(id: bID, choice: .authorized, reference: voiceDoc.cues[0].id)) == nil,
  "no cross-speaker reference")
try voiceDoc.updateVoice(id: bID, choice: .authorized, reference: voiceDoc.cues[1].id)
check(try voiceDoc.verifiedSpeakers()[bID]?.choice == .authorized, "explicit per-speaker consent")
voiceDoc.cues[0].end = 6000
check((try? voiceDoc.verifiedSpeakers()) == nil, "reject overlapping reference")
try voiceDoc.updateVoice(id: bID, choice: .excluded)
check(try voiceDoc.verifiedSpeakers()[bID]?.reference == nil, "withdraw consent clears reference")
let downsampled = try SampleRate.convert(tone, from: 16000, to: 22050)
let back = try SampleRate.convert(downsampled, from: 22050, to: 16000)
check(back.count == 16000 && downsampled.count == 22050, "voice sample positions round trip")
let errorMax = (50..<15950).map { abs(back[$0] - tone[$0]) }.max()!
check(errorMax < 0.001, "sinc resampling 220 Hz passband")
let aliasInput = (0..<44100).map { sin(2 * Float.pi * 12000 * Float($0) / 44100) }
let aliasOutput = try SampleRate.convert(aliasInput, from: 44100, to: 16000)
check(
  aliasOutput.dropFirst(50).dropLast(50).allSatisfy { abs($0) < 0.01 }, "reject above-Nyquist tone")
