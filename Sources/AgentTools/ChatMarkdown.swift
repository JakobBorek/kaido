import SwiftUI
import WingsuitCore

/// Foundation provides structural Markdown intents. Render those with native text so a response
/// cannot run scripts, load an image or invoke a file or application URL.
struct ChatMarkdown: View {
  enum Block: Equatable {
    case paragraph(AttributedString)
    case heading(AttributedString, Int)
    case item(AttributedString, String)
    case quote(AttributedString)
    case code(String)
    case table([[AttributedString]])
    case rule
  }

  let source: String
  private typealias Space = DesignTokens.Space

  static func blocks(_ source: String) -> [Block] {
    guard var parsed = try? AttributedString(markdown: source) else {
      return [.paragraph(AttributedString(source))]
    }
    for run in parsed.runs {
      if let url = run.link, AgentTools.webURL(url.absoluteString) == nil {
        parsed[run.range].link = nil
      }
      if run.imageURL != nil { parsed[run.range].imageURL = nil }
    }
    var blocks: [Block] = []
    var table: [[AttributedString]] = []
    var tableID: Int?
    var rowID: Int?
    func finishTable() {
      if !table.isEmpty { blocks.append(.table(table)); table = [] }
      tableID = nil
      rowID = nil
    }
    for (intent, range) in parsed.runs[\.presentationIntent] {
      var text = AttributedString(parsed[range])
      text.presentationIntent = nil
      let parts = intent?.components ?? []
      var row: Int?
      var id: Int?
      var ordinal: Int?
      var ordered = false
      var quote = false
      for part in parts.reversed() {
        switch part.kind {
        case .table: id = part.identity
        case .tableHeaderRow, .tableRow: row = part.identity
        case .orderedList: ordered = true
        case .unorderedList: ordered = false
        case .listItem(let n): ordinal = n
        case .blockQuote: quote = true
        default: break
        }
      }
      if id != tableID { finishTable() }
      if let id, let row {
        tableID = id
        if rowID != row { rowID = row; table.append([]) }
        table[table.count - 1].append(text)
        continue
      }
      switch parts.first?.kind {
      case .header(let level): blocks.append(.heading(text, level))
      case .thematicBreak: blocks.append(.rule)
      case .codeBlock: blocks.append(.code(String(text.characters)))
      default:
        if let ordinal {
          blocks.append(.item(text, ordered ? "\(ordinal)." : "•"))
        } else {
          blocks.append(quote ? .quote(text) : .paragraph(text))
        }
      }
    }
    finishTable()
    return blocks.isEmpty ? [.paragraph(AttributedString(source))] : blocks
  }

  var body: some View {
    let blocks = Self.blocks(source)
    VStack(alignment: .leading, spacing: Space.s) {
      ForEach(blocks.indices, id: \.self) { i in render(blocks[i]) }
    }
    .environment(
      \.openURL,
      OpenURLAction { url in
        AgentTools.webURL(url.absoluteString) == nil ? .discarded : .systemAction
      }
    )
    .textSelection(.enabled)
  }

  @ViewBuilder private func render(_ block: Block) -> some View {
    switch block {
    case .paragraph(let value): Text(value)
    case .heading(let title, let level):
      Text(title).font(level <= 2 ? .title3 : .headline).fontWeight(.semibold)
        .accessibilityAddTraits(.isHeader)
    case .item(let text, let marker):
      HStack(alignment: .firstTextBaseline, spacing: Space.s) {
        Text(verbatim: marker).monospacedDigit()
        Text(text)
      }
    case .quote(let text):
      HStack(spacing: Space.s) {
        Divider()
        Text(text).italic()
      }.fixedSize(horizontal: false, vertical: true)
    case .code(let value):
      ScrollView(.horizontal) {
        Text(verbatim: value).font(.system(.body, design: .monospaced)).fixedSize()
          .padding(Space.m)
      }
      .background(.quaternary, in: .rect(cornerRadius: DesignTokens.Radius.control))
    case .table(let rows):
      ScrollView(.horizontal) {
        Grid(alignment: .leading, horizontalSpacing: Space.l, verticalSpacing: Space.s) {
          ForEach(rows.indices, id: \.self) { row in
            GridRow {
              ForEach(rows[row].indices, id: \.self) { col in
                Text(rows[row][col]).fontWeight(row == 0 ? .semibold : .regular)
              }
            }
            if row == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
          }
        }.padding(Space.m)
          .background(.quaternary, in: .rect(cornerRadius: DesignTokens.Radius.control))
      }
    case .rule: Divider()
    }
  }
}
