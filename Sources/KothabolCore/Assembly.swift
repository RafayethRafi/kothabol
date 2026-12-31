/// The text of a dictation that is written sentence by sentence while somebody speaks.
///
/// Keeps what could not be written yet, for example because another window was in front, so that nothing is lost and
/// the order stays right.
public struct Assembly: Sendable {
  /// Everything so far, written or not.
  public private(set) var whole = ""
  /// What is not written yet.
  public private(set) var waiting = ""
  private var hasBegun = false
  private var isOpen = false

  public init() {}

  /// Adds a recognized piece. `clean`: the changes the user wants.
  public mutating func add(_ recognized: String, script: Script, clean: (String) -> String = { $0 }) {
    var text = Cleanup.withOneFullStop(recognized, script: script)
    // the engine marks a pause within a sentence like an end that is cut off
    var cut = false
    for dots in ["...", "…"] where text.hasSuffix(dots) { (text, cut) = (String(text.dropLast(dots.count)), true) }
    text = clean(text)
    guard !text.isEmpty else { return }
    isOpen = cut
    let piece = whole.isEmpty ? text : Joiner.fit(text, into: Surroundings(before: whole), script: script)
    whole += piece
    waiting += piece
  }

  /// The speaker has finished: a sentence left open gets its full stop.
  public mutating func end(script: Script) {
    guard isOpen else { return }
    isOpen = false
    whole += script.fullStop
    waiting += script.fullStop
  }

  /// What to write now. Only the beginning has to fit to what was there before; after it stands our own text.
  public func next(in place: Surroundings, script: Script) -> String {
    hasBegun ? waiting : Joiner.fit(waiting, into: Surroundings(before: place.before), script: script)
  }

  public mutating func written() {
    hasBegun = true
    waiting = ""
  }
}
