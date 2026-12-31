import Foundation
import KothabolCore
import KothabolSystem
import Observation

/// What the user can change. Saved at once.
@MainActor @Observable final class Settings {
  var shortcut: Shortcut { didSet { save(shortcut, "shortcut") } }
  var languageShortcut: Shortcut? { didSet { save(languageShortcut, "languageShortcut") } }
  /// The language of the next dictation, and those the language shortcut goes through.
  var language: String { didSet { defaults.set(language, forKey: "language") } }
  var languages: [String] { didSet { defaults.set(languages, forKey: "languages") } }
  /// nil: automatic.
  var microphone: String? { didSet { defaults.set(microphone, forKey: "microphone") } }
  var showsWords: Bool { didSet { defaults.set(showsWords, forKey: "showsWords") } }
  /// Each sentence while speaking, not all at the end.
  var writesWhileSpeaking: Bool { didSet { defaults.set(writesWhileSpeaking, forKey: "writesWhileSpeaking") } }
  var removesFillers: Bool { didSet { defaults.set(removesFillers, forKey: "removesFillers") } }
  var hearsCommands: Bool { didSet { defaults.set(hearsCommands, forKey: "hearsCommands") } }
  /// Names and rare words, one in a line.
  var dictionary: String { didSet { defaults.set(dictionary, forKey: "dictionary") } }
  var replacements: [Cleanup.Replacement] { didSet { save(replacements, "replacements") } }
  var keepsHistory: Bool { didSet { defaults.set(keepsHistory, forKey: "keepsHistory") } }
  /// 0: for ever.
  var historyDays: Int { didSet { defaults.set(historyDays, forKey: "historyDays") } }
  var isSetUp: Bool { didSet { defaults.set(isSetUp, forKey: "isSetUp") } }

  @ObservationIgnored private let defaults: UserDefaults

  init(_ defaults: UserDefaults = .standard) {
    self.defaults = defaults
    func load<T: Decodable>(_ key: String) -> T? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    shortcut = load("shortcut") ?? .rightCommand
    // Control-Option-L
    languageShortcut = load("languageShortcut") ?? .combination(keyCode: 37, modifiers: 0xC0000)
    language = defaults.string(forKey: "language") ?? "en"
    languages = defaults.stringArray(forKey: "languages") ?? ["en", "bn"]
    microphone = defaults.string(forKey: "microphone")
    showsWords = defaults.bool(forKey: "showsWords")
    writesWhileSpeaking = defaults.bool(forKey: "writesWhileSpeaking")
    removesFillers = defaults.bool(forKey: "removesFillers")
    hearsCommands = defaults.bool(forKey: "hearsCommands")
    dictionary = defaults.string(forKey: "dictionary") ?? ""
    replacements = load("replacements") ?? []
    keepsHistory = defaults.object(forKey: "keepsHistory") as? Bool ?? true
    historyDays = defaults.object(forKey: "historyDays") as? Int ?? 30
    isSetUp = defaults.bool(forKey: "isSetUp")
  }

  private func save(_ value: some Encodable, _ key: String) { defaults.set(try? JSONEncoder().encode(value), forKey: key) }
}

enum Language {
  /// Its own name for itself: "English", "বাংলা".
  static func name(_ code: String) -> String {
    let locale = Locale(identifier: code)
    return locale.localizedString(forIdentifier: code)?.capitalized(with: locale) ?? code
  }

  /// One letter that stands for the language in the pill.
  static func letter(_ code: String) -> String {
    switch code.split(separator: "-").first {
    case "bn": "অ"
    case "en": "A"
    default: String(code.prefix(2)).uppercased()
    }
  }
}
