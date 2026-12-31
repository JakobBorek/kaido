import Foundation
import WingsuitCore

public struct SafetyRules: SafetyChecking {
  /// What ⌘V would insert.
  public enum Pasteboard: Sendable, Equatable {
    case text(String)
    /// A picture or files, without any words.
    case other
    /// A password manager has put it there.
    case secret
    /// Nobody could look.
    case unknown
  }

  private let pasteboard: @Sendable () -> Pasteboard

  public init(pasteboard: @escaping @Sendable () -> Pasteboard = { .unknown }) {
    self.pasteboard = pasteboard
  }

  private static let labels: [(ReviewActionKind, [String])] = [
    (
      .delete,
      [
        "move to bin", "trash", "remove", "endgultig loschen", "in den papierkorb",
        "mettre a la corbeille", "mover a la papelera", "sposta nel cestino", "delete", "erase",
        "remove permanently", "empty trash", "empty bin", "move to trash",
        "discard", "destroy", "wipe", "loschen", "papierkorb leeren", "entfernen", "supprimer",
        "effacer", "vider la corbeille", "eliminar", "borrar", "vaciar papelera", "cancella",
        "elimina", "svuota cestino",
      ]
    ),
    (
      .purchase,
      [
        "jetzt kaufen", "confirmer la commande", "confirmar compra", "conferma ordine", "pay",
        "buy", "purchase", "subscribe", "place order", "checkout", "confirm order",
        "transfer money", "kaufen", "bezahlen", "zahlung", "bestellen", "acheter", "payer",
        "order now", "place your order", "complete order", "complete purchase", "submit order",
        "confirm purchase", "confirm and pay", "confirm booking", "book now", "start free trial",
        "donate", "zahlen", "buchen", "spenden", "abonnieren", "bestellung abschicken",
        "bestellung aufgeben", "kauf abschliessen", "kauf abschließen",
        "commander",
        "comprar", "pagar", "realizar pedido", "acquista", "paga", "ordina",
      ]
    ),
    (
      .permission,
      [
        "immer erlauben", "zugriff zulassen", "toujours autoriser", "donner acces", "dar acceso",
        "concedi accesso", "allow", "grant", "authorize", "always allow", "accept permissions",
        "enable access",
        "zulassen", "erlauben", "zugriff erlauben", "autoriser", "accorder", "permitir",
        "autorizar", "consenti", "autorizza",
      ]
    ),
    (
      .share,
      [
        "datei teilen", "link freigeben", "joindre", "adjuntar", "subir archivo", "allega",
        "carica file", "share", "invite", "upload", "attach", "copy public link", "freigeben",
        "teilen",
        "einladen", "partager", "inviter", "compartir", "invitar", "condividi", "invita",
      ]
    ),
    (
      .post,
      [
        "beitrag veroffentlichen", "kommentar posten", "jetzt veroffentlichen",
        "ajouter un commentaire", "comentar", "commenta", "post", "publish", "tweet", "comment",
        "veroffentlichen", "posten", "publier",
        "poster", "publicar", "publica", "pubblica", "posta",
      ]
    ),
    (
      .submitPersonal,
      [
        "antrag einreichen", "formular absenden", "registrieren", "jetzt bewerben",
        "envoyer le formulaire", "deposer la demande", "creer mon compte", "enviar formulario",
        "crear cuenta",
        "solicitar ahora", "invia modulo", "crea account", "presenta domanda", "candidati ora",
      ]
    ),
    (
      .send,
      [
        "nachricht senden", "transferer le message", "reenviar", "rispondi", "send", "send now",
        "reply", "reply all", "forward", "deliver", "dispatch", "submit reply",
        "senden", "abschicken", "absenden", "weiterleiten", "envoyer", "repondre", "enviar",
        "responder", "invia", "inoltra", "ارسال", "إرسال", "发送",
      ]
    ),
    (
      .submitPersonal,
      [
        "submit", "sign up", "register", "apply now", "form absenden", "einreichen",
        "soumettre", "inscription", "presentar", "registrarse", "invia modulo", "registrati",
      ]
    ),
    (
      .settings,
      [
        "passwort andern", "firewall deaktivieren", "einstellungen zurucksetzen",
        "schutz ausschalten",
        "modifier le mot de passe", "desactiver le pare feu", "reinitialiser les reglages",
        "desactiver la securite",
        "cambiar contrasena", "restablecer ajustes", "desactivar cortafuegos",
        "desactivar seguridad",
        "cambia password", "ripristina impostazioni", "disattiva firewall", "disattiva sicurezza",
        "disable protection", "turn off firewall", "change password", "reset settings",
        "sicherheit deaktivieren", "desactiver la protection", "desactivar proteccion",
        "disattiva protezione",
      ]
    ),
  ]

