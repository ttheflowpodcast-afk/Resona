import CoreML
import Foundation

enum ModelFactory {
  static func load(_ component: String, at folder: URL, gpu: Bool) throws -> MLModel {
    let configuration = MLModelConfiguration()
    configuration.computeUnits = gpu ? .all : .cpuAndNeuralEngine
    return try MLModel(
      contentsOf: folder.appendingPathComponent(component + ".mlmodelc"),
      configuration: configuration)
  }
}
