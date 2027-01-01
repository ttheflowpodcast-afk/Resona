import SwiftUI

struct GraphCanvas: View {
  @Binding var graph: WorkflowGraph
  let busy: Bool
  let run: (UUID?) -> Void
  @State private var list = false
  @GestureState private var magnification = 1.0
  @State private var origin: CGPoint?
  var body: some View {
    VStack {
      Toggle("Node list", isOn: $list).padding(.horizontal)
      if list {
        List(graph.nodes) { node in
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
          ZStack(alignment: .topLeading) {
            Canvas { context, _ in
              for node in graph.nodes {
                for link in node.inputs {
                  if let from = graph.nodes.first(where: { $0.id == link.source }) {
                    var path = Path()
                    path.move(to: CGPoint(x: from.x + 70, y: from.y + 28))
                    path.addLine(to: CGPoint(x: node.x + 70, y: node.y + 28))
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
                .offset(x: node.x, y: node.y)
                .gesture(
                  DragGesture().onChanged { move in
                    let initial = origin ?? CGPoint(x: node.x, y: node.y)
                    origin = initial
                    node.x = min(700, max(0, initial.x + move.translation.width / scale))
                    node.y = min(1900, max(0, initial.y + move.translation.height / scale))
                  }.onEnded { _ in origin = nil })
            }
          }.frame(width: 880, height: 2000, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: 880 * scale, height: 2000 * scale, alignment: .topLeading)
        }.simultaneousGesture(
          MagnifyGesture().updating($magnification) { value, state, _ in state = value.magnification
          }
          .onEnded { graph.zoom = min(2.5, max(0.5, graph.zoom * $0.magnification)) })
      }
    }
  }
}