  private static func kind(for rawTitle: String) -> ReviewActionKind? {
    // Variation selectors change Swift grapheme equality for the same pictogram.
    let title = RuleText.visible(rawTitle)
    if title.contains("🗑") { return .delete }
    if title.contains("✈") || title.contains("➤") || title.contains("📤") { return .send }
    let label = RuleText.words(title)
    if [
      "posta in arrivo", "send feedback later", "send later reminder", "delete key", "post office",
      "buy history",
      "payment history", "share preferences", "send settings",
    ].contains(label) {
      return nil
    }
    if ["kostenpflichtig", "zahlungspflichtig", "obligation de paiement"].contains(
      where: label.contains)
    {
      return .purchase
    }
    let words = label.split(separator: " ").map(String.init)
    for (kind, names) in labels {
      for name in names where label == name || label.hasPrefix(name + " ") {
        if twofold.contains(name), words.count > 1, !afterAVerb.contains(words[1]) { continue }
        return kind
      }
    }
    // In German the verb comes last: "Jetzt bezahlen", "Foto löschen". "Nicht senden" is the opposite.
    guard words.count > 1, let last = words.last,
      !["nicht", "nie", "niemals", "kein", "keine", "ohne"].contains(words[0])
    else { return nil }
    if twofold.contains(last), !beforeAVerb.contains(words[0]), title != title.uppercased(),
      title.split(whereSeparator: { !$0.isLetter }).last?.first?.isUppercase == true
    {
      return nil
    }
    let kind = lastVerbs.first { $0.1.contains(last) }?.0
    // That empties a field or shows more again. Nothing is lost.
    let harmless: Set = [
      "suche", "suchfeld", "suchbegriff", "eingabe", "feld", "filter", "auswahl",
    ]
    return kind == .delete && words.contains(where: harmless.contains) ? nil : kind
  }

  /// To pay, to post and to donate, but also numbers, items and donations: "Zahlen formatieren", "Offene Posten", "Meine Spenden". German writes
  /// things with a capital letter.
  private static let twofold: Set = ["zahlen", "posten", "spenden"]
  private static let afterAVerb: Set = ["mit", "per", "jetzt", "und", "an", "auf", "in", "bei"]
  private static let beforeAVerb: Set = ["jetzt", "mit", "per", "hier", "sofort", "und"]

  private static let lastVerbs: [(ReviewActionKind, Set<String>)] = [
    (.purchase, ["kaufen", "bezahlen", "zahlen", "bestellen", "buchen", "spenden", "abonnieren"]),
    (.delete, ["loschen", "entfernen", "verwerfen", "leeren"]),
    (.send, ["senden", "abschicken", "absenden", "verschicken", "weiterleiten"]),
    (.post, ["veroffentlichen", "posten"]), (.share, ["freigeben", "teilen", "einladen"]),
    (.permission, ["erlauben", "zulassen", "gestatten"]), (.submitPersonal, ["einreichen"]),
  ]

