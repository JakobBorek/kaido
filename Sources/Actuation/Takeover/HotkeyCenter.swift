import AppKit
import Carbon.HIToolbox
import WingsuitCore

/// Global shortcuts through Carbon hot keys, which work in every app and need no permission.
@MainActor
public final class HotkeyCenter: HotkeyRegistering {
  public var onPress: ((HotkeyAction, MonotonicTime) -> Void)?
  /// Called for ⇧⌘Esc before anything else. Connect it to `TakeoverMonitor.hardKill()` and to
  /// whatever has to stop at once.
  public var onHardKill: (() -> Void)?

  private struct Registration {
    var combo: KeyCombo
    var reference: EventHotKeyRef
  }

  private static let signature: OSType = 0x5749_4E47  // "WING"
  private var registrations: [HotkeyAction: Registration] = [:]
  private var handler: EventHandlerRef?
  private let systemShortcuts: () -> [SystemShortcut]

  public convenience init() {
    self.init(systemShortcuts: SystemShortcut.enabled)
  }

  init(systemShortcuts: @escaping () -> [SystemShortcut]) {
    self.systemShortcuts = systemShortcuts
  }

  isolated deinit {
    for registration in registrations.values { UnregisterEventHotKey(registration.reference) }
    if let handler { RemoveEventHandler(handler) }
  }

  public func register(_ combo: KeyCombo, for action: HotkeyAction) throws {
    let previous = registrations[action]
    if previous?.combo == combo { return }
    // Typing a plain letter must never trigger anything.
    guard !combo.modifiers.subtracting([.shift, .function]).isEmpty || combo.isFunctionKey else {
      throw HotkeyError.invalid
    }
    if action != .hardKill, let owner = systemConflict(for: combo) {
      throw HotkeyError.taken(by: owner)
    }
    if let other = registrations.first(where: { $0.key != action && $0.value.combo == combo }) {
      throw HotkeyError.taken(
        by: other.key == .hardKill ? "\(AppIdentity.name)'s emergency stop" : "\(AppIdentity.name)")
    }
    try installHandler()

    var reference: EventHotKeyRef?
    let id = EventHotKeyID(
      signature: Self.signature,
      id: UInt32(HotkeyAction.allCases.firstIndex(of: action) ?? 0) + 1)
    let status = RegisterEventHotKey(
      UInt32(combo.keyCode), combo.modifiers.carbonFlags, id, GetEventDispatcherTarget(),
      OptionBits(kEventHotKeyExclusive), &reference)
    guard status == noErr, let reference else {
      throw status == OSStatus(eventHotKeyExistsErr) ? HotkeyError.taken(by: nil) : .invalid
    }
    if let previous { UnregisterEventHotKey(previous.reference) }
    registrations[action] = Registration(combo: combo, reference: reference)
  }

  public func unregister(_ action: HotkeyAction) {
    guard let registration = registrations.removeValue(forKey: action) else { return }
    UnregisterEventHotKey(registration.reference)
  }

  public func systemConflict(for combo: KeyCombo) -> String? {
    systemShortcuts().first { $0.combo == combo }?.name
  }

  public func displayName(for combo: KeyCombo) -> String {
    (combo.modifiers.contains(.function) ? "fn " : "") + combo.modifiers.symbols
      + ShortcutNames.name(of: combo.keyCode)
  }

  func shortcut(for action: HotkeyAction) -> KeyCombo? {
    guard let registration = registrations[action] else { return nil }
    return registration.combo
  }

  private func installHandler() throws {
    guard handler == nil else { return }
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetEventDispatcherTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == HotkeyCenter.signature else {
          return OSStatus(eventNotHandledErr)
        }
        // How long the event waited, so latency is measured from the key press itself.
        let waited = max(0, GetCurrentEventTime() - GetEventTime(event))
        let pressedAt = MonotonicTime.now() + .zero - .seconds(waited)
        let index = Int(id.id) - 1
        let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
        // Carbon delivers hot keys on the main thread.
        MainActor.assumeIsolated { center.pressed(index, at: pressedAt) }
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    guard status == noErr else { throw HotkeyError.invalid }
  }

  private func pressed(_ index: Int, at time: MonotonicTime) {
    guard HotkeyAction.allCases.indices.contains(index) else { return }
    let action = HotkeyAction.allCases[index]
    if action == .hardKill { onHardKill?() }
    onPress?(action, time)
  }
}

extension MonotonicTime {
  fileprivate static func - (lhs: MonotonicTime, rhs: Duration) -> MonotonicTime {
    lhs + (.zero - rhs)
  }
}

extension KeyCombo {
  /// F1 to F20 make fine shortcuts on their own.
  var isFunctionKey: Bool { ShortcutNames.functionKeys[Int(keyCode)] != nil }
}

extension KeyModifiers {
  var carbonFlags: UInt32 {
    var flags = 0
    if contains(.shift) { flags |= shiftKey }
    if contains(.control) { flags |= controlKey }
    if contains(.option) { flags |= optionKey }
    if contains(.command) { flags |= cmdKey }
    if contains(.function) { flags |= Int(kEventKeyModifierFnMask) }
    return UInt32(flags)
  }

  init(carbonFlags flags: Int) {
    self = []
    if flags & shiftKey != 0 { insert(.shift) }
    if flags & controlKey != 0 { insert(.control) }
    if flags & optionKey != 0 { insert(.option) }
    if flags & cmdKey != 0 { insert(.command) }
  }
}
