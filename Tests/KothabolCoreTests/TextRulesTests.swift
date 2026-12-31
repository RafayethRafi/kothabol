import Testing

@testable import KothabolCore

@Suite struct JoinerTests {
  private let english = Script(language: "en"), bangla = Script(language: "bn")

  @Test(arguments: [
    // before, after, spoken, expected
    ("", "", "Hello there.", "Hello there."),
    ("Hello.", "", "How are you?", " How are you?"),
    ("Hello. ", "", "How are you?", "How are you?"),
    ("Hello.\n", "", "How are you?", "How are you?"),
    ("I think", "", "We should go.", " we should go."),
    ("I think ", "", "We should go.", "we should go."),
    ("I met ", "", "John yesterday.", "John yesterday."),
    ("and then ", "", "I left.", "I left."),
    ("we work with ", "", "NASA.", "NASA."),
    ("The ", " fox jumps.", "Quick brown.", "Quick brown"),
    ("I want ", "to go", "To stay.", "to stay "),
    ("He said (", ")", "Maybe.", "Maybe."),
    ("He said \"", "", "Maybe.", "Maybe."),
    ("He said \"yes\"", "", "And left.", " and left."),
    ("Dear Anna,\n", "", "Thank you.", "Thank you."),
    ("Topics:", "", "The budget.", " The budget."),
  ])
  func english(before: String, after: String, spoken: String, expected: String) {
    #expect(Joiner.fit(spoken, into: Surroundings(before: before, after: after), script: english) == expected)
  }

  @Test func banglaHasNoCapitalsAndItsOwnFullStop() {
    #expect(Joiner.fit("আমি ভালো আছি।", into: Surroundings(before: "তুমি কেমন আছ?"), script: bangla) == " আমি ভালো আছি।")
    #expect(Joiner.fit("আমি ভালো আছি।", into: Surroundings(before: "কথা বলি। "), script: bangla) == "আমি ভালো আছি।")
    #expect(Joiner.fit("ভালো।", into: Surroundings(before: "আমি ", after: " আছি"), script: bangla) == "ভালো।")
    #expect(Joiner.fit("ভালো।", into: Surroundings(before: "আমি ", after: "আছি"), script: bangla) == "ভালো ")
    // an English word at the start keeps its capital
    #expect(Joiner.fit("The meeting কাল।", into: Surroundings(before: "আমি "), script: bangla) == "The meeting কাল।")
  }

  @Test func nothingIsChangedInAnUnknownPlace() {
    #expect(Joiner.fit(" The end. ", into: Surroundings(before: nil), script: english) == "The end.")
  }
}

@Suite struct CleanupTests {
  @Test func anUnfinishedEndBecomesAFullStop() {
    #expect(Cleanup.finished("Okay, thanks...", script: Script(language: "en")) == "Okay, thanks.")
    #expect(Cleanup.finished("ঠিক আছে...", script: Script(language: "bn")) == "ঠিক আছে।")
    #expect(Cleanup.finished("Really?", script: Script(language: "en")) == "Really?")
    #expect(Cleanup.finished("Well... yes.", script: Script(language: "en")) == "Well... yes.")
  }

  @Test(arguments: [
    ("Um, I think so.", "I think so."),
    ("I, uh, think so.", "I, think so."),
    ("I think so, um.", "I think so."),
    ("Uh... yes.", "Yes."),
    ("Um.", ""),
    ("The umbrella and the hummus.", "The umbrella and the hummus."),
    ("I like it, you know.", "I like it, you know."),
  ])
  func fillers(spoken: String, expected: String) { #expect(Cleanup.withoutFillers(spoken, language: "en") == expected) }

  @Test func banglaWordsAreNotCutByFillers() {
    #expect(Cleanup.withoutFillers("উম, আমি যাব।", language: "bn") == "আমি যাব।")
    #expect(Cleanup.withoutFillers("হুমায়ূন আহমেদের বই।", language: "bn") == "হুমায়ূন আহমেদের বই।")
  }

  @Test func replacements() {
    let list = [
      Cleanup.Replacement(spoken: "my email", written: "me@example.org"), .init(spoken: "my email address", written: "office@example.org"),
      .init(spoken: "আমার ঠিকানা", written: "ঢাকা ১২০৭"), .init(spoken: "C++", written: "cpp $1"), .init(spoken: " ", written: "never"),
    ]
    #expect(Cleanup.replacing(list, in: "Write to My email, please.") == "Write to me@example.org, please.")
    #expect(Cleanup.replacing(list, in: "It is my email address.") == "It is office@example.org.")
    #expect(Cleanup.replacing(list, in: "my emails") == "my emails")
    #expect(Cleanup.replacing(list, in: "এটা আমার ঠিকানা।") == "এটা ঢাকা ১২০৭।")
    #expect(Cleanup.replacing(list, in: "আমার ঠিকানায় এসো") == "আমার ঠিকানায় এসো")
    #expect(Cleanup.replacing(list, in: "I use C++ daily") == "I use cpp $1 daily")
    #expect(Cleanup.replacing([], in: "same") == "same")
  }

  @Test func spokenCommands() {
    #expect(Cleanup.withSpokenCommands("Dear Anna. New line. Thank you.", language: "en") == "Dear Anna.\nThank you.")
    #expect(Cleanup.withSpokenCommands("Dear Anna, new paragraph. Thank you.", language: "en") == "Dear Anna\n\nThank you.")
    #expect(Cleanup.withSpokenCommands("We have a new line of products.", language: "en") == "We have a new line of products.")
    #expect(Cleanup.withSpokenCommands("Start a new line.", language: "en") == "Start a new line.")
    #expect(Cleanup.withSpokenCommands("প্রিয় রিনা। নতুন লাইন। ধন্যবাদ।", language: "bn") == "প্রিয় রিনা।\nধন্যবাদ।")
  }
}
