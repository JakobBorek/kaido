import ApplicationServices
import Foundation
import WingsuitCore

/// A reference to an element in some app. Comparing goes by identity in that app.
///
/// `@unchecked Sendable`: the reference is immutable, and the accessibility API accepts calls from any
/// thread.
struct ElementRef: Hashable, @unchecked Sendable {
  let element: AXUIElement

  init(_ element: AXUIElement) { self.element = element }

  static func == (lhs: ElementRef, rhs: ElementRef) -> Bool { CFEqual(lhs.element, rhs.element) }
  func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }

  func copy(_ attribute: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  /// Part of Wingsuit itself.
  var isOwn: Bool {
    var pid: pid_t = 0
    return AXUIElementGetPid(element, &pid) == .success && pid == getpid()
  }

  func string(_ attribute: String) -> String? { copy(attribute) as? String }

  func element(_ attribute: String) -> ElementRef? { Self.ref(copy(attribute)) }

  func elements(_ attribute: String) -> [ElementRef] {
    (copy(attribute) as? [AXUIElement])?.map(ElementRef.init) ?? []
  }

  var actions: [String] {
    var names: CFArray?
    guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
    return names as? [String] ?? []
  }

  var frame: ScreenRect? {
    Self.frame(position: copy(kAXPositionAttribute), size: copy(kAXSizeAttribute))
  }

  func isSettable(_ attribute: String) -> Bool {
    var settable: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success
      && settable.boolValue
  }

  static func ref(_ value: CFTypeRef?) -> ElementRef? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return ElementRef(unsafeDowncast(value, to: AXUIElement.self))
  }

  static func frame(position: CFTypeRef?, size: CFTypeRef?) -> ScreenRect? {
    guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
      CFGetTypeID(size) == AXValueGetTypeID()
    else { return nil }
    var point = CGPoint.zero
    var extent = CGSize.zero
    guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
      AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent),
      point.x.isFinite, point.y.isFinite, extent.width.isFinite, extent.height.isFinite
    else { return nil }
    return ScreenRect(x: point.x, y: point.y, width: extent.width, height: extent.height)
  }
}

/// Gives elements their names. The same element always gets the same one, and none is ever reused.
/// Used on the accessibility queue only.
final class ElementTable {
  private var numbers: [ElementRef: Int] = [:]
  private var refs: [Int: ElementRef] = [:]
  private var next = 1
  private static let capacity = 8000

  func identifier(for ref: ElementRef) -> AXElementID {
    if let number = numbers[ref] { return AXElementID(rawValue: "e\(number)") }
    if refs.count >= Self.capacity { forgetOldest() }
    let number = next
    next += 1
    numbers[ref] = number
    refs[number] = ref
    return AXElementID(rawValue: "e\(number)")
  }

  func ref(for id: AXElementID) -> ElementRef? {
    guard id.rawValue.hasPrefix("e"), let number = Int(id.rawValue.dropFirst()) else { return nil }
    return refs[number]
  }

  private func forgetOldest() {
    for number in refs.keys.sorted().prefix(Self.capacity / 4) {
      if let ref = refs.removeValue(forKey: number) { numbers[ref] = nil }
    }
  }
}

/// Reads elements from running apps, many attributes with one message.
struct SystemElementSource: ElementSource {
  let table: ElementTable

  private static let attributes =
    [
      kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
      kAXHelpAttribute, kAXValueAttribute, kAXPlaceholderValueAttribute, kAXEnabledAttribute,
      kAXFocusedAttribute, kAXSelectedAttribute, kAXPositionAttribute, kAXSizeAttribute,
      kAXTitleUIElementAttribute, kAXURLAttribute,
    ] as [String]

  func identifier(for ref: ElementRef) -> AXElementID { table.identifier(for: ref) }

  func read(_ ref: ElementRef) -> RawElement<ElementRef>? {
    var copied: CFArray?
    let status = AXUIElementCopyMultipleAttributeValues(
      ref.element, Self.attributes as CFArray, [], &copied)
    guard status == .success, let values = copied as? [CFTypeRef],
      values.count == Self.attributes.count
    else { return nil }
    let byName = Dictionary(uniqueKeysWithValues: zip(Self.attributes, values))
    guard let role = byName[kAXRoleAttribute] as? String else { return nil }

    var raw = RawElement<ElementRef>()
    raw.role = role
    raw.subrole = byName[kAXSubroleAttribute] as? String
    raw.title = byName[kAXTitleAttribute] as? String
    raw.description = byName[kAXDescriptionAttribute] as? String
    raw.help = byName[kAXHelpAttribute] as? String
    raw.placeholder = byName[kAXPlaceholderValueAttribute] as? String
    raw.isEnabled = byName[kAXEnabledAttribute] as? Bool ?? true
    raw.isFocused = byName[kAXFocusedAttribute] as? Bool ?? false
    raw.isSelected = byName[kAXSelectedAttribute] as? Bool ?? false
    raw.frame = ElementRef.frame(
      position: byName[kAXPositionAttribute], size: byName[kAXSizeAttribute])
    raw.url = (byName[kAXURLAttribute] as? URL)?.absoluteString
    // A password never even gets into this process's memory twice: it isn't looked at.
    let isSecure = raw.subrole == kAXSecureTextFieldSubrole
    if !isSecure { raw.value = Self.text(byName[kAXValueAttribute], role: role) }
    if (raw.title ?? "").isEmpty, (raw.description ?? "").isEmpty,
      let label = ElementRef.ref(byName[kAXTitleUIElementAttribute])
    {
      raw.titleElementText = label.string(kAXValueAttribute) ?? label.string(kAXTitleAttribute)
    }
    if AXElement.editableRoles.contains(String(role.dropFirst(2))), !isSecure {
      raw.isValueSettable = ref.isSettable(kAXValueAttribute)
    }
    if AXElement.rolesWorthAsking.contains(role),
      !(raw.title ?? "").isEmpty || !(raw.description ?? "").isEmpty
    {
      raw.actions = ref.actions
    }
    raw.children = Self.children(of: ref, role: role)
    return raw
  }

  /// Long lists know which rows are on screen. Asking for all of them could take seconds.
  private static func children(of ref: ElementRef, role: String) -> [ElementRef] {
    let visible: String? =
      switch role {
      case kAXTableRole, kAXOutlineRole: kAXVisibleRowsAttribute
      case kAXListRole: kAXVisibleChildrenAttribute
      default: nil
      }
    if let visible {
      let rows = ref.elements(visible)
      if !rows.isEmpty { return rows }
    }
    return ref.elements(kAXChildrenAttribute)
  }

  private static func text(_ value: CFTypeRef?, role: String) -> String? {
    guard let value else { return nil }
    if let text = value as? String { return String(text.prefix(2000)) }
    if CFGetTypeID(value) == CFBooleanGetTypeID() { return (value as? Bool) == true ? "on" : "off" }
    if let number = value as? NSNumber {
      let isToggle = [kAXCheckBoxRole, kAXRadioButtonRole, "AXSwitch"].contains(role)
      return isToggle
        ? (number.intValue == 1 ? "on" : number.intValue == 0 ? "off" : "mixed")
        : number.stringValue
    }
    return nil
  }
}
