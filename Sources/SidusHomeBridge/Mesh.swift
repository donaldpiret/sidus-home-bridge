import CryptoSwift
import Foundation

typealias Bytes = [UInt8]
func be(_ n: Int, _ size: Int) -> Bytes {
  (0..<size).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }
}
func number<S: Sequence>(_ b: S) -> Int where S.Element == UInt8 {
  b.reduce(0) { ($0 << 8) | Int($1) }
}

// Bluetooth Mesh Profile sections 3.8–3.9. Only unsegmented access and
// proxy configuration messages are needed by these lighting controls.
struct Mesh {
  let networkID, encryption, privacy, beacon, identity, app: Bytes
  let nid, aid: UInt8
  static let source = 1

  init(net: Bytes, app: Bytes) throws {
    guard net.count == 16, app.count == 16 else { throw Failure("Invalid mesh keys") }
    self.app = app
    func derive(_ salt: String, _ key: Bytes) throws -> Bytes {
      let saltKey = try CMAC(key: Bytes(repeating: 0, count: 16)).authenticate(Array(salt.utf8))
      return try CMAC(key: saltKey).authenticate(key)
    }
    func k1(_ salt: String) throws -> Bytes {
      try CMAC(key: derive(salt, net)).authenticate(Array("id128".utf8) + [1])
    }
    let k = try derive("smk2", net)
    let t = try CMAC(key: k).authenticate([0, 1])
    nid = t[15] & 127
    encryption = try CMAC(key: k).authenticate(t + [0, 2])
    privacy = try CMAC(key: k).authenticate(encryption + [0, 3])
    let n = try CMAC(key: derive("smk3", net)).authenticate(Array("id64".utf8) + [1])
    networkID = Array(n.suffix(8))
    aid = try CMAC(key: derive("smk4", app)).authenticate(Array("id6".utf8) + [1])[15] & 63
    beacon = try k1("nkbk")
    identity = try k1("nkik")
  }

  func matches(_ data: Bytes, addresses: [Int]) -> Bool {
    if data == [0] + networkID { return true }
    guard data.count == 17, data[0] == 1 else { return false }
    for address in addresses {
      let block = Bytes(repeating: 0, count: 6) + data.suffix(8) + be(address, 2)
      if let encrypted = try? AES(key: identity, blockMode: ECB(), padding: .noPadding).encrypt(
        Array(block)),
        encrypted.suffix(8).elementsEqual(data[1...8])
      {
        return true
      }
    }
    return false
  }

  func stableIV(_ packet: Bytes) -> Int? {
    guard packet.count == 23, packet.starts(with: [1, 1, 0] + networkID),
      let mac = try? CMAC(key: beacon).authenticate(Array(packet[2..<15])),
      mac.prefix(8).elementsEqual(packet.suffix(8))
    else { return nil }
    return number(packet[11..<15])
  }

  private func cipher(_ key: Bytes, _ nonce: Bytes, _ count: Int, _ tag: Int) throws -> AES {
    let mode = CCM(iv: nonce, tagLength: tag, messageLength: count)
    return try AES(key: key, blockMode: mode, padding: .noPadding)
  }

  private func mask(_ header: Bytes, _ encrypted: Bytes, _ iv: Int) throws -> Bytes {
    let input = Bytes(repeating: 0, count: 5) + be(iv, 4) + encrypted.prefix(7)
    let pad = try AES(key: privacy, blockMode: ECB(), padding: .noPadding).encrypt(Array(input))
    return zip(header, pad).map { $0 ^ $1 }
  }

  func frame(_ message: Bytes, to dst: Int, seq: Int, iv: Int) throws -> Bytes {
    let proxy = dst == 0
    let common = be(seq, 3) + be(Self.source, 2)
    let tail = be(iv, 4)
    let header: Bytes = [proxy ? 128 : 7] + common
    var body = be(dst, 2)
    if proxy {
      body += message
    } else {
      let nonce = [1, 0] + common + body + tail
      body.append(64 | aid)
      body += try cipher(app, nonce, message.count, 4).encrypt(message)
    }
    let prefix: Bytes = proxy ? [3, 0] : [0, 7]
    let nonce = prefix + common + [0, 0] + tail
    let encrypted = try cipher(encryption, nonce, body.count, proxy ? 8 : 4).encrypt(body)
    let flags: Bytes = [proxy ? 2 : 0, nid | UInt8((iv & 1) << 7)]
    return try flags + mask(header, encrypted, iv) + encrypted
  }

  func open(_ p: Bytes, iv: Int) throws -> (src: Int, dst: Int, message: Bytes)? {
    guard (17...30).contains(p.count), p[0] == 0 || p[0] == 2,
      p[1] == nid | UInt8((iv & 1) << 7)
    else { return nil }
    let proxy = p[0] == 2
    let encrypted = Array(p.dropFirst(8))
    let h = try mask(Array(p[2..<8]), encrypted, iv)
    let src = number(h.suffix(2))
    guard (1...32767).contains(src), proxy ? h[0] == 128 : h[0] < 128 else { return nil }
    let common = Array(h.dropFirst())
    let prefix: Bytes = proxy ? [3, 0] : [0, h[0]]
    let nonce = prefix + common + [0, 0] + be(iv, 4)
    let tag = proxy ? 8 : 4
    guard encrypted.count >= tag + 3 else { return nil }
    let body = try cipher(encryption, nonce, encrypted.count - tag, tag).decrypt(encrypted)
    let dst = number(body.prefix(2))
    if proxy { return dst == 0 ? (src, dst, Array(body.dropFirst(2))) : nil }
    guard body.count >= 8, body[2] == 64 | aid, dst == Self.source || dst == 65535 else {
      return nil
    }
    let upper = Array(body.dropFirst(3))
    let appNonce = [1, 0] + common + be(dst, 2) + be(iv, 4)
    return (src, dst, try cipher(app, appNonce, upper.count - 4, 4).decrypt(upper))
  }
}

enum LightCommand: Equatable {
  case power(Bool)
  case brightness(Int)
  case white(Int, Int)
  case color(Int, Int, Int)
  case query, battery
  var power: Bool {
    if case .power = self { return true }
    return false
  }
  func bytes(storm: Bool) -> Bytes {
    var word: UInt64 = 0
    let type: UInt8
    func intensity(_ b: Int) -> UInt64 { UInt64(min(100, max(0, b)) * 10) << 54 }
    switch self {
    case .power(let on):
      type = 0x8c
      word = on ? 1 << 56 : 0
    case .brightness(let b):
      type = 0x8f
      word = intensity(b)
    case .white(let b, let k):
      type = 0x82
      let t = UInt64((k + 5) / 10)
      let flags: UInt64 = storm ? 0xc88 : 0x140
      word = intensity(b) | (flags << 32)
      word |= t > 1000 ? ((t - 1000) << 44) | (1 << 34) : t << 44
    case .color(let b, let h, let s):
      type = 0x81
      word = intensity(b) | (UInt64(h % 360) << 45) | (UInt64(s) << 38)
      word |= (0x1c << 32) | (10 << 23) | (1 << 21)
    case .query: type = 14
    case .battery: type = 10
    }
    let bytes = (0..<8).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } + [type]
    return [38, bytes.reduce(0, &+)] + bytes
  }
}
