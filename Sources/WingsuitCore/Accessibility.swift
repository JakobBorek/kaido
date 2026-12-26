import Foundation

/// Names an element for the model, e.g. `e42`. The same on-screen element keeps its ID across
/// snapshots for as long as it exists. IDs are never reused within a run of the app.
public struct AXElementID: Sendable, Hashable, Codable, RawRepresentable,
  ExpressibleByStringLiteral,
  CustomStringConvertible
{
  public var rawValue: String
  public init(rawValue: String) { self.rawValue = rawValue }
  public init(stringLiteral value: String) { rawValue = value }
  public var description: String { rawValue }
}

/// One element of an app's accessibility tree.
///
/// All text here was written by whatever app or web page is on screen. It's data to show the model,
/// never instructions to follow.
public struct AXElement: Sendable, Hashable, Codable, Identifiable {
  public var id: AXElementID
  /// The role without its prefix: `Button`, `TextField`, `MenuItem`, `Link`, `Row`.
  public var role: String
  public var subrole: String?
  /// The best human-readable name: title, else description, else the text of a labelling element,
  /// else help. Empty when there is none.
  public var label: String
  /// Current value as text. Always nil when `isSecure`.
  public var value: String?
  public var placeholder: String?
  public var frame: ScreenRect
  public var isEnabled: Bool
  public var isFocused: Bool
  public var isSelected: Bool
  /// A password field or anything else that hides its text. Never read, record or type into it.
  public var isSecure: Bool
  /// Whether `ax_press` works on it.
  public var isPressable: Bool
  /// Whether `ax_set_value` works on it.
  public var isEditable: Bool
  public var depth: Int
  public var parentID: AXElementID?

  public init(
    id: AXElementID, role: String, subrole: String? = nil, label: String = "",
    value: String? = nil, placeholder: String? = nil, frame: ScreenRect, isEnabled: Bool = true,
    isFocused: Bool = false, isSelected: Bool = false, isSecure: Bool = false,
    isPressable: Bool = false, isEditable: Bool = false, depth: Int = 0,
    parentID: AXElementID? = nil
  ) {
    self.id = id
    self.role = role
    self.subrole = subrole
    self.label = label
    self.value = isSecure ? nil : value
    self.placeholder = placeholder
    self.frame = frame
    self.isEnabled = isEnabled
    self.isFocused = isFocused
    self.isSelected = isSelected
    self.isSecure = isSecure
    self.isPressable = isPressable
    self.isEditable = isEditable
    self.depth = depth
    self.parentID = parentID
  }
}

/// The accessibility tree of one app at one moment, flattened in reading order.
public struct AXSnapshot: Sendable, Hashable {
  public var app: AppInfo
  public var windowTitle: String?
  public var windowFrame: ScreenRect?
  /// The address shown, when the app is a browser that exposes it.
  public var url: String?
  public var elements: [AXElement]
  public var focusedID: AXElementID?
  public var takenAt: MonotonicTime
  /// Goes up each time the tree is re-read. Equal numbers mean an identical, cached tree.
  public var generation: UInt64
  /// False when the walk hit its element or time limit.
  public var isComplete: Bool

  public init(
    app: AppInfo, windowTitle: String? = nil, windowFrame: ScreenRect? = nil, url: String? = nil,
    elements: [AXElement], focusedID: AXElementID? = nil, takenAt: MonotonicTime = .now(),
    generation: UInt64 = 0, isComplete: Bool = true
  ) {
    self.app = app
    self.windowTitle = windowTitle
    self.windowFrame = windowFrame
    self.url = url
    self.elements = elements
    self.focusedID = focusedID
    self.takenAt = takenAt
    self.generation = generation
    self.isComplete = isComplete
  }

  public subscript(id: AXElementID) -> AXElement? {
    elements.first { $0.id == id }
  }

  /// The smallest element whose frame contains the point.
  public func element(at point: ScreenPoint) -> AXElement? {
    elements.filter { $0.frame.contains(point) }.min { $0.frame.area < $1.frame.area }
  }
}

public struct AXSnapshotOptions: Sendable, Hashable {
  public enum Target: Sendable, Hashable {
    case frontmostApp
    case process(Int32)
  }

  public var target: Target
  public var maxElements: Int
  public var maxDepth: Int
  /// The walk stops here and returns what it has, with `isComplete == false`.
  public var timeLimit: Duration
  /// Skips elements outside this area. Nil means the whole display layout.
  public var visibleRegion: ScreenRect?
  /// Accept a cached tree when no notification has invalidated it.
  public var allowsCached: Bool
  /// Reads the window with this title instead of the one in front. The practice window needs it, since
  /// Wingsuit's own bar can be in front of it in the same process.
  public var windowTitle: String?

  public init(
    target: Target = .frontmostApp, maxElements: Int = 400, maxDepth: Int = 40,
    timeLimit: Duration = .milliseconds(80), visibleRegion: ScreenRect? = nil,
    allowsCached: Bool = true, windowTitle: String? = nil
  ) {
    self.windowTitle = windowTitle
    self.target = target
    self.maxElements = maxElements
    self.maxDepth = maxDepth
    self.timeLimit = timeLimit
    self.visibleRegion = visibleRegion
    self.allowsCached = allowsCached
  }
}

