import CryptoSwift
import Foundation

struct Failure: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

struct Fixture: Codable {
  var address: Int
  var name: String
  var storm: Bool
  var color: Bool
  var range: ClosedRange<Int> { storm ? 1800...20000 : color ? 1800...10000 : 2700...6500 }
}

struct Project: Codable {
  let name: String
  let net: Bytes
  let app: Bytes
  let fixtures: [Fixture]
  var sequenceFloor: Int?

  func validate() throws {
    guard (0...0xffffff).contains(sequenceFloor ?? 0) else {
      throw Failure("Invalid sequence counter")
    }
    guard net.count == 16, app.count == 16, !fixtures.isEmpty, fixtures.count <= 99,
      Set(fixtures.map(\.address)).count == fixtures.count,
      fixtures.allSatisfy({ (2...32767).contains($0.address) })
    else {
      throw Failure("Project needs valid keys and distinct fixture addresses above 0001.")
    }
  }
}

enum Files {
  static let root = FileManager.default.urls(
    for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("SidusHomeBridge")
  static let config = root.appendingPathComponent("project.json")
  static func save(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .atomic)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }
}

// One process per user. Reserve before transmitting, skip unused numbers on crash.
final class Counter {
  let url: URL
  private var last: Int
  private var limit: Int
  init(url: URL, floor: Int) throws {
    self.url = url
    var saved = 0
    if FileManager.default.fileExists(atPath: url.path) {
      saved = try JSONDecoder().decode(Int.self, from: Data(contentsOf: url))
    }
    guard (0...0xffffff).contains(saved), (0...0xffffff).contains(floor) else {
      throw Failure("Invalid sequence counter")
    }
    last = max(saved, floor)
    limit = last
  }
  func next() throws -> Int {
    guard last < 0xffffff else { throw Failure("Mesh sequence exhausted") }
    if last == limit {
      let end = min(0xffffff, last + 32)
      try Files.save(JSONEncoder().encode(end), to: url)
      limit = end
    }
    last += 1
    return last
  }
  static func localFloor() -> Int {
    // Include prior Mac tests when migrating. A remote Mac cannot see these files.
    let home = FileManager.default.homeDirectoryForCurrentUser
    let prefs = home.appendingPathComponent(
      "Library/Containers/com.siduslink.cn.Acrux.hd/Data/Library/Preferences/com.siduslink.cn.Acrux.hd.plist"
    )
    let app = NSDictionary(contentsOf: prefs)?["currenProvisionerSno_key"] as? Int
    return max(4096, app ?? 0)
  }
}

typealias JSON = [String: Any]