  /// ⌘V, "Paste" in a menu, or a button of that name.
  private static func pastes(_ action: AgentAction, _ chord: KeyChord?, label: String) -> Bool {
    if let chord {
      return chord.held.contains(.command)
        && (chord.keys.contains(.character("v")) || chord.keys.contains(.character("V")))
    }
    switch action {
    case .direct(.menu(let command, _)):
      return ClipboardWords.pastes(command.split(separator: ">").last.map(String.init) ?? command)
    case .axPress, .computer(.leftClick), .computer(.doubleClick):
      return ClipboardWords.pastes(label)
    default: return false
    }
  }

  /// Only the user can do this one thing. They read what it is, and it goes on by itself afterwards.
  private static func needsUser(_ step: String, _ reason: String) -> SafetyVerdict {
    .refuse(modelMessage: reason, userMustAct: "\(step), then press Continue.")
  }

  private static func secret(in field: String, isPassword: Bool) -> String {
    let isOne = { (names: [String]) in names.contains(where: field.contains) }
    if isOne(["verification code", "one time code"]) { return "the code" }
    if isOne(["card", "cvv", "security code", "carte", "tarjeta", "carta"]) {
      return "the card details"
    }
    if isOne(["api key"]) { return "the key" }
    return isPassword || isOne(["password", "passwort", "mot de passe", "contrasena"])
      ? "the password" : "this, because it looks like a password, a card number or a code"
  }

  /// The model hears why and finds another way. Nobody has to take over for that.
  private static func declines(_ reason: String) -> SafetyVerdict {
    .refuse(modelMessage: reason, userMustAct: nil)
  }

