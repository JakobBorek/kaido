import AppKit
import SwiftUI
import WingsuitCore

/// Only inline Markdown is interpreted by Foundation. Keep code, directions and unknown
/// syntax literal. No web view, external images, file URLs or application URL schemes.
enum AnswerMarkdown {
  enum Block: Equatable {
    case text(String), heading(String, Int), item(String, String), task(String, Bool)
    case quote(String), code(String), table([[String]])
  }

  static func blocks(_ source: String) -> [Block] {
    let lines = source.components(separatedBy: "\n")
    var index = 0
    var result: [Block] = []
    while index < lines.count {
      let line = lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
      index += 1
      if line.isEmpty { continue }
      if line.hasPrefix("~~~") || line.hasPrefix("```") {
        let marker = line.prefix(3)
        let start = index
        while index < lines.count
          && !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(marker)
        {
          index += 1
        }
        result.append(.code(lines[start..<index].joined(separator: "\n")))
        if index < lines.count { index += 1 }
        continue
      }
      if line.contains("|"), index < lines.count {
        let header = cells(line)
        let separators = cells(lines[index])
        if header.count >= 2 && separators.count == header.count,
          separators.allSatisfy({ $0.wholeMatch(of: /:?-{3,}:?/) != nil })
        {
          index += 1
          var rows = [header]
          while index < lines.count && lines[index].contains("|") {
            rows.append(cells(lines[index]))
            index += 1
          }
          result.append(.table(rows))
          continue
        }
      }
      let level = line.prefix(while: { $0 == "#" }).count
      if (1...6).contains(level), line.dropFirst(level).first == " " {
        result.append(.heading(String(line.dropFirst(level + 1)), level))
      } else if line.hasPrefix("> ") {
        result.append(.quote(String(line.dropFirst(2))))
      } else if line.hasPrefix("- [ ] ") || line.lowercased().hasPrefix("- [x] ") {
        result.append(.task(String(line.dropFirst(6)), !line.hasPrefix("- [ ] ")))
      } else if ["- ", "* ", "+ "].contains(String(line.prefix(2))) {
        result.append(.item(String(line.dropFirst(2)), "•"))
      } else if let match = line.prefixMatch(of: /(\d{1,5}[.)]) +/) {
        result.append(.item(String(line[match.range.upperBound...]), String(match.1)))
      } else {
        result.append(.text(line))
      }
    }
    return result
  }

  private static func cells(_ line: String) -> [String] {
    let row = line.trimmingCharacters(in: .whitespacesAndNewlines)
    return row.dropFirst(row.first == "|" ? 1 : 0).dropLast(row.last == "|" ? 1 : 0)
      .split(separator: "|", omittingEmptySubsequences: false)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
  }

  static func allowed(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
      let host = url.host, !host.isEmpty, url.user == nil, url.password == nil
    else { return false }
    return true
  }

  static func inline(_ text: String) -> AttributedString {
    let literal = ReviewCard.literal(text)
    guard
      var parsed = try? AttributedString(
        markdown: literal,
        options: .init(
          interpretedSyntax: .inlineOnlyPreservingWhitespace)
      )
    else { return AttributedString(literal) }
    for run in parsed.runs {
      if let link = run.link, !allowed(link) { parsed[run.range].link = nil }
    }
    return parsed
  }
}

/// An answer as text, with lists, tables and code.
struct AnswerText: View {
  let text: String

  var body: some View {
    let blocks = AnswerMarkdown.blocks(text)
    VStack(alignment: .leading, spacing: 6) {
      ForEach(blocks.indices, id: \.self) { index in block(blocks[index]) }
    }
    .textSelection(.enabled)
    .environment(
      \.openURL,
      OpenURLAction { url in AnswerMarkdown.allowed(url) ? .systemAction : .discarded })
  }

  @ViewBuilder private func block(_ block: AnswerMarkdown.Block) -> some View {
    switch block {
    case .text(let value): inline(value)
    case .heading(let value, let level): inline(value).font(level == 1 ? .title3.bold() : .headline)
    case .quote(let value):
      HStack {
        Capsule().fill(.separator).frame(width: 3); inline(value).foregroundStyle(.quiet)
      }
      .fixedSize(horizontal: false, vertical: true)
    case .item(let value, let marker):
      HStack(alignment: .firstTextBaseline) {
        Text(verbatim: marker); inline(value)
      }
    case .task(let value, let done):
      HStack(alignment: .firstTextBaseline) {
        Image(systemName: done ? "checkmark.square" : "square").accessibilityLabel(
          done ? "Done" : "To do")
        inline(value)
      }
    case .code(let value):
      ScrollView(.horizontal) {
        Text(verbatim: value).font(.system(.body, design: .monospaced)).padding(8)
      }.background(.quaternary, in: .rect(cornerRadius: DesignTokens.Radius.control))
    case .table(let rows):
      ScrollView(.horizontal) {
        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 6) {
          ForEach(rows.indices, id: \.self) { row in
            GridRow {
              ForEach(rows[row].indices, id: \.self) { column in
                inline(rows[row][column]).fontWeight(row == 0 ? .semibold : .regular)
              }
            }
          }
        }
      }
    }
  }

  @ViewBuilder private func inline(_ text: String) -> some View {
    let value = AnswerMarkdown.inline(text)
    let addresses = value.runs.compactMap { $0.link?.absoluteString }
    if addresses.isEmpty {
      Text(value)
    } else {
      Text(value).help(addresses.joined(separator: "\n"))
    }
  }
}
