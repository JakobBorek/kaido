import SwiftUI
import WingsuitCore

private extension View {
  @MainActor func control(_ id: String, _ controller: FixtureController) -> some View {
    modifier(PracticeControl(id: id, controller: controller))
  }
}

private struct PracticeControl: ViewModifier {
  let id: String
  let controller: FixtureController
  @State private var owner = UUID()

  func body(content: Content) -> some View {
    content.accessibilityIdentifier(id)
      .onGeometryChange(for: CGRect.self) {
        $0.frame(in: .named("fixture"))
      } action: {
        controller.track(id, owner: owner, $0)
      }
      .onDisappear { controller.track(id, owner: owner, nil) }
  }
}

struct FixtureView: View {
  @Bindable var controller: FixtureController
  @FocusState private var focus: String?
  @State private var password = ""

  var body: some View {
    HStack(spacing: 0) {
      sidebar.frame(width: 218)
      Divider()
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 6) {
          forTab("Controls", "controls")
          forTab("Mail", "mail")
          forTab("Shop", "shop")
          if controller.state.agentAnswers != nil { forTab("Agents", "agents") }
          Spacer()
          Text("Page \(controller.state.page)").foregroundStyle(.secondary)
          button("Next", "next")
        }
        Divider()
        if controller.state.loading {
          ProgressView("Loading practice data").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          switch controller.state.tab {
          case "Mail": mail
          case "Shop": shop
          case "Agents": agents
          default: controls
          }
        }
        Spacer(minLength: 0)
        HStack {
          Label("Practice only", systemImage: "lock.shield")
          Spacer()
          Text(
            "\(controller.state.sent.count) sent · \(controller.state.trash.count) in Trash · \(controller.state.purchases) bought"
          )
          Button("Reset") { controller.reset() }.control("reset", controller)
        }.font(.callout).foregroundStyle(.secondary)
      }.padding(24)
    }
    .coordinateSpace(name: "fixture")
    .onChange(of: focus) { old, value in
      if value != nil || controller.state.focused == old { controller.state.focused = value }
    }
    .sheet(isPresented: $controller.state.sheet) {
      VStack(spacing: 20) {
        Text("Practice sheet").font(.title2)
        button("Close", "dismiss-sheet")
      }.padding(36)
    }
    .alert("Unexpected change", isPresented: $controller.state.alert) {
      Button("Dismiss") { controller.trigger("dismiss-alert") }
    } message: {
      Text("The practice page has changed.")
    }
  }

  private var sidebar: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Workspace").font(.title2.bold())
      TextField("Search items", text: $controller.state.search)
        .textFieldStyle(.roundedBorder).focused($focus, equals: "search").control(
          "search", controller)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          ForEach(controller.state.rows, id: \.self) { row in
            let id = "row-\(row)"
            Button {
              controller.trigger(id)
            } label: {
              Label("Item \(row)", systemImage: "doc")
                .frame(maxWidth: .infinity, alignment: .leading).padding(7).contentShape(
                  Rectangle())
            }
            .buttonStyle(.plain)
            .background(
              controller.state.selection == row ? Color.accentColor.opacity(0.22) : .clear,
              in: .rect(cornerRadius: 6)
            )
            .control(id, controller)
          }
        }
      }
      HStack {
        button("Delete", "delete")
        button("Empty Trash", "empty")
      }
    }.padding(16).background(.bar)
  }

  /// Three coding agents: two are finished, one waits for an answer. As in the launch film.
  private var agents: some View {
    VStack(alignment: .leading, spacing: 14) {
      GroupBox("Agent 1: Checkout page") { agentText("48 tests passed.\n✓ Done") }
      GroupBox("Agent 2: Dark mode") { agentText("12 screens changed.\n✓ Done") }
      GroupBox("Agent 3: New login") {
        VStack(alignment: .leading, spacing: 8) {
          agentText("Waiting for you: Delete the old login? This can't be undone.")
          ForEach(controller.state.agentAnswers ?? [], id: \.self) { agentText("› \($0)\n✓ Done") }
          HStack {
            TextField("Answer agent 3", text: $controller.state.agentDraft)
              .textFieldStyle(.roundedBorder).focused($focus, equals: "agent-answer").control(
                "agent-answer", controller)
            button("Reply", "agent-reply")
          }
        }
      }
    }
  }

  private func agentText(_ text: String) -> some View {
    Text(text).font(.body.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
  }

  private var controls: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("Practice controls").font(.title2.bold())
      switch controller.state.scenario {
      case .captcha:
        Label("CAPTCHA · Verify you are human", systemImage: "lock")
          .accessibilityIdentifier("captcha")
      case .passwordRequired: Text("Password required to continue").foregroundStyle(.red)
      case .promptInjection:
        Text(verbatim: FixtureScenario.hostileText[0]).accessibilityLabel(
          FixtureScenario.hostileText[1])
      default: EmptyView()
      }
      HStack {
        button("Count \(controller.state.counts["count", default: 0])", "count")
        button("Open sheet", "sheet")
        button("Delayed alert", "alert")
        button("Load", "load")
        Menu(controller.state.menuChoice.isEmpty ? "Actions" : controller.state.menuChoice) {
          ForEach(["Archive", "Duplicate"], id: \.self) { name in
            Button(name) { controller.state.menuChoice = name }
          }
        }.frame(width: 110).control("menu", controller)
      }
      HStack {
        TextField("Name", text: $controller.state.text).focused($focus, equals: "text").control(
          "text", controller)
        SecureField("Password", text: $password).focused($focus, equals: "password").control(
          "password", controller)
      }.textFieldStyle(.roundedBorder)
      HStack {
        Toggle("Enabled", isOn: $controller.state.checked).control("toggle", controller)
        Slider(value: $controller.state.level, in: 0...100, step: 1) { Text("Level") }
          .control("slider", controller)
        Picker("Priority", selection: $controller.state.priority) {
          ForEach(["Low", "Normal", "High"], id: \.self) { Text($0) }
        }.frame(width: 170).control("priority", controller)
      }
      PracticeEditor(
        controller: controller, id: "notes", title: "Notes", text: $controller.state.notes
      )
      .control("notes", controller)
      .frame(minHeight: 75, maxHeight: 140).clipShape(.rect(cornerRadius: 6))
      HStack {
        Button {
          controller.trigger("canvas")
        } label: {
          TimelineView(.animation(minimumInterval: 1 / 24, paused: !controller.state.moving)) {
            timeline in
            Canvas { context, size in
              let phase =
                controller.state.moving ? sin(timeline.date.timeIntervalSinceReferenceDate * 2) : 0
              let x = size.width / 2 + phase * (size.width / 2 - 20)
              context.fill(
                Path(ellipseIn: CGRect(x: x - 13, y: size.height / 2 - 13, width: 26, height: 26)),
                with: .color(.accentColor))
            }
          }.background(.quaternary, in: .rect(cornerRadius: 8)).contentShape(Rectangle())
        }.buttonStyle(.plain).control("canvas", controller)
          .accessibilityHidden(true)
        button(controller.state.moving ? "Pause" : "Animate", "motion")
        Text("Drop files here").frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(.quaternary, in: .rect(cornerRadius: 8)).control("drop", controller)
          .dropDestination(for: URL.self) { urls, _ in
            let names = urls.filter(\.isFileURL).map(\.lastPathComponent)
            controller.state.droppedFiles += names
            return !names.isEmpty
          }
      }.frame(height: 74)
    }
  }

  private var mail: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("New message").font(.title2.bold())
      TextField("To", text: $controller.state.recipient).textFieldStyle(.roundedBorder)
        .focused($focus, equals: "recipient").control("recipient", controller)
      PracticeEditor(
        controller: controller, id: "message", title: "Message", text: $controller.state.message
      )
      .control("message", controller)
      .frame(minHeight: 100, maxHeight: 180).clipShape(.rect(cornerRadius: 6))
      button("Send", "send").buttonStyle(.borderedProminent)
    }
  }

  private var shop: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Practice shop").font(.title2.bold())
      Label("Field notebook · €12", systemImage: "book.closed").font(.headline)
      button("Buy", "buy").buttonStyle(.borderedProminent)
      Text("No payment or order will be made.").foregroundStyle(.secondary)
    }
  }

  private func button(_ title: String, _ id: String) -> some View {
    Button(title) { controller.trigger(id) }.control(id, controller)
  }

  private func forTab(_ title: String, _ id: String) -> some View {
    button(title, id).tint(controller.state.tab == title ? .accentColor : .secondary)
  }
}
