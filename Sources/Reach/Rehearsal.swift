import CoreGraphics
import WingsuitCore

extension Reach {
  /// Gives every switch the value it already has, and reads it back. Nobody notices anything, and it says which of these ways the installed version of macOS
  /// still has. Wi-Fi is only read, because a break there is felt, and Bluetooth is left out: even reading it makes macOS ask the user.
  public func rehearse() -> [String] {
    var lines: [String] = []
    func line(_ name: String, _ now: String?, _ works: Bool?) {
      lines.append(
        "\(name): \(now ?? "can't be read")"
          + (works.map { $0 ? ", can be set" : ", CAN'T BE SET" } ?? ""))
    }
    for change in [MacChange.wifi, .darkMode] {
      line(change.rawValue, Switches.isOn(change).map { $0 ? "on" : "off" }, nil)
    }
    for change in [
      MacChange.nightShift, .trueTone, .hideDock, .dockMagnification, .stageManager,
    ] {
      let now = Switches.isOn(change)
      line(
        change.rawValue, now.map { $0 ? "on" : "off" },
        now.map { now in
          (try? Switches.set(change, on: now)) == now && Switches.isOn(change) == now
        })
    }
    for change in [MacChange.brightness, .keyboardLight, .dockSize] {
      let now = Switches.level(of: change)
      line(
        change.rawValue, now.map { "\(Int(($0 * 100).rounded())) %" },
        now.map { now in
          guard (try? Switches.set(change, to: now)) != nil else { return false }
          return abs((Switches.level(of: change) ?? -1) - now) < 0.02
        })
    }
    let edge = Switches.dockPosition
    line(
      MacChange.dockPosition.rawValue, edge,
      edge.map { edge in
        (try? Switches.setDockPosition(edge)) != nil && Switches.dockPosition == edge
      })
    for isInput in [false, true] {
      let device = SoundDevices.current(isInput: isInput)
      line(
        isInput ? "microphone" : "speaker", device?.name,
        device.map { SoundDevices.choose($0, isInput: isInput) })
    }
    for number in 1...3 {
      let shortcut = Desktops.Shortcut.desktop(number)
      line(
        "key for desktop \(number)", shortcut.flatMap(Desktops.chord),
        shortcut.map { shortcut in
          let was = Desktops.isEnabled(shortcut)
          Desktops.setEnabled(shortcut, was)
          return Desktops.isEnabled(shortcut) == was
        })
    }
    return lines
  }
}
