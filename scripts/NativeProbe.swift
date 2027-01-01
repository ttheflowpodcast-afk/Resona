import CoreML
import CryptoKit
import Foundation

// Isolated component smoke tests. No media, reference output or model is sent off host.
@main
enum NativeProbe {
  struct Entry: Decodable {
    let referenceSHA256: String
  }
  struct Index: Decodable {
    let entries: [String: Entry]
  }
  struct Item: Decodable {
    let bytes: Int
    let sha256: String
    let dtype: Int?
    let shape: [Int]?
  }
  struct Reference: Decodable {
    let inputs: [String: Item]
    let outputs: [String: Item]
    let package: [String: Item]
    let firstRawToken: Int?
  }
  struct Result: Encodable {
    let component: String
    let output: String
    let maximumAbsoluteError: Double
    let relativeL2: Double
    let rawToken: Int?
    let passed: Bool
  }
  struct Report: Encodable {
    let os: String
    let allowGPU: Bool
    let comparisons: [Result]
  }
  enum Failure: Error { case invalid, drift }
  static func verified(_ url: URL, _ digest: String, bytes: Int? = nil) throws -> Data {
    let data = try Data(contentsOf: url, options: .mappedIfSafe)
    guard bytes == nil || bytes == data.count,
      SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == digest
    else { throw Failure.invalid }
    return data
  }
  static func predict(_ component: String, entry: Entry, allowGPU: Bool) throws -> [Result] {
    let base = URL(fileURLWithPath: ".private/probes").appendingPathComponent(component)
    let reference = try JSONDecoder().decode(
      Reference.self,
      from:
        verified(base.appendingPathComponent("reference.json"), entry.referenceSHA256))
    let package = URL(fileURLWithPath: ".private/converted").appendingPathComponent(
      component + ".mlpackage")
    for (name, item) in reference.package {
      _ = try verified(package.appendingPathComponent(name), item.sha256, bytes: item.bytes)
    }
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: folder) }
    let compiled = try MLModel.compileModel(at: package)
    try fm.moveItem(at: compiled, to: folder.appendingPathComponent(component + ".mlmodelc"))
    let model = try ModelFactory.load(component, at: folder, gpu: allowGPU)
    var features = [String: MLFeatureValue]()
    for (name, item) in reference.inputs {
      guard let shape = item.shape, item.dtype == 65568 || item.dtype == 131104 else {
        throw Failure.invalid
      }
      let a = try MLMultiArray(
        shape: shape.map { NSNumber(value: $0) }, dataType: item.dtype == 65568 ? .float32 : .int32)
      let bytes = try verified(
        base.appendingPathComponent(name + ".raw"), item.sha256, bytes: item.bytes)
      guard bytes.count == a.count * 4 else { throw Failure.invalid }
      var step = 1
      for i in shape.indices.reversed() {
        guard shape[i] == 1 || a.strides[i].intValue == step else { throw Failure.invalid }
        step *= shape[i]
      }
      bytes.copyBytes(to: a.dataPointer.assumingMemoryBound(to: UInt8.self), count: bytes.count)
      features[name] = MLFeatureValue(multiArray: a)
    }
    let output = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: features))
    var results = [Result]()
    for name in reference.outputs.keys.sorted() {
      guard let item = reference.outputs[name],
        let a = output.featureValue(for: name)?.multiArrayValue,
        a.shape.map({ $0.intValue }) == item.shape, a.dataType == .float32,
        a.count * 4 == item.bytes
      else { throw Failure.invalid }
      let bytes = try verified(
        base.appendingPathComponent(name + ".raw"), item.sha256, bytes: item.bytes)
      var error = 0.0
      var energy = 0.0
      var maximum = 0.0
      var best = -Double.infinity
      var top = 0
      try bytes.withUnsafeBytes { (ptr: UnsafeRawBufferPointer) in
        for i in 0..<a.count {
          let expected = Double(ptr.loadUnaligned(fromByteOffset: i * 4, as: Float.self))
          let value = a[i].doubleValue
          guard expected.isFinite && value.isFinite else { throw Failure.invalid }
          if value > best {
            best = value
            top = i
          }
          let delta = value - expected
          maximum = max(maximum, abs(delta))
          error += delta * delta
          energy += expected * expected
        }
      }
      let relative = sqrt(error / max(energy, 1e-12))
      let token = name == "logits" ? top : nil
      let passed = (relative <= 0.05 || maximum <= 0.001) && token == reference.firstRawToken
      results.append(
        .init(
          component: component, output: name, maximumAbsoluteError: maximum, relativeL2: relative,
          rawToken: token, passed: passed))
    }
    return results
  }

  static func main() throws {
    let index = try JSONDecoder().decode(
      Index.self, from: Data(contentsOf: URL(fileURLWithPath: "docs/evidence/references.json")))
    let individual = CommandLine.arguments.contains("--single")
    guard index.entries.count == (individual ? 1 : 12) else { throw Failure.invalid }
    let gpu = CommandLine.arguments.contains("--allow-gpu")
    var results = [Result]()
    for key in index.entries.keys.sorted() {
      guard let item = index.entries[key] else { throw Failure.invalid }
      results += try autoreleasepool { try predict(key, entry: item, allowGPU: gpu) }
    }
    let report = Report(
      os: ProcessInfo.processInfo.operatingSystemVersionString, allowGPU: gpu, comparisons: results)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let destination =
      individual
      ? ".build/single.json" : (gpu ? ".build/native-gpu.json" : ".build/native-strict.json")
    try encoder.encode(report).write(
      to: URL(fileURLWithPath: destination),
      options: .atomic)
    guard !results.isEmpty, results.allSatisfy(\.passed) else { throw Failure.drift }
  }
}
