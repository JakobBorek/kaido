import AppKit
import SwiftUI
import WingsuitCore

struct DeveloperPane: View {
  let model: DeveloperModel
  var openLogs: () -> Void
  @Environment(\.openSetupLink) private var open
  @State private var hasCopied = false

  var body: some View {
    Form {
      Section {
        SettingRow("Source code", detail: "Everything \(AppIdentity.name) is made of, MIT licensed")
        {
          Button("Open on GitHub") { open(AppIdentity.source) }
        }
        SettingRow("New versions", detail: "Follow the project, or see what changed") {
          Button("Releases") { open(AppIdentity.source.appending(path: "releases")) }
        }
      }
      Section {
        VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
          Text(Self.command).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
          HStack {
            Spacer()
            Button(hasCopied ? "Copied" : "Copy Command") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(Self.command, forType: .string)
              hasCopied = true
            }
          }
        }
      } header: {
        Text("Make it your own")
      } footer: {
        Explanation(
          "Paste it into Terminal and choose a name. You get your own app next to this one, with its own data and permissions, built from the source on your Mac. It needs Apple’s Command Line Tools."
        )
      }
      Section {
        Toggle(
          isOn: Binding {
            model.tracesHearing
          } set: {
            model.traceHearing($0)
          }
        ) {
          Text("Follow each sentence")
          Text("From the first sound to the first action").font(.callout)
            .foregroundStyle(.secondary)
        }
        if model.tracesHearing { HearingList(model: model) }
      } header: {
        Text("What it hears")
      } footer: {
        Explanation(
          "Shows which words were left out and why, and where the time goes. It holds what you said, so it's never written down anywhere: it's gone when you switch it off or quit."
        )
      }
      Section {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 3) {
            ForEach(model.lines) { line in
              Text(line.text).frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
        .defaultScrollAnchor(.bottom)
        .frame(height: 220)
        .overlay {
          if model.lines.isEmpty {
            Text("Ask \(AppIdentity.name) for something, and every step shows up here.")
              .foregroundStyle(.secondary)
          }
        }
        HStack {
          Button("Open Logs", action: openLogs)
          Spacer()
          Button("Clear") { model.clear() }.disabled(model.lines.isEmpty)
          Button("Copy All") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(model.text, forType: .string)
          }
          .disabled(model.lines.isEmpty)
        }
      } header: {
        Text("Live steps")
      } footer: {
        Explanation(
          "Only while this page is open. Look through it before you share it: it can hold what you asked for."
        )
      }
    }
    .task { await model.follow() }
    .task { await model.followHearing() }
  }

  static let command =
    "git clone \(AppIdentity.source.absoluteString).git && cd kaido && scripts/remix.sh \"My Assistant\""
}

/// One line for each sentence. A click shows how it was read while it was spoken.
private struct HearingList: View {
  let model: DeveloperModel
  @State private var open: Set<Int> = []

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 6) {
        ForEach(model.sentences) { sentence in
          VStack(alignment: .leading, spacing: 2) {
            Text(sentence.line)
            if open.contains(sentence.id) {
              ForEach(Array(sentence.readings.enumerated()), id: \.offset) { _, reading in
                Text(reading).foregroundStyle(.secondary)
              }
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(.rect)
          .onTapGesture { open.formSymmetricDifference([sentence.id]) }
        }
      }
      .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
    }
    .defaultScrollAnchor(.bottom)
    .frame(height: 180)
    .overlay {
      if model.sentences.isEmpty { Text("Say something.").foregroundStyle(.secondary) }
    }
    HStack {
      Spacer()
      Button("Copy All") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(model.hearingText, forType: .string)
      }
      .disabled(model.sentences.isEmpty)
    }
  }
}
