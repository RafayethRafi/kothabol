import Foundation

/// How a language ends sentences and whether it has capital letters.
public struct Script: Equatable, Sendable {
  public var fullStop: String
  public var hasCapitals: Bool

  public init(language: String) {
    let base = language.split(separator: "-").first.map { $0.lowercased() } ?? ""
    switch base {
    case "bn", "as", "hi", "mr", "pa", "or": fullStop = "।"
    case "zh", "ja", "yue": fullStop = "。"
    case "ur": fullStop = "۔"
    case "hy": fullStop = "։"
    case "my": fullStop = "။"
    case "km": fullStop = "។"
    case "am": fullStop = "።"
    case "th", "lo": fullStop = ""
    default: fullStop = "."
    }
    let without: Set = ["bn", "as", "hi", "mr", "pa", "or", "gu", "ur", "ar", "fa", "he", "zh", "ja", "yue", "ko", "th", "lo", "km", "my", "am", "ka", "te", "ta", "kn", "ml", "si"]
    hasCapitals = !without.contains(base)
  }
}

private let sentenceEnds: Set<Character> = [".", "?", "!", "…", "।", "॥", "。", "？", "！", "۔", "؟", "։", "။", "។", "።"]
private let closers: Set<Character> = ["\"", "'", "”", "’", "»", ")", "]", "}"]
private let openers: Set<Character> = ["(", "[", "{", "“", "‘", "«", "¿", "¡", "/", "@", "#", "`"]

/// The text on both sides of the cursor, as far as another app lets us read it.
public struct Surroundings: Equatable, Sendable {
  /// nil: unknown.
  public var before: String?
  public var after: String?

  public init(before: String?, after: String? = nil) { (self.before, self.after) = (before, after) }
}

public enum Joiner {
  /// The dictated text so that it fits between what is there: spaces, first letter and last full stop.
  public static func fit(_ text: String, into place: Surroundings, script: Script) -> String {
    // line breaks were asked for, by a spoken command
    var text = text.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty, text.first?.isNewline == false, let before = place.before else { return text }

    let next = place.after?.first
    let goesOn = next.map { $0.isLetter || $0.isNumber } ?? false || startsLowercase(place.after)
    if continues(before) {
      if script.hasCapitals { text = withoutSentenceCapital(text) }
      // put into the middle of a sentence, it does not end it
      if goesOn, let last = text.last, String(last) == script.fullStop, !text.hasSuffix("..") { text.removeLast() }
    }
    if let last = before.last, !last.isWhitespace, !openers.contains(last), !startsWithMark(text), !opensQuote(before) {
      text = " " + text
    }
    if goesOn, next?.isWhitespace == false { text += " " }
    return text
  }

  /// Whether what stands before the cursor is an unfinished sentence.
  static func continues(_ before: String) -> Bool {
    if opensQuote(before) { return false }
    let line = before.reversed().prefix { !$0.isNewline }
    guard let last = line.first(where: { !$0.isWhitespace && !closers.contains($0) }) else { return false }
    return !sentenceEnds.contains(last) && last != ":" && !(openers.contains(last) && last != "/")
  }

  private static func startsLowercase(_ after: String?) -> Bool {
    guard let first = after?.first(where: { $0 != " " }) else { return false }
    return first.isLowercase
  }

  private static func startsWithMark(_ text: String) -> Bool {
    guard let first = text.first else { return false }
    return sentenceEnds.contains(first) || [",", ";", ":", ")", "%"].contains(first)
  }

  /// An odd number of straight quotes in the line: the last one opens.
  private static func opensQuote(_ before: String) -> Bool {
    guard before.last == "\"" else { return false }
    return before.reversed().prefix { !$0.isNewline }.count { $0 == "\"" } % 2 == 1
  }

  /// The engine begins every dictation with a capital. Names must keep theirs, and it cannot tell us which words are
  /// names, so only words that never are get a small letter.
  static func withoutSentenceCapital(_ text: String) -> String {
    let word = text.prefix { $0.isLetter || $0 == "'" || $0 == "’" }
    let small = word.lowercased().replacingOccurrences(of: "’", with: "'")
    guard word.first?.isUppercase == true, word.dropFirst().allSatisfy({ !$0.isUppercase }), neverNames.contains(small) else { return text }
    return word.prefix(1).lowercased() + text.dropFirst()
  }

