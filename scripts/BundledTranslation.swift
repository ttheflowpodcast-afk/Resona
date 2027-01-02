import CoreML
import Foundation

@main
struct BundledTranslation {
  static func main() throws {
    let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    for name in ["MarianEncoder", "MarianDecoder"] {
      let compiled = try MLModel.compileModel(at: folder.appendingPathComponent(name + ".mlpackage"))
      try FileManager.default.moveItem(
        at: compiled, to: folder.appendingPathComponent(name + ".mlmodelc"))
    }
    let model = try Translator(at: folder, gpu: false)
    guard try model.translate("The train is late.") == "القطار متأخر"
    else { throw ResonaError.invalidCue }
    print("PASS bundled Marian translation on macOS")
  }
}
