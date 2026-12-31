import Foundation
import KothabolCore
import KothabolSystem

/// Where the sound comes from: the microphone, or in debug builds a recording instead of it.
protocol SoundSource: AnyObject, Sendable {
  var ring: SampleRing { get }
  func start(_ device: String?) throws -> Double
  func stop()
}

extension Microphone: SoundSource {
  func start(_ device: String?) throws -> Double { try start(Self.pick(device)) }
}

#if DEBUG
  /// Plays a file at its own speed, again from its beginning each time: for tests without somebody who speaks.
  final class RecordedSource: SoundSource, @unchecked Sendable {
    let ring = SampleRing(capacity: 1 << 20)
    private let samples: [Float], rate: Double
    private var timer: DispatchSourceTimer?

    init(_ file: URL) throws { (samples, rate) = try WaveFile.read(file) }

    func start(_: String?) throws -> Double {
      ring.clear()
      var next = 0
      let begin = DispatchTime.now(), timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
      timer.schedule(deadline: .now(), repeating: .milliseconds(10))
      timer.setEventHandler { [self] in
        let due = Int(Double(DispatchTime.now().uptimeNanoseconds - begin.uptimeNanoseconds) / 1e9 * rate)
        guard due > next else { return }
        // silence after the end, as a microphone goes on too
        ring.write((next..<due).map { $0 < samples.count ? samples[$0] : 0 })
        next = due
      }
      timer.activate()
      self.timer = timer
      return rate
    }

    func stop() {
      timer?.cancel()
      timer = nil
    }
  }
#endif