  private static let neverNames: Set<String> = Set(
    """
    a about above after again all also although always an and another any are as at back be because been before being below
    between both but by can can't could did didn't do does doesn't doing don't down during each either else even every
    everyone everything few for from get give go going good got had has have having he he's her here here's him his how
    however if in instead into is isn't it it's its just keep kind last let let's like made make many maybe me more most
    much my need never next no not nothing now of off on once one only or other our out over perhaps please probably
    really same say see several she she's should since so some someone something still such take than thanks that that's the
    their them then there there's therefore these they they're they've this those though through to today together tomorrow
    too under unless until up us use very want was we we'll we're we've well were what what's when where whether which while
    who why will with within without won't would yes yesterday yet you you'll you're you've your
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}

/// Changes to the recognized text itself. All are plain rules, and all but the first are off until somebody wants them.
public enum Cleanup {
  /// At the end of a recognition the engine writes "..." when it thinks the speaker was cut off. Whoever lets go of the
  /// key has finished.
  public static func finished(_ text: String, script: Script) -> String {
    let text = withOneFullStop(text, script: script)
    for dots in ["...", "…"] where text.hasSuffix(dots) {
      return text.dropLast(dots.count) + script.fullStop
    }
    return text
  }

  /// The engine sometimes puts a second, Latin full stop behind the one of the language: "।."
  static func withOneFullStop(_ text: String, script: Script) -> String {
    guard !script.fullStop.isEmpty, script.fullStop != "." else { return text }
    return text.replacing(pattern: "([\(script.fullStop)?!])\\s*\\.+", with: "$1")
  }

  /// Removes sounds that are no words: "um", "uh". Not "like" or "you know", which can be meant.
  public static func withoutFillers(_ text: String, language: String) -> String {
    let sounds: String
    switch language.split(separator: "-").first {
    case "en": sounds = "um+|uh+|uhm+|erm+|er|hm+|mm+"
    case "bn": sounds = "um+|uh+|উম+|উঁ|অ্যাঁ|হুম"
    default: return text
    }
    let edge = "[\\p{L}\\p{M}\\p{N}'’-]"
    var result = text.replacing(pattern: "(?i)(?<!\(edge))(?:\(sounds))(?!\(edge))(?:\\.{3}|…|,)?\\s*", with: "")
    // what the removed sound leaves behind
    result = result.replacing(pattern: "\\s+([,.?!।])", with: "$1").replacing(pattern: ",\\s*([.?!।])", with: "$1")
    result = result.replacing(pattern: "^[\\s,.]+", with: "").trimmingCharacters(in: .whitespaces)
    if Script(language: language).hasCapitals, text.first?.isUppercase == true, let first = result.first {
      result = first.uppercased() + result.dropFirst()
    }
    return result
  }

  public struct Replacement: Codable, Equatable, Sendable, Identifiable {
    public var id = UUID()
    public var spoken: String
    public var written: String

    public init(spoken: String, written: String) { (self.spoken, self.written) = (spoken, written) }
  }

  /// "my email" becomes an address. Whole words, any capitals; the longest match wins, and results are not searched
  /// again.
  public static func replacing(_ replacements: [Replacement], in text: String) -> String {
    let usable = replacements.compactMap { item -> (words: String, written: String)? in
      let words = item.spoken.split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
      return words.isEmpty ? nil : (words.joined(separator: "[\\s,]+"), item.written)
    }.sorted { $0.words.count > $1.words.count }
    guard !usable.isEmpty else { return text }
    let edge = "[\\p{L}\\p{M}\\p{N}]"
    let pattern = "(?<!\(edge))(?:" + usable.map { "(\($0.words))" }.joined(separator: "|") + ")(?!\(edge))"
    guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
    let source = text as NSString
    var result = "", end = 0
    for match in expression.matches(in: text, range: NSRange(location: 0, length: source.length)) {
      result += source.substring(with: NSRange(location: end, length: match.range.location - end))
      if let index = usable.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound }) { result += usable[index].written }
      end = match.range.location + match.range.length
    }
    return result + source.substring(from: end)
  }

  /// "new line" and "new paragraph", only where they stand alone between pauses the engine marked, so that "a new line
  /// of products" stays as it is.
  public static func withSpokenCommands(_ text: String, language: String) -> String {
    let commands: [(String, String)]
    switch language.split(separator: "-").first {
    case "en": commands = [("new paragraph", "\n\n"), ("new line", "\n")]
    case "bn": commands = [("নতুন অনুচ্ছেদ", "\n\n"), ("নতুন লাইন", "\n"), ("new paragraph", "\n\n"), ("new line", "\n")]
    default: return text
    }
    var result = text
    for (words, sign) in commands {
      result = result.replacing(pattern: "(?i)(^|[.?!।,])\\s*\(words)\\s*(?:[.?!।,]+\\s*|$)", with: "$1\(sign)")
    }
    // a comma that only announced the command
    return result.replacing(pattern: ",(\\n+)", with: "$1")
  }
}

extension String {
  fileprivate func replacing(pattern: String, with template: String) -> String {
    replacingOccurrences(of: pattern, with: template, options: .regularExpression)
  }
}
