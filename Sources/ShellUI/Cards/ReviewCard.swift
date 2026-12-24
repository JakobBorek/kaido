import AppKit
import SwiftUI
import WingsuitCore

struct ReviewCard: View {
  let state: ShellState
  let session: ReviewSession
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var appIcon: NSImage?
  @State private var preview: NSImage?

  private var request: ReviewRequest { session.request }
  private var interaction: ReviewInteraction { state.reviewInteraction }
  private var amber: Color { DesignTokens.Palette.reviewAmber.color }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 7) {
        Image(systemName: request.symbol)
          .font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
          .frame(width: 26, height: 26).background(amber, in: .circle)
          .accessibilityHidden(true)
        Text(request.title).fontWeight(.semibold)
        Spacer()
        if let appIcon {
          Image(nsImage: appIcon).resizable().frame(width: 20, height: 20).accessibilityHidden(true)
        }
        if let name = request.app?.name {
          Text(verbatim: Self.literal(name)).lineLimit(1).foregroundStyle(.quiet)
        }
      }
      ViewThatFits(in: .vertical) {
        details.fixedSize(horizontal: false, vertical: true)
        ScrollView { details }.scrollIndicators(.visible)
      }.frame(maxHeight: 160, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
      if let preview {
        Image(nsImage: preview).resizable().scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: 78)
          .clipShape(.rect(cornerRadius: 8)).accessibilityLabel("Target preview")
      }
      Divider()
      HStack(spacing: 10) {
        if state.reviews.count > 1 {
          Text("\(state.reviews.count - 1) waiting").font(.caption).foregroundStyle(.quiet)
        }
        Spacer()
        Button {
          session.cancel(.cancelButton)
        } label: {
          Label("Cancel", systemImage: "escape").labelStyle(.titleAndIcon)
        }.accessibilityHint("Press Escape")
        TimelineView(
          .animation(
            minimumInterval: reduceMotion ? 0.25 : 1 / 30,
            paused: !state.isVisible || interaction.ready(session))
        ) { _ in
          approval
        }
      }.controlSize(.large)
    }
    .padding(18).frame(width: 420, alignment: .leading)
    .background(amber.opacity(0.09), in: .rect(cornerRadius: DesignTokens.Radius.card))
    .barSurface(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
    .onChange(of: state.isVisible, initial: true) { _, visible in
      guard visible else { interaction.hide(session.id); return }
      interaction.show(session)
      BarAnnouncer.post("Review required. " + Self.literal(request.summary))
    }
    .onDisappear { interaction.hide(session.id) }
    .task(id: session.id) {
      if let id = request.app?.bundleID,
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
      {
        appIcon = NSWorkspace.shared.icon(forFile: url.path)
      }
      if let image = request.thumbnail { preview = NSImage(data: image.data) }
    }
  }

  private var details: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(verbatim: Self.literal(request.summary)).font(.headline)
      if !request.targetDescription.isEmpty && request.targetDescription != request.summary {
        Text(verbatim: Self.literal(request.targetDescription)).foregroundStyle(.quiet)
      }
    }.frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
  }

  private var approval: some View {
    let ready = interaction.ready(session)
    let progress = interaction.progress(session)
    return Button {
      interaction.click(session)
    } label: {
      HStack(spacing: 6) {
        if ready {
          Image(systemName: "return")
        } else {
          Circle().stroke(.secondary.opacity(0.3), lineWidth: 2)
            .overlay(
              Circle().trim(from: 0, to: progress).stroke(.primary, lineWidth: 2)
                .rotationEffect(.degrees(-90))
            )
            .frame(width: 12, height: 12)
        }
        Text("Approve").fontWeight(.semibold)
      }
      .padding(.horizontal, 14).frame(minHeight: 28)
      .foregroundStyle(ready ? Color.black : Color.primary.opacity(0.65))
      .background(ready ? amber : Color.primary.opacity(0.07), in: .capsule)
      .contentShape(.capsule)
    }.buttonStyle(.plain).disabled(!ready)
      .accessibilityLabel("Approve")
      .accessibilityHint(ready ? "Press Return" : "Available after three seconds")
  }

  /// Display untrusted model and AX text literally. Make directional overrides visible.
  nonisolated static func literal(_ text: String) -> String {
    text.unicodeScalars.map { scalar in
      switch scalar.value {
      case 0x200E, 0x200F: return ""
      case 0x202A...0x202E, 0x2066...0x2069, 0x200B, 0...8, 11...12, 14...31:
        return "⟨U+\(String(scalar.value, radix: 16, uppercase: true))⟩"
      default: return String(scalar)
      }
    }.joined()
  }
}

extension ReviewRequest {
  var title: String { isEmail ? "Send email" : kind.title }
  var symbol: String { isEmail ? "envelope" : kind.symbol }

  /// Whether what's being sent is an email. Only for the words on the card: the rules that decide what
  /// needs approval don't look at this.
  private var isEmail: Bool {
    guard kind == .send else { return false }
    let bundle = app?.bundleID?.lowercased() ?? ""
    if Self.mailApps.contains(where: bundle.hasPrefix) { return true }
    if Self.chatApps.contains(where: bundle.hasPrefix) { return false }
    // In a browser only the words tell.
    let words = "\(summary) \(targetDescription)".lowercased().split { !$0.isLetter }
    return words.contains { ["email", "emails", "mail", "gmail", "outlook"].contains($0) }
  }

  private static let mailApps = [
    "com.apple.mail", "com.microsoft.outlook", "com.readdle.", "com.mimestream.",
    "com.superhuman.", "org.mozilla.thunderbird", "com.freron.mailmate", "it.bloop.airmail",
  ]
  private static let chatApps = [
    "com.apple.mobilesms", "net.whatsapp.", "com.tinyspeck.", "com.hnc.discord", "ru.keepcoder.",
    "org.telegram.", "org.whispersystems.", "com.microsoft.teams", "com.facebook.",
  ]
}

private extension ReviewActionKind {
  var symbol: String {
    switch self {
    case .send: "paperplane"
    case .post: "megaphone"
    case .delete: "trash"
    case .purchase: "creditcard"
    case .submitPersonal: "person.text.rectangle"
    case .settings: "gearshape"
    case .share: "square.and.arrow.up"
    case .permission: "lock.open"
    }
  }

  var title: String {
    switch self {
    case .send: "Send message"
    case .post: "Publish"
    case .delete: "Delete"
    case .purchase: "Payment"
    case .submitPersonal: "Submit details"
    case .settings: "System change"
    case .share: "Share"
    case .permission: "Grant access"
    }
  }
}
