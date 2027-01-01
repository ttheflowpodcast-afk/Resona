import SwiftUI

struct VoiceReview: View {
  @Binding var document: ProjectDocument
  @Environment(\.dismiss) private var dismiss
  @State private var request: Cue?
  @State private var invalid = false
  var body: some View {
    NavigationStack {
      List {
        Section {
          Text(
            "Verify every speaker and mark the Arabic pronunciation before dubbing. Excluded speakers will be silent."
          )
        }
        ForEach(document.speakers ?? []) { speaker in
          Section {
            switch speaker.choice {
            case .pending: Text("Choose a voice")
            case .generic: Text("Synthetic Arabic voice")
            case .excluded: Text("Excluded")
            case .authorized: Text("Reference authorized for this project")
            }
            Button("Use synthetic Arabic voice") { set(speaker.id, .generic) }
            Button("Exclude speaker") { set(speaker.id, .excluded) }
            if speaker.choice == .authorized {
              Button("Revoke reference permission", role: .destructive) {
                set(speaker.id, .pending)
              }
            }
          } header: {
            Text("Speaker \(speaker.label)")
          }
        }
        Section("Lines and references") {
          ForEach(document.cues) { cue in
            VStack(alignment: .leading, spacing: 10) {
              Text(SRT.stamp(cue.start)).monospacedDigit().environment(
                \.layoutDirection, .leftToRight)
              Text(cue.rendered)
              if cue.uncertain == true {
                Label("Confirm speaker", systemImage: "exclamationmark.triangle")
              }
              Menu {
                ForEach(document.speakers ?? []) { speaker in
                  Button("Speaker \(speaker.label)") {
                    var updated = cue
                    updated.speaker = speaker.id
                    updated.uncertain = false
                    document.edit(updated)
                  }
                }
                Button("New speaker") {
                  let speaker = Speaker(
                    id: UUID(), label: String((document.speakers?.count ?? 0) + 1))
                  document.speakers?.append(speaker)
                  var updated = cue
                  updated.speaker = speaker.id
                  updated.uncertain = false
                  document.edit(updated)
                }
              } label: {
                let name = document.speakers?.first { $0.id == cue.speaker }?.label ?? "?"
                Label("Speaker \(name)", systemImage: "person.wave.2")
              }
              TextField(
                "Arabic pronunciation",
                text: Binding(
                  get: {
                    document.cues.first(where: { $0.id == cue.id })?.pronunciation ?? cue.rendered
                  },
                  set: { text in
                    guard var current = document.cues.first(where: { $0.id == cue.id }) else {
                      return
                    }
                    current.pronunciation = text.isEmpty ? nil : text
                    document.edit(current)
                  }), axis: .vertical
              ).textFieldStyle(.roundedBorder).environment(\.layoutDirection, .rightToLeft)
              if document.cleanReference(cue) {
                Button("Use as voice reference") { request = cue }.buttonStyle(.bordered)
              }
            }.padding(.vertical, 6)
          }
        }
      }.navigationTitle("Review speakers")
        .toolbar { Button("Done") { dismiss() } }
        .alert(
          "Authorize this speaker?",
          isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }),
          presenting: request
        ) { cue in
          Button("I have permission") {
            if let speaker = cue.speaker { set(speaker, .authorized, cue.id) }
          }
          Button("Cancel", role: .cancel) {}
        } message: { _ in
          Text(
            "Confirm permission to extract a clean reference and generate this speaker’s voice locally for this project."
          )
        }
        .alert("Reference unavailable", isPresented: $invalid) { Button("OK") {} }
    }
  }
  func set(_ id: UUID, _ choice: VoiceChoice, _ ref: UUID? = nil) {
    do { try document.updateVoice(id: id, choice: choice, reference: ref) } catch { invalid = true }
  }
}
