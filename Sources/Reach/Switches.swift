import CoreGraphics
import CoreWLAN
import Foundation
import WingsuitCore

/// The switches people look for in System Settings, set directly. Every one is read back afterwards, so what's said is what is.
enum Switches {
  private typealias SetFlag = @convention(c) (Bool) -> Void
  private typealias GetFlag = @convention(c) () -> Bool

  struct Missing: Error {}

  // MARK: On and off

  static func isOn(_ change: MacChange) -> Bool? {
    switch change {
    case .darkMode:
      return SystemLibrary.skyLight.function("SLSGetAppearanceThemeLegacy", as: GetFlag.self)?()
    case .hideDock:
      return SystemLibrary.dock.function("CoreDockGetAutoHideEnabled", as: GetFlag.self)?()
    case .dockMagnification:
      return SystemLibrary.dock.function("CoreDockIsMagnificationEnabled", as: GetFlag.self)?()
    case .wifi: return CWWiFiClient.shared().interface()?.powerOn()
    case .bluetooth:
      guard mayUseBluetooth else { return nil }
      return SystemLibrary.bluetooth.function(
        "IOBluetoothPreferenceGetControllerPowerState", as: (@convention(c) () -> Int32).self
      ).map { $0() == 1 }
    case .nightShift: return nightShift()?.isOn
    case .trueTone:
      guard let client = SystemLibrary.brightness.object("CBTrueToneClient"),
        let (name, enabled) = client.method(
          "enabled", as: (@convention(c) (AnyObject, Selector) -> Bool).self)
      else { return nil }
      return enabled(client, name)
    case .stageManager:
      return UserDefaults(suiteName: windowManager)?.bool(forKey: "GloballyEnabled")
    default: return nil
    }
  }

  /// Returns the state it has afterwards.
  static func set(_ change: MacChange, on isOn: Bool) throws -> Bool {
    switch change {
    case .darkMode:
      SystemLibrary.skyLight.function(
        "SLSSetAppearanceThemeSwitchesAutomatically", as: SetFlag.self)?(false)
      try call(.skyLight, "SLSSetAppearanceThemeLegacy", isOn)
    case .hideDock: try call(.dock, "CoreDockSetAutoHideEnabled", isOn)
    case .dockMagnification: try call(.dock, "CoreDockSetMagnificationEnabled", isOn)
    case .wifi:
      guard let interface = CWWiFiClient.shared().interface() else { throw Missing() }
      try interface.setPower(isOn)
    case .bluetooth:
      guard mayUseBluetooth,
        let set = SystemLibrary.bluetooth.function(
          "IOBluetoothPreferenceSetControllerPowerState",
          as: (@convention(c) (Int32) -> Void).self)
      else { throw Missing() }
      set(isOn ? 1 : 0)
      return isOn
    case .nightShift:
      guard let client = nightShift(), client.set(isOn) else { throw Missing() }
      return isOn
    case .trueTone:
      guard let client = SystemLibrary.brightness.object("CBTrueToneClient"),
        let (name, set) = client.method(
          "setEnabled:", as: (@convention(c) (AnyObject, Selector, Bool) -> Bool).self),
        set(client, name, isOn)
      else { throw Missing() }
      return isOn
    case .stageManager:
      CFPreferencesSetAppValue(
        "GloballyEnabled" as CFString, isOn as CFBoolean, windowManager as CFString)
      guard CFPreferencesAppSynchronize(windowManager as CFString) else { throw Missing() }
      return isOn
    default: throw Missing()
    }
    return Self.isOn(change) ?? isOn
  }

  /// Light by day and dark by night.
  static func setAppearanceAutomatic() throws {
    try call(.skyLight, "SLSSetAppearanceThemeSwitchesAutomatically", true)
  }

  private static let windowManager = "com.apple.WindowManager"

  /// macOS ends a program that asks about Bluetooth without having said why.
  private static let mayUseBluetooth =
    Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil

  private static func call(_ library: SystemLibrary, _ name: String, _ value: Bool) throws {
    guard let set = library.function(name, as: SetFlag.self) else { throw Missing() }
    set(value)
  }

  /// What `CBBlueLightClient` says about itself: seven fields, of which only the first matters here.
  private struct BlueLight {
    var active = false
    var enabled = false
    var sunSchedulePermitted = false
    var mode: Int32 = 0
    var schedule: (Int32, Int32, Int32, Int32) = (0, 0, 0, 0)
    var disableFlags: UInt64 = 0
    var available = false
  }

