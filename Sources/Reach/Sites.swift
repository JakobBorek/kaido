import Foundation

/// Websites by the name people call them. "Open YouTube" needs nobody who thinks about it.
enum Sites {
  static func home(_ name: String) -> URL? {
    guard let address = homes[Names.plain(name)] else { return nil }
    let language = Locale.current.language.languageCode?.identifier ?? "en"
    return URL(
      string: address.replacing("@", with: SearchRoute.shopEnding()).replacing("#", with: language))
  }

  static var names: [String] { Array(homes.keys) }

  /// `@` is the ending of shops in the user's country, `#` their language. Only names nobody uses for anything else.
  private static let homes: [String: String] = [
    "youtube": "https://www.youtube.com", "youtube music": "https://music.youtube.com",
    "youtube studio": "https://studio.youtube.com", "google": "https://www.google.com",
    "google docs": "https://docs.google.com", "google sheets": "https://sheets.google.com",
    "google slides": "https://slides.google.com", "google forms": "https://forms.google.com",
    "google calendar": "https://calendar.google.com", "google maps": "https://maps.google.com",
    "google drive": "https://drive.google.com", "google photos": "https://photos.google.com",
    "google translate": "https://translate.google.com",
    "google images": "https://images.google.com",
    "google news": "https://news.google.com", "google scholar": "https://scholar.google.com",
    "google classroom": "https://classroom.google.com", "google meet": "https://meet.google.com",
    "gmail": "https://mail.google.com", "google mail": "https://mail.google.com",
    "github": "https://github.com", "reddit": "https://www.reddit.com", "twitter": "https://x.com",
    "linkedin": "https://www.linkedin.com", "instagram": "https://www.instagram.com",
    "facebook": "https://www.facebook.com", "pinterest": "https://www.pinterest.com",
    "tiktok": "https://www.tiktok.com", "netflix": "https://www.netflix.com",
    "disney plus": "https://www.disneyplus.com", "twitch": "https://www.twitch.tv",
    "soundcloud": "https://soundcloud.com", "amazon": "https://www.amazon.@",
    "ebay": "https://www.ebay.@", "etsy": "https://www.etsy.com", "ikea": "https://www.ikea.com",
    "zalando": "https://www.zalando.@", "kleinanzeigen": "https://www.kleinanzeigen.de",
    "airbnb": "https://www.airbnb.com", "wikipedia": "https://#.wikipedia.org",
    "stack overflow": "https://stackoverflow.com",
    "stackoverflow": "https://stackoverflow.com",
    "hacker news": "https://news.ycombinator.com", "hugging face": "https://huggingface.co",
    "deepl": "https://www.deepl.com/translator", "perplexity": "https://www.perplexity.ai",
    "claude": "https://claude.ai", "canva": "https://www.canva.com",
    "figma": "https://www.figma.com", "notion": "https://www.notion.so",
    "vercel": "https://vercel.com/dashboard", "duolingo": "https://www.duolingo.com",
    "quizlet": "https://quizlet.com", "dropbox": "https://www.dropbox.com/home",
  ]
}
