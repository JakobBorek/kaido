import AppKit
import SwiftUI
import WingsuitCore

/// Retain a single controller in the app delegate. Pass the shell's current budget notice
/// so a pending decision applies to chat even if the agent has no active task.
@MainActor
public final class ChatWindowController: NSWindowController, NSWindowDelegate {
  private let model: ChatModel

  public init(
    dependencies: AgentDependencies, agent: any AgentControlling,
    store: (any ChatStoring)? = nil, budgetNotice: @escaping @MainActor () -> BudgetNotice?
  ) {
    model = ChatModel(
      dependencies: dependencies, agent: agent,
      store: store ?? ChatStore(settings: dependencies.settings, safety: dependencies.safety),
      budgetNotice: budgetNotice)
    super.init(window: nil)
  }

  required init?(coder: NSCoder) { nil }

  public override func loadWindow() {
    let controller = NSHostingController(rootView: ChatView(model: model))
    let window = NSWindow(contentViewController: controller)
    window.title = "\(AppIdentity.name) Chat"
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.isExcludedFromWindowsMenu = true
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    window.contentMinSize = CGSize(width: 440, height: 360)
    window.setContentSize(CGSize(width: 850, height: 620))
    window.center()
    window.delegate = self
    self.window = window
  }

  /// The list of everything, with the newest one open.
  public func openHistory(_ recent: [ChatTranscript]) {
    model.open(recent)
    present()
  }

  public func open(_ transcript: ChatTranscript) {
    model.open([transcript])
    present()
  }

  private func present() {
    let isNew = window?.isVisible != true
    showWindow(nil)
    window?.showInFront(centered: isNew)
  }

  public func windowWillClose(_ notification: Notification) { model.close() }
}

struct ChatView: View {
  @Bindable var model: ChatModel
  @State private var showsHistory = true
  @State private var deletion: ChatTranscript?
  @FocusState private var composing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  private typealias Space = DesignTokens.Space
  private typealias Size = DesignTokens.Size