final class Cloud {
  private let session: URLSession
  private let device: String
  private var token: String?
  private(set) var logoutFailed = false
  init(session: URLSession = URLSession(configuration: .ephemeral), device: String) {
    self.session = session
    self.device = device
  }
  private func call(_ path: String, _ query: [String: String] = [:], body: JSON? = nil) async throws
    -> JSON
  {
    var url = URLComponents(string: "https://us.sidus.link" + path)!
    if !query.isEmpty { url.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
    var request = URLRequest(url: url.url!, timeoutInterval: 20)
    request.allHTTPHeaderFields = [
      "Accept": "*/*", "Content-Type": "application/json",
      "User-Agent":
        "SidusLinkPro/2.4.21 (com.siduslink.cn.Acrux.hd; build:2; iOS) Alamofire/5.12.0",
      "platform": "0", "request_source": "2", "device_ui_type": "3", "product_version": "2.4.21",
      "device_identifier": device, "device_name": "sidus-bridge", "device_language": "en",
    ]
    if let token { request.setValue(token, forHTTPHeaderField: "token") }
    if let body {
      request.httpMethod = "POST"
      request.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200,
      let obj = try JSONSerialization.jsonObject(with: data) as? JSON
    else {
      throw Failure("Unexpected Sidus response.")
    }
    let code = obj["code"] as? Int
    guard code == 20000 else {
      if code == 40009 {
        throw Failure(
          "Sidus sign-in limit reached (40009). Avoid repeated attempts. Wait about an hour or import bridge.keys.json offline from the lightbulb menu."
        )
      }
      throw Failure("Sidus rejected \(path) (code \(code ?? -1)). Check account and region.")
    }
    return obj["data"] as? JSON ?? [:]
  }

  func login(email: String, password: String, area: String) async throws -> [Project] {
    logoutFailed = false
    let user = try await call(
      "/uc/user/login", body: ["email": email, "password": password, "area": area.uppercased()])
    guard let auth = user["token"] as? String, !auth.isEmpty else {
      throw Failure("Missing Sidus session")
    }
    token = auth
    let result: Result<[Project], Error>
    do { result = .success(try await projects()) } catch { result = .failure(error) }
    var logout: JSON = ["device_identifier": device, "userid": NSNull()]
    if let id = user["id"], let n = Int(String(describing: id)) { logout["userid"] = n }
    do { _ = try await call("/uc/user/logout", body: logout) } catch { logoutFailed = true }
    token = nil
    return try result.get()
  }

  private func projects() async throws -> [Project] {
    let folders = try await call("/slp/v1/folders", ["updateTime": "0"])
    var result: [Project] = []
    for folder in folders["existing"] as? [JSON] ?? [] {
      guard let id = folder["folderUUID"] as? String else { continue }
      let data = try await call(
        "/slp/v1/folderInfoConflict",
        [
          "folderUUID": id, "fixtureUpdateTime": "0",
          "groupUpdateTime": "0", "projectUpdateTime": "0", "quickshotUpdateTime": "0",
        ])
      guard let contents = data["existing"] as? JSON else { continue }
      for row in contents["projects"] as? [JSON] ?? [] {
        guard let uuid = row["projectUUID"] as? String,
          let nk = row["netKey"] as? String, let ak = row["appKey"] as? String,
          nk.count == 32, ak.count == 32, nk.allSatisfy(\.isHexDigit), ak.allSatisfy(\.isHexDigit)
        else { continue }
        var lights = (contents["fixtures"] as? [JSON] ?? []).filter {
          $0["projectUUID"] as? String == uuid
        }
        if lights.isEmpty {
          var query = ["projectUUID": uuid]
          for key in [
            "actionViewSlot", "cueFixtureParam", "cueFixturePartitionParam", "cueMaster",
            "cueStack", "cue", "fixture", "group", "quickshot",
          ] {
            query[key + "UpdateTime"] = "0"
          }
          let info = try await call("/slp/v2/projectInfo", query)
          let fixture = info["fixture"] as? JSON
          let items = fixture?["fixtures"] as? JSON
          lights = (items?["existing"] as? [JSON] ?? []).filter {
            ($0["projectUUID"] as? String ?? uuid) == uuid
          }
        }
        let project = Project(
          name: row["name"] as? String ?? "Studio", net: Bytes(hex: nk), app: Bytes(hex: ak),
          fixtures: lights.compactMap(Self.fixture).sorted { $0.address < $1.address })
        if (try? project.validate()) != nil { result.append(project) }
      }
    }
    guard !result.isEmpty else {
      throw Failure("No projects with usable mesh keys and fixture addresses.")
    }
    return result
  }

  static func fixture(_ row: JSON) -> Fixture? {
    for field in ["address", "nodeAddress", "meshAddress", "unicastAddress", "elementAddress"] {
      guard let value = row[field] else { continue }
      let text = String(describing: value).lowercased().trimmingCharacters(in: .whitespaces)
      guard let a = Int(text) ?? Int(text.replacingOccurrences(of: "0x", with: ""), radix: 16),
        (2...32767).contains(a)
      else { continue }
      let model = row["model"] as? String ?? ""
      let label = row["name"] as? String ?? row["fixtureName"] as? String ?? model
      let name = label.replacingOccurrences(
        of: "[-_ ]?[a-fA-F0-9]{6}$", with: "", options: .regularExpression)
      let description = (model + " " + label).lowercased()
      let storm = description.contains("80c") || model.uppercased() == "000N5"
      return Fixture(
        address: a, name: name.isEmpty ? "Light \(a)" : name, storm: storm,
        color: storm || description.range(of: "[0-9]+c\\b", options: .regularExpression) != nil)
    }
    return nil
  }
}
