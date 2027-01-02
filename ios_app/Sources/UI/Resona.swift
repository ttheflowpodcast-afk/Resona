import AVKit
import SwiftUI
import UniformTypeIdentifiers

@main struct ResonaApp: App {
  var body: some Scene {
    WindowGroup { Projects().tint(Color(red: 0.03, green: 0.52, blue: 0.40)) }
  }
}

enum Storage {
  static let folder = URL.applicationSupportDirectory.appendingPathComponent(
    "Projects", isDirectory: true)
  static func projects() throws -> [ProjectDocument] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
      .filter { $0.pathExtension == "json" }
      .map { try JSONDecoder().decode(ProjectDocument.self, from: Data(contentsOf: $0)) }
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
}

struct Projects: View {
  @State private var projects = [ProjectDocument]()
  @State private var importing = false
  @State private var settings = false
  @State private var current: ProjectDocument?
  @State private var failure = false
  @State private var language = 50259
  @State private var translate = true
  @State private var dubbing = false
  @State private var bundledCount = 0
  var body: some View {
    NavigationStack {
      List {
        StudioBanner(dubbing: dubbing, count: bundledCount)
          .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        Section {
          Picker("Output", selection: $dubbing) {
            Text("Subtitles").tag(false)
            Text("Dubbing").tag(true)
          }.pickerStyle(.segmented)
            .onChange(of: dubbing) { _, enabled in
              if enabled {
                language = 50259
                translate = true
              }
            }
          Picker("Source language", selection: $language) {
            Text("English").tag(50259)
            Text("العربية").tag(50272)
            if !dubbing { Text("Français").tag(50265) }
          }
          if language == 50259 && !dubbing { Toggle("Translate to Arabic", isOn: $translate) }
          Button {
            importing = true
          } label: {
            Label("New project", systemImage: "plus.circle.fill")
              .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
          }
          .accessibilityIdentifier("create-project")
          .buttonStyle(.borderedProminent)
        } header: {
          Text("Project settings")
        } footer: {
          if dubbing {
            Text("Choose a local video. Review speakers before creating dubbed audio.")
          } else {
            Text("Choose a local video, audio file or UTF-8 SRT.")
          }
        }
        Section("Projects") {
          if projects.isEmpty {
            Label("Your saved projects will appear here", systemImage: "folder")
              .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
          }
          ForEach(projects) { doc in
            Button {
              current = doc
            } label: {
              HStack(spacing: 12) {
                Image(systemName: doc.isDub ? "waveform" : "captions.bubble")
                  .frame(width: 38, height: 38)
                  .background(
                    Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                Text(doc.name).foregroundStyle(.primary).lineLimit(2)
                Spacer()
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
              }
            }
          }
        }
      }
      .navigationTitle("Resona").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        Button {
          settings = true
        } label: {
          Label("Models and settings", systemImage: "gearshape")
        }.accessibilityIdentifier("model-settings")
      }
      .onAppear(perform: reload)
      .sheet(isPresented: $settings) { Models() }
      .fullScreenCover(item: $current, onDismiss: reload) { doc in Editor(document: doc) }
      .fileImporter(
        isPresented: $importing, allowedContentTypes: dubbing ? [.movie] : [.movie, .audio, .data]
      ) {
        result in
        do {
          let url = try result.get()
          let scope = url.startAccessingSecurityScopedResource()
          defer { if scope { url.stopAccessingSecurityScopedResource() } }
          let srt = url.pathExtension.lowercased() == "srt"
          let target = language == 50259 && translate
          var doc = ProjectDocument(
            name: url.deletingPathExtension().lastPathComponent,
            graph: WorkflowGraph(
              dubbing ? .dub : (srt ? .translateSRT : .subtitle), translate: target), cues: [])
          doc.language = Int32(language)
          if srt {
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size <= 16_777_216
            else { throw ResonaError.tooLong }
            doc.cues = try SRT.decode(Data(contentsOf: url))
          } else {
            guard let type = try url.resourceValues(forKeys: [.contentTypeKey]).contentType,
              type.conforms(to: .audio) || type.conforms(to: .movie)
            else { throw ResonaError.incompatible }
            doc.mediaBookmark = try url.bookmarkData(
              options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
          }
          try doc.save(in: Storage.folder)
          current = doc
        } catch { failure = true }
      }
      .alert("Could not open project", isPresented: $failure) { Button("OK") {} }
    }
  }
  private func reload() {
    let cache = ModelDownloadAndSingleCacheManager()
    bundledCount =
      (try? ModelRegistry.bundled().packs.filter { cache.bundledSource($0) != nil }.count) ?? 0
    do { projects = try Storage.projects() } catch { failure = true }
  }
}

struct Models: View {
  var needed: Set<String>? = nil
  @Environment(\.dismiss) var dismiss
  @AppStorage("allowGPU") private var gpu = false
  @State private var importing = false
  @State private var busy = false
  @State private var failed = false
  @State private var packs: [ModelRegistry.Pack] = []
  @State private var released = false
  @State private var included = Set<String>()
  @State private var installed = Set<String>()
  func refresh() {
    do {
      let catalog = try ModelRegistry.bundled()
      packs = catalog.packs.filter { needed?.contains($0.role) ?? true }
      released = catalog.tag != nil
      let cache = ModelDownloadAndSingleCacheManager()
      included = Set(packs.filter { cache.bundledSource($0) != nil }.map(\.role))
      installed = Set(
        packs.filter { ModelDownloadAndSingleCacheManager().installed($0) }.map(\.role))
    } catch { failed = true }
  }
  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack {
            Text("Allow GPU for AI").accessibilityHidden(true)
            Spacer()
            Toggle("Allow GPU for AI", isOn: $gpu)
              .labelsHidden().fixedSize()
              .accessibilityLabel("Allow GPU for AI")
              .accessibilityIdentifier("allow-gpu")
          }
        } header: {
          Text("Performance")
        } footer: {
          Text("Off uses CPU and Neural Engine. On also permits GPU scheduling.")
        }
        Section("Models") {
          ForEach(packs, id: \.role) { pack in
            VStack(alignment: .leading) {
              ModelRow(
                pack: pack, ready: installed.contains(pack.role),
                included: included.contains(pack.role))
              if released && !installed.contains(pack.role) && !included.contains(pack.role) {
                Button("Download") {
                  busy = true
                  Task {
                    defer {
                      busy = false
                    }
                    do {
                      try await GitHubRelease.install(
                        role: pack.role, gpu: gpu
                      ) { urls, policy in
                        try await StagedFullRAMOrchestrator.shared.install(urls, gpu: policy)
                      }
                      refresh()
                    } catch { failed = true }
                  }
                }
              }
              if installed.contains(pack.role) {
                Button(
                  included.contains(pack.role)
                    ? LocalizedStringKey("Clear prepared copy") : LocalizedStringKey("Delete"),
                  role: .destructive
                ) {
                  busy = true
                  Task {
                    defer { busy = false }
                    do {
                      try await StagedFullRAMOrchestrator.shared.remove(pack)
                      refresh()
                    } catch { failed = true }
                  }
                }
              }
            }
          }
          if busy { ProgressView() }
          if packs.contains(where: { !included.contains($0.role) && !installed.contains($0.role) })
          {
            Button("Import model packs") { importing = true }
          }
        }
      }.disabled(busy)
        .navigationTitle("Models and settings").onAppear(perform: refresh)
        .toolbar { Button("Done") { dismiss() }.disabled(busy) }
        .interactiveDismissDisabled(busy)
        .fileImporter(
          isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: true
        ) { result in
          busy = true
          Task {
            defer { busy = false }
            do {
              try await StagedFullRAMOrchestrator.shared.install(result.get(), gpu: gpu)
              refresh()
            } catch { failed = true }
          }
        }
        .alert("Check the selected packs and free space", isPresented: $failed) { Button("OK") {} }
    }
  }
}

