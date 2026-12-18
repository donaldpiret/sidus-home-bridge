import Foundation
import HAP

final class PairingStore: Storage {
  let path: URL
  init(_ path: URL) { self.path = path }
  func read() throws -> Data { try Data(contentsOf: path) }
  func write(_ data: Data) throws { try Files.save(data, to: path) }
}

final class Bulb {
  let fixture: Fixture
  let service: Service.Lightbulb
  let accessory: Accessory
  var pending: DispatchWorkItem?
  var power: Bool?
  var level = false
  var modeChanged = false
  var colorMode = false
  var lastWrite = Date.distantPast

  init(_ fixture: Fixture) {
    self.fixture = fixture
    let range = fixture.range
    var chars: [AnyCharacteristic] = [
      .brightness(50),
      .colorTemperature(
        250, maxValue: (1e6 / Double(range.lowerBound)).rounded(),
        minValue: (1e6 / Double(range.upperBound)).rounded()),
    ]
    if fixture.color { chars += [.hue(0), .saturation(0)] }
    service = Service.Lightbulb(characteristics: chars)
    let info = Service.Info(
      name: fixture.name, serialNumber: String(format: "sidus-%04X", fixture.address))
    accessory = Accessory(info: info, type: .lightbulb, services: [service])
  }

  func change(_ type: CharacteristicType) {
    switch type {
    case .powerState: power = service.powerState.value
    case .brightness:
      if service.brightness?.value == 0 { power = false } else { level = true }
    case .colorTemperature:
      colorMode = false
      modeChanged = true
      level = true
    case .hue, .saturation:
      colorMode = true
      modeChanged = true
      level = true
    default: break
    }
  }

  func flush() -> [LightCommand] {
    defer {
      pending = nil
      power = nil
      level = false
      modeChanged = false
    }
    if power == false { return [.power(false)] }
    var commands: [LightCommand] = power == true ? [.power(true)] : []
    guard level else { return commands }
    let b = max(1, service.brightness?.value ?? 50)
    if fixture.storm && !modeChanged {
      commands.append(.brightness(b))
    } else if colorMode && fixture.color {
      let h = Int((service.hue?.value ?? 0).rounded())
      let s = Int((service.saturation?.value ?? 0).rounded())
      commands.append(.color(b, h, s))
    } else {
      let k = Int((100000 / Double(service.colorTemperature?.value ?? 250)).rounded()) * 10
      commands.append(.white(b, min(fixture.range.upperBound, max(fixture.range.lowerBound, k))))
    }
    return commands
  }

  func observe(_ data: Bytes) {
    guard data.count == 11, data[0] == 38, data[1] == data.dropFirst(2).reduce(0, &+),
      pending == nil, Date().timeIntervalSince(lastWrite) > 0.3
    else { return }
    let word = data[2..<10].reversed().reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
    let value = Int(word >> 54)
    switch data[10] {
    case 12:
      service.powerState.value = (word >> 56) & 1 == 1
      return
    case 15: break
    case 1, 2:
      service.powerState.value = word & 1 == 1
      colorMode = data[10] == 1
      if colorMode {
        service.hue?.value = Float((word >> 45) & 511)
        service.saturation?.value = Float((word >> 38) & 127)
      } else {
        let k = Int((word >> 44) & 1023) * 10 + ((word >> 34) & 1 == 1 ? 10000 : 0)
        if fixture.range.contains(k) {
          service.colorTemperature?.value = Int((1e6 / Double(k)).rounded())
        }
      }
    default: return
    }
    if (1...1000).contains(value) { service.brightness?.value = max(1, (value + 5) / 10) }
  }
}

final class HomeBridge: DeviceDelegate {
  let device: Device
  let bulbs: [Bulb]
  let radio: Radio
  var server: Server?
  var changed: () -> Void = {}

  init(project: Project, counter: Counter, storage: Storage) throws {
    try project.validate()
    bulbs = project.fixtures.map(Bulb.init)
    radio = try Radio(project: project, counter: counter)
    let info = Service.Info(name: "Sidus Home Bridge", serialNumber: "SidusHomeBridge-01")
    device = Device(bridgeInfo: info, storage: storage, accessories: bulbs.map(\.accessory))
    device.delegate = self
    radio.report = { [weak self] src, data in
      self?.bulbs.first { $0.fixture.address == src }?.observe(data)
    }
  }

  func start() throws {
    server = try Server(device: device, listenPort: 51826)
    radio.start()
  }

  func didChangePairingState(from: PairingState, to: PairingState) {
    DispatchQueue.main.async { [weak self] in self?.changed() }
  }

  func characteristic<T>(
    _ characteristic: GenericCharacteristic<T>, ofService service: Service,
    ofAccessory accessory: Accessory, didChangeValue value: T?
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.radio.ready,
        let bulb = self.bulbs.first(where: { $0.accessory === accessory })
      else { return }
      bulb.change(characteristic.type)
      bulb.pending?.cancel()
      let task = DispatchWorkItem { [weak self, weak bulb] in
        guard let self, let bulb else { return }
        let commands = bulb.flush()
        guard self.radio.ready else { return }
        bulb.lastWrite = Date()
        for command in commands { self.radio.send(command, to: bulb.fixture.address) }
      }
      bulb.pending = task
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: task)
    }
  }
}
