import CryptoKit
import Foundation

struct ArtifactStore {
  private let root: URL
  private let policy: String
  init(project: UUID, gpu: Bool) throws {
    var directory = URL.applicationSupportDirectory.appendingPathComponent(
      "Intermediates/" + project.uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try directory.setResourceValues(values)
    root = directory
    policy = gpu ? "allowGPU" : "cpuAndNeuralEngine"
  }
  private func hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  private struct Envelope: Codable {
    let key: String
    let payload: Data
    let digest: String
  }
  func memo<T: Codable>(
    _ kind: Action, model: URL, language: Int32, offset: Int64, input: Data, compute: () throws -> T
  ) throws -> T {
    try Task.checkCancellation()
    let key = hex(
      try JSONEncoder().encode([
        "v1", kind.rawValue, model.lastPathComponent, policy, String(language), String(offset),
        hex(input),
      ]))
    let url = root.appendingPathComponent(key)
    let decoder = JSONDecoder()
    if let raw = try? Data(contentsOf: url),
      let prior = try? decoder.decode(Envelope.self, from: raw),
      prior.key == key, prior.digest == hex(prior.payload),
      let restored = try? decoder.decode(T.self, from: prior.payload)
    {
      return restored
    }
    let output = try compute()
    let data = try JSONEncoder().encode(output)
    let entry = Envelope(key: key, payload: data, digest: hex(data))
    try Task.checkCancellation()
    try JSONEncoder().encode(entry).write(to: url, options: [.atomic, .completeFileProtection])
    return output
  }
}
