import CoreBluetooth
import Foundation

// CoreBluetooth and all state transitions run on the main queue. A new
// connection invalidates scheduled transmissions from the previous session.
final class Radio: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  enum Phase {
    case idle, scanning, opening, subscribing, waiting, filter, addresses, settling, ready
  }
  private var phase = Phase.idle
  private var central: CBCentralManager!
  private var peer: CBPeripheral?
  private var fallback: CBPeripheral?
  private var input: CBCharacteristic?
  private var subscriptions: [CBCharacteristic] = []
  private var latestBeacon: Bytes?
  private var iv = 0
  private var proxy = 0
  private var attempt = 0
  private var generation = 0
  private var timeout: DispatchWorkItem?
  private var fragments: Bytes = []
  private var writes: [(Int, Bytes)] = []
  private var repeatingPower: [Int: Int] = [:]
  private var nextCommand = 0
  private let mesh: Mesh
  private let counter: Counter
  private let lights: [Fixture]
  var status: (String) -> Void = { _ in }
  var report: (Int, Bytes) -> Void = { _, _ in }
  var ready: Bool { phase == .ready }

  init(project: Project, counter: Counter) throws {
    mesh = try Mesh(net: project.net, app: project.app)
    lights = project.fixtures
    self.counter = counter
    super.init()
  }
  func start() { central = CBCentralManager(delegate: self, queue: .main) }

  private func later(_ seconds: Double, _ task: @escaping () -> Void) {
    let token = generation
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
      if self?.generation == token { task() }
    }
  }
  private func watchdog(_ seconds: Double, _ reason: String) {
    timeout?.cancel()
    let job = DispatchWorkItem { [weak self] in self?.reset(reason) }
    timeout = job
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: job)
  }
  func reset(_ reason: String, retry: Bool = true) {
    generation += 1
    timeout?.cancel()
    if central.isScanning { central.stopScan() }
    let old = peer
    peer = nil
    old?.delegate = nil
    if let old, old.state != .disconnected { central.cancelPeripheralConnection(old) }
    input = nil
    latestBeacon = nil
    subscriptions.removeAll()
    fragments.removeAll()
    repeatingPower.removeAll()
    writes.removeAll()
    phase = .idle
    proxy = 0
    status(reason)
    if retry && central.state == .poweredOn { later(4) { self.scan() } }
  }
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    reset(
      central.state == .unauthorized
        ? "Allow Bluetooth in System Settings" : "Waiting for Bluetooth", retry: false)
    if central.state == .poweredOn { scan() }
  }
  private func scan() {
    guard central.state == .poweredOn, phase == .idle else { return }
    phase = .scanning
    status("Looking for lights…")
    fallback = nil
    central.scanForPeripherals(withServices: nil)
    watchdog(25, "No available mesh proxy · retrying")
  }
  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any], rssi RSSI: NSNumber
  ) {
    guard phase == .scanning,
      let services = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data],
      let data = services[CBUUID(string: "1828")],
      mesh.matches(Bytes(data), addresses: lights.map(\.address))
    else { return }
    let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
    if name == "SLCK Light" || !lights.contains(where: { $0.storm }) {
      connect(peripheral)
    } else if fallback == nil {
      fallback = peripheral
      later(3) { if self.phase == .scanning { self.connect(peripheral) } }
    }
  }
  private func connect(_ p: CBPeripheral) {
    central.stopScan()
    phase = .opening
    peer = p
    p.delegate = self
    status("Connecting to " + (p.name ?? "proxy"))
    watchdog(20, "Connection timed out · retrying")
    central.connect(p)
  }
  func centralManager(
    _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
  ) {
    if peripheral === peer { reset("Connection failed · retrying") }
  }
  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    if peripheral === peer { reset("Disconnected · retrying") }
  }
  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    if peer === peripheral { peripheral.discoverServices(nil) }
  }
  private var pending = 0
  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    guard p === peer else { return }
    guard error == nil, let services = p.services, !services.isEmpty else {
      reset("Service discovery failed")
      return
    }
    pending = services.count
    for service in services { p.discoverCharacteristics(nil, for: service) }
  }
  func peripheral(
    _ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard p === peer, phase == .opening else { return }
    pending -= 1
    guard pending == 0 else { return }
    let chars = (p.services ?? []).flatMap { $0.characteristics ?? [] }
    func find(_ uuid: String) -> CBCharacteristic? {
      chars.first { $0.uuid == CBUUID(string: uuid) }
    }
    guard let tx = find("2ADD"), find("2ADE") != nil else {
      reset("Missing mesh proxy service")
      return
    }
    input = tx
    subscriptions = ["2ADC", "2ADE", "FF02", "2ADC", "2ADE"].compactMap(find)
    phase = .subscribing
    subscribe()
  }
  private func subscribe() {
    guard let c = subscriptions.first else {
      phase = .waiting
      if latestBeacon != nil { prepare() }
      return
    }
    let duplicate = c.isNotifying
    peer?.setNotifyValue(true, for: c)
    if duplicate {
      later(0.35) {
        if self.phase == .subscribing && self.subscriptions.first === c {
          self.subscriptions.removeFirst()
          self.subscribe()
        }
      }
    }
  }
  func peripheral(
    _ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?
  ) {
    guard p === peer, phase == .subscribing, subscriptions.first === c else { return }
    if !c.isNotifying && c.uuid == CBUUID(string: "2ADE") {
      reset("Proxy notifications unavailable")
      return
    }
    subscriptions.removeFirst()
    subscribe()
  }
  func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
    guard p === peer, c.uuid == CBUUID(string: "2ADE"), let data = c.value, let byte = data.first
    else { return }
    let type = byte & 63
    switch byte >> 6 {
    case 0: fragments = Bytes(data)
    case 1:
      fragments = [type] + data.dropFirst()
      return
    default:
      guard fragments.first == type, fragments.count + data.count <= 67 else {
        fragments = []
        return
      }
      fragments += data.dropFirst()
      if byte >> 6 == 2 { return }
    }
    let frame = fragments
    fragments = []
    if type == 1 {
      guard let index = mesh.stableIV(frame) else {
        reset("Unsupported or unauthenticated beacon")
        return
      }
      if phase != .subscribing && phase != .waiting && index != iv {
        reset("Mesh IV changed")
        return
      }
      latestBeacon = frame
      if phase == .waiting { prepare() }
      return
    }
    guard let packet = try? mesh.open(frame, iv: iv) else { return }
    if type == 2 {
      guard lights.contains(where: { $0.address == packet.src }) else { return }
      if phase == .filter && packet.message == [3, 0, 0, 0] {
        proxy = packet.src
        phase = .addresses
        attempt = 0
        configure()
      } else if phase == .addresses && packet.src == proxy && packet.message == [3, 0, 0, 2] {
        phase = .settling
        timeout?.cancel()
        later(1.5) {
          self.phase = .ready
          self.status(String(format: "Connected via %04X", self.proxy))
          self.send(.query, to: 65535)
        }
      }
    } else if ready {
      report(packet.src, packet.message)
    }
  }
  private func prepare() {
    guard let beacon = latestBeacon, let index = mesh.stableIV(beacon) else { return }
    iv = index
    phase = .filter
    attempt = 0
    later(0.5) {
      self.enqueue(beacon)
      self.later(0.1) { self.configure() }
    }
  }
  private func configure() {
    if attempt >= 2 {
      reset("Unconfirmed proxy filter · retrying")
      return
    }
    attempt += 1
    let step = phase
    transmit(step == .filter ? [0, 0] : [1, 0, 1, 255, 255], 0)
    let current = attempt
    later(2) { if self.phase == step && self.attempt == current { self.configure() } }
  }
  private func transmit(_ bytes: Bytes, _ address: Int) {
    do { enqueue(try mesh.frame(bytes, to: address, seq: counter.next(), iv: iv)) } catch {
      reset("Mesh write failed · " + error.localizedDescription, retry: false)
    }
  }
  private func enqueue(_ bytes: Bytes) {
    guard let p = peer else { return }
    let size = p.maximumWriteValueLength(for: .withoutResponse)
    guard size > 1, writes.count < 32 else {
      reset("Bluetooth stalled · retrying")
      return
    }
    if bytes.count <= size {
      writes.append((generation, bytes))
    } else {
      for offset in stride(from: 1, to: bytes.count, by: size - 1) {
        let end = min(offset + size - 1, bytes.count)
        let sar: UInt8 = offset == 1 ? 64 : end == bytes.count ? 192 : 128
        writes.append((generation, [sar | bytes[0]] + bytes[offset..<end]))
      }
    }
    peripheralIsReady(toSendWriteWithoutResponse: p)
  }
  func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
    guard p === peer, let input else { return }
    while !writes.isEmpty && p.canSendWriteWithoutResponse {
      let (token, bytes) = writes.removeFirst()
      if token == generation { p.writeValue(Data(bytes), for: input, type: .withoutResponse) }
    }
  }
  func send(_ command: LightCommand, to address: Int) {
    guard ready else { return }
    let storm = lights.first { $0.address == address }?.storm ?? false
    let bytes = command.bytes(storm: storm)
    transmit(bytes, address)
    if command.power {
      nextCommand += 1
      let id = nextCommand
      repeatingPower[address] = id
      for delay in [0.102, 0.261] {
        later(delay) {
          if self.ready && self.repeatingPower[address] == id { self.transmit(bytes, address) }
        }
      }
    }
  }
}
