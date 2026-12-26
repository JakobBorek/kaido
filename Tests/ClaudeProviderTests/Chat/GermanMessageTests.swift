import Testing

@testable import ClaudeProvider

/// "Schreib ihr, dass ich mich verspäte" is "Ich verspäte mich." No model is needed for that, only the rules of German.
@Suite struct GermanMessageTests {
  @Test(arguments: [
    ("Schreib Leyla, dass ich mich verlaufen habe", "Ich habe mich verlaufen"),
    ("Sag ihr, dass ich mich gleich hinlege", "Ich lege mich gleich hin"),
    ("Schreib Leyla, dass ich sie vermisse", "Ich vermisse dich"),
    ("Sag ihr, dass ich den Flug umbuche", "Ich buche den Flug um"),
    ("Schreib ihr, dass ich mich bedanke", "Ich bedanke mich"),
    ("Sag Leyla, dass der Strom ausgefallen ist", "Der Strom ist ausgefallen"),
    ("Schreib ihr, dass ich das Fahrrad repariert habe", "Ich habe das Fahrrad repariert"),
    ("Frag sie, ob sie mir beim Tragen hilft", "Hilfst du mir beim Tragen"),
    ("Frag Leyla, ob sie mir beim Tragen hilft", "Hilfst du mir beim Tragen"),
    ("Frag Leyla, ob sie gern schwimmt", "Schwimmst du gern"),
    ("Frag Leyla, ob sie den Film schon gesehen hat", "Hast du den Film schon gesehen"),
    ("Frag Leyla, wann sie aufsteht", "Wann stehst du auf"),
    ("Frag Leyla, warum sie so traurig ist", "Warum bist du so traurig"),
    ("Frag Leyla, ob sie mir zwanzig Euro leihen kann", "Kannst du mir zwanzig Euro leihen"),
    ("Sag ihr, sie soll die Heizung runterdrehen", "Dreh die Heizung runter"),
    ("Sag Leyla, sie soll den Wecker stellen", "Stell den Wecker"),
    ("Sag ihr, sie soll langsam machen", "Mach langsam"),
    ("Schreib ihr, dass wir umgezogen sind", "Wir sind umgezogen"),
    ("Sag Leyla, dass ich sie morgen besuche", "Ich besuche dich morgen"),
    (
      "Schreib ihr, dass ich mich auf den Abend mit ihr freue",
      "Ich freue mich auf den Abend mit dir"
    ),
    ("Sag Leyla, dass ich keinen Kaffee trinke", "Ich trinke keinen Kaffee"),
    ("Schreib ihr, dass ich ihren Kuchen probiert habe", "Ich habe deinen Kuchen probiert"),
    ("Schreib Leyla, dass die Katze weggelaufen ist", "Die Katze ist weggelaufen"),
    ("Frag Leyla, ob sie sich erinnert", "Erinnerst du dich"),
    (
      "Schreib ihr dass ich um neun losfahre und die Getränke mitbringe",
      "Ich fahre um neun los und bringe die Getränke mit"
    ),
    ("Sag Leyla, dass ihr Hund bei mir ist", "Dein Hund ist bei mir"),
    ("Frag Leyla, wie ihr Tag war", "Wie war dein Tag"),
    ("Schreib ihr, sie braucht nichts mitzubringen", "Du brauchst nichts mitzubringen"),
    ("Schreib Leyla, dass ich gerade koche", "Ich koche gerade"),
    (
      "Sag Tom Bescheid, dass wir uns erst um halb neun treffen können",
      "Wir können uns erst um halb neun treffen"
    ),
    ("Schreib meiner Mutter, dass wir gut angekommen sind", "Wir sind gut angekommen"),
    ("Sag Tom und Anna, dass wir später kommen", "Wir kommen später"),
    ("Schreib Leyla, dass ich Brot und Milch mitbringe", "Ich bringe Brot und Milch mit"),
    (
      "Schreib ihm, dass das Auto nicht anspringt und ich den Bus nehme",
      "Das Auto springt nicht an und ich nehme den Bus"
    ),
    ("Sag Leyla, dass morgen die Handwerker kommen", "Morgen kommen die Handwerker"),
    ("Sag Leyla, dass am Montag keine Schule ist", "Am Montag ist keine Schule"),
    ("Schreib Leyla, dass mir kalt ist", "Mir ist kalt"),
    ("Schreib Tom, dass ich nicht weiß, wann ich komme", "Ich weiß nicht, wann ich komme"),
    (
      "Sag Leyla, dass ich heute länger arbeite, weil der Chef krank ist",
      "Ich arbeite heute länger, weil der Chef krank ist"
    ),
    ("Frag Tom, ob er Lust hat, ins Kino zu gehen", "Hast du Lust, ins Kino zu gehen"),
    ("Frag Leyla, ob alles gut ist", "Ist alles gut"),
    ("Frag Leyla, was sie heute noch macht", "Was machst du heute noch"),
    ("Frag Leyla, wer morgen kommt", "Wer kommt morgen"),
    ("Frag Tom, welche Schuhgröße er hat", "Welche Schuhgröße hast du"),
    ("Frag Leyla, wie viele Leute kommen", "Wie viele Leute kommen"),
    ("Frag sie mal, ob ihr das Kleid gefällt", "Gefällt dir das Kleid"),
    ("Frag Leyla, ob ihr das Kleid gefällt", "Gefällt dir das Kleid"),
    ("Frag Tom, ob ihm das Essen geschmeckt hat", "Hat dir das Essen geschmeckt"),
    ("Sag Leyla, dass mir ihr Kleid gefällt", "Mir gefällt dein Kleid"),
    ("Sag Leyla, dass ich ihr Blumen mitbringe", "Ich bringe dir Blumen mit"),
    ("Sag Leyla, dass ich ihr Auto repariert habe", "Ich habe dein Auto repariert"),
    ("Sag Leyla, dass ich ihr Bescheid gebe", "Ich gebe dir Bescheid"),
    ("Sag Leyla, dass sie die Beste ist", "Du bist die Beste"),
    ("Sag Tom, dass er sein Handy vergessen hat", "Du hast dein Handy vergessen"),
    ("Sag Leyla, dass sie nicht auf mich warten muss", "Du musst nicht auf mich warten"),
    ("Schreib Tom, dass ich ihm das Geld morgen gebe", "Ich gebe dir das Geld morgen"),
    ("Sag ihr, dass Tom sie lieb hat", "Tom hat dich lieb"),
    ("Schreib Leyla, ich liebe sie", "Ich liebe dich"),
    (
      "Sag Leyla, dass wir morgen um acht Uhr losfahren müssen",
      "Wir müssen morgen um acht Uhr losfahren"
    ),
    ("Sag Leyla, dass der Film um 20 Uhr 15 anfängt", "Der Film fängt um 20 Uhr 15 an"),
    ("Sag Tom, dass er mich anrufen soll", "Ruf mich an"),
    ("Sag Tom, er soll sich keine Sorgen machen", "Mach dir keine Sorgen"),
    ("Sag Tom, er soll das Fenster nicht offen lassen", "Lass das Fenster nicht offen"),
    ("Sag Leyla, sie soll mir ihre Adresse schicken", "Schick mir deine Adresse"),
    ("Antworte Tom, dass Freitag passt", "Freitag passt"),
    ("Antworte David, dass Freitag in Ordnung ist", "Freitag ist in Ordnung"),
    ("Schreib Leyla, dass wir Freitag kommen", "Wir kommen Freitag"),
    ("Schreib Leyla, dass ich gestern zu müde war", "Ich war gestern zu müde"),
    ("Schreib Leyla, dass ich mich riesig gefreut hab", "Ich hab mich riesig gefreut"),
    (
      "Schreib Leyla, dass ich grad im Meeting bin und später zurückrufe",
      "Ich bin grad im Meeting und rufe später zurück"
    ),
    ("Sag Leyla, dass Mama angerufen hat", "Mama hat angerufen"),
    ("Sag ihm, dass seine Schwester da war", "Deine Schwester war da"),
    ("Frag Leyla, ob sie was braucht", "Brauchst du was"),
    ("Frag Leyla, ob sie mit ihrem Bruder kommt", "Kommst du mit deinem Bruder"),
    ("Frag Leyla, ob das ihr Ernst ist", "Ist das dein Ernst"),
    (
      "Schreib Leyla, dass ich sie abhole, sobald ich fertig bin",
      "Ich hole dich ab, sobald ich fertig bin"
    ),
    (
      "Schreib Leyla, dass ich sie abhole, wenn sie fertig ist",
      "Ich hole dich ab, wenn du fertig bist"
    ),
    ("Schreib Leyla alles Gute zum Geburtstag", "Alles Gute zum Geburtstag"),
    ("Schreib Leyla, dass ich mich verspäte, und schick es ab", "Ich verspäte mich"),
    ("hey schreib leyla dass ich mich verspäte", "Ich verspäte mich"),
    ("Schreib Leyla, dass ich mich um zehn Minuten verspäte.", "Ich verspäte mich um zehn Minuten"),
    ("Schreib Leyla auf WhatsApp, dass ich gleich da bin", "Ich bin gleich da"),
    ("Sag Leyla, dass ich müde und hungrig bin", "Ich bin müde und hungrig"),
    ("Sag Leyla, dass sie sich nicht beeilen muss", "Du musst dich nicht beeilen"),
    ("Sag Leyla, dass sie sich was wünschen darf", "Du darfst dir was wünschen"),
    ("Schreib Leyla, dass ich das nicht glaube", "Ich glaube das nicht"),
    ("Schreib Leyla, dass ich nicht weiß, ob das klappt", "Ich weiß nicht, ob das klappt"),
    ("Sag Leyla, dass ich mir Sorgen mache", "Ich mache mir Sorgen"),
    ("Frag Leyla, ob wir heute telefonieren", "Telefonieren wir heute"),
    ("Frag Leyla, ob der Hund schon draußen war", "War der Hund schon draußen"),
    ("Frag Tom, wie lange er noch braucht", "Wie lange brauchst du noch"),
    ("Frag Tom, mit wem er kommt", "Mit wem kommst du"),
    ("Frag Tom, um wie viel Uhr er kommt", "Um wie viel Uhr kommst du"),
    ("Sag Tom, dass ich ihn um acht abhole", "Ich hole dich um acht ab"),
    ("Sag Tom, dass ich ihm beim Umzug helfe", "Ich helfe dir beim Umzug"),
    ("Schreib Tom, dass es heute nichts wird", "Es wird heute nichts"),
    ("Schreib Tom, dass das klappt", "Das klappt"),
    ("Schreib Tom, dass ich einkaufen gehe", "Ich gehe einkaufen"),
    (
      "Schreib Tom, dass ich ihn anrufe, wenn ich zu Hause bin",
      "Ich rufe dich an, wenn ich zu Hause bin"
    ),
    ("Sag Leyla, dass ihre Tasche noch bei uns liegt", "Deine Tasche liegt noch bei uns"),
    ("Sag Leyla, dass ich stolz auf sie bin", "Ich bin stolz auf dich"),
    ("Sag Leyla, dass die Schlüssel auf dem Tisch liegen", "Die Schlüssel liegen auf dem Tisch"),
    ("Sag Leyla, dass unser Flug gestrichen wurde", "Unser Flug wurde gestrichen"),
    ("Öffne WhatsApp und schreib Leyla, dass ich später komme", "Ich komme später"),
    (
      "Sag Leyla, dass die Kinder schlafen und ich gleich losfahre",
      "Die Kinder schlafen und ich fahre gleich los"
    ),
    ("Sag Leyla, dass ich hier bin und auf sie warte", "Ich bin hier und warte auf dich"),
    (
      "Schreib Leyla, dass ich den Bus verpasst habe und zu spät komme",
      "Ich habe den Bus verpasst und komme zu spät"
    ),
    ("Schreib Tom, dass ich morgen leider doch nicht kann", "Ich kann morgen leider doch nicht"),
    ("Schreib Tom, dass ich um 7 da bin", "Ich bin um 7 da"),
    ("Schreib Tom, ich bin in 5 Minuten da", "Ich bin in 5 Minuten da"),
    ("Schreib Tom, dass er recht hatte", "Du hattest recht"),
    ("Schreib Tom, dass er mir fehlt", "Du fehlst mir"),
    ("Schreib Tom, dass er gewonnen hat", "Du hast gewonnen"),
    ("Frag Tom, ob er noch wach ist", "Bist du noch wach"),
    ("Frag Tom, ob er weiß, wo mein Schlüssel ist", "Weißt du, wo mein Schlüssel ist"),
    ("Frag Tom, was los ist", "Was ist los"),
    ("Frag Tom, wie es ihm geht", "Wie geht es dir"),
    ("Frag Tom, wie das Spiel ausgegangen ist", "Wie ist das Spiel ausgegangen"),
    ("Sag Tom, er soll Milch und Eier kaufen", "Kauf Milch und Eier"),
    ("Sag Tom, er soll sich bei Anna entschuldigen", "Entschuldige dich bei Anna"),
    ("Sag Tom, er soll endlich aufstehen", "Steh endlich auf"),
    ("Sag Tom, er soll sein Zimmer aufräumen", "Räum dein Zimmer auf"),
    ("Sag Tom, er soll die Tür öffnen", "Öffne die Tür"),
    ("Sag der Kundin, dass die Lieferung unterwegs ist", "Die Lieferung ist unterwegs"),
    ("Sag Leyla, dass ich das übernehme", "Ich übernehme das"),
    ("Sag Leyla, dass ich mich umgezogen habe", "Ich habe mich umgezogen"),
    ("Sag Leyla, dass ich ihr antworte, sobald ich kann", "Ich antworte dir, sobald ich kann"),
    ("Sag Leyla, dass der Kuchen im Ofen ist", "Der Kuchen ist im Ofen"),
    ("Sag Leyla, dass ich sie umarme", "Ich umarme dich"),
    ("Sag Leyla, dass ich das wiederhole", "Ich wiederhole das"),
  ])
  func saysItToThem(_ wish: String, _ message: String) {
    let said = GermanMessage.text(for: wish)
    #expect(said == message + "." || said == message + "?", "\(said ?? "nothing")")
  }

  /// Whom "sie" means, or where the message ends, isn't certain: then the model's own words stay.
  @Test(arguments: [
    "Sag Tom und Anna, dass wir sie abholen",
    "Sag Leyla, dass ich ihr Buch mitbringe",
    "Schreib Leyla, dass Tom krank ist und er nicht kommt",
    "Sag Leyla, dass die Karten da sind und ich sie mitbringe",
    "Schreib mir auf, dass ich Milch kaufen muss",
    "Sag mir, ob es regnet",
    "Sag Leyla, dass ich ihn mag",
    "Schreib Leyla, dass ich komme, und öffne dann Safari",
    "Schreib Leyla, dass ich komme und mach das Licht aus",
    "tell Leyla I'm running late", "Schreib Leyla", "öffne Safari", "Und Tom dasselbe", "",
  ])
  func leavesTheRestToTheModel(_ wish: String) {
    #expect(GermanMessage.text(for: wish) == nil)
  }
}
