import CryptoSwift
import Foundation

extension Project {
  static func importFile(_ url: URL) throws -> Project {
    var project = try importKeys(Data(contentsOf: url))
    // Preserve the previous controller reservation when migrating an export with its state.
    let state = url.deletingLastPathComponent().appendingPathComponent("mesh-state.keys.json")
    if FileManager.default.fileExists(atPath: state.path) {
      struct State: Decodable { let counters: [String: Int] }
      let previous = try JSONDecoder().decode(State.self, from: Data(contentsOf: state))
      project.sequenceFloor = previous.counters["1"]
      try project.validate()
    }
    return project
  }

  static func importKeys(_ data: Data) throws -> Project {
    struct Export: Decodable {
      struct Light: Decodable {
        let address: String
        let name: String
        let profile: String?
        let color: Bool?
      }
      let net_key: String
      let app_key: String
      let lights: [Light]
    }
    guard let file = try? JSONDecoder().decode(Export.self, from: data),
      [file.net_key, file.app_key].allSatisfy({ $0.utf8.count == 32 && $0.allSatisfy(\.isHexDigit) }
      )
    else { throw Failure("Choose the original bridge.keys.json with mesh keys and lights.") }
    let fixtures = try file.lights.map { light -> Fixture in
      guard light.address.count <= 4, light.address.allSatisfy(\.isHexDigit),
        let address = Int(light.address, radix: 16),
        var fixture = Cloud.fixture(["address": address, "name": light.name])
      else {
        throw Failure("Invalid fixture address in bridge.keys.json.")
      }
      if light.profile?.lowercased() == "storm80c" { fixture.storm = true }
      fixture.color = light.color ?? (fixture.storm || fixture.color)
      return fixture
    }
    // The old export's src is the previous bridge address. Use the tested 0001 controller.
    let project = Project(
      name: "Imported lights", net: Bytes(hex: file.net_key),
      app: Bytes(hex: file.app_key), fixtures: fixtures.sorted { $0.address < $1.address })
    try project.validate()
    return project
  }
}

extension Files {
  static func deviceID(
    defaults: UserDefaults = .standard,
    legacy: URL = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".config/sidus-bridge/device-id")
  ) -> String {
    let original = try? String(contentsOf: legacy, encoding: .utf8).trimmingCharacters(
      in: .whitespacesAndNewlines)
    let id =
      [original, defaults.string(forKey: "deviceID")].compactMap { $0 }
      .first { UUID(uuidString: $0) != nil } ?? UUID().uuidString
    defaults.set(id, forKey: "deviceID")
    return id
  }
}
