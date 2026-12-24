import WingsuitCore

/// What an app says about one element, before Wingsuit makes sense of it.
struct RawElement<Ref: Hashable & Sendable>: Sendable {
  var role = ""
  var subrole: String?
  var title: String?
  var description: String?
  var help: String?
  var value: String?
  var placeholder: String?
  /// Text of the element that labels this one, such as the caption beside a field.
  var titleElementText: String?
  var isEnabled = true
  var isFocused = false
  var isSelected = false
  var isValueSettable = false
  /// Nil when the app wasn't asked.
  var actions: [String]?
  var frame: ScreenRect?
  var url: String?
  var children: [Ref] = []
}

/// Where the tree comes from: the accessibility API, or a made-up tree in tests.
protocol ElementSource {
  associatedtype Ref: Hashable & Sendable
  /// Nil when the element is gone or the app didn't answer.
  func read(_ ref: Ref) -> RawElement<Ref>?
  func identifier(for ref: Ref) -> AXElementID
}

extension AXElement {
  init<Ref>(
    _ raw: RawElement<Ref>, id: AXElementID, frame: ScreenRect, depth: Int, parentID: AXElementID?
  ) {
    let role = raw.role.hasPrefix("AX") ? String(raw.role.dropFirst(2)) : raw.role
    let isSecure = raw.subrole == "AXSecureTextField"
    let isText = role == "StaticText" || role == "Heading"
    // Static text carries its words in the value. They're its name, not something entered.
    let candidates = [
      raw.title, raw.description, isText ? raw.value : nil, raw.titleElementText, raw.help,
    ]
    let label =
      candidates.lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .first { !$0.isEmpty } ?? ""
    let isEditable = Self.editableRoles.contains(role) && !isSecure && raw.isValueSettable
    self.init(
      id: id, role: isSecure ? "SecureTextField" : role, subrole: raw.subrole, label: label,
      value: isSecure || isText ? nil : raw.value.flatMap { $0.isEmpty ? nil : $0 },
      placeholder: raw.placeholder.flatMap { $0.isEmpty ? nil : $0 }, frame: frame,
      isEnabled: raw.isEnabled, isFocused: raw.isFocused, isSelected: raw.isSelected,
      isSecure: isSecure,
      isPressable: Self.pressableRoles.contains(role)
        || raw.actions?.contains { Self.pressActions.contains($0) } ?? false,
      isEditable: isEditable, depth: depth, parentID: parentID)
  }

  static let pressActions = ["AXPress", "AXConfirm", "AXPick", "AXOpen", "AXShowMenu"]
  static let editableRoles: Set<String> = ["TextField", "TextArea", "ComboBox", "SearchField"]
  static let pressableRoles: Set<String> = [
    "Button", "CheckBox", "RadioButton", "PopUpButton", "MenuButton", "MenuItem", "MenuBarItem",
    "Link", "DisclosureTriangle", "ComboBox", "ColorWell", "Incrementor", "DockItem", "Switch",
  ]
  /// Asking every element for its actions would double the work. These are the ones where the role
  /// doesn't say whether a click does something.
  static let rolesWorthAsking: Set<String> = [
    "AXImage", "AXCell", "AXRow", "AXGroup", "AXStaticText",
  ]
  static let containerRoles: Set<String> = [
    "Group", "ScrollArea", "SplitGroup", "LayoutArea", "Unknown", "List", "Outline", "Table",
    "Row", "Cell", "Column", "Window", "Toolbar", "TabGroup", "WebArea", "Splitter", "ScrollBar",
    "ValueIndicator", "RadioGroup", "Matte", "GrowArea", "Sheet", "Dialog", "Menu", "Browser",
  ]
}
