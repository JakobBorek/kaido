import WingsuitCore

/// Every limit of the loop in one place. All of them are upper bounds on waiting for an event, never
/// a pause for its own sake: the watcher and the user decide when things go on.
struct LoopTuning: Sendable {
  /// How long the user must leave the mouse and keyboard alone before a task goes on (§2.14). A click isn't a
  /// stop: that's what "stop", Esc twice and the hard stop are for (D-087).
  var quietAfterTakeover = Duration.milliseconds(500)
  /// How long a task holds still for somebody who's talking, at most.
  var longestSentence = Duration.seconds(15)
  /// Waiting for the user's hands is only worth a word when it takes longer than this.
  var handsNotice = Duration.milliseconds(900)

  /// Before the first picture of a task the screen is usually still already.
  var firstSettle = Duration.milliseconds(250)
  var settle = Duration.seconds(3)
  /// A page that's visibly loading gets this much longer, because a turn spent looking at a spinner
  /// costs more.
  var loading = Duration.milliseconds(2500)
  /// So long after an order for software what's said can still belong to it.
  var orderPause = Duration.seconds(12)
  /// Whoever goes on within this time after a sentence had only paused.
  var thinkingPause = Duration.seconds(6)
  var typedOrderPause = Duration.seconds(90)
  /// An instant command's window gets this long to appear in the first picture.
  var instantResult = Duration.milliseconds(500)

  /// A dropped batch gives its reply this long to end by itself. A complete reply keeps the model's
  /// reasoning; one that's cut off loses it.
  var drain = Duration.milliseconds(300)
  /// After the task is done the reply only matters for its token count.
  var usageDrain = Duration.seconds(5)

  var targetLookup = Duration.milliseconds(150)
  var snapshot = Duration.milliseconds(400)
  /// Takes about 50 ms. Generous, because the safety rules know nothing about such a button without it.
  var textRecognition = Duration.milliseconds(1000)
  var examples = Duration.milliseconds(60)
  /// Reading all menus of an app takes half a second the first time. Asking the model again takes longer.
  var hiddenCommand = Duration.milliseconds(900)
  /// Which windows are on other desktops. Useful, but nothing the user should wait for.
  var elsewhere = Duration.milliseconds(150)
  /// For the user's earlier tasks. They're looked up while the screen is being prepared, which takes about as long anyway.
  var memory = Duration.milliseconds(250)
  /// How much longer than its nominal time a glide may take when the main thread is busy.
  var glideSlack = Duration.milliseconds(250)
  /// How long `stop` waits for something that ignores being cancelled.
  var stop = Duration.seconds(2)

  /// Windows may appear this long after an action without counting as a surprise.
  var ownEffect = Duration.milliseconds(900)

  /// The user's own mouse has long been asked by the time a request goes out.
  var pointing = Duration.milliseconds(300)
  /// After that it says that the model hasn't answered yet.
  var slowAnswer = Duration.seconds(4)
  /// When a connection broke off although there's internet, it's tried again by itself, a few times.
  var reconnect = Duration.seconds(6)
  var reconnects = 3
  /// Until a window nobody sees shows what a press in it has done.
  var behind = Duration.milliseconds(350)

  var elementTokens = 1500
  var keyframes = 3
  var injectionConfidence = 0.7
  /// Turns before the user is asked whether to keep going.
  var turnsBeforeAsking = 120
  var emptyReplies = 2
  var brokenReplies = 3
  var reviewsPerTarget = 2
  /// How long a finished task stays in the list.
  var keepFinished = Duration.seconds(30)
  /// How long the screen is still watched after the last task or word. Starting again takes a fraction of a
  /// second, while watching a moving screen costs a third of a processor core.
  var screenRest = Duration.seconds(10)
  var budgetInterval = Duration.seconds(60)
  /// An approval that isn't used soon is void: the screen has moved on.
  var approval = Duration.seconds(60)

  /// How long to wait for an action's effect. The watcher answers as soon as it's clear.
  func verdict(for effect: ExpectedEffect.Kind) -> Duration {
    switch effect {
    case .nothing: .milliseconds(60)
    case .nearTarget, .textEntry, .scroll, .anything: .milliseconds(400)
    case .menu: .milliseconds(600)
    case .newContent: .milliseconds(1500)
    case .appSwitch: .seconds(2)
    }
  }
}
