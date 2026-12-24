import Foundation
import WingsuitCore

/// Spotlight matches indexed content without loading a document. Names and download metadata
/// distinguish equally recent matches. Date added matters more than a PDF's old creation date.
struct SearchPlan: Sendable {
  let terms: [String]
  let kind: FileKind
  let after: Date?
  let before: Date?
  let folder: String?

  init(_ query: FileQuery, now: Date = Date(), calendar: Calendar = .current) throws {
    guard query.text.utf8.count <= 1024, !query.text.utf8.contains(0) else {
      throw FileFailure.query
    }
    folder = query.folder
    let words = query.text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    let lastWeek = words.indices.dropFirst().contains {
      words[$0 - 1] == "last" && words[$0] == "week"
    }
    if let days = query.withinDays {
      guard (1...365000).contains(days) else { throw FileFailure.query }
      after = calendar.date(byAdding: .day, value: -days, to: now)
      before = nil
    } else if lastWeek, let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start {
      after = calendar.date(byAdding: .weekOfYear, value: -1, to: start)
      before = start
    } else {
      after = nil
      before = nil
    }
    let natural = lastWeek || words.contains("sent") || words.contains("downloaded")
    kind = query.kind == .any && natural && words.contains("pdf") ? .pdf : query.kind
    var skip = Set<String>()
    if natural {
      skip.formUnion(["the", "a", "from", "sent", "me", "by", "downloaded", "that", "file"])
    }
    if lastWeek { skip.formUnion(["last", "week"]) }
    if kind != .any && words.count > 1 { skip.insert(kind.rawValue) }
    var seen = Set<String>()
    terms = words.filter { !skip.contains($0) && seen.insert($0).inserted }
    guard terms.count <= 16 else { throw FileFailure.query }
  }

  private static let timeKeys = [
    "kMDItemDateAdded", "kMDItemContentModificationDate",
    "kMDItemLastUsedDate", "kMDItemDownloadedDate",
  ]
  private static let wordKeys = [
    "kMDItemFSName", "kMDItemDisplayName", "kMDItemTextContent",
    "kMDItemWhereFroms", "kMDItemAuthors", "kMDItemTitle", "kMDItemAuthorEmailAddresses",
  ]

  /// Spotlight raises an exception for "and" or "or" with a single part, and that ends the whole app: "find the
  /// report" did it on 23 December. So one part always stands alone.
  private static func all(_ parts: [NSPredicate]) -> NSPredicate {
    parts.count == 1 ? parts[0] : NSCompoundPredicate(andPredicateWithSubpredicates: parts)
  }
  private static func any(_ parts: [NSPredicate]) -> NSPredicate {
    parts.count == 1 ? parts[0] : NSCompoundPredicate(orPredicateWithSubpredicates: parts)
  }

  func predicate() -> NSPredicate {
    var parts: [NSPredicate] = []
    for term in terms {
      let literal = term.reduce(into: "") { result, c in
        if "\\*?".contains(c) { result.append("\\") }
        result.append(c)
      }
      parts.append(
        Self.any(
          Self.wordKeys.map { NSPredicate(format: "%K LIKE[cd] %@", $0, "*" + literal + "*") }))
    }
    if let after {
      parts.append(
        Self.any(
          Self.timeKeys.map { key in
            let min = NSPredicate(format: "%K >= %@", key, after as NSDate)
            guard let before else { return min }
            return Self.all([min, NSPredicate(format: "%K < %@", key, before as NSDate)])
          }))
    }
    let (typeIDs, suffixes) = filters
    var kinds = typeIDs.map { NSPredicate(format: "%K == %@", "kMDItemContentTypeTree", $0) }
    kinds += suffixes.map { NSPredicate(format: "%K LIKE[c] %@", "kMDItemFSName", "*." + $0) }
    if !kinds.isEmpty { parts.append(Self.any(kinds)) }
    if parts.isEmpty { return NSPredicate(format: "%K LIKE %@", "kMDItemFSName", "*") }
    return Self.all(parts)
  }

  private var filters: ([String], [String]) {
    switch kind {
    case .any: ([], [])
    case .pdf: (["com.adobe.pdf"], ["pdf"])
    case .audio: (["public.audio"], ["mp3", "wav", "m4a", "flac"])
    case .image: (["public.image"], ["jpg", "jpeg", "png", "heic", "webp", "gif", "svg"])
    case .video: (["public.movie", "public.video"], ["mp4", "mov", "mkv", "webm"])
    case .document:
      (["public.text", "public.composite-content"], ["doc", "docx", "pages", "pdf", "odt"])
    case .spreadsheet: (["public.spreadsheet"], ["csv", "xlsx", "xls", "numbers", "ods", "tsv"])
    case .presentation: (["public.presentation"], ["key", "ppt", "pptx", "odp"])
    case .archive: (["public.archive"], ["zip", "tar", "gz", "7z", "rar"])
    case .folder: (["public.folder"], [])
    case .code:
      (["public.source-code", "public.script"], ["swift", "py", "ts", "js", "rs", "cpp", "go"])
    }
  }

  func rank(_ file: FoundFile) -> Int {
    let name = file.url.deletingPathExtension().lastPathComponent
    let origin = file.origin ?? ""
    return terms.reduce(0) {
      $0 + (name.localizedStandardContains($1) ? 2 : 0)
        + (origin.localizedStandardContains($1) ? 3 : 0)
    }
  }
}

struct SearchMatches {
  let plan: SearchPlan
  let limit: Int
  private var hits: [(FoundFile, Date, Int)] = []
  private var seen = Set<URL>()

  init(plan: SearchPlan, limit: Int) {
    self.plan = plan
    self.limit = limit
  }

  mutating func insert(_ file: FoundFile, opened: Date? = nil) {
    let dates = [file.addedAt, file.modifiedAt, opened].compactMap { $0 }
    let relevant = dates.filter { date in
      date >= (plan.after ?? .distantPast) && date < (plan.before ?? .distantFuture)
    }
    guard plan.after == nil || !relevant.isEmpty, seen.insert(file.url).inserted else { return }
    let date = relevant.max() ?? .distantPast
    let score = plan.rank(file)
    hits.append((file, date, score))
    // Keep the strongest matches when the index supplies more than the model can see.
    // Present that shortlist newest first as promised by FileSearching.
    if hits.count > limit,
      let weakest = hits.indices.min(by: { i, j in
        if hits[i].2 != hits[j].2 { return hits[i].2 < hits[j].2 }
        if hits[i].1 != hits[j].1 { return hits[i].1 < hits[j].1 }
        return hits[i].0.url.path > hits[j].0.url.path
      })
    {
      hits.remove(at: weakest)
    }
  }

  var files: [FoundFile] {
    hits.sorted { a, b in
      if a.1 != b.1 { return a.1 > b.1 }
      if a.2 != b.2 { return a.2 > b.2 }
      return a.0.url.path < b.0.url.path
    }.map(\.0)
  }
}
