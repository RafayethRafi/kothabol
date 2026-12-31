import Testing

@testable import KothabolCore

@Suite struct DictationMachineTests {
  private func replay(_ events: [DictationMachine.Event]) -> (DictationMachine, [DictationMachine.Action]) {
    var machine = DictationMachine()
    let actions = events.flatMap { machine.handle($0) }
    return (machine, actions)
  }

  @Test func holdToTalk() {
    let (machine, actions) = replay([.pressed(at: 0), .audioArrives, .released(at: 3), .done])
    #expect(actions == [.start, .showListening, .finish])
    #expect(machine.state == .idle)
  }

  @Test func tapLocksUntilTheNextPress() {
    let (machine, actions) = replay([.pressed(at: 0), .released(at: 0.2), .audioArrives, .pressed(at: 9), .released(at: 9.1), .done])
    #expect(actions == [.start, .showListening, .finish])
    #expect(machine.state == .idle)
  }

  @Test func anOrdinaryCombinationCancelsQuietly() {
    #expect(replay([.pressed(at: 0), .otherKey(at: 0.2), .released(at: 0.3)]).1 == [.start, .cancel])
    // while speaking for longer, a key does no harm
    #expect(replay([.pressed(at: 0), .audioArrives, .otherKey(at: 2), .released(at: 3)]).1 == [.start, .showListening, .finish])
    // typing during a locked dictation neither
    #expect(replay([.pressed(at: 0), .released(at: 0.1), .otherKey(at: 0.5)]).1 == [.start])
  }

  @Test func escapeCancelsOnlyWhileListening() {
    #expect(replay([.escape]).1 == [])
    #expect(replay([.pressed(at: 0), .escape]).1 == [.start, .cancel])
    let (machine, actions) = replay([.pressed(at: 0), .escape, .released(at: 2)])
    #expect(actions == [.start, .cancel])
    #expect(machine.state == .idle)
  }

  @Test func aFailingMicrophoneIsShown() {
    #expect(replay([.pressed(at: 0), .audioFailed, .released(at: 1)]).1 == [.start, .cancel, .showMicrophoneProblem])
  }

  @Test func theLimitFinishesInsteadOfLosing() {
    #expect(replay([.pressed(at: 0), .released(at: 0.1), .limit, .limit]).1 == [.start, .finish])
  }

  @Test func quickRepetitionsWaitForTheirTurn() {
    let held = replay([.pressed(at: 0), .released(at: 1), .pressed(at: 1.1), .done])
    #expect(held.1 == [.start, .finish, .start])
    #expect(held.0.state == .listening(since: 1.1, held: true, live: false))

    let tapped = replay([.pressed(at: 0), .released(at: 1), .pressed(at: 1.1), .released(at: 1.2), .done])
    #expect(tapped.0.state == .listening(since: 1.1, held: false, live: false))

    let over = replay([.pressed(at: 0), .released(at: 1), .pressed(at: 1.1), .released(at: 2), .done])
    #expect(over.1 == [.start, .finish])
    #expect(over.0.state == .idle)
  }

  /// Whatever happens in whatever order: the microphone is never started twice or stopped twice, and it is always off
  /// when the machine is idle.
  @Test func noOrderOfEventsConfusesTheMicrophone() {
    var random = SystemRandomNumberGenerator()
    for _ in 0..<2000 {
      var machine = DictationMachine(), on = false, now = 0.0
      for _ in 0..<40 {
        now += Double.random(in: 0...0.6, using: &random)
        let events: [DictationMachine.Event] = [.pressed(at: now), .released(at: now), .otherKey(at: now), .escape, .audioArrives, .audioFailed, .limit, .done]
        for action in machine.handle(events.randomElement(using: &random)!) {
          switch action {
          case .start:
            #expect(!on)
            on = true
          case .finish, .cancel:
            #expect(on)
            on = false
          case .showListening: #expect(on)
          case .showMicrophoneProblem: #expect(!on)
          }
        }
        if case .listening = machine.state { #expect(on) } else { #expect(!on) }
      }
    }
  }
}