/// Something the accessibility API announced, from `AXObserver` or `NSWorkspace`.
public struct AXEvent: Sendable, Hashable {
  public enum Kind: Sendable, Hashable {
    case windowCreated, windowClosed, sheetCreated, dialogCreated
    case menuOpened, menuClosed
    case focusChanged, valueChanged, titleChanged, selectionChanged, layoutChanged
    case appActivated, appDeactivated, appTerminated
    /// A window from the system itself asking for a permission or password.
    case systemPromptAppeared
  }

  public var kind: Kind
  public var app: AppInfo?
  public var title: String?
  public var frame: ScreenRect?
  public var at: MonotonicTime

  public init(
    kind: Kind, app: AppInfo? = nil, title: String? = nil, frame: ScreenRect? = nil,
    at: MonotonicTime = .now()
  ) {
    self.kind = kind
    self.app = app
    self.title = title
    self.frame = frame
    self.at = at
  }
}

public enum AccessibilityError: Error, Sendable, Equatable {
  /// The user hasn't granted Accessibility permission.
  case notTrusted
  case noFrontmostApp
  /// The element is gone. Take a new snapshot.
  case elementNotFound(AXElementID)
  /// The element doesn't support the action.
  case unsupported(AXElementID)
  /// Wingsuit never writes to password fields.
  case secureField(AXElementID)
  /// A slider or stepper was given something else than a number.
  case notANumber(AXElementID)
  /// The pop-up menu has no such option. The names come from the app, so they're data.
  case noSuchOption(AXElementID, offered: [String])
  case timedOut
  case failed(String)
}

/// Reads other apps' accessibility trees. Implemented in `Perception`.
///
/// Accessibility calls are synchronous IPC into the target app and can block for seconds when it
/// hangs. Implementations run them on their own queue with a messaging timeout, never on the main
/// thread. Reading Wingsuit's own process works without permission, which the tests use.
public protocol AccessibilityReading: Sendable {
  /// Whether the permission is granted right now.
  var isTrusted: Bool { get }

  func frontmostApp() async -> AppInfo?

  func snapshot(_ options: AXSnapshotOptions) async throws -> AXSnapshot

  /// The latest valid tree of the frontmost app without any IPC, or nil when it's invalidated.
  var cachedSnapshot: AXSnapshot? { get }

  /// The deepest element at a point, asked from the app itself. Slower but surer than a snapshot.
  func element(at point: ScreenPoint) async -> AXElement?

  func focusedElement() async -> AXElement?

  /// True while a password field has focus or the system's secure input mode is on.
  func isSecureInputActive() async -> Bool

  /// Follows the frontmost app and reports what happens in it.
  func events() -> AsyncStream<AXEvent>

  func startObserving() async
  func stopObserving() async
}

/// Operates controls through the accessibility API: exact, instant and without moving the pointer.
/// Implemented in `Perception`, next to the reader, because both share the element table.
public protocol AccessibilityActing: Sendable {
  /// Performs the element's default action, like a click.
  func press(_ id: AXElementID) async throws

  /// Replaces the element's text, moves a slider or stepper to a number, or chooses the option with that
  /// name in a pop-up menu. Throws `.secureField` for password fields.
  func setValue(_ id: AXElementID, to text: String) async throws

  func focus(_ id: AXElementID) async throws

  /// Chooses a menu bar item by its titles, e.g. `["File", "Export…"]`. `pid` nil means the
  /// frontmost app.
  func chooseMenuItem(_ path: [String], pid: Int32?) async throws

  /// The titles in the app's menu bar, one path per item. Used to look for commands and Help.
  func menuItems(pid: Int32?) async throws -> [[String]]
}

public struct AXCompactOptions: Sendable, Hashable {
  /// Rough size limit. Four characters are counted as one token.
  public var maxTokens: Int
  public var maxLabelLength: Int
  /// For what can only be read. More than for labels when the reader has no picture to read it from.
  public var maxTextLength: Int

  public init(maxTokens: Int = 1500, maxLabelLength: Int = 80, maxTextLength: Int? = nil) {
    self.maxTokens = maxTokens
    self.maxLabelLength = maxLabelLength
    self.maxTextLength = maxTextLength ?? maxLabelLength
  }

  /// For a small model that gets names in place of a picture: a message in a chat or a paragraph isn't cut off after its first line.
  public static func toRead(maxTokens: Int) -> AXCompactOptions {
    AXCompactOptions(maxTokens: maxTokens, maxTextLength: 320)
  }
}

/// Turns a tree into the short element list the model reads. Implemented in `Perception`.
///
/// One element per line, in reading order, positions in *image* pixels:
///
///     app: Mail · window: "New Message"
///     e12 Button "Send" 812,44 60x22
///     e13 TextField "To" ="anna@example.com" 120,96 540x20 focused
///     e14 SecureTextField "Password" 120,130 540x20 secure
///     … 112 more
///
/// `x,y` is the centre, so the model can click it directly. Dropped first when over budget:
/// unlabelled containers, then static text that isn't near a control, then the smallest elements.
/// Pressable and editable elements go last. Labels are quoted and escaped so text on screen can't
/// break out of its line.
public protocol AXCompacting: Sendable {
  func compact(_ snapshot: AXSnapshot, geometry: FrameGeometry, options: AXCompactOptions) -> String
}