  var body: some View {
    GeometryReader { area in
      let compact = area.size.width < 660
      HStack(spacing: 0) {
        if showsHistory && !compact {
          history.frame(width: 210)
          Divider()
        }
        VStack(spacing: 0) {
          header(compact: compact)
          Divider()
          if model.isLoading {
            ProgressView("Opening chat…").frame(maxWidth: .infinity, maxHeight: .infinity)
          } else if model.current == nil && model.pending == nil {
            ContentUnavailableView(
              "New chat", systemImage: "text.bubble",
              description: Text("Ask a question without sharing your screen.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            conversation
          }
          composer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
      }
    }
    .background(Color(nsColor: .windowBackgroundColor))
    .alert(
      "Delete conversation?",
      isPresented: Binding(
        get: { deletion != nil },
        set: { if !$0 { deletion = nil } }), presenting: deletion
    ) { chat in
      Button("Delete", role: .destructive) { model.delete(chat.id) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("This removes the conversation from \(AppIdentity.name) on this Mac.")
    }
    .onAppear { composing = true }
    .onChange(of: model.selected) { composing = true }
    .onChange(of: model.pending != nil) { _, working in
      let message = working ? "\(AppIdentity.name) is writing" : model.problem ?? "Reply finished"
      NSAccessibility.post(
        element: NSApp as Any, notification: .announcementRequested,
        userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }
  }

  private var history: some View {
    VStack(alignment: .leading, spacing: Space.s) {
      Text("History").font(.headline).padding(.horizontal, Space.l).padding(.top, Space.l)
        .accessibilityAddTraits(.isHeader)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: Space.xs) {
          ForEach(model.chats) { chat in
            let active = model.selected == chat.id
            Button {
              model.focus(chat.id)
            } label: {
              VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                  Text(verbatim: chat.title).fontWeight(active ? .semibold : .regular)
                    .multilineTextAlignment(.leading).lineLimit(3)
                  Spacer(minLength: Space.xs)
                  if active {
                    Image(systemName: "checkmark").font(.caption.bold()).accessibilityHidden(true)
                  }
                }
                if let time = chat.messages.last?.at {
                  Text(time, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.caption).foregroundStyle(quiet)
                }
              }
              .padding(Space.m)
              .contentShape(Rectangle())
              .background(
                active ? Color(nsColor: .controlBackgroundColor) : .clear,
                in: .rect(cornerRadius: DesignTokens.Radius.chip, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
            .contextMenu { Button("Delete…", role: .destructive) { deletion = chat } }
            .accessibilityAction(named: "Delete conversation") { deletion = chat }
          }
        }.padding(Space.s)
      }
      .disabled(model.isLoading)
    }.background(Color(nsColor: .underPageBackgroundColor))
  }

  private var quiet: Color { contrast == .increased ? .primary : .secondary }

  private func header(compact: Bool) -> some View {
    HStack(spacing: Space.m) {
      if compact {
        Menu {
          ForEach(model.chats) { chat in
            Button {
              model.focus(chat.id)
            } label: {
              Text(verbatim: chat.title)
            }
          }
        } label: {
          Label("History", systemImage: "clock")
        }
        .menuStyle(.borderlessButton).fixedSize()
      } else {
        Button {
          withAnimation(reduceMotion ? DesignTokens.Motion.reduced : DesignTokens.Motion.spring) {
            showsHistory.toggle()
          }
        } label: {
          Label("Toggle history", systemImage: "sidebar.left")
        }
        .help("Toggle history")
      }
      Text(verbatim: model.current?.title ?? "New chat").font(.headline).lineLimit(2)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: Space.s)
      if let chat = model.current {
        Button {
          deletion = chat
        } label: {
          Label("Delete conversation", systemImage: "trash")
        }
        .help("Delete conversation")
      }
      Button {
        model.newChat()
        composing = true
      } label: {
        Label("New chat", systemImage: "square.and.pencil")
      }
      .help("New chat")
    }
    .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.large)
    .padding(.horizontal, Space.l).padding(.vertical, Space.m)
    .disabled(model.isLoading)
  }

  private var conversation: some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: Space.xl) {
          ForEach(model.current?.messages ?? []) { message in
            turn(message.text, user: message.role == .user)
          }
          if let outgoing = model.outgoing { turn(outgoing, user: true) }
          if let pending = model.pending {
            if pending.isEmpty {
              HStack {
                ProgressView().controlSize(.small)
                Text("Thinking…").foregroundStyle(quiet)
              }
            } else {
              turn(pending, user: false)
            }
          }
          Color.clear.frame(height: Size.hairline).id("end").accessibilityHidden(true)
        }
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, Space.xl).padding(.top, Space.xl).padding(.bottom, Space.m)
        .frame(maxWidth: .infinity)
      }
      .defaultScrollAnchor(.bottom, for: .initialOffset)
      .defaultScrollAnchor(.top, for: .alignment)
      .onChange(of: model.pending) { _, _ in reader.scrollTo("end", anchor: .bottom) }
      .id(model.selected)
    }
  }

  @ViewBuilder private func turn(_ text: String, user: Bool) -> some View {
    if user {
      Text(verbatim: text).textSelection(.enabled)
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .background(
          .quaternary, in: .rect(cornerRadius: DesignTokens.Radius.card, style: .continuous)
        )
        .padding(.leading, Space.xl).frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityLabel("You, \(text)")
    } else {
      VStack(alignment: .leading, spacing: Space.s) {
        Label("\(AppIdentity.name)", systemImage: "drop.fill").font(.callout.weight(.semibold))
          .foregroundStyle(quiet)
        ChatMarkdown(source: text).lineSpacing(Space.xs)
      }
    }
  }

  /// Name both layers. On glass, a one-colour symbol can lose its glyph or its disc in dark mode.
  private func composerIcon(
    _ title: LocalizedStringKey, _ symbol: String,
    glyph: Color = Color(nsColor: .windowBackgroundColor), fill: Color
  ) -> some View {
    Label(title, systemImage: symbol)
      .symbolRenderingMode(.palette)
      .foregroundStyle(glyph, fill)
      .frame(minWidth: Size.hitTarget, minHeight: Size.hitTarget)
      .contentShape(Rectangle())
  }

  private var composer: some View {
    VStack(spacing: Space.s) {
      if let error = model.problem {
        Label(error, systemImage: "exclamationmark.circle").font(.callout)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.bar, style: .continuous)
      let content = HStack(alignment: .bottom, spacing: Space.m) {
        TextField("Message \(AppIdentity.name)…", text: $model.draft, axis: .vertical)
          .textFieldStyle(.plain).lineLimit(1...5).font(.body)
          .focused($composing).onSubmit { model.send() }
          .accessibilityLabel("Message").padding(.vertical, Space.s)
        if model.pending != nil {
          Button {
            model.stop()
          } label: {
            composerIcon("Stop reply", "stop.circle.fill", fill: Color(nsColor: .labelColor))
          }.help("Stop reply").keyboardShortcut(.cancelAction)
        } else {
          Button {
            model.send()
          } label: {
            composerIcon(
              "Send message", "arrow.up.circle.fill",
              glyph: Color(
                nsColor: model.canSend ? .alternateSelectedControlTextColor : .windowBackgroundColor
              ),
              fill: model.canSend ? .accentColor : Color(nsColor: .secondaryLabelColor))
          }.disabled(!model.canSend).help("Send message")
            .keyboardShortcut(.return, modifiers: .command)
        }
      }
      .buttonStyle(.plain).labelStyle(.iconOnly).font(.system(.title))
      .padding(.horizontal, Space.l).padding(.vertical, Space.s)
      .overlay(
        shape.strokeBorder(
          contrast == .increased ? Color.primary : Color(nsColor: .separatorColor),
          lineWidth: contrast == .increased ? 1 : Size.hairline))
      if opaque {
        content.background(Color(nsColor: .controlBackgroundColor), in: shape)
          .overlay(shape.strokeBorder(Color(nsColor: .separatorColor)))
      } else {
        content.glassEffect(.regular, in: shape)
      }
      Text(
        model.keepsHistory
          ? "Text only · Saved on this Mac" : "Text only · History lasts until you quit"
      )
      .font(.caption).foregroundStyle(quiet)
    }
    .frame(maxWidth: 720)
    .padding(.horizontal, Space.l).padding(.vertical, Space.m)
  }
}
