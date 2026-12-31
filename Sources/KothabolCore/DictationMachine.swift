/// What dictation is doing and what happens next: a pure state machine, without clocks, audio or windows. The app
/// gives it events and carries out the actions it returns, in order.
///
/// One shortcut does both: held while speaking it is hold-to-talk, a short tap keeps listening until the next press.
public struct DictationMachine: Equatable, Sendable {
  public enum State: Equatable, Sendable {
    case idle
    /// `since`: when the key went down. `held`: it still is. `live`: sound is arriving.
    case listening(since: Double, held: Bool, live: Bool)
    /// The microphone is off, the last words are being recognized. `next`: the key was pressed for another one.
    case finishing(next: Next?)
  }

  public struct Next: Equatable, Sendable {
    public var since: Double
    public var held: Bool
  }

  public enum Event: Equatable, Sendable {
    case pressed(at: Double)
    case released(at: Double)
    /// A key together with the held shortcut: it was an ordinary combination such as Command-C.
    case otherKey(at: Double)
    case escape
    case audioArrives
    case audioFailed
    /// The longest dictation is reached.
    case limit
    /// The text is where it belongs, or its problem has been shown.
    case done
  }

  public enum Action: Equatable, Sendable {
    /// Remember the field that has the focus and switch the microphone on.
    case start
    /// Show that it listens: only once sound really arrives.
    case showListening
    /// Microphone off, recognize the rest, insert.
    case finish
    /// Microphone off, forget everything.
    case cancel
    case showMicrophoneProblem
  }

  /// A shorter press is a tap.
  public static let tap = 0.35
  /// After this much of a held shortcut another key is no longer taken for a combination with it.
  public static let combination = 1.0

  public private(set) var state = State.idle

  public init() {}

  public mutating func handle(_ event: Event) -> [Action] {
    switch (state, event) {
    case (.idle, .pressed(let now)):
      state = .listening(since: now, held: true, live: false)
      return [.start]

    case (.listening(let since, let held, false), .audioArrives):
      state = .listening(since: since, held: held, live: true)
      return [.showListening]

    case (.listening(let since, true, let live), .released(let now)):
      if now - since < Self.tap {
        state = .listening(since: since, held: false, live: live)
        return []
      }
      state = .finishing(next: nil)
      return [.finish]

    // the press that ends a locked dictation; its release means nothing
    case (.listening(_, false, _), .pressed), (.listening, .limit):
      state = .finishing(next: nil)
      return [.finish]

    case (.listening(let since, true, _), .otherKey(let now)) where now - since < Self.combination:
      state = .idle
      return [.cancel]

    case (.listening, .escape):
      state = .idle
      return [.cancel]

    case (.listening, .audioFailed):
      state = .idle
      return [.cancel, .showMicrophoneProblem]

    // quick repeated use: the next dictation starts as soon as this one is in place
    case (.finishing(nil), .pressed(let now)):
      state = .finishing(next: Next(since: now, held: true))
      return []
    case (.finishing(let next?), .released(let now)) where next.held:
      // a tap waits for its turn; a hold that is over already has nothing to record any more
      state = .finishing(next: now - next.since < Self.tap ? Next(since: next.since, held: false) : nil)
      return []
    case (.finishing(.some), .pressed), (.finishing(.some), .otherKey), (.finishing(.some), .escape):
      state = .finishing(next: nil)
      return []

    case (.finishing(let next), .done):
      guard let next else {
        state = .idle
        return []
      }
      state = .listening(since: next.since, held: next.held, live: false)
      return [.start]

    default:
      return []
    }
  }
}
