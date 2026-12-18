import AppKit
import CoreImage
import CryptoSwift
import ServiceManagement
import UniformTypeIdentifiers

final class App: NSObject, NSApplicationDelegate {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  let menu = NSMenu()
  var home: HomeBridge?
  var status = "Setup required" { didSet { refresh() } }
  var busy = false
  var lockFD: Int32 = -1

  func applicationDidFinishLaunching(_ note: Notification) {
    do {
      umask(0o077)
      try FileManager.default.createDirectory(
        at: Files.root, withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      lockFD = open(Files.root.appendingPathComponent("running.lock").path, O_CREAT | O_RDWR, 0o600)
      guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
        throw Failure("Another bridge may be running.")
      }
      item.button?.image = NSImage(
        systemSymbolName: "lightbulb.led", accessibilityDescription: "Sidus Home Bridge")
      if item.button?.image == nil { item.button?.title = "Sidus" }
      item.menu = menu
      refresh()
      if FileManager.default.fileExists(atPath: Files.config.path) {
        let project = try JSONDecoder().decode(Project.self, from: Data(contentsOf: Files.config))
        try start(project)
      } else {
        setup()
      }
    } catch { show(error.localizedDescription) }
  }
  func start(_ project: Project) throws {
    try project.validate()
    let mesh = try Mesh(net: project.net, app: project.app)
    let folder = Files.root.appendingPathComponent(mesh.networkID.toHexString())
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let counter = try Counter(
      url: folder.appendingPathComponent("counter.json"),
      floor: max(Counter.localFloor(), project.sequenceFloor ?? 0))
    let bridge = try HomeBridge(
      project: project, counter: counter,
      storage: PairingStore(folder.appendingPathComponent("pairing.json")))
    bridge.changed = { [weak self] in self?.refresh() }
    bridge.radio.status = { [weak self] text in self?.status = text }
    try bridge.start()
    home = bridge
    status = "Starting Bluetooth…"
    if !UserDefaults.standard.bool(forKey: "askedLoginItem") {
      if SMAppService.mainApp.status == .notRegistered {
        toggleLogin()
      } else {
        UserDefaults.standard.set(true, forKey: "askedLoginItem")
      }
      refresh()
    }
  }
  func refresh() {
    menu.removeAllItems()
    func entry(_ text: String, _ selector: Selector? = nil) -> NSMenuItem {
      let row = NSMenuItem(title: text, action: selector, keyEquivalent: "")
      row.target = self
      menu.addItem(row)
      return row
    }
    _ = entry("Sidus Home Bridge")
    _ = entry(status)
    menu.addItem(.separator())
    if let home {
      for b in home.bulbs {
        _ = entry(String(format: "%04X   %@", b.fixture.address, b.fixture.name))
      }
      menu.addItem(.separator())
      if home.device.isPaired {
        _ = entry("Paired with Apple Home")
      } else {
        _ = entry("Pair with Apple Home…", #selector(pair))
      }
      _ = entry("Reconnect Bluetooth", #selector(reconnect))
    }
    if !busy {
      _ = entry("Import Bridge Configuration…", #selector(importFile))
      _ = entry(home == nil ? "Sign in to Sidus Link…" : "Refresh project…", #selector(login))
    }
    let state = SMAppService.mainApp.status
    let row = entry(
      state == .requiresApproval ? "Approve in Login Items…" : "Launch at Login",
      #selector(toggleLogin))
    row.state = state == .enabled ? .on : .off
    _ = entry("Quit Sidus Home Bridge", #selector(quit))
  }

  @objc func reconnect() { home?.radio.reset("Reconnecting…") }
  @objc func quit() { NSApp.terminate(nil) }
  func applicationWillTerminate(_ note: Notification) {
    home?.radio.reset("Stopping", retry: false)
    try? home?.server?.stop()
  }
  @objc func toggleLogin() {
    do {
      let service = SMAppService.mainApp
      switch service.status {
      case .enabled: try service.unregister()
      case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
      default: try service.register()
      }
      UserDefaults.standard.set(true, forKey: "askedLoginItem")
      refresh()
    } catch {
      show(
        "Add SidusHomeBridge to System Settings → General → Login Items. "
          + error.localizedDescription)
    }
  }
  func show(_ text: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = "Sidus Home Bridge"
    alert.informativeText = text
    alert.runModal()
  }
  @objc func pair() {
    guard let device = home?.device, !device.isPaired else { return }
    let alert = NSAlert()
    alert.messageText = "Pair with Apple Home"
    alert.informativeText =
      "In Home, tap + → Add Accessory. Scan the code or enter " + device.setupCode
    if let qr = CIFilter(
      name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(device.setupURI.utf8)])?
      .outputImage
    {
      let image = NSImageView(frame: NSRect(x: 0, y: 0, width: 240, height: 240))
      let scaled = qr.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
      let canvas = NSImage(size: scaled.extent.size)
      canvas.addRepresentation(NSCIImageRep(ciImage: scaled))
      image.image = canvas
      image.imageScaling = .scaleProportionallyUpOrDown
      alert.accessoryView = image
    }
    NSApp.activate(ignoringOtherApps: true)
    alert.runModal()
  }
  func use(_ project: Project) throws {
    try project.validate()
    try Files.save(JSONEncoder().encode(project), to: Files.config)
    if home == nil {
      try start(project)
    } else {
      show("Saved. Quit and reopen Sidus Home Bridge to load this project.")
    }
  }

  func setup() {
    let alert = NSAlert()
    alert.messageText = "Set up Sidus Home Bridge"
    alert.informativeText =
      "Choose a bridge configuration file to work offline, or sign in once to choose a Sidus project."
    alert.addButton(withTitle: "Import Bridge Configuration…")
    alert.addButton(withTitle: "Sign In…")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate(ignoringOtherApps: true)
    switch alert.runModal() {
    case .alertFirstButtonReturn:
      importFile()
    case .alertSecondButtonReturn: login()
    default: break
    }
  }

  @objc func importFile() {
    let panel = NSOpenPanel()
    panel.title = "Choose a Bridge Configuration"
    panel.prompt = "Review"
    panel.message = "Select the JSON file exported by your bridge, such as bridge.keys.json."
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    panel.allowedContentTypes = [.json]
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK, let url = panel.url { loadKeys(url) }
  }

  func loadKeys(_ url: URL) {
    do {
      let project = try Project.importFile(url)
      let alert = NSAlert()
      alert.messageText = "Use these lights offline?"
      alert.informativeText =
        url.lastPathComponent + "\n" + project.fixtures.map(\.name).joined(separator: ", ")
        + "\n\nStop the old bridge and quit Sidus Link first. This bridge uses controller 0001. Running both can cause lights to ignore commands."
      alert.addButton(withTitle: "Use Lights")
      alert.addButton(withTitle: "Cancel")
      if alert.runModal() == .alertFirstButtonReturn { try use(project) }
    } catch { show(error.localizedDescription) }
  }

  @objc func login() {
    guard !busy else { return }
    let alert = NSAlert()
    alert.messageText = "Connect your Sidus Link project"
    alert.informativeText =
      "Use your Sidus Link account and region. Your password is sent to Sidus and is never saved."
    let email = NSTextField()
    let password = NSSecureTextField()
    let area = NSTextField(string: "SG")
    email.placeholderString = "Email"
    password.placeholderString = "Password"
    area.placeholderString = "Account region, e.g. SG"
    let stack = NSStackView(views: [email, password, area])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 9
    for field in [email, password, area] {
      field.widthAnchor.constraint(equalToConstant: 320).isActive = true
    }
    stack.frame.size = NSSize(width: 320, height: 95)
    alert.accessoryView = stack
    alert.addButton(withTitle: "Sign In")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = email
    NSApp.activate(ignoringOtherApps: true)
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let account = email.stringValue.trimmingCharacters(in: .whitespaces)
    let secret = password.stringValue
    password.stringValue = ""
    let region = area.stringValue.trimmingCharacters(in: .whitespaces)
    guard !account.isEmpty, !secret.isEmpty, region.count == 2 else {
      show("Enter an email, password and two-letter region.")
      return
    }
    let id = Files.deviceID()
    busy = true
    let previous = status
    status = "Signing in…"
    Task { @MainActor in
      defer {
        self.busy = false
        self.refresh()
      }
      do {
        let client = Cloud(device: id)
        let projects: [Project]
        do {
          defer {
            if client.logoutFailed {
              self.show(
                "Sidus did not confirm logout. The session may still count toward your sign-in limit. Avoid repeated sign-ins."
              )
            }
          }
          projects = try await client.login(
            email: account, password: secret, area: region)
        }
        self.status = previous
        let choice = NSAlert()
        choice.messageText = "Choose one project"
        choice.informativeText =
          "Use this bridge as the only active controller. It sends from 0001. Other Sidus apps can lose control if they reuse the same counter. Stop the old bridge first."
        let list = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 350, height: 28))
        for (i, p) in projects.enumerated() {
          list.addItem(
            withTitle: "\(i+1). \(p.name) — " + p.fixtures.map(\.name).joined(separator: ", "))
        }
        choice.accessoryView = list
        choice.addButton(withTitle: "Use Project")
        choice.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard choice.runModal() == .alertFirstButtonReturn else { return }
        try self.use(projects[list.indexOfSelectedItem])
      } catch {
        self.status = previous
        self.show(error.localizedDescription)
      }
    }
  }
}

if CommandLine.arguments.contains("--self-test") {
  let mesh = try Mesh(net: Array(0...15), app: Array(0...15))
  let frame = try mesh.frame(LightCommand.power(true).bytes(storm: true), to: 4, seq: 1018, iv: 11)
  guard frame.toHexString() == "009c9b11568e3c757f12c24c14f9b75798dfdb844908276b84a9a33be646" else {
    exit(1)
  }
  print("Sidus Home Bridge offline self-test passed.")
  exit(0)
}

let application = NSApplication.shared
let delegate = App()
application.setActivationPolicy(.accessory)
application.delegate = delegate
application.run()
