import Foundation
import Testing

@testable import KothabolCore

@Suite struct AudioTests {
  @Test func theRingKeepsOrderAndDropsWhatDoesNotFit() {
    let ring = SampleRing(capacity: 1024)
    ring.write((0..<700).map(Float.init))
    #expect(ring.read(limit: 500) == (0..<500).map(Float.init))
    ring.write((700..<1500).map(Float.init))
    #expect(ring.read() == (500..<1500).map(Float.init))
    ring.write([Float](repeating: 1, count: 1500))
    #expect(ring.dropped == 476)
    ring.clear()
    #expect(ring.read().isEmpty)
  }

  @Test func theRingWorksBetweenTwoThreads() async {
    let ring = SampleRing(capacity: 4096), total = 300_000, taken = Counter()
    let writer = Thread {
      var next = 0
      while next < total {
        let end = min(next + 512, total)
        // only when there is room, so not one sample may be lost or changed
        guard end - taken.value <= 4096 else { usleep(50); continue }
        ring.write((next..<end).map(Float.init))
        next = end
      }
    }
    writer.start()
    var count = 0, firstWrong: Int?
    while count < total, ring.dropped == 0, firstWrong == nil {
      for sample in ring.read() {
        if sample != Float(count), firstWrong == nil { firstWrong = count }
        count += 1
      }
      taken.value = count
    }
    #expect(ring.dropped == 0 && firstWrong == nil && count == total)
  }

  @Test(arguments: [8000.0, 16000, 44100, 48000, 96000])
  func resamplingInPiecesKeepsLengthAndTone(rate: Double) throws {
    let resampler = try #require(Resampler(from: rate))
    let seconds = 2.0, tone = 440.0
    let input = (0..<Int(rate * seconds)).map { Float(sin(2 * .pi * tone * Double($0) / rate)) * 0.5 }
    var output: [Float] = []
    for start in stride(from: 0, to: input.count, by: 512) { output += resampler.convert(Array(input[start..<min(start + 512, input.count)])) }
    output += resampler.convert([], last: true)
    #expect(abs(output.count - Int(16000 * seconds)) < 80)
    // the same tone, as loud, without gaps between the pieces
    let crossings = zip(output, output.dropFirst()).count { $0 < 0 && $1 >= 0 }
    #expect(abs(Double(crossings) - tone * seconds) <= 2)
    let steps = zip(output, output.dropFirst()).map { abs($0 - $1) }.max() ?? 1
    #expect(steps < 0.1)
  }
}

private final class Counter: @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0
  var value: Int {
    get { lock.withLock { count } }
    set { lock.withLock { count = newValue } }
  }
}
