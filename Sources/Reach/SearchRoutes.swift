import Foundation

/// How to search somewhere without looking for its search field: a link that shows the results, or the keys the app itself has for it.
enum SearchRoute: Hashable, Sendable {
  /// `app` is the bundle ID of the app that opens it. Nil is the browser.
  case link(URL, app: String?)
  /// Finder has a window for it that every app may open.
  case finder
  /// A page or an option of System Settings.
  case settings
  /// Opens the search field. With `enters`, Return starts the search.
  case keys(String, enters: Bool)
  /// Nobody knows this app: "Find" or "Search" in its menus, else ⌘F.
  case ask

  // MARK: Websites

  /// `%` stands for the words.
  private static let sites: [([String], String)] = [
    (["youtube", "yt"], "https://www.youtube.com/results?search_query=%"),
    (
      ["google", "the web", "the internet", "web", "internet", "online"],
      "https://www.google.com/search?q=%"
    ),
    (["google images", "images", "google bilder"], "https://www.google.com/search?tbm=isch&q=%"),
    (["google maps"], "https://www.google.com/maps/search/%"),
    (["google drive", "drive"], "https://drive.google.com/drive/search?q=%"),
    (["google scholar", "scholar"], "https://scholar.google.com/scholar?q=%"),
    (["google news"], "https://news.google.com/search?q=%"),
    (["google translate"], "https://translate.google.com/?sl=auto&text=%"),
    (["gmail", "google mail"], "https://mail.google.com/mail/u/0/#search/%"),
    (["duckduckgo"], "https://duckduckgo.com/?q=%"), (["bing"], "https://www.bing.com/search?q=%"),
    (["amazon"], "https://www.amazon.@/s?k=%"), (["ebay"], "https://www.ebay.@/sch/i.html?_nkw=%"),
    (["wikipedia", "wiki"], "https://#.wikipedia.org/w/index.php?search=%"),
    (["github"], "https://github.com/search?q=%"),
    (["reddit"], "https://www.reddit.com/search/?q=%"),
    (["twitter", "x"], "https://x.com/search?q=%"),
    (["linkedin"], "https://www.linkedin.com/search/results/all/?keywords=%"),
    (["pinterest"], "https://www.pinterest.com/search/pins/?q=%"),
    (["tiktok"], "https://www.tiktok.com/search?q=%"),
    (["instagram"], "https://www.instagram.com/explore/search/keyword/?q=%"),
    (["facebook"], "https://www.facebook.com/search/top?q=%"),
    (["netflix"], "https://www.netflix.com/search?q=%"),
    (["imdb"], "https://www.imdb.com/find/?q=%"),
    (["twitch"], "https://www.twitch.tv/search?term=%"),
    (["soundcloud"], "https://soundcloud.com/search?q=%"),
    (["stack overflow", "stackoverflow"], "https://stackoverflow.com/search?q=%"),
    (["hacker news"], "https://hn.algolia.com/?q=%"), (["npm"], "https://www.npmjs.com/search?q=%"),
    (["pypi"], "https://pypi.org/search/?q=%"),
    (["mdn"], "https://developer.mozilla.org/search?q=%"),
    (["hugging face", "huggingface"], "https://huggingface.co/search/full-text?q=%"),
    (["arxiv"], "https://arxiv.org/search/?searchtype=all&query=%"),
    (["deepl"], "https://www.deepl.com/translator#auto/en/%"),
    (["dictionary com"], "https://www.dictionary.com/browse/%"),
    (["leo"], "https://dict.leo.org/englisch-deutsch/%"),
    (["idealo"], "https://www.idealo.de/preisvergleich/MainSearchProductCategory.html?q=%"),
    (["etsy"], "https://www.etsy.com/search?q=%"),
    (["zalando"], "https://www.zalando.@/catalog/?q=%"),
    (["ikea"], "https://www.ikea.com/search/?q=%"),
    (["booking"], "https://www.booking.com/searchresults.html?ss=%"),
    (["airbnb"], "https://www.airbnb.com/s/%/homes"),
    (["kleinanzeigen"], "https://www.kleinanzeigen.de/s-%/k0"),
    (["spotify"], "https://open.spotify.com/search/%"),
    (["perplexity"], "https://www.perplexity.ai/search?q=%"),
  ]

  static func site(
    _ name: String, for words: String, region: String? = nil, language: String? = nil
  )
    -> URL?
  {
    var name = Names.plain(name)
    for end in [" com", " de", " org", " co uk", " website"] where name.hasSuffix(end) {
      name = String(name.dropLast(end.count))
    }
    if name.hasPrefix("www ") { name = String(name.dropFirst(4)) }
    guard let template = sites.first(where: { $0.0.contains(name) })?.1 else { return nil }
    return link(template, words, region: region, language: language)
  }

  /// The site a page belongs to, for "search for shoes" while a shop is open.
  static func site(
    at address: String, for words: String, region: String? = nil, language: String? = nil
  )
    -> URL?
  {
    guard let host = URL(string: address)?.host()?.lowercased() else { return nil }
    let parts = host.split(separator: ".").map(String.init)
    // A search page of its own is worth more than the browser's.
    guard
      let match = parts.first(where: { part in
        part.count > 1 && !["www", "com", "de", "org", "net", "co", "uk", "en", "m"].contains(part)
          && sites.contains { $0.0.contains(part) }
      })
    else { return nil }
    let name =
      match == "google"
      ? host.hasPrefix("mail.")
        ? "gmail"
        : host.hasPrefix("drive.")
          ? "google drive"
          : address.contains("/maps") ? "google maps" : "google" : match
    return site(name, for: words, region: region, language: language)
  }

