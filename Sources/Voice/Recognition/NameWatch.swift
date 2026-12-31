import Foundation
import Synchronization
import WingsuitCore

/// Waits for "Hey Kaido" while the app isn't listening otherwise. It keeps the last few seconds of sound in memory, looks at the
/// beginning of what somebody says, and forgets it. When the name comes, the sentence goes on in the app from its first word.
final class NameWatch: Sendable {
  private struct State {
    var kept: [AudioChunk] = []
    /// Where the sound goes once the app listens itself.
    var sink: AsyncStream<AudioChunk>.Continuation?
    /// When the shortcut was pressed. Sound from before that may still be on its way.
    var pressed: MonotonicTime?
    var isCalled = false
  }

  /// The recognizer reads this much of somebody's first words, twice at most.
  private static let looks = [0.95, 1.7]
  private static let keeps = Duration.seconds(4)
  private let state = Mutex(State())
  private let work = Mutex<Task<Void, Never>?>(nil)

  /// `read` turns sound into text. `called` is told once.
  func start(
    _ sound: AsyncStream<AudioChunk>, read: @escaping @Sendable ([Float]) async -> String?,
    called: @escaping @Sendable () async -> Void, ended: @escaping @Sendable () async -> Void
  ) {
    let task = Task(priority: .utility) { [weak self] in
      var ear = Endpoint()
      var looked = 0
      var isDone = false
      var begun: MonotonicTime?
      for await chunk in sound {
        guard !Task.isCancelled, let self else { return }
        guard self.keep(chunk) else { continue }
        for frame in chunk.frames(of: 320) { ear.feed(frame) }
        guard let started = ear.started, let last = ear.lastVoice else { continue }
        if begun != started {
          (begun, looked, isDone) = (started, 0, false)
          self.state.withLock { $0.isCalled = false }
        }
        let isPause = chunk.end - last > .milliseconds(280)
        let length = (chunk.end - started).milliseconds / 1000
        if !isDone, looked < Self.looks.count,
          length >= Self.looks[looked] || isPause && length > 0.5
        {
          looked += 1
          if isPause { isDone = true }
          if let text = await read(self.samples(since: started + .milliseconds(-250))),
            WakePhrase.opens(text)
          {
            isDone = true
            self.keepSentence(since: started + .milliseconds(-250))
            await called()
          }
        }
        // The next sentence is a new chance.
        if isPause { ear.rest() }
      }
      guard !Task.isCancelled else { return }
      await ended()
    }
    work.withLock { $0 = task }
  }

  /// Everything since the shortcut was pressed, and after a call the sentence it came with. What was said before the shortcut was for
  /// somebody else.
  func handOver(since pressed: MonotonicTime? = nil) -> AsyncStream<AudioChunk> {
    let (stream, sink) = AsyncStream<AudioChunk>.makeStream(bufferingPolicy: .bufferingOldest(2048))
    state.withLock { state in
      if state.isCalled {
        for chunk in state.kept { sink.yield(chunk) }
      } else if let pressed {
        for chunk in state.kept where chunk.startedAt >= pressed { sink.yield(chunk) }
      }
      state.pressed = state.isCalled ? nil : pressed
      state.kept = []
      state.sink = sink
    }
    return stream
  }

  func stop() {
    work.withLock { $0?.cancel() }
    state.withLock { state in
      state.kept = []
      state.sink?.finish()
    }
  }

  /// False once the app has taken over: then it only passes on.
  private func keep(_ chunk: AudioChunk) -> Bool {
    state.withLock { state in
      if let sink = state.sink {
        if let pressed = state.pressed, chunk.startedAt < pressed { return false }
        sink.yield(chunk)
        return false
      }
      state.kept.append(chunk)
      while let first = state.kept.first, chunk.end - first.startedAt > Self.keeps {
        state.kept.removeFirst()
      }
      return true
    }
  }

  private func keepSentence(since time: MonotonicTime) {
    state.withLock { state in
      state.isCalled = true
      state.kept.removeAll { $0.end < time }
    }
  }

  private func samples(since time: MonotonicTime) -> [Float] {
    state.withLock { state in state.kept.filter { $0.end > time }.flatMap(\.samples) }
  }
}
