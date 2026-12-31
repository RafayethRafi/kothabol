import Foundation

/// Recognizes one dictation while it is being recorded. Everything heavy runs on one queue of its own.
///
/// The text comes from the engine's recording mode, fed during the speech: it lost no words where live mode did, and
/// releasing the key leaves only the last part to do. Live mode runs beside it only if somebody wants to see words
/// early, and takes over when the recording mode misses speech (engine issues 91 and 107).
public final class DictationRecognizer: @unchecked Sendable {
  public struct Result: Equatable, Sendable {
    public var text: String
    public var seconds: Double
    /// The microphone gave nothing but digital silence: muted, or without permission.
    public var silent: Bool
  }

  private let queue = DispatchQueue(label: "kothabol.dictation", qos: .userInteractive)
  private let ring: SampleRing
  private let model: @Sendable (_ language: String) throws -> SpeechModel
  private let context: String
  private let preview: (@Sendable (String) -> Void)?

  // used on the queue only
  private var language: String
  private var timer: DispatchSourceTimer?
  private var resampler: Resampler?
  private var recording: RecordingRecognition?
  private var live: LiveRecognition?
  private var liveFinal: [Word] = []
  private var words: [Word] = []
  private var audio: [Float] = []
  private var problem: Error?
  private var over = false

  /// `model` is asked for on the queue, so a model that still has to be loaded holds up nothing, and no sound is lost
  /// meanwhile. `preview`: gets the words so far, on the queue.
  public init(
    ring: SampleRing, language: String, context: String = "", preview: (@Sendable (String) -> Void)? = nil,
    model: @escaping @Sendable (_ language: String) throws -> SpeechModel
  ) {
    (self.ring, self.language, self.context, self.preview, self.model) = (ring, language, context, preview, model)
  }

  /// `rate`: of the samples in the ring.
  public func start(rate: Double) {
    queue.async { [self] in
      resampler = Resampler(from: rate)
      open()
      let timer = DispatchSource.makeTimerSource(queue: queue)
      timer.schedule(deadline: .now(), repeating: .milliseconds(60), leeway: .milliseconds(10))
      timer.setEventHandler { [weak self] in self?.step() }
      timer.activate()
      self.timer = timer
    }
  }

  /// The whole dictation so far is recognized again in another language: nobody has to repeat what they said.
  public func change(to language: String) {
    queue.async { [self] in
      guard !over, language != self.language else { return }
      self.language = language
      (recording, live, words, liveFinal, problem) = (nil, nil, [], [], nil)
      open()
      recognize(audio)
    }
  }

  private func open() {
    do {
      let model = try model(language)
      recording = try RecordingRecognition(model, language: language, context: context)
      if preview != nil { live = try LiveRecognition(model, language: language, context: context) }
    } catch { problem = error }
  }

  /// The microphone is off: recognizes what is left. The caller must not write to the ring any more.
  public func finish() async throws -> Result {
    try await withCheckedThrowingContinuation { continuation in
      queue.async { [self] in
        guard !over else { return continuation.resume(throwing: CancellationError()) }
        step(last: true)
        stop()
        if let problem { return continuation.resume(throwing: problem) }
        words += recording?.finish().flatMap { $0 } ?? []
        let text = missesSpeech() ? moreComplete() : words.sentence
        let silent = !audio.contains { $0 != 0 }
        continuation.resume(returning: Result(text: text, seconds: Double(audio.count) / Resampler.rate, silent: silent))
      }
    }
  }

  public func cancel() { queue.async { [self] in stop() } }

  private func stop() {
    over = true
    timer?.cancel()
    timer = nil
  }

  private func step(last: Bool = false) {
    guard !over else { return }
    var samples = ring.read()
    while case let more = ring.read(), !more.isEmpty { samples += more }
    guard !samples.isEmpty || last, let resampler else { return }
    let ready = resampler.convert(samples, last: last)
    guard !ready.isEmpty else { return }
    audio += ready
    recognize(ready)
  }

  private func recognize(_ ready: [Float]) {
    words += recording?.push(ready).flatMap { $0 } ?? []
    guard let live, let preview else { return }
    // in small pieces, so that words also show one after the other when there is something to catch up on
    for start in stride(from: 0, to: ready.count, by: 3200) {
      let update = live.push(Array(ready[start..<min(start + 3200, ready.count)]))
      liveFinal += update.final
      if update.open != nil || !update.final.isEmpty { preview((liveFinal + (update.open ?? [])).sentence) }
    }
  }

  /// Whether there is a long stretch without words that is as loud as the speech around it.
  private func missesSpeech() -> Bool {
    let second = Int(Resampler.rate)
    func level(_ from: Double, _ to: Double) -> Float {
      let range = max(0, Int(from * Resampler.rate))..<min(audio.count, max(0, Int(to * Resampler.rate)))
      guard !range.isEmpty else { return 0 }
      return (range.reduce(Float(0)) { $0 + audio[$1] * audio[$1] } / Float(range.count)).squareRoot()
    }
    let length = Double(audio.count) / Resampler.rate
    guard let first = words.first, let last = words.last else { return audio.count > second / 3 && level(0, length) > 0.004 }
    let speech = level(first.start, last.end)
    var end = 0.0
    for word in words + [Word("", start: length, end: length)] {
      if word.start - end > 3, level(end + 0.3, word.start - 0.3) > speech * 0.4 { return true }
      end = max(end, word.end)
    }
    return false
  }

  /// Live mode over the whole audio, if it hears more.
  private func moreComplete() -> String {
    guard let model = try? model(language), let live = try? LiveRecognition(model, language: language, context: context) else { return words.sentence }
    var other: [Word] = []
    for start in stride(from: 0, to: audio.count, by: 3200) {
      other += live.push(Array(audio[start..<min(start + 3200, audio.count)])).final
    }
    other += live.finish().final
    return other.count > words.count ? other.sentence : words.sentence
  }
}
