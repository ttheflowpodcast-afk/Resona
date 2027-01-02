import SwiftUI

enum Studio {
  static let ink = Color(red: 0.035, green: 0.115, blue: 0.145)
  static let sea = Color(red: 0.025, green: 0.285, blue: 0.30)
  static let mint = Color(red: 0.49, green: 0.97, blue: 0.79)

  static func title(for role: String) -> String {
    switch role {
    case "mt": return String(localized: "English to Arabic")
    case "asr": return String(localized: "Transcription")
    case "vad": return String(localized: "Speech detection")
    case "separation": return String(localized: "Dialogue separation")
    case "speaker": return String(localized: "Speaker recognition")
    case "tts": return String(localized: "Arabic narration")
    case "voice": return String(localized: "Voice conversion")
    default: return role
    }
  }

  static func symbol(for role: String) -> String {
    switch role {
    case "mt": return "character.bubble"
    case "asr": return "captions.bubble"
    case "vad": return "waveform"
    case "separation": return "slider.horizontal.3"
    case "speaker": return "person.2"
    case "tts": return "speaker.wave.2"
    default: return "mic"
    }
  }
}

struct StudioBanner: View {
  let dubbing: Bool
  let count: Int

  private var signal: some View {
    Canvas { context, size in
      let n = max(16, Int(size.width / 5))
      for i in 0..<n {
        let t = Double(i) / Double(n)
        let amplitude =
          0.07 + 0.74 * abs(sin(10.2 * t) * cos(24.3 * t) * sin(81 * t))
          + 0.17 * abs(sin(127 * t))
        let height = size.height * amplitude
        let rect = CGRect(
          x: t * size.width, y: (size.height - height) / 2,
          width: 2.8, height: height)
        context.fill(
          Path(roundedRect: rect, cornerRadius: 1.4),
          with: .color(i < n * 2 / 3 ? Studio.mint : Color.white.opacity(0.4)))
      }
    }.frame(height: 52).accessibilityHidden(true)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Label("On device", systemImage: "iphone")
        Spacer()
        if count > 0 {
          Label {
            Text(count.formatted()).monospacedDigit()
            Text("Built-in packs")
          } icon: {
            Image(systemName: "shippingbox")
          }
        }
      }.font(.caption.weight(.medium)).foregroundStyle(Studio.mint)
      Text(dubbing ? LocalizedStringKey("Dubbing studio") : LocalizedStringKey("Subtitle studio"))
        .font(.system(.title, design: .rounded, weight: .bold))
      signal
    }
    .foregroundStyle(.white).padding(20)
    .background(
      LinearGradient(
        colors: [Studio.ink, Studio.sea],
        startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
  }
}

struct ModelRow: View {
  let pack: ModelRegistry.Pack
  let ready: Bool
  let included: Bool

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: Studio.symbol(for: pack.role)).font(.title3)
        .foregroundStyle(.tint).frame(width: 40, height: 40)
        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 4) {
        Text(Studio.title(for: pack.role)).font(.headline)
        Text(ByteCountFormatter.string(fromByteCount: Int64(pack.bytes), countStyle: .file))
          .font(.caption).foregroundStyle(.secondary)
        if ready {
          Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.tint)
        } else if included {
          Label("Built in · prepares on first use", systemImage: "checkmark.circle")
            .foregroundStyle(.tint)
        } else {
          Label("Not included", systemImage: "tray.and.arrow.down")
            .foregroundStyle(.secondary)
        }
      }.font(.caption)
    }.padding(.vertical, 4).accessibilityElement(children: .combine)
  }
}