  private static func nightShift() -> (isOn: Bool, set: (Bool) -> Bool)? {
    guard let client = SystemLibrary.brightness.object("CBBlueLightClient"),
      let (setName, set) = client.method(
        "setEnabled:", as: (@convention(c) (AnyObject, Selector, Bool) -> Bool).self),
      let (getName, get) = client.method(
        "getBlueLightStatus:",
        as: (@convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> Bool).self)
    else { return nil }
    var status = BlueLight()
    // Newer versions may write more than these fields.
    let room = UnsafeMutableRawPointer.allocate(byteCount: 256, alignment: 8)
    defer { room.deallocate() }
    room.initializeMemory(as: UInt8.self, repeating: 0, count: 256)
    guard get(client, getName, room) else { return nil }
    status = room.load(as: BlueLight.self)
    return (status.enabled, { set(client, setName, $0) })
  }

  // MARK: By percent

  /// 0 to 1.
  static func level(of change: MacChange) -> Float? {
    switch change {
    case .brightness:
      guard let display = dimmable(),
        let get = SystemLibrary.displays.function(
          "DisplayServicesGetBrightness",
          as: (@convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32).self)
      else { return nil }
      var level: Float = 0
      return get(display, &level) == 0 ? level : nil
    case .keyboardLight:
      guard let (client, id) = keyboard(),
        let (name, get) = client.method(
          "brightnessForKeyboard:", as: (@convention(c) (AnyObject, Selector, UInt64) -> Float).self
        )
      else { return nil }
      return get(client, name, id)
    case .dockSize:
      return SystemLibrary.dock.function(
        "CoreDockGetTileSize", as: (@convention(c) () -> Float).self)?()
    default: return nil
    }
  }

  static func set(_ change: MacChange, to level: Float) throws {
    let level = min(1, max(0, level))
    switch change {
    case .brightness:
      guard let display = dimmable(),
        let set = SystemLibrary.displays.function(
          "DisplayServicesSetBrightness",
          as: (@convention(c) (CGDirectDisplayID, Float) -> Int32).self),
        set(display, level) == 0
      else { throw Missing() }
    case .keyboardLight:
      guard let (client, id) = keyboard(),
        let (name, set) = client.method(
          "setBrightness:forKeyboard:",
          as: (@convention(c) (AnyObject, Selector, Float, UInt64) -> Bool).self),
        set(client, name, level, id)
      else { throw Missing() }
    case .dockSize:
      guard
        let set = SystemLibrary.dock.function(
          "CoreDockSetTileSize", as: (@convention(c) (Float) -> Void).self)
      else { throw Missing() }
      set(level)
    default: throw Missing()
    }
  }

  /// The first display that lets itself be dimmed. Most external ones don't.
  private static func dimmable() -> CGDirectDisplayID? {
    var ids = [CGDirectDisplayID](repeating: 0, count: 8)
    var count: UInt32 = 0
    guard CGGetActiveDisplayList(8, &ids, &count) == .success else { return nil }
    let can = SystemLibrary.displays.function(
      "DisplayServicesCanChangeBrightness", as: (@convention(c) (CGDirectDisplayID) -> Bool).self)
    let all = ids.prefix(Int(count))
    return all.first { CGDisplayIsBuiltin($0) != 0 && can?($0) != false }
      ?? all.first { can?($0) == true }
  }

  private static func keyboard() -> (NSObject, UInt64)? {
    guard let client = SystemLibrary.brightness.object("KeyboardBrightnessClient"),
      let ids = client.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?
        .takeUnretainedValue() as? [NSNumber], let id = ids.first
    else { return nil }
    return (client, id.uint64Value)
  }

  // MARK: The Dock and Mission Control

  /// 2 is the bottom, 3 the left, 4 the right.
  private static let edges: [String: Int32] = ["bottom": 2, "left": 3, "right": 4]

  static func setDockPosition(_ edge: String) throws {
    guard let number = edges[edge],
      let set = SystemLibrary.dock.function(
        "CoreDockSetOrientationAndPinning", as: (@convention(c) (Int32, Int32) -> Void).self)
    else { throw Missing() }
    set(number, 0)
  }

  static var dockPosition: String? {
    guard
      let get = SystemLibrary.dock.function(
        "CoreDockGetOrientationAndPinning",
        as: (@convention(c) (UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Void).self
      )
    else { return nil }
    var (edge, pinning): (Int32, Int32) = (0, 0)
    get(&edge, &pinning)
    return edges.first { $0.value == edge }?.key
  }

  static func tellDock(_ message: String) throws {
    guard
      let send = SystemLibrary.dock.function(
        "CoreDockSendNotification", as: (@convention(c) (CFString, Int32) -> Void).self)
    else { throw Missing() }
    send(message as CFString, 0)
  }

  static func lockScreen() throws {
    guard
      let lock = SystemLibrary.login.function(
        "SACLockScreenImmediate", as: (@convention(c) () -> Int32).self)
    else { throw Missing() }
    _ = lock()
  }
}
