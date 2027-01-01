import SwiftUI
import UniformTypeIdentifiers

private struct WorkflowFile: FileDocument {
  static var readableContentTypes: [UTType] { [.json] }
  let data: Data
  init(_ data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    guard let data = configuration.file.regularFileContents else { throw ResonaError.invalidGraph }
    self.data = data
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

struct GraphCanvas: View {
  @Binding var graph: WorkflowGraph
  let busy: Bool
  let run: (UUID?) -> Void
  let applyLayout: (Data) throws -> Void
  @State private var list = false
  @State private var query = ""
  @State private var exporting = false
  @State private var importing = false
  @State private var invalid = false
  @State private var file: WorkflowFile?
  private var filtered: [Node] {
    graph.nodes.filter {
      query.isEmpty || $0.action.rawValue.localizedCaseInsensitiveContains(query)
    }
  }
  private func export(_ format: Interchange.Format) {
    do {
      file = try WorkflowFile(Interchange.export(graph, as: format))
      exporting = true
    } catch { invalid = true }
  }
  private var controls: some View {
    HStack {
      Toggle("Node list", isOn: $list)
      Menu {
        Button("Import matching workflow") { importing = true }.disabled(busy)
        Button("Export visual v1.0") { export(.visual1) }
        Button("Export visual v0.4") { export(.visual04) }
        Button("Export API JSON") { export(.api) }
      } label: {
        Label("Workflow files", systemImage: "doc.badge.gearshape").labelStyle(.iconOnly)
          .frame(width: 44, height: 44)
      }
    }.padding(.horizontal)
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
        do {
          let url = try result.get()
          let access = url.startAccessingSecurityScopedResource()
          defer { if access { url.stopAccessingSecurityScopedResource() } }
          guard !busy, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            size <= 1_048_576
          else { throw ResonaError.invalidGraph }
          try applyLayout(Data(contentsOf: url))
        } catch { invalid = true }
      }
      .fileExporter(
        isPresented: $exporting, document: file, contentType: .json,
        defaultFilename: "Resona-workflow.json"
      ) {
        if case .failure = $0 { invalid = true }
      }
      .alert("Use a Resona workflow with the same nodes and connections", isPresented: $invalid) {
        Button("OK") {}
      }
  }
  @GestureState private var magnification = 1.0
  @State private var origin: CGPoint?
  var body: some View {
    VStack {
      controls
      if list {
        TextField("Search nodes", text: $query).textFieldStyle(.roundedBorder).padding(.horizontal)
        List(filtered) { node in
          VStack(alignment: .leading) {
            Text(node.action.rawValue).font(.headline)
            ForEach(node.inputs.indices, id: \.self) { i in
              if let parent = graph.nodes.first(where: { $0.id == node.inputs[i].source }) {
                Text(parent.action.rawValue + " → " + node.action.rawValue)
              }
            }
            if [.translate, .recognize, .captions, .mux].contains(node.action) {
              Button("Run branch") { run(node.id) }.disabled(busy)
            }
          }
        }
      } else {
        ScrollView([.horizontal, .vertical]) {
          let scale = min(2.5, max(0.5, graph.zoom * magnification))
          let left = min(0, (graph.nodes.map(\.x).min() ?? 0) - 12)
          let top = min(0, (graph.nodes.map(\.y).min() ?? 0) - 12)
          let width = max(880, (graph.nodes.map(\.x).max() ?? 0) + 176 - left)
          let height = max(600, (graph.nodes.map(\.y).max() ?? 0) + 86 - top)
          ZStack(alignment: .topLeading) {
            Canvas { context, _ in
              for node in graph.nodes {
                for link in node.inputs {
                  if let from = graph.nodes.first(where: { $0.id == link.source }) {
                    var path = Path()
                    path.move(to: CGPoint(x: from.x - left + 70, y: from.y - top + 28))
                    path.addLine(to: CGPoint(x: node.x - left + 70, y: node.y - top + 28))
                    context.stroke(path, with: .color(.secondary), lineWidth: 2)
                  }
                }
              }
            }
            ForEach($graph.nodes) { $node in
              HStack {
                Text(node.action.rawValue)
                if [.translate, .recognize, .captions, .mux].contains(node.action) {
                  Button {
                    run(node.id)
                  } label: {
                    Label("Run branch", systemImage: "play.fill")
                  }
                  .labelStyle(.iconOnly).disabled(busy).frame(width: 44, height: 44)
                }
              }.frame(width: 148, height: 56)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.tint))
                .offset(x: node.x - left, y: node.y - top)
                .gesture(
                  DragGesture().onChanged { move in
                    let initial = origin ?? CGPoint(x: node.x, y: node.y)
                    origin = initial
                    node.x = min(99990, max(left, initial.x + move.translation.width / scale))
                    node.y = min(99990, max(top, initial.y + move.translation.height / scale))
                  }.onEnded { _ in origin = nil })
            }
          }.frame(width: width, height: height, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: width * scale, height: height * scale, alignment: .topLeading)
        }.environment(\.layoutDirection, .leftToRight).simultaneousGesture(
          MagnifyGesture().updating($magnification) { value, state, _ in state = value.magnification
          }
          .onEnded { graph.zoom = min(2.5, max(0.5, graph.zoom * $0.magnification)) })
      }
    }
  }
}