struct SubtitleDocument: FileDocument {
  static var readableContentTypes: [UTType] { [.plainText] }
  var data: Data
  init(_ data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

struct Editor: View {
  @Environment(\.dismiss) var dismiss
  @AppStorage("allowGPU") private var gpu = false
  @State var document: ProjectDocument
  @State private var graph = false
  @State private var review = false
  @State private var missing = Set<String>()
  @State private var showingModels = false
  @State private var task: Task<Void, Never>?
  @State private var job: UUID?
  @State private var progress = ""
  @State private var file: SubtitleDocument?
  @State private var exporting = false
  @State private var player: AVPlayer?
  @State private var scoped: URL?
  @State private var message: String?
  var body: some View {
    NavigationStack {
      VStack(spacing: 8) {
        Picker("Workspace", selection: $graph) {
          Text("Normal").tag(false)
          Text("ComfyUI AI").tag(true)
        }.pickerStyle(.segmented).padding(.horizontal)
        if document.isDub {
          HStack {
            if document.speakers != nil {
              Button("Review speakers") { review = true }.disabled(job != nil)
            }
            if let movie = document.movie {
              Button("Preview dub") {
                player?.replaceCurrentItem(with: AVPlayerItem(url: movie))
                player?.play()
              }
              ShareLink(item: movie) { Label("Share", systemImage: "square.and.arrow.up") }
                .labelStyle(.iconOnly)
            }
          }
        }
        if graph {
          GraphCanvas(graph: $document.graph, busy: job != nil, run: start) { data in
            try document.importLayout(data)
          }
        } else {
          if let player { VideoPlayer(player: player).frame(maxHeight: 210) }
          if document.cues.isEmpty {
            ContentUnavailableView("Ready to transcribe", systemImage: "waveform")
          } else {
            List(document.cues) { cue in
              VStack(alignment: .leading, spacing: 8) {
                Button(SRT.stamp(cue.start)) {
                  document.selected = cue.id
                  document.playheadMS = cue.start
                  player?.seek(to: CMTime(value: cue.start, timescale: 1000))
                }.font(.caption.monospacedDigit()).environment(\.layoutDirection, .leftToRight)
                  .buttonStyle(.borderless)
                TextField("Original", text: binding(cue, translated: false), axis: .vertical)
                  .disabled(job != nil)
                if document.graph.nodes.contains(where: { $0.action == .translate }) {
                  TextField("Arabic", text: binding(cue, translated: true), axis: .vertical)
                    .environment(\.layoutDirection, .rightToLeft).disabled(job != nil)
                }
              }.padding(.vertical, 6)
            }
          }
        }
        if job != nil {
          HStack {
            ProgressView()
            Text(progress)
            Button("Cancel", role: .cancel) { task?.cancel() }
          }
        } else {
          HStack {
            Button {
              document.undo()
            } label: {
              Label("Undo", systemImage: "arrow.uturn.backward")
            }.disabled(document.history.isEmpty)
            Button {
              document.undo(redo: true)
            } label: {
              Label("Redo", systemImage: "arrow.uturn.forward")
            }.disabled(document.future.isEmpty)
            Spacer()
            if document.isDub {
              Button(
                document.speakers == nil ? LocalizedStringKey("Analyze") : LocalizedStringKey("Dub")
              ) { start(nil) }.buttonStyle(.borderedProminent)
            } else {
              Button("Run") { start(nil) }.buttonStyle(.borderedProminent)
            }
            Button("Export SRT") {
              do {
                file = try SubtitleDocument(SRT.encode(document.outputCues))
                exporting = true
              } catch { message = String(localized: "Check empty lines and timing") }
            }.disabled(document.cues.isEmpty)
          }.labelStyle(.iconOnly).padding(.horizontal)
        }
      }.navigationTitle(document.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Done") {
              do {
                try document.save(in: Storage.folder)
                dismiss()
              } catch { message = String(localized: "Save failed") }
            }.disabled(job != nil)
          }
        }
        .sheet(isPresented: $showingModels) { Models(needed: missing) }
        .sheet(isPresented: $review) { VoiceReview(document: $document) }
        .fileExporter(
          isPresented: $exporting, document: file,
          contentType: UTType(filenameExtension: "srt") ?? .plainText,
          defaultFilename: document.name + ".srt"
        ) { result in
          if case .failure = result { message = String(localized: "Save failed") }
        }
        .onAppear {
          if let data = document.mediaBookmark {
            var stale = false
            do {
              let url = try URL(
                resolvingBookmarkData: data, options: [], relativeTo: nil,
                bookmarkDataIsStale: &stale)
              if url.startAccessingSecurityScopedResource() { scoped = url }
              player = AVPlayer(url: url)
            } catch { message = String(localized: "Could not open project") }
          }
        }
        .onDisappear {
          player?.pause()
          scoped?.stopAccessingSecurityScopedResource()
        }
        .onChange(of: document.revision) { _, _ in
          do { try document.save(in: Storage.folder) } catch {
            message = String(localized: "Save failed")
          }
        }
        .alert(
          message ?? "",
          isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
        ) { Button("OK") {} }
    }
  }
  private func binding(_ cue: Cue, translated: Bool) -> Binding<String> {
    Binding(
      get: {
        let current = document.cues.first(where: { $0.id == cue.id }) ?? cue
        return translated ? current.translation ?? "" : current.text
      },
      set: { value in
        guard var current = document.cues.first(where: { $0.id == cue.id }) else { return }
        if translated {
          current.translation = value.isEmpty ? nil : value
        } else {
          current.text = value
        }
        document.edit(current)
      })
  }
  private func start(_ target: UUID?) {
    guard job == nil else { return }
    do {
      let roles = try document.requiredRoles(for: target)
      let registry = try ModelRegistry.bundled()
      let cache = ModelDownloadAndSingleCacheManager()
      guard roles.isSubset(of: Set(registry.packs.map(\.role))) else {
        throw ResonaError.missingModel
      }
      missing = Set(
        registry.packs.filter { roles.contains($0.role) && !cache.available($0) }.map(\.role))
      if !missing.isEmpty {
        showingModels = true
        return
      }
    } catch ResonaError.unauthorized {
      review = true
      return
    } catch ResonaError.noSpeech {
      message = String(localized: "Choose a speaker to include in the dub")
      return
    } catch {
      message = String(localized: "Check the workflow and model catalog")
      return
    }
    let id = UUID()
    job = id
    progress = ""
    let snapshot = document
    let policy = gpu
    task = Task {
      defer {
        task = nil
        job = nil
      }
      do {
        let completed = try await StagedFullRAMOrchestrator.shared.run(
          snapshot, job: id, target: target, gpu: policy,
          preparing: { role in
            Task { @MainActor in
              if job == id {
                progress = String(localized: "Preparing model") + " · " + Studio.title(for: role)
              }
            }
          }
        ) { stage, count in
          Task { @MainActor in if job == id { progress = "\(stage.rawValue) · \(count)" } }
        }
        try Task.checkCancellation()
        document.cues = completed.cues
        document.speakers = completed.speakers
        document.movieName = completed.movieName
        if completed.speakers != nil && snapshot.speakers == nil { review = true }
        document.revision = completed.revision
      } catch is CancellationError {} catch ResonaError.unauthorized {
        review = true
      } catch ResonaError.missingModel {
        message = String(localized: "Import required models in Settings")
      } catch ResonaError.lowMemory {
        message = String(localized: "Close other apps and try again")
      } catch ResonaError.invalidPack {
        message = String(localized: "Check the selected packs and free space")
      } catch ResonaError.tooLong {
        message = String(localized: "Split the line into shorter phrases")
      } catch { message = String(localized: "Processing failed. Check input and models.") }
    }
  }
}
