import CryptoSwift
import XCTest

@testable import SidusHomeBridge

// Optional offline comparison. The private fixture file and trace never ship.
final class ReferenceTests: XCTestCase {
  func testNativeRecording() throws {
    guard let directory = ProcessInfo.processInfo.environment["SIDUS_REFERENCE"] else {
      throw XCTSkip("No private native recording configured")
    }
    let root = URL(fileURLWithPath: directory)
    let project = try Project.importFile(root.appendingPathComponent("bridge.keys.json"))
    XCTAssertEqual(project.fixtures.map(\.address), [3, 4])
    XCTAssertTrue(project.fixtures.last?.storm == true)
    let mesh = try Mesh(net: project.net, app: project.app)
    let rows =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: root.appendingPathComponent("captures/swift-reference.json")))
      as! [[Any]]
    var matches = 0
    for r in rows {
      let command: LightCommand
      switch r[2] as! Int {
      case 140: command = .power(r[5] as! Int == 1)
      case 143: command = .brightness(r[3] as! Int)
      case 130: command = .white(r[3] as! Int, r[4] as! Int)
      case 10: command = .battery
      default: continue
      }
      let encoded = try mesh.frame(
        command.bytes(storm: true), to: r[1] as! Int, seq: r[0] as! Int, iv: 0)
      if encoded.toHexString() == r[6] as! String { matches += 1 }
    }
    XCTAssertEqual(matches, 57)
  }
}
