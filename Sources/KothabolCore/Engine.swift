import CTinyASR
import Foundation

/// A word as the engine writes it. `join`: it belongs to the word before it, without a space.
public struct Word: Decodable, Equatable, Sendable {
  public var text: String
  public var start: Double
  public var end: Double
  public var join: Bool

  public init(_ text: String, start: Double = 0, end: Double = 0, join: Bool = false) {
    (self.text, self.start, self.end, self.join) = (text, start, end, join)
  }

  enum CodingKeys: CodingKey { case text, start, end, join }

  public init(from decoder: Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    text = try values.decode(String.self, forKey: .text)
    start = try values.decode(Double.self, forKey: .start)
    end = try values.decode(Double.self, forKey: .end)
    join = try values.decodeIfPresent(Bool.self, forKey: .join) ?? false
  }
}

extension Sequence<Word> {
  public var sentence: String {
    reduce(into: "") { text, word in
      if !text.isEmpty && !word.join { text += " " }
      text += word.text
    }
  }
}

public enum EngineError: Error, Equatable {
  case cannotLoad(String)
  case language(String)
}

/// A loaded recognizer. The engine only reads it, so any number of recognitions can share it, on any thread.
public final class SpeechModel: @unchecked Sendable {
  let pointer: OpaquePointer
  public let languages: [String]

  /// The files must have been checked against their SHA-256: the engine cannot tell that weights are damaged.
  public init(recognizer: URL, voiceActivity: URL, paragraphs: URL? = nil, threads: Int) throws {
    var reason = [CChar](repeating: 0, count: 1024)
    guard let model = tinyasr_load_file(recognizer.path, voiceActivity.path, &reason, reason.count) else {
      throw EngineError.cannotLoad(text(reason))
    }
    if let paragraphs, tinyasr_set_para_file(model, paragraphs.path, &reason, reason.count) == 0 {
      tinyasr_free(model)
      throw EngineError.cannotLoad(text(reason))
    }
    tinyasr_set_threads(model, UInt32(max(1, min(threads, 16))))
    pointer = model
    languages = (0..<tinyasr_lang_count(model)).compactMap { tinyasr_lang(model, $0).map { String(cString: $0) } }
  }

  deinit { tinyasr_free(pointer) }
}

/// Wide beams take minutes for a sentence, so the width is fixed here: the engine's own default.
private let beam: UInt32 = 4

/// Live recognition: words while somebody speaks. Use it from one thread at a time.
public final class LiveRecognition {
  public struct Update: Equatable {
    /// Final words, added to those before.
    public var final: [Word] = []
    /// Words that may still change. They replace the ones of the update before; nil: no change.
    public var open: [Word]?
    /// At the end only: all final words again, with paragraphs.
    public var replacement: [Word]?
  }

  private struct Event: Decodable {
    var type: String
    var words: [Word]?
    var open: [Word]?
    var tail: [Word]?
  }

  private let model: SpeechModel  // keeps it alive
  private let session: OpaquePointer

  public init(_ model: SpeechModel, language: String, context: String = "") throws {
    var reason = [CChar](repeating: 0, count: 1024)
    guard let session = tinyasr_session_new(model.pointer, language, nil, beam, 0, &reason, reason.count) else {
      throw EngineError.language(text(reason))
    }
    if !context.isEmpty { tinyasr_session_set_context(session, context, nil, nil, 0) }
    (self.model, self.session) = (model, session)
  }

  deinit { tinyasr_session_free(session) }

  public func push(_ samples: [Float]) -> Update {
    read(samples.withUnsafeBufferPointer { tinyasr_session_push(session, $0.baseAddress, $0.count) })
  }

  public func finish() -> Update { read(tinyasr_session_finish(session)) }

  private func read(_ json: UnsafePointer<CChar>?) -> Update {
    var update = Update()
    for event in decode([Event].self, json) ?? [] {
      switch event.type {
      case "commit": update.final += event.words ?? []
      case "partial": update.open = (event.open ?? []) + (event.tail ?? [])
      case "replace": update.replacement = event.words
      default: break
      }
    }
    return update
  }
}

/// Recognition of a recording, more reliable than the live one. It can be fed while the recording is still going on;
/// then `finish` has only the last part left to do. Use it from one thread at a time.
public final class RecordingRecognition {
  private let model: SpeechModel
  private let file: OpaquePointer

  public init(_ model: SpeechModel, language: String, context: String = "") throws {
    var reason = [CChar](repeating: 0, count: 1024)
    guard let file = tinyasr_file_new(model.pointer, language, beam, &reason, reason.count) else {
      throw EngineError.language(text(reason))
    }
    if !context.isEmpty { tinyasr_file_set_context(file, context, nil, nil, 0) }
    (self.model, self.file) = (model, file)
  }

  deinit { tinyasr_file_free(file) }

  public func push(_ samples: [Float]) -> [[Word]] {
    samples.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) }
    return ready()
  }

  public func finish() -> [[Word]] {
    tinyasr_file_finish(file)
    return ready()
  }

  private func ready() -> [[Word]] {
    var pieces: [[Word]] = []
    while let json = tinyasr_file_next(file) { pieces.append(decode([Word].self, json) ?? []) }
    return pieces
  }
}

/// The engine's strings are valid only until its next call, so they are read at once.
private func decode<T: Decodable>(_ type: T.Type, _ json: UnsafePointer<CChar>?) -> T? {
  guard let json else { return nil }
  let data = Data(bytesNoCopy: UnsafeMutableRawPointer(mutating: json), count: strlen(json), deallocator: .none)
  return try? JSONDecoder().decode(type, from: data)
}

private func text(_ reason: [CChar]) -> String {
  String(decoding: reason.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
}
