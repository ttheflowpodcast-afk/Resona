import CoreML
import CryptoKit
import Darwin
import Foundation
import os

extension ModelFactory {
  static func footprint() throws -> UInt64 {
    var info = task_vm_info_data_t()
    let count = MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride
    var size = mach_msg_type_number_t(count)
    let status = withUnsafeMutablePointer(to: &info) { p in
      p.withMemoryRebound(to: integer_t.self, capacity: count) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
      }
    }
    guard status == KERN_SUCCESS, info.phys_footprint > 0 else { throw ResonaError.lowMemory }
    return info.phys_footprint
  }
  static func recover(to baseline: UInt64) async throws {
    var stable = 0
    for _ in 0..<50 {
      try await Task.sleep(for: .milliseconds(100))
      let current = try footprint()
      if current <= baseline || current - baseline <= 134_217_728 {
        stable += 1
      } else {
        stable = 0
      }
      if stable >= 3 { return }
    }
    throw ResonaError.lowMemory
  }
  static func check(_ bytes: Int) throws {
    let current = try footprint()
    guard bytes > 0, bytes <= 1_900_000_000,
      MemoryGate.admits(
        footprint: current, available: UInt64(os_proc_available_memory()),
        persistent: UInt64(bytes) * 3, transient: 1_600_000_000)
    else { throw ResonaError.lowMemory }
  }

}

extension SHA256 {
  fileprivate mutating func hex() -> String {
    finalize().map { String(format: "%02x", $0) }.joined()
  }
}

// Serialized with inference. Only the bundled file table determines extraction paths.
struct ModelDownloadAndSingleCacheManager {
  let manager = FileManager.default
  let root = URL.applicationSupportDirectory.appendingPathComponent("Models", isDirectory: true)
  func directory(_ pack: ModelRegistry.Pack) -> URL {
    root.appendingPathComponent(pack.sha256, isDirectory: true)
  }
  func installed(_ pack: ModelRegistry.Pack) -> Bool {
    let folder = directory(pack)
    return (try? Data(contentsOf: folder.appendingPathComponent("verified")))
      == Data(pack.sha256.utf8)
      && pack.files.filter { !$0.name.contains(".mlpackage/") }.allSatisfy {
        (try? folder.appendingPathComponent($0.name).resourceValues(forKeys: [.fileSizeKey])
          .fileSize) == $0.bytes
      }
      && pack.components.allSatisfy {
        manager.fileExists(atPath: folder.appendingPathComponent($0 + ".mlmodelc").path)
      }
  }
  func install(_ source: URL, pack: ModelRegistry.Pack, gpu: Bool) throws {
    let access = source.startAccessingSecurityScopedResource()
    defer { if access { source.stopAccessingSecurityScopedResource() } }
    var base = root
    try manager.createDirectory(at: base, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try base.setResourceValues(values)
    let final = directory(pack)
    try ModelFactory.check(pack.bytes)
    let staging = base.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try manager.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: staging) }
    let sourceInfo = try source.resourceValues(forKeys: [
      .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
    ])
    guard sourceInfo.fileSize == pack.bytes, sourceInfo.isRegularFile == true,
      sourceInfo.isSymbolicLink != true,
      let free = try base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        .volumeAvailableCapacityForImportantUsage,
      free > Int64(pack.bytes) * 4
    else { throw ResonaError.invalidPack }
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    var whole = SHA256()
    for file in pack.files {
      guard !file.name.hasPrefix("/"), !file.name.contains(".."), file.bytes > 0 else {
        throw ResonaError.invalidPack
      }
      let target = staging.appendingPathComponent(file.name)
      try manager.createDirectory(
        at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      guard manager.createFile(atPath: target.path, contents: nil) else {
        throw ResonaError.invalidPack
      }
      let output = try FileHandle(forWritingTo: target)
      defer { try? output.close() }
      var hash = SHA256()
      var remaining = file.bytes
      while remaining > 0 {
        try Task.checkCancellation()
        guard let data = try input.read(upToCount: min(remaining, 1_048_576)), !data.isEmpty else {
          throw ResonaError.invalidPack
        }
        remaining -= data.count
        whole.update(data: data)
        hash.update(data: data)
        try output.write(contentsOf: data)
      }
      guard hash.hex() == file.sha256 else { throw ResonaError.invalidPack }
    }
    guard try input.read(upToCount: 1)?.isEmpty != false, whole.hex() == pack.sha256 else {
      throw ResonaError.invalidPack
    }
    if installed(pack) { return }
    for name in pack.components {
      let package = staging.appendingPathComponent(name + ".mlpackage")
      let compiled = try MLModel.compileModel(at: package)
      try manager.moveItem(at: compiled, to: staging.appendingPathComponent(name + ".mlmodelc"))
      try manager.removeItem(at: package)
    }
    if manager.fileExists(atPath: final.path) { try manager.removeItem(at: final) }
    try manager.moveItem(at: staging, to: final)
    do {
      for name in pack.components {
        try autoreleasepool { _ = try ModelFactory.load(name, at: final, gpu: gpu) }
      }
      try Data(pack.sha256.utf8).write(
        to: final.appendingPathComponent("verified"), options: .atomic)
    } catch {
      try? manager.removeItem(at: final)
      throw error
    }
  }
}