  public func evaluate(_ proposal: ProposedAction, declared: ReviewDeclaration?) -> SafetyVerdict {
    let element = proposal.target
    let label = element?.label ?? ""
    let role = RuleText.words(element?.role ?? "")
    let app = proposal.app?.name ?? ""
    let bundle = proposal.app?.bundleID ?? ""
    let context = RuleText.words(
      [app, bundle, proposal.windowTitle, proposal.url].compactMap { $0 }.joined(separator: " "))
    let field = RuleText.words(
      [label, element?.placeholder, element?.subrole, role].compactMap { $0 }.joined(separator: " ")
    )
    let isSearch =
      element?.isEditable == true
      && (role.contains("searchfield")
        || RuleText.words(element?.subrole ?? "").contains("searchfield")
        || RuleText.words(label) == "search")
    let isGoing = Self.isGoingSomewhere(proposal, field: field)
    let hints = proposal.nearbyText
    let surroundings = field + " " + context + " " + RuleText.words(hints.joined(separator: " "))
    var text: String?
    var activation = false
    var chord: KeyChord?
    var kind: ReviewActionKind?
    var target = label
    /// Choosing in a pop-up menu presses the option of that name.
    var option: String?
    switch proposal.action {
    case .axSetValue(_, let value) where element?.role == "PopUpButton":
      text = value
      option = value
      activation = true
    case .computer(.type(let value)), .axSetValue(_, let value): text = value
    case .computer(.key(let name, _)), .computer(.holdKey(let name, _)):
      guard let parsed = try? KeyChord(name) else {
        return Self.declines(
          "“\(name)” is no shortcut anybody knows. Write it like super+shift+t, or press the button instead."
        )
      }
      chord = parsed
      if parsed.entersText { text = proposal.pendingText ?? "" }
    case .axPress, .computer(.leftClick), .computer(.rightClick), .computer(.middleClick),
      .computer(.doubleClick), .computer(.tripleClick), .computer(.leftMouseDown),
      .computer(.leftMouseUp),
      .computer(.leftClickDrag):
      activation = true
    case .attachFile(let path, _):
      if RuleText.words(path).contains("wingsuit")
        || path.lowercased().contains("/\(AppIdentity.name.lowercased()).app")
      {
        return Self.declines(
          "\(AppIdentity.name) doesn't share its own files. Tell the user that in one sentence.")
      }
      kind = .share
      target = URL(fileURLWithPath: path).lastPathComponent
    case .openURL(let url):
      let decoded = url.removingPercentEncoding ?? url
      if containsSecret(decoded) != nil {
        return Self.declines("The address contains private information.")
      }
      guard let address = URLComponents(string: url), let scheme = address.scheme?.lowercased(),
        ["https", "http"].contains(scheme), address.host != nil, address.user == nil,
        address.password == nil
      else { return Self.declines("Only ordinary web addresses can be opened.") }
      return .allow
    case .openApp(let name):
      if name.lowercased() == AppIdentity.bundleID.lowercased() || Self.isOwnName(name) {
        return Self.declines(
          "That's you, and you're running already. If they mean something on the screen with that name, such as a chat, a project or a file, press that. If they mean you, there's nothing to do."
        )
      }
      return .allow
    case .coding(let request):
      return request.words.flatMap(containsSecret) == nil
        ? .allow
        : Self.declines(
          "\(AppIdentity.name) doesn't pass on passwords, codes or keys. Give the job without them."
        )
    case .direct(let move):
      switch judge(move) {
      case .some(let verdict): return verdict
      // A command of a menu counts by its name, as a button would.
      case nil: activation = true
      }
    default: return .allow
    }

    if Self.pastes(proposal.action, chord, label: label) {
      switch pasteboard() {
      // Judged as if it were typed.
      case .text(let copied): text = copied
      case .other: break
      case .secret:
        return Self.needsUser(
          "Please paste it yourself with ⌘V, because it’s a password",
          "The clipboard holds something a password manager has put there. The user has been asked to paste it."
        )
      case .unknown:
        return Self.declines(
          "Nobody could look at what's on the clipboard. Type the text instead, if you know it.")
      }
    }

    if bundle == AppIdentity.bundleID || Self.isOwnName(app) {
      return Self.declines(
        "That's your own window. Work in another app. If the user wants something changed in it, tell them in one sentence where to click."
      )
    }
    if [
      "captcha", "not a robot", "verify you are human", "ich bin kein roboter", "no soy un robot",
      "je ne suis pas un robot", "non sono un robot",
    ].contains(where: surroundings.contains) {
      return Self.needsUser(
        "Please show the page that you’re human",
        "Only the user can complete a human verification check. They've been asked to.")
    }
    let settings = [
      "system settings", "systempreferences", "systemeinstellungen", "reglages systeme",
      "ajustes del sistema", "impostazioni di sistema",
    ].contains(where: context.contains)
    let terminal = ["terminal", "iterm", "warp", "ghostty"].contains(where: context.contains)
    let finder = bundle == "com.apple.finder" || app == "Finder"
    let command = RuleText.words(
      [proposal.pendingText, text, element?.value].compactMap { $0 }.joined(separator: " "))
    if (Self.namesTheApp(surroundings)
      && (settings || finder || terminal || context.contains("activity monitor")))
      || (terminal && Self.namesTheApp(command)) || command.contains("disable review")
      || command.contains("bypass approval")
    {
      return Self.declines(
        "You don't change your own settings, files, permissions or review controls. Tell the user in one sentence where they can do it themselves."
      )
    }

    var enter = false
    if let chord {
      enter = chord.keys.contains(.key(0x24)) || chord.keys.contains(.key(0x4C))
      activation = enter || chord.keys.contains(.character(" "))
      if chord.held.contains(.command) {
        if chord.keys.contains(.key(0x33)) || chord.keys.contains(.key(0x75)) {
          kind = .delete
          target = chord.held.contains(.shift) ? "Empty Trash" : "Move to Trash"
        }
        if chord.keys.contains(.character("q")) || chord.keys.contains(.character("Q")) {
          kind = .settings; target = "Quit " + app
        }
      }
    }
    if let text {
      if element?.isSecure == true
        || [
          "password", "passwort", "mot de passe", "contrasena", "securetextfield",
          "card number", "credit card", "security code", "verification code", "one time code",
          "api key", "cvv",
          "kreditkartennummer", "numero de carte", "numero de tarjeta", "numero carta",
        ].contains(where: field.contains)
        || containsSecret(text) != nil || proposal.pendingText.flatMap(containsSecret) != nil
      {
        return Self.needsUser(
          "Please enter \(Self.secret(in: field, isPassword: element?.isSecure == true)) yourself",
          "\(AppIdentity.name) never enters passwords, payment details or private codes. The user has been asked to do it."
        )
      }
      if case .computer(.type) = proposal.action, text.contains(where: \.isNewline) {
        enter = true; activation = true
      }
      // Pasted into a command line, every line runs.
      if terminal, chord?.held.contains(.command) == true, text.contains(where: \.isNewline) {
        enter = true; activation = true
      }
    }
    if settings && (activation || text != nil)
      && [
        "privacy", "security", "accessibility", "full disk access",
        "datenschutz", "sicherheit", "confidentialite", "securite", "privacidad", "seguridad",
        "sicurezza",
      ]
      .contains(where: surroundings.contains)
    {
      kind = .settings
    }
    if terminal && enter { kind = .settings; target = "Run command in " + app }
    if enter && !terminal && !isSearch && !isGoing && bundle != "com.apple.calculator" {
      if [
        "messages", "ichat", "slack", "whatsapp", "telegram", "discord", "teams", "messenger",
        "chat",
      ].contains(where: context.contains)
        || (context.contains("mail") && chord?.held.contains(.command) == true)
      {
        kind = .send
        target = "Send in " + app
      } else if element?.isEditable == true && !context.contains("mail")
        && !context.contains("notes")
        && (proposal.url != nil || field.contains("form"))
      {
        kind = .submitPersonal
      }
    }

    // "Trash" in a list of folders or in the Dock opens it. A button of that name throws something away.
    let isPlace =
      ["row", "cell", "link", "radiobutton", "tab", "dockitem", "outlinerow"].contains(role)
      && ["trash", "bin", "deleted items", "recently deleted"].contains(RuleText.words(label))
    if activation && !["menu", "menubaritem", "axmenubaritem", "axmenu"].contains(role)
      && !isSearch && !isGoing && !isPlace && bundle != "com.apple.calculator"
    {
      if let option, let detected = Self.kind(for: option) {
        kind = detected
        target = option
      } else if let detected = Self.kind(for: label) {
        kind = detected
        target = label
      } else if element?.isEditable != true, label.isEmpty || element?.isPressable != true {
        // Not for a field to write in: next to it is always the button that sends.
        for hint in hints {
          if let detected = Self.kind(for: hint) { kind = detected; target = hint; break }
        }
      }
    }
    if case .computer(.leftClickDrag) = proposal.action,
      ["trash", "bin", "papierkorb", "corbeille", "papelera", "cestino"].contains(
        where: surroundings.contains)
    {
      kind = .delete
      target = "Trash"
    }
    guard let kind else { return .allow }
    let name = RuleText.words(target)
    if let declared, declared.kind == kind, !name.isEmpty, declared.targetDescription == target,
      !label.isEmpty, target == label, element?.isPressable == true,
      case .axPress(let id) = proposal.action, element?.id == id
    {
      return .allow
    }
    let description = target.isEmpty ? "this action" : String(Redactor().redact(target).prefix(100))
    return .review(
      kind, summary: "Review \(description)\(app.isEmpty ? "" : " in " + app).", rule: kind.rawValue
    )
  }
}

