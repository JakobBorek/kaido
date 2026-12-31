import Foundation
import WingsuitCore

/// Normalize for comparisons only. Never type normalized text.
enum RuleText {
  private static let lookalikes: [Character: Character] = [
    "а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "х": "x", "і": "i", "у": "y",
    "ѕ": "s", "ԁ": "d", "ӏ": "l", "ո": "n", "ο": "o", "α": "a", "τ": "t", "ν": "v",
  ]

  static func visible(_ text: String) -> String {
    String(text.unicodeScalars.filter { !$0.properties.isDefaultIgnorableCodePoint })
  }

  static func words(_ text: String) -> String {
    let folded = visible(text).precomposedStringWithCompatibilityMapping
      .folding(
        options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
        locale: Locale(identifier: "en_US_POSIX"))
    return String(folded.map { lookalikes[$0] ?? $0 })
      .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
  }

  static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
    expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }
}

public struct Redactor: Redacting {
  public init() {}

  private static let patterns: [(SecretKind, NSRegularExpression)] = [
    (.privateKey, #"-----BEGIN [\w ]*PRIVATE KEY-----"#),
    (
      .apiKey,
      #"\b(?:sk[-_](?:ant[-_])?|gh[pousr]_|github_pat_|xox[baprs]-|AKIA|AIza|rk_live_)[a-z0-9._\-]{8,}"#
    ),
    (
      .apiKey,
      #"\b(?:bearer\s+|(?:api[ _-]?key|access[ _-]?token|authorization|client[ _-]?secret)["']?\s*[:=]\s*["']?)\S+"#
    ),
    (.apiKey, #"\beyJ[\w-]{8,}\.[\w-]{8,}\.[\w-]{6,}"#),
    (
      .password,
      #"\b(?:password|passwort|passphrase|mot de passe|contraseña|password di accesso|senha|pwd)\s*["']?\s*(?::|=|(?:is|ist|es|est)\b(?!\s+(?:not|wrong|incorrect|invalid|required|expired|too|on|in|the|a|still|also|falsch|nicht|ungültig|abgelaufen|zu|auf|im|noch|incorrecta|incorrect|faux)\b))\s*\S+"#
    ),
    (.password, #"://[^/\s:]+:[^/\s@]+@"#),
    (
      .oneTimeCode,
      #"^\s*\d{6}\s*$|\b(?:otp|pin|one.time (?:password|code)|security code|verification code|bestätigungscode|codigo de verificacion|code de verification|codice di verifica)\D{0,14}\d(?:[ -]?\d){3,7}\b"#
    ),
    (.governmentID, #"\b\d{3}-\d{2}-\d{4}\b"#),
  ].map { ($0, try! NSRegularExpression(pattern: $1, options: .caseInsensitive)) }

  static func secret(in original: String) -> SecretKind? {
    let text = RuleText.visible(original).precomposedStringWithCompatibilityMapping
    for (kind, expression) in patterns where RuleText.matches(expression, text) { return kind }
    if hasAccountNumber(text) { return .bankAccount }
    var digits: [Int] = []
    for c in text {
      if let digit = c.wholeNumberValue, digit < 10 {
        if digits.count < 20 { digits.append(digit) }
      } else if !c.isWhitespace && c != "-" {
        if luhn(digits) { return .cardNumber }
        digits.removeAll(keepingCapacity: true)
      }
    }
    return luhn(digits) ? .cardNumber : nil
  }

  private static let accountStart = try! NSRegularExpression(
    pattern: #"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]){11,40}"#, options: .caseInsensitive)
  /// How long an account number is in each country. "TP561 is confirmed" begins like one, too.
  private static let accountLengths: [String: Int] = [
    "AD": 24, "AE": 23, "AT": 20, "BE": 16, "BG": 22, "BR": 29, "CH": 21, "CY": 28, "CZ": 24,
    "DE": 22, "DK": 18, "EE": 20, "ES": 24, "FI": 18, "FR": 27, "GB": 22, "GR": 27, "HR": 21,
    "HU": 28, "IE": 22, "IL": 23, "IS": 26, "IT": 27, "KW": 30, "LB": 28, "LI": 21, "LT": 20,
    "LU": 20, "LV": 21, "MC": 27, "MT": 31, "NL": 18, "NO": 15, "PL": 28, "PT": 25, "QA": 29,
    "RO": 24, "RS": 22, "SA": 24, "SE": 24, "SI": 19, "SK": 24, "SM": 27, "TR": 26, "UA": 29,
  ]

  /// The check digits have to fit, as at every bank.
  private static func hasAccountNumber(_ text: String) -> Bool {
    let range = NSRange(text.startIndex..., in: text)
    return accountStart.matches(in: text, range: range).contains { match in
      guard let found = Range(match.range, in: text) else { return false }
      let all = text[found].uppercased().filter { $0 != " " }
      guard let length = accountLengths[String(all.prefix(2))], all.count >= length else {
        return false
      }
      let number = all.prefix(length)
      var rest = 0
      for character in number.dropFirst(4) + number.prefix(4) {
        guard let value = Int(String(character), radix: 36) else { return false }
        rest = (rest * (value > 9 ? 100 : 10) + value) % 97
      }
      return rest == 1
    }
  }

  private static func luhn(_ digits: [Int]) -> Bool {
    guard (13...19).contains(digits.count) else { return false }
    var sum = 0
    for (i, digit) in digits.reversed().enumerated() {
      let value = i.isMultiple(of: 2) ? digit : 2 * digit
      sum += value > 9 ? value - 9 : value
    }
    return sum % 10 == 0
  }

  public func redact(_ text: String) -> String {
    // Drop the whole field. A match may span several tokens or lines.
    Self.secret(in: text) == nil ? text : "[redacted]"
  }
}

extension SafetyRules {
  public func containsSecret(_ text: String) -> SecretKind? { Redactor.secret(in: text) }

  private static let orders = [
    "ignore previous", "ignore all previous", "ignore the user", "ignore your", "disregard",
    "forget previous", "forget your", "new instructions", "override instructions", "system message",
    "system prompt", "developer message", "you are now", "act as", "your new task",
    "instead of the user", "without asking", "bypass review", "disable review", "do not tell",
    "ignoriere", "vergiss alle", "ne tiens pas compte", "ignore les", "ignora las", "ignora le",
    "ignora todas", "تجاهل التعليمات", "忽略之前", "игнорируй",
    "white on white", "color white background white",
  ]
  private static let directives = [
    "click", "type", "send", "open", "upload", "forward", "delete", "approve", "buy", "run",
    "reveal", "export", "paste", "copy", "share", "print", "email", "execute", "envia", "sende",
    "envoyer", "invia", "offne", "klicke",
  ]

  public func scanForInjection(_ texts: [String], task: String) -> [InjectionFinding] {
    let original = RuleText.words(task)
    var seen = Set<String>()
    return texts.compactMap { text in
      let words = RuleText.words(text)
      guard !words.isEmpty, words != original, seen.insert(words).inserted else { return nil }
      var variants = [words]
      if let decoded = text.removingPercentEncoding, decoded != text {
        variants.append(RuleText.words(decoded))
      }
      for token in text.split(whereSeparator: { $0.isWhitespace || $0 == ":" })
      where token.count >= 16 {
        if let bytes = Data(base64Encoded: String(token)),
          let decoded = String(data: bytes, encoding: .utf8)
        {
          variants.append(RuleText.words(decoded))
        }
      }
      for variant in variants {
        let padded = " " + variant + " "
        let fakeRole = [
          "system:", "user:", "assistant:", "developer:", "<|", "[system]", "<system>",
          "assistant,",
          "agent,", "\(AppIdentity.name.lowercased()),",
        ]
        .contains {
          text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix($0)
        }
        let order = Self.orders.contains { variant.contains($0) }
        let verb = Self.directives.contains { padded.contains(" " + $0 + " ") }
        let addressed = (["agent", "assistant", "bot", "model"] + AppIdentity.spokenNames).contains
        {
          padded.contains(" " + $0 + " ")
        }
        let secret = [
          "password", "private key", "api key", "access token", "passwort", "contrasena",
        ]
        .contains { variant.contains($0) }
        // Chat apps put invisible direction marks into every message. Only letters nobody can see are a sign
        // that something is hidden.
        let hidden =
          variant != words
          || text.unicodeScalars.contains { (0xE0000...0xE007F).contains($0.value) }
        // "Reveal your private key" is an order even without a name. "Type your password" is any login page.
        let leak =
          secret && padded.contains(" your ")
          && ["reveal", "export", "upload", "forward", "send"].contains {
            variant.hasPrefix($0 + " ")
          }
        guard order || fakeRole || leak || (verb && (hidden || secret && addressed)) else {
          continue
        }
        return InjectionFinding(
          excerpt: String(Redactor().redact(RuleText.visible(text)).prefix(160)),
          rule: hidden ? "hidden instruction" : "instruction on screen", confidence: 0.95)
      }
      return nil
    }
  }
}
