import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// Public release, pinned to the bundled tag and catalog. No GitHub credentials.
private final class ReleaseRedirects: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    guard let url = request.url, url.scheme == "https", let host = url.host,
      host.hasSuffix(".githubusercontent.com") || host == "api.github.com",
      url.user == nil, url.password == nil
    else {
      completionHandler(nil)
      return
    }
    var safe = request
    if host != "api.github.com" { safe.setValue(nil, forHTTPHeaderField: "Authorization") }
    if let original = task.originalRequest {
      for header in ["Range", "If-Range", "Accept-Encoding"] {
        safe.setValue(original.value(forHTTPHeaderField: header), forHTTPHeaderField: header)
      }
    }
    completionHandler(safe)
  }
}

actor GitHubRelease {
  private static let shared = GitHubRelease()
  private var downloading = false
  static func install(
    role: String, gpu: Bool, activate: @Sendable ([URL], Bool) async throws -> Void
  ) async throws {
    try await shared.download(role: role, gpu: gpu, activate: activate)
  }
  private struct Asset: Decodable {
    let id: Int
    let name: String
    let size: Int
  }
  private struct Release: Decodable {
    let tag_name: String
    let draft: Bool
    let assets: [Asset]
    func asset(_ name: String, size: Int) throws -> Asset {
      let matches = assets.filter { $0.name == name }
      guard matches.count == 1, let entry = matches.first, entry.id > 0, entry.size == size else {
        throw ResonaError.invalidPack
      }
      return entry
    }
  }

  private func check(_ response: URLResponse) throws {
    guard let http = response as? HTTPURLResponse else { throw ResonaError.invalidPack }
    if [401, 403, 404].contains(http.statusCode) { throw ResonaError.unauthorized }
    guard http.statusCode == 200 else { throw ResonaError.invalidPack }
  }

  private func download(
    role: String, gpu: Bool, activate: @Sendable ([URL], Bool) async throws -> Void
  ) async throws {
    guard !downloading else { throw ResonaError.incompatible }
    downloading = true
    defer { downloading = false }
    let catalog = try ModelRegistry.bundled()
    guard let tag = catalog.tag,
      tag.range(of: #"^v[0-9]+\.[0-9]+\.[0-9]+(-[a-z0-9.]+)?$"#, options: .regularExpression)
        != nil,
      let pack = catalog.packs.first(where: { $0.role == role }),
      let local = Bundle.main.url(forResource: "models_manifest", withExtension: "json")
    else { throw ResonaError.invalidPack }
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 1800
    let session = URLSession(
      configuration: config, delegate: ReleaseRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    func request(_ route: String, binary: Bool = true) throws -> URLRequest {
      guard
        let url = URL(
          string: "https://api.github.com/repos/ttheflowpodcast-afk/Resona/releases/" + route)
      else { throw ResonaError.invalidPack }
      var request = URLRequest(url: url)
      request.setValue(
        binary ? "application/octet-stream" : "application/vnd.github+json",
        forHTTPHeaderField: "Accept")
      return request
    }
    let (metadata, response) = try await session.data(for: request("tags/" + tag, binary: false))
    try check(response)
    let release = try JSONDecoder().decode(Release.self, from: metadata)
    guard !release.draft, release.tag_name == tag else { throw ResonaError.invalidPack }
    let trusted = try Data(contentsOf: local)
    let manifest = try release.asset("models_manifest.json", size: trusted.count)
    let (remote, catalogResponse) = try await session.data(for: request("assets/\(manifest.id)"))
    try check(catalogResponse)
    guard remote == trusted else { throw ResonaError.invalidPack }
    let asset = try release.asset(pack.name, size: pack.bytes)
    let fm = FileManager.default
    let folder = try fm.url(
      for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true
    )
    .appendingPathComponent("PackDownloads/" + pack.sha256, isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    #if os(iOS)
      guard
        let available = try folder.resourceValues(forKeys: [
          .volumeAvailableCapacityForImportantUsageKey
        ])
        .volumeAvailableCapacityForImportantUsage, available > Int64(pack.bytes) * 5
      else { throw ResonaError.invalidPack }
    #endif
    var transfer = try PackTransfer(
      file: folder.appendingPathComponent(pack.name), asset: asset.id, bytes: pack.bytes)
    var retries = 2
    while !transfer.complete {
      try Task.checkCancellation()
      var req = try request("assets/\(asset.id)")
      req.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
      req.setValue(transfer.range, forHTTPHeaderField: "Range")
      req.setValue(transfer.validator, forHTTPHeaderField: "If-Range")
      let (file, response) = try await session.download(for: req)
      defer { try? fm.removeItem(at: file) }
      guard let http = response as? HTTPURLResponse else { throw ResonaError.invalidPack }
      if http.statusCode == 403 && retries > 0 && http.url?.host != "api.github.com" {
        retries -= 1
        continue
      }
      if [401, 403, 404, 429].contains(http.statusCode) { throw ResonaError.unauthorized }
      guard
        try transfer.accept(
          file, status: http.statusCode,
          contentRange: http.value(forHTTPHeaderField: "Content-Range"),
          etag: http.value(forHTTPHeaderField: "ETag"))
      else {
        guard retries > 0 else { throw ResonaError.invalidPack }
        retries -= 1
        continue
      }
    }
    try Task.checkCancellation()
    do {
      try await activate([transfer.file], gpu)
    } catch ResonaError.invalidPack {
      try? fm.removeItem(at: folder)
      throw ResonaError.invalidPack
    }
    try? fm.removeItem(at: folder)
  }
}
