import Testing

@testable import KothabolCore

@Suite struct AssemblyTests {
  private let english = Script(language: "en"), bangla = Script(language: "bn")

  @Test func sentencesFollowEachOther() {
    var text = Assembly()
    text.add("Hello there.", script: english)
    #expect(text.next(in: Surroundings(before: "Hi!"), script: english) == " Hello there.")
    text.written()
    text.add("How are you?", script: english)
    // what the other app says about the place is not asked again: it can be late
    #expect(text.next(in: Surroundings(before: "Hi!"), script: english) == " How are you?")
    text.written()
    text.end(script: english)
    #expect(text.waiting.isEmpty && text.whole == "Hello there. How are you?")
  }

  @Test func aPauseInASentenceDoesNotEndIt() {
    var text = Assembly()
    text.add("I want to...", script: english)
    #expect(text.waiting == "I want to")
    text.written()
    text.add("The answer is no...", script: english)
    #expect(text.waiting == " the answer is no")
    text.end(script: english)
    #expect(text.waiting == " the answer is no." && text.whole == "I want to the answer is no.")
  }

  @Test func whatCouldNotBeWrittenWaits() {
    var text = Assembly()
    text.add("One.", script: english)
    text.add("Two.", script: english)
    // asks only to try again
    text.add("", script: english)
    #expect(text.next(in: Surroundings(before: nil), script: english) == "One. Two.")
    text.written()
    text.add("Three.", script: english)
    text.add("Four.", script: english)
    #expect(text.waiting == " Three. Four." && text.whole == "One. Two. Three. Four.")
  }

  @Test func banglaAndCommands() {
    var text = Assembly()
    text.add("আমি যাব।.", script: bangla)
    text.add("New line.", script: bangla) { Cleanup.withSpokenCommands($0, language: "bn") }
    text.add("তুমি এসো।", script: bangla)
    #expect(text.whole == "আমি যাব।\nতুমি এসো।")
    text.add("উম", script: bangla) { Cleanup.withoutFillers($0, language: "bn") }
    #expect(text.whole == "আমি যাব।\nতুমি এসো।")
  }

  @Test func noSecondFullStopInBangla() {
    #expect(Cleanup.finished("সে এসেছে।. আমি যাব।.", script: bangla) == "সে এসেছে। আমি যাব।")
    #expect(Cleanup.finished("Version 2. Done...", script: english) == "Version 2. Done.")
  }
}