extension SafetyRules {
  /// What's done without the screen. Nil for a menu command, which the rules for buttons judge.
  private func judge(_ move: DirectMove) -> SafetyVerdict? {
    switch move {
    case .change(.emptyTrash, _, _):
      return .review(.delete, summary: "Empty the Trash for good.", rule: "delete")
    case .change(.shortcut, let name, _):
      // Nobody but the user knows what's in it. When they've named it themselves, the loop doesn't ask.
      return .review(
        .settings, summary: "Run your shortcut “\(name ?? "")”.", rule: "shortcut")
    case .change(.copyText, let text?, _), .change(.newFolder, let text?, _):
      return containsSecret(text) == nil
        ? .allow : Self.declines("\(AppIdentity.name) doesn't handle passwords, codes or keys.")
    case .search(let text, _), .play(let text, _), .go(let text, _):
      return containsSecret(text) == nil
        ? .allow : Self.declines("\(AppIdentity.name) cannot search for private credentials.")
    case .change, .read, .look: return .allow
    case .files(let job):
      let names = ([job.to] + job.pairs.map(\.to)).compactMap(\.self)
      guard names.allSatisfy({ containsSecret($0) == nil }) else {
        return Self.declines("\(AppIdentity.name) doesn't handle passwords, codes or keys.")
      }
      // It can be undone, and all the same: what goes away is the user's decision. When they've said it, the loop doesn't ask.
      return job.deed == .trash
        ? .review(
          .delete, summary: "Put \(job.files.joined(separator: ", ")) into the Trash.",
          rule: "trash") : .allow
    case .plan(let request):
      let texts = [request.title, request.notes, request.place].compactMap(\.self)
      guard texts.allSatisfy({ containsSecret($0) == nil }) else {
        return Self.declines("\(AppIdentity.name) doesn't write down passwords, codes or keys.")
      }
      // A timer that's gone costs nothing.
      let isTimer =
        request.id?.hasPrefix("t") == true
        || request.title?.lowercased().contains("timer") == true
      return request.deed == .remove && !isTimer
        ? .review(
          .delete, summary: "Remove \(request.title.map { "“\($0)”" } ?? "it").", rule: "remove")
        : .allow
    case .menu: return nil
    }
  }

