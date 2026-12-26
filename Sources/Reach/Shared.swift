import Synchronization
import WingsuitCore

/// A value that's read and changed from anywhere.
final class Shared<Value: Sendable>: Sendable {
  private let state: Mutex<Value>
  init(_ value: Value) { state = Mutex(value) }

  var value: Value {
    get { state.withLock { $0 } }
    set { state.withLock { $0 = newValue } }
  }

  func update(_ change: (inout Value) -> Void) { state.withLock { change(&$0) } }
}

/// What's told to the user, in the language they've asked in.
func say(_ english: String, _ german: String) -> String { Tongue.said(english, german) }
