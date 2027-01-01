import Foundation

struct ModelRegistry: Decodable, Sendable {
  struct File: Decodable, Sendable {
    let name: String
    let bytes: Int
    let sha256: String
  }
  struct Pack: Decodable, Sendable {
    let role: String
    let files: [File]
    let name: String
    let components: [String]
    let bytes: Int
    let sha256: String
  }
  let tag: String?
  let packs: [Pack]
  static func trustedBytes() throws -> Data {
    guard let url = Bundle.main.url(forResource: "models_manifest", withExtension: "json") else {
      throw ResonaError.invalidPack
    }
    return try Data(contentsOf: url)
  }
  static func bundled() throws -> Self {
    let catalog = try JSONDecoder().decode(Self.self, from: trustedBytes())
    try catalog.validate()
    return catalog
  }
  func validate() throws {
    guard !packs.isEmpty, Set(packs.map(\.role)).count == packs.count,
      Set(packs.map(\.name)).count == packs.count
    else { throw ResonaError.invalidPack }
    func validHash(_ value: String) -> Bool {
      value.count == 64 && value.allSatisfy { $0.isASCII && $0.isHexDigit }
    }
    for pack in packs {
      guard pack.name == pack.role + ".resonapack",
        !pack.role.isEmpty, pack.role.allSatisfy({ $0.isASCII && $0.isLetter }),
        validHash(pack.sha256), (1...1_900_000_000).contains(pack.bytes),
        !pack.components.isEmpty, Set(pack.components).count == pack.components.count,
        Set(pack.files.map(\.name)).count == pack.files.count
      else { throw ResonaError.invalidPack }
      var remaining = pack.bytes
      for file in pack.files {
        let parts = file.name.components(separatedBy: "/")
        guard file.bytes > 0, file.bytes <= remaining, validHash(file.sha256),
          !file.name.contains("\\"), !file.name.contains("\0"),
          parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw ResonaError.invalidPack }
        remaining -= file.bytes
      }
      guard remaining == 0,
        pack.components.allSatisfy({ name in
          !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
            && pack.files.contains { $0.name == name + ".mlpackage/Manifest.json" }
        })
      else { throw ResonaError.invalidPack }
    }
  }
}