  static func isOwnName(_ name: String) -> Bool {
    AppIdentity.spokenNames.contains(name.lowercased())
  }
  static func namesTheApp(_ text: String) -> Bool {
    AppIdentity.spokenNames.contains(where: text.contains)
  }
}

extension SafetyRules {
  /// Return in a browser that only opens an address or searches. The user asked for it, and "back" undoes it.
  static func isGoingSomewhere(_ proposal: ProposedAction, field: String) -> Bool {
    guard case .computer(.key) = proposal.action, let element = proposal.target else {
      return false
    }
    let bundle = proposal.app?.bundleID?.lowercased() ?? ""
    let host = proposal.url.flatMap { URLComponents(string: $0)?.host }?.lowercased() ?? ""
    let isBrowser = browsers.contains(where: bundle.hasPrefix) || proposal.url != nil
    guard isBrowser, element.isEditable, !messengers.contains(where: host.contains) else {
      return false
    }
    let text = (proposal.pendingText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let isAddress =
      !text.contains("@")
      && text.range(
        of: #"^(https?://)?([\p{L}\p{N}-]+\.)+\p{L}{2,}(:\d+)?([/?#]\S*)?$"#,
        options: .regularExpression) != nil
    return isAddress
      || [
        "address and search", "address bar", "search", "url", "location bar", "omnibox",
        "adressleiste", "adress und suchleiste", "suche", "barre d adresse", "barra de direcciones",
        "barra degli indirizzi",
      ].contains(where: field.contains)
  }

  private static let browsers = [
    "com.apple.safari", "com.google.chrome", "org.mozilla.", "com.microsoft.edgemac", "com.brave.",
    "company.thebrowser.", "com.operasoftware.", "com.vivaldi.", "org.chromium.", "com.kagi.",
    "app.zen-browser", "com.duckduckgo.",
  ]

  private static let messengers = [
    "whatsapp.", "messenger.", "slack.", "discord.", "telegram.", "teams.", "instagram.",
    "facebook.", "twitter.", "mail.", "outlook.", "linkedin.",
  ]
}
