import Foundation
import Testing

@testable import KothabolCore

/// The folder with en-ru-uk.tzf, bn.tzf and silero_vad.onnx: these tests are skipped without it.
private let models = ProcessInfo.processInfo.environment["KOTHABOL_TEST_MODELS"].map { URL(fileURLWithPath: $0) }
private let kennedy = Bundle.module.url(forResource: "Fixtures/jfk", withExtension: "wav")!
private let words = "And so my fellow Americans. Ask not what your country can do for you. Ask what you can do for your country."

@Suite(.enabled(if: models != nil, "set KOTHABOL_TEST_MODELS"), .serialized) struct EngineTests {
  private static let english = try? SpeechModel(
    recognizer: models!.appending(path: "en-ru-uk.tzf"), voiceActivity: models!.appending(path: "silero_vad.onnx"), threads: 2)

  /// The way of a dictation, from the audio callback's buffer to the text, at a microphone's rate.
  private func dictate(_ samples: [Float], rate: Double, preview: (@Sendable (String) -> Void)? = nil) async throws -> DictationRecognizer.Result {
    let ring = SampleRing(capacity: 1 << 21), model = try #require(Self.english)
    let recognizer = DictationRecognizer(ring: ring, language: "en", preview: preview) { _ in model }
    recognizer.start(rate: rate)
    for start in stride(from: 0, to: samples.count, by: 4096) {
      ring.write(Array(samples[start..<min(start + 4096, samples.count)]))
      if start % 65536 == 0 { try await Task.sleep(for: .milliseconds(20)) }
    }
    return try await recognizer.finish()
  }

  @Test func theModelNamesItsLanguages() throws { #expect(try #require(Self.english).languages == ["en", "ru", "uk"]) }

  @Test func aDictationGivesTheExpectedWords() async throws {
    let (samples, rate) = try WaveFile.read(kennedy)
    let result = try await dictate(samples, rate: rate)
    #expect(result.text == words)
    #expect(abs(result.seconds - 11) < 0.01)
    #expect(!result.silent)
  }

  @Test func theSameFromAMicrophoneWith48Kilohertz() async throws {
    let (samples, rate) = try WaveFile.read(kennedy)
    // 48 kHz by repeating samples, which is rough, as cheap microphones are
    let result = try await dictate(samples.flatMap { [$0, $0, $0] }, rate: rate * 3)
    #expect(result.text == words)
  }

  @Test func thePreviewShowsWordsEarly() async throws {
    let (samples, rate) = try WaveFile.read(kennedy)
    let seen = Seen()
    let result = try await dictate(samples, rate: rate) { seen.add($0) }
    #expect(result.text == words)
    #expect(seen.texts.count > 5)
    #expect(seen.texts.first.map { $0.count < 60 } == true)
  }

  @Test func theLanguageCanChangeInTheMiddle() async throws {
    let (samples, rate) = try WaveFile.read(kennedy), ring = SampleRing(capacity: 1 << 20), model = try #require(Self.english)
    let recognizer = DictationRecognizer(ring: ring, language: "ru") { _ in model }
    recognizer.start(rate: rate)
    ring.write(Array(samples[..<90000]))
    try await Task.sleep(for: .milliseconds(300))
    recognizer.change(to: "en")
    ring.write(Array(samples[90000...]))
    #expect(try await recognizer.finish().text == words)
  }

  @Test func givesSentencesOutWhileSpeaking() async throws {
    let (samples, rate) = try WaveFile.read(kennedy), ring = SampleRing(capacity: 1 << 21), model = try #require(Self.english), given = Given()
    let recognizer = DictationRecognizer(ring: ring, language: "en", pieces: { text, _ in given.add(text) }) { _ in model }
    recognizer.start(rate: rate)
    ring.write(samples + [Float](repeating: 0.0001, count: Int(rate * 1.5)))
    for _ in 0..<100 where given.all.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
    // before the key is let go
    #expect(!given.all.isEmpty)
    ring.write(samples)
    let result = try await recognizer.finish()
    #expect(result.complete == nil)
    let whole = (given.all + [result.text]).filter { !$0.isEmpty }.joined(separator: " ")
    #expect(whole == words + " " + words)
  }

  @Test func liveAndRecordingAgree() throws {
    let model = try #require(Self.english), (samples, _) = try WaveFile.read(kennedy)
    let live = try LiveRecognition(model, language: "en"), recording = try RecordingRecognition(model, language: "en")
    var final: [Word] = []
    for start in stride(from: 0, to: samples.count, by: 1600) { final += live.push(Array(samples[start..<min(start + 1600, samples.count)])).final }
    final += live.finish().final
    #expect(final.sentence == words)
    #expect((recording.push(samples) + recording.finish()).flatMap { $0 }.sentence == words)
  }

  @Test func silenceGivesNothingAndIsNoticed() async throws {
    let result = try await dictate([Float](repeating: 0, count: 48000), rate: 16000)
    #expect(result.text == "" && result.silent)
    let nothing = try await dictate([], rate: 16000)
    #expect(nothing.text == "" && nothing.seconds == 0)
  }

  @Test func problemsAreErrorsNotCrashes() async throws {
    #expect(throws: EngineError.self) { try SpeechModel(recognizer: kennedy, voiceActivity: kennedy, threads: 1) }
    #expect(throws: EngineError.self) { try LiveRecognition(try #require(Self.english), language: "bn") }
    let recognizer = DictationRecognizer(ring: SampleRing(capacity: 1024), language: "en") { _ in throw EngineError.cannotLoad("no file") }
    recognizer.start(rate: 48000)
    await #expect(throws: EngineError.cannotLoad("no file")) { try await recognizer.finish() }
    let cancelled = DictationRecognizer(ring: SampleRing(capacity: 1024), language: "en") { _ in throw EngineError.cannotLoad("no file") }
    cancelled.start(rate: 48000)
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.finish() }
  }

  @Test func hundredsOfDictationsKeepTheMemoryFlat() async throws {
    let (samples, rate) = try WaveFile.read(kennedy), short = Array(samples[0..<32000])
    func round(_ count: Int) async throws -> Double {
      for _ in 0..<count { _ = try await dictate(short, rate: rate) }
      return footprint()
    }
    let before = try await round(60), after = try await round(200)
    #expect(after - before < 12, "\(before) MB, then \(after) MB")
  }
}

private final class Seen: @unchecked Sendable {
  private let lock = NSLock()
  private var all: [String] = []
  func add(_ text: String) { lock.withLock { all.append(text) } }
  var texts: [String] { lock.withLock { all } }
}

func footprint() -> Double {
  var info = task_vm_info_data_t()
  var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
  let size = Int(count)
  _ = withUnsafeMutablePointer(to: &info) { pointer in
    pointer.withMemoryRebound(to: integer_t.self, capacity: size) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
  }
  return Double(info.phys_footprint) / 1_048_576
}

private final class Given: @unchecked Sendable {
  private let lock = NSLock()
  private var texts: [String] = []
  func add(_ text: String) { lock.withLock { texts.append(text) } }
  var all: [String] { lock.withLock { texts } }
}
