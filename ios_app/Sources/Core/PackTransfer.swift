import Foundation

// The trusted catalog currently contains exactly one part per model. A manifest
// selected in Files is compared byte-for-byte, never used to authorize a pack.
enum PackSelection {
  static func resolve(_ files: [URL], trusted: Data, names: Set<String>) throws -> [URL] {
    var seen = Set<String>()
    var packs = [URL]()
    for url in files {
      let name = url.lastPathComponent
      guard seen.insert(name).inserted else { throw ResonaError.invalidPack }
      if name == "models_manifest.json" {
        #if os(iOS)
          let access = url.startAccessingSecurityScopedResource()
          defer { if access { url.stopAccessingSecurityScopedResource() } }
        #endif
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize == trusted.count,
          try Data(contentsOf: url) == trusted
        else { throw ResonaError.invalidPack }
      } else {
        guard names.contains(name) else { throw ResonaError.invalidPack }
        packs.append(url)
      }
    }
    guard !packs.isEmpty else { throw ResonaError.invalidPack }
    return packs
  }
}

// Persist only an immutable numeric asset ID, strong ETag and committed offset.
// The directory name is the expected SHA-256 from the bundled manifest.
struct PackTransfer {
  // URL resource values may be cached across writes to the same path on Darwin.
  private static func currentLength(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard attributes[.type] as? FileAttributeType == .typeRegular,
      let bytes = attributes[.size] as? NSNumber
    else { throw ResonaError.invalidPack }
    return bytes.intValue
  }
  private struct Cursor: Codable {
    var asset: Int
    var offset: Int
    var etag: String?
  }
  let file: URL
  private let state: URL
  private let size: Int
  private let chunk: Int
  private var cursor: Cursor
  var offset: Int { cursor.offset }
  var validator: String? { cursor.etag }
  var complete: Bool { offset == size }
  private var upper: Int { min(offset + chunk, size) - 1 }
  var range: String { "bytes=\(offset)-\(upper)" }
  init(file: URL, asset: Int, bytes: Int, chunk: Int = 32 * 1024 * 1024) throws {
    guard asset > 0, (1...1_900_000_000).contains(bytes), (1...33_554_432).contains(chunk)
    else { throw ResonaError.invalidPack }
    self.file = file
    size = bytes
    self.chunk = chunk
    state = file.appendingPathExtension("cursor")
    cursor = Cursor(asset: asset, offset: 0)
    if let data = try? Data(contentsOf: state),
      let saved = try? JSONDecoder().decode(Cursor.self, from: data),
      saved.asset == asset, (1...bytes).contains(saved.offset),
      saved.offset == bytes || Self.strong(saved.etag) != nil,
      let length = try? Self.currentLength(file),
      length >= saved.offset
    {
      cursor = saved
      if length > offset {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(offset))
      }
    } else {
      try reset()
    }
  }
  private static func strong(_ value: String?) -> String? {
    guard let value, value.count >= 2, value.count <= 512, value.first == "\"",
      value.last == "\"",
      value.dropFirst().dropLast().utf8.allSatisfy({ $0 >= 33 && $0 <= 126 && $0 != 34 })
    else { return nil }
    return value
  }
  mutating func reset() throws {
    let fm = FileManager.default
    if fm.fileExists(atPath: state.path) { try fm.removeItem(at: state) }
    try Data().write(to: file, options: .atomic)
    cursor = Cursor(asset: cursor.asset, offset: 0)
  }
  // Returns false after a changed representation. The caller retries from zero.
  mutating func accept(_ response: URL, status: Int, contentRange: String?, etag: String?) throws
    -> Bool
  {
    guard !complete else { throw ResonaError.invalidPack }
    let length = try Self.currentLength(response)
    let tag = Self.strong(etag)
    if status == 200 {
      guard length == size else { throw ResonaError.invalidPack }
      try reset()
    } else {
      if offset > 0 && (status == 416 || (status == 206 && tag != cursor.etag)) {
        try reset()
        return false
      }
      guard status == 206, contentRange == "bytes \(offset)-\(upper)/\(size)",
        length == upper - offset + 1, tag != nil || upper + 1 == size
      else { throw ResonaError.invalidPack }
    }
    let input = try FileHandle(forReadingFrom: response)
    defer { try? input.close() }
    let output = try FileHandle(forWritingTo: file)
    defer { try? output.close() }
    try output.truncate(atOffset: UInt64(offset))
    try output.seek(toOffset: UInt64(offset))
    var remaining = length
    while remaining > 0 {
      try Task.checkCancellation()
      guard let block = try input.read(upToCount: min(remaining, 1_048_576)), !block.isEmpty
      else { throw ResonaError.invalidPack }
      try output.write(contentsOf: block)
      remaining -= block.count
    }
    try output.synchronize()
    let next = Cursor(asset: cursor.asset, offset: offset + length, etag: tag)
    try JSONEncoder().encode(next).write(to: state, options: .atomic)
    cursor = next
    return true
  }
}
