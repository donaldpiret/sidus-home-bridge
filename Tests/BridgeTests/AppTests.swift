import Foundation
import HAP
import XCTest

@testable import SidusHomeBridge

private final class FakeSidus: URLProtocol {
  static var errors = [String: Int]()
  static var paths = [String]()
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let url = request.url!
    Self.paths.append(url.path)
    XCTAssertEqual(url.host, "us.sidus.link")
    if url.path != "/uc/user/login" {
      XCTAssertEqual(request.value(forHTTPHeaderField: "token"), "test-token")
    }
    let data: JSON
    switch url.path {
    case "/uc/user/login": data = ["token": "test-token", "id": 123]
    case "/slp/v1/folders": data = ["existing": [["folderUUID": "f"]]]
    case "/slp/v1/folderInfoConflict":
      let key = String(repeating: "ab", count: 16)
      data = [
        "existing": [
          "projects": [["projectUUID": "p", "netKey": key, "appKey": key, "name": "Studio"]]
        ]
      ]
    case "/slp/v2/projectInfo":
      data = [
        "fixture": [
          "fixtures": [
            "existing": [
              ["address": 3, "name": "LS 300x-ABC123"],
              ["address": "0004", "name": "Lamp", "model": "STORM 80c"],
              ["address": 7, "projectUUID": "other", "name": "Not in this project"],
            ]
          ]
        ]
      ]
    case "/uc/user/logout": data = [:]
    default:
      XCTFail("Unknown endpoint")
      data = [:]
    }
    let reply = try! JSONSerialization.data(withJSONObject: [
      "code": Self.errors[url.path] ?? 20000, "data": data,
    ])
    client?.urlProtocol(
      self,
      didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!,
      cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: reply)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}

final class AppTests: XCTestCase {
  func testOfflineImport() throws {
    let key = String(repeating: "ab", count: 16)
    func file(_ address: String) throws -> Data {
      try JSONSerialization.data(withJSONObject: [
        "net_key": key, "app_key": key,
        "lights": [["address": address, "name": "Studio", "profile": "storm80c"]],
      ])
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("Studio lights.json")
    try file("0010").write(to: url)
    XCTAssertNil(try Project.importFile(url).sequenceFloor)
    let state = folder.appendingPathComponent("mesh-state.keys.json")
    try Data(#"{"counters":{"1":9876}}"#.utf8).write(to: state)
    let project = try Project.importFile(url)
    XCTAssertEqual(project.sequenceFloor, 9876)
    try Data(#"{"counters":{"1":-1}}"#.utf8).write(to: state)
    XCTAssertThrowsError(try Project.importFile(url))
    XCTAssertEqual(project.fixtures.first?.address, 16)
    XCTAssertTrue(project.fixtures.first?.color == true)
    for invalid in ["0001", "zz", "8000"] {
      XCTAssertThrowsError(try Project.importKeys(file(invalid)))
    }
    XCTAssertThrowsError(try Project.importKeys(Data()))
  }

  func testStableIdentity() throws {
    let name = UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(UUID().uuidString, forKey: "deviceID")
    try (name + "\n").write(to: url, atomically: true, encoding: .utf8)
    XCTAssertEqual(Files.deviceID(defaults: defaults, legacy: url), name)
    try FileManager.default.removeItem(at: url)
    XCTAssertEqual(Files.deviceID(defaults: defaults, legacy: url), name)
  }

  func testLimitAndLogoutFailure() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FakeSidus.self]
    let client = Cloud(session: URLSession(configuration: config), device: "test")
    FakeSidus.paths = []
    FakeSidus.errors = ["/uc/user/login": 40009]
    defer { FakeSidus.errors = [:] }
    do {
      _ = try await client.login(email: "e", password: "p", area: "SG")
      XCTFail("Expected limit")
    } catch { XCTAssertTrue(error.localizedDescription.contains("40009")) }
    XCTAssertEqual(FakeSidus.paths, ["/uc/user/login"])
    FakeSidus.errors = ["/uc/user/logout": 40001]
    let projects = try await client.login(email: "e", password: "p", area: "SG")
    XCTAssertEqual(projects.count, 1)
    XCTAssertTrue(client.logoutFailed)
  }

  func testLoginAndLogout() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FakeSidus.self]
    let client = Cloud(session: URLSession(configuration: config), device: "test")
    let result = try await client.login(email: "email", password: "test-password", area: "sg")
    let project = try XCTUnwrap(result.first)
    XCTAssertEqual(project.fixtures.map(\.address), [3, 4])
    XCTAssertEqual(project.fixtures.map(\.name), ["LS 300x", "Lamp"])
    XCTAssertTrue(project.fixtures[1].storm)
    XCTAssertEqual(FakeSidus.paths.last, "/uc/user/logout")
    let text = String(decoding: try JSONEncoder().encode(project), as: UTF8.self)
    XCTAssertFalse(text.contains("test-password") || text.contains("test-token"))
  }
  func testCounter() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let counter = try Counter(url: file, floor: 1031)
    XCTAssertEqual(try counter.next(), 1032)
    XCTAssertEqual(try counter.next(), 1033)
    XCTAssertEqual(try Counter(url: file, floor: 0).next(), 1064)
    XCTAssertThrowsError(try Counter(url: file, floor: 0xffffff).next())
    try Data("corrupt".utf8).write(to: file)
    XCTAssertThrowsError(try Counter(url: file, floor: 0))
  }
  func testHomeBridgePairingAndMapping() throws {
    let config = Project(
      name: "Studio", net: Array(0...15), app: Array(0...15),
      fixtures: [
        Fixture(address: 3, name: "LS 300x", storm: false, color: false),
        Fixture(address: 4, name: "STORM 80c", storm: true, color: true),
      ])
    let memory = PairingStore(
      FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    defer { try? FileManager.default.removeItem(at: memory.path) }
    let counter = try Counter(url: URL(fileURLWithPath: "/dev/null/unused"), floor: 0)
    let first = try HomeBridge(project: config, counter: counter, storage: memory)
    let second = try HomeBridge(project: config, counter: counter, storage: memory)
    XCTAssertEqual(first.device.setupURI, second.device.setupURI)
    XCTAssertEqual(second.device.accessories.count, 3)
    XCTAssertNil(first.bulbs[0].service.hue)
    let bulb = first.bulbs[1]
    bulb.service.powerState.value = true
    bulb.change(.powerState)
    bulb.service.brightness?.value = 10
    bulb.change(.brightness)
    XCTAssertEqual(bulb.flush(), [.power(true), .brightness(10)])
    bulb.service.hue?.value = 240
    bulb.service.saturation?.value = 100
    bulb.change(.hue)
    XCTAssertEqual(bulb.flush(), [.color(10, 240, 100)])
    bulb.service.colorTemperature?.value = 250
    bulb.change(.colorTemperature)
    XCTAssertEqual(bulb.flush(), [.white(10, 4000)])
    bulb.observe([38, 0xda, 1, 0, 0, 0, 0x40, 1, 0x94, 0x02, 0x02])
    XCTAssertEqual(bulb.service.brightness?.value, 1)
    XCTAssertEqual(bulb.service.colorTemperature?.value, 313)
    bulb.service.powerState.value = false
    bulb.change(.powerState)
    XCTAssertEqual(bulb.flush(), [.power(false)])
  }
}
