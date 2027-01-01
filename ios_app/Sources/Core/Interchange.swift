import Foundation

// Strict structural subset: no file names, widget parameters, URLs or executable metadata.
enum Interchange {
  enum Format: CaseIterable { case api, visual1, visual04 }
  private typealias Object = [String: Any]
  private static func require(_ condition: Bool) throws {
    guard condition else { throw ResonaError.invalidGraph }
  }

  static func export(_ graph: WorkflowGraph, as format: Format) throws -> Data {
    _ = try graph.plan()
    let indices = Dictionary(
      uniqueKeysWithValues: graph.nodes.enumerated().map { ($0.element.id, $0.offset + 1) })
    var api = Object()
    var visual = [Object]()
    var links = [Any]()
    var outgoing = [UUID: [Int: [Int]]]()
    for (index, node) in graph.nodes.enumerated() {
      let name = "Resona." + node.action.rawValue
      var args = Object()
      var inputs = [Object]()
      for (slot, link) in node.inputs.enumerated() {
        guard let source = indices[link.source] else { throw ResonaError.invalidGraph }
        let id = links.count + 1
        let key = "in_\(slot)"
        let type = node.action.inputs[slot].rawValue
        args[key] = [String(source), link.outlet] as [Any]
        inputs.append(["name": key, "type": type, "link": id])
        outgoing[link.source, default: [:]][link.outlet, default: []].append(id)
        if format == .visual1 {
          links.append(
            [
              "id": id, "origin_id": source, "origin_slot": link.outlet, "target_id": index + 1,
              "target_slot": slot, "type": type,
            ] as Object)
        } else {
          links.append([id, source, link.outlet, index + 1, slot, type] as [Any])
        }
      }
      api[String(index + 1)] = ["class_type": name, "inputs": args] as Object
      visual.append([
        "id": index + 1, "type": name, "pos": [node.x, node.y], "size": [150, 60],
        "flags": Object(), "order": index, "mode": 0, "inputs": inputs, "properties": Object(),
      ])
    }
    for (i, node) in graph.nodes.enumerated() {
      visual[i]["outputs"] = node.action.outputs.enumerated().map { slot, port -> Object in
        ["name": "out_\(slot)", "type": port.rawValue, "links": outgoing[node.id]?[slot] ?? []]
      }
    }
    let result: Object
    switch format {
    case .api: result = api
    case .visual1:
      result = [
        "version": 1,
        "state": [
          "lastNodeId": visual.count, "lastLinkId": links.count, "lastGroupId": 0,
          "lastRerouteId": 0,
        ], "nodes": visual, "links": links,
      ]
    case .visual04:
      result = [
        "version": 0.4, "last_node_id": visual.count, "last_link_id": links.count, "nodes": visual,
        "links": links,
      ]
    }
    return try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
  }

  static func read(_ data: Data) throws -> WorkflowGraph {
    guard data.count <= 1_048_576,
      let root = try JSONSerialization.jsonObject(with: data) as? Object
    else { throw ResonaError.invalidGraph }
    let version = root["version"] as? Double
    var graph = WorkflowGraph(.translateSRT)
    graph.nodes.removeAll()
    var refs = [Int: UUID]()
    var incoming = [Int: [Int: Link]]()
    var raw = [(Int, Object)]()
    if let version {
      try require([1.0, 0.4].contains(version))
      try require(
        Set(root.keys).isSubset(of: [
          "version", "nodes", "links", "state", "last_node_id", "last_link_id",
        ]))
      guard let items = root["nodes"] as? [Object] else { throw ResonaError.invalidGraph }
      for item in items {
        guard let id = item["id"] as? Int else { throw ResonaError.invalidGraph }
        try require(
          Set(item.keys).isSubset(of: [
            "id", "type", "pos", "size", "flags", "order", "mode", "properties", "inputs",
            "outputs",
          ]))
        try require((item["mode"] as? Int) == 0 && (item["properties"] as? Object)?.isEmpty == true)
        raw.append((id, item))
      }
    } else {
      for (key, value) in root {
        guard let id = Int(key), let item = value as? Object,
          Set(item.keys) == ["class_type", "inputs"]
        else { throw ResonaError.invalidGraph }
        raw.append((id, item))
      }
      raw.sort { $0.0 < $1.0 }
    }
    try require(raw.count <= 256)
    for (id, item) in raw {
      guard id > 0, refs[id] == nil,
        let name = item[version == nil ? "class_type" : "type"] as? String,
        name.hasPrefix("Resona."), let action = Action(rawValue: String(name.dropFirst(7)))
      else { throw ResonaError.invalidGraph }
      let position = item["pos"] as? [Double] ?? [20, Double(graph.nodes.count) * 92]
      try require(position.count == 2 && position.allSatisfy { $0.isFinite && abs($0) < 100000 })
      let node = Node(action: action, inputs: [], x: position[0], y: position[1])
      refs[id] = node.id
      graph.nodes.append(node)
    }
    func add(_ source: Int, _ outlet: Int, _ target: Int, _ slot: Int) throws {
      guard let uuid = refs[source], refs[target] != nil, incoming[target]?[slot] == nil else {
        throw ResonaError.invalidGraph
      }
      incoming[target, default: [:]][slot] = Link(source: uuid, outlet: outlet)
    }
    if let version {
      guard let links = root["links"] as? [Any], links.count <= 512 else {
        throw ResonaError.invalidGraph
      }
      var seen = Set<Int>()
      for link in links {
        let fields: [Int]
        if version == 1, let obj = link as? Object {
          fields = ["id", "origin_id", "origin_slot", "target_id", "target_slot"].compactMap {
            obj[$0] as? Int
          }
        } else if version == 0.4, let values = link as? [Any], values.count == 6 {
          fields = values.prefix(5).compactMap { $0 as? Int }
        } else {
          throw ResonaError.invalidGraph
        }
        guard fields.count == 5, seen.insert(fields[0]).inserted else {
          throw ResonaError.invalidGraph
        }
        try add(fields[1], fields[2], fields[3], fields[4])
      }
    } else {
      for (id, item) in raw {
        guard let inputs = item["inputs"] as? Object else { throw ResonaError.invalidGraph }
        for (key, value) in inputs {
          guard key.hasPrefix("in_"), let slot = Int(key.dropFirst(3)), let pair = value as? [Any],
            pair.count == 2,
            let string = pair[0] as? String, let source = Int(string), let outlet = pair[1] as? Int
          else { throw ResonaError.invalidGraph }
          try add(source, outlet, id, slot)
        }
      }
    }
    for (i, pair) in raw.enumerated() {
      let slots = incoming[pair.0] ?? [:]
      try require(Set(slots.keys) == Set(graph.nodes[i].action.inputs.indices))
      graph.nodes[i].inputs = slots.sorted { $0.key < $1.key }.map(\.value)
    }
    _ = try graph.plan()
    return graph
  }
}
