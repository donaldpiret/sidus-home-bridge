import CryptoSwift
import XCTest

@testable import SidusHomeBridge

final class ProtocolTests: XCTestCase {
  func testProvisioner() throws {
    let mesh = try Mesh(net: Array(0...15), app: Array(0...15))
    XCTAssertEqual(mesh.stableIV(Bytes(hex: "010100a6d6453342711b5c0000000bafbfc7daa523d13e")), 11)
    XCTAssertEqual(
      try mesh.frame([0, 0], to: 0, seq: 1016, iv: 11).toHexString(),
      "029cf69846f6093f03ab00ebbdacbcafe8f56f2e")
    XCTAssertEqual(
      try mesh.frame([1, 0, 1, 255, 255], to: 0, seq: 1017, iv: 11).toHexString(),
      "029cfc1de24755a9cb41cdeda7bd46d20748cda462a3fe")
    XCTAssertEqual(
      try mesh.frame(LightCommand.power(true).bytes(storm: true), to: 4, seq: 1018, iv: 11)
        .toHexString(),
      "009c9b11568e3c757f12c24c14f9b75798dfdb844908276b84a9a33be646")
    let result = try mesh.open(Bytes(hex: "029cb1737eeaefa061d87c826c9cf6e96c93d834e1c8"), iv: 11)
    XCTAssertEqual(result?.src, 4)
    XCTAssertEqual(result?.message, [3, 0, 0, 2])
    let reply = Bytes(hex: "009c9e047fd30c9c45e9efc825b3d790745371daa6d46c63503df0ef5704")
    XCTAssertEqual(try mesh.open(reply, iv: 11)?.message.first, 38)
    var bad = reply
    bad[29] ^= 1
    XCTAssertNil(try? mesh.open(bad, iv: 11))
  }
  func testCommands() {
    XCTAssertEqual(
      LightCommand.white(38, 6580).bytes(storm: true).toHexString(), "26be00000000882c295f82")
    XCTAssertEqual(
      LightCommand.brightness(18).bytes(storm: true).toHexString(), "26bc000000000000002d8f")
    XCTAssertEqual(
      LightCommand.color(10, 240, 100).bytes(storm: true).toHexString(), "2612000020051c191e1981")
  }
}