  private static func link(_ template: String, _ words: String, region: String?, language: String?)
    -> URL?
  {
    var allowed = CharacterSet.alphanumerics
    allowed.insert(charactersIn: "-._~")
    guard let text = words.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
    let language = language ?? Locale.current.language.languageCode?.identifier ?? "en"
    return URL(
      string: template.replacing("@", with: shopEnding(in: region)).replacing("#", with: language)
        .replacing("%", with: text))
  }

  /// How a shop's address ends where the user lives.
  static func shopEnding(in region: String? = nil) -> String {
    let shops = [
      "DE": "de", "AT": "de", "GB": "co.uk", "FR": "fr", "IT": "it", "ES": "es", "NL": "nl",
      "PL": "pl", "CA": "ca", "JP": "co.jp", "BR": "com.br", "AU": "com.au", "IN": "in", "SE": "se",
    ]
    return shops[region ?? Locale.current.region?.identifier ?? "US"] ?? "com"
  }

  // MARK: Apps

  /// "The invoice from March" finds nothing in an app that looks for exactly these words. "Invoice March" does.
  static func keywords(_ said: String) -> String {
    let small: Set = [
      "the", "a", "an", "my", "our", "from", "of", "about", "for", "to", "in", "on", "with", "by",
      "that",
      "der", "die", "das", "den", "dem", "ein", "eine", "einen", "mein", "meine", "meinen", "von",
      "vom",
      "uber", "fur", "zu", "zum", "zur", "im", "mit", "aus",
    ]
    let words = said.split(separator: " ").map(String.init)
    let kept = words.filter { !small.contains(Names.plain($0)) }
    return kept.isEmpty || words.count < 2 ? said : kept.joined(separator: " ")
  }

  static func app(_ bundleID: String, for words: String) -> SearchRoute {
    guard let text = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else {
      return .ask
    }
    let links = [
      "com.spotify.client": "spotify:search:%",
      "com.apple.Music": "music://music.apple.com/search?term=%",
      "com.apple.podcasts": "podcasts://podcasts.apple.com/search?term=%",
      "com.apple.Maps": "maps://?q=%",
      "com.apple.AppStore": "macappstore://apps.apple.com/search?term=%",
      "com.apple.TV": "videos://tv.apple.com/search?term=%",
    ]
    if let link = links[bundleID], let url = URL(string: link.replacing("%", with: text)) {
      return .link(url, app: bundleID)
    }
    switch bundleID {
    case "com.apple.finder": return .finder
    case "com.apple.systempreferences": return .settings
    default: break
    }
    if let (keys, enters) = shortcuts[bundleID] { return .keys(keys, enters: enters) }
    return .ask
  }

  static func isBrowser(_ bundleID: String) -> Bool {
    browsers.contains { bundleID.hasPrefix($0) }
  }

  private static let browsers = [
    "com.apple.Safari", "com.google.Chrome", "org.mozilla.", "com.microsoft.edgemac", "com.brave.",
    "company.thebrowser.", "com.operasoftware.", "com.vivaldi.", "org.chromium.", "com.kagi.",
    "app.zen-browser", "com.duckduckgo.",
  ]

  /// The keys these apps have for searching everything in them, not only the page that's open.
  private static let shortcuts: [String: (String, enters: Bool)] = [
    "com.apple.mail": ("alt+super+f", true), "com.apple.Notes": ("alt+super+f", true),
    "com.apple.MobileSMS": ("super+f", false), "com.apple.iCal": ("super+f", true),
    "com.apple.AddressBook": ("super+f", false), "com.apple.reminders": ("super+f", false),
    "com.apple.Photos": ("super+f", true), "com.tinyspeck.slackmacgap": ("super+g", true),
    "com.hnc.Discord": ("super+f", true), "net.whatsapp.WhatsApp": ("super+f", false),
    "ru.keepcoder.Telegram": ("super+f", false), "notion.id": ("super+p", false),
    "com.microsoft.VSCode": ("shift+super+f", true), "com.apple.dt.Xcode": ("shift+super+f", true),
    "md.obsidian": ("shift+super+f", false), "com.figma.Desktop": ("super+slash", false),
    "com.apple.Preview": ("super+f", true),
  ]

  /// The command that opens the search, among an app's menus. "Find Next" and "Find and Replace" are something else.
  static func command(in paths: [[String]]) -> [String]? {
    let wanted = [
      ["search all notes", "search all messages", "mailbox search", "search mailbox"],
      ["search", "find", "suchen", "suche", "search or jump to", "quick search", "find anything"],
    ]
    for names in wanted {
      if let path = paths.first(where: { names.contains(Names.plain($0.last ?? "")) }) {
        return path
      }
    }
    return paths.first { path in
      let words = Names.words(path.last ?? "")
      return (words.first == "search" || words.first == "find" || words.last == "suchen")
        && !words.contains {
          [
            "next", "previous", "replace", "selection", "weitersuchen", "ersetzen", "spelling",
            "my",
          ].contains($0)
        }
    }
  }
}
