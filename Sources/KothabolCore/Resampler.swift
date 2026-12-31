import AVFAudio

/// Turns mono audio of any rate into the engine's 16 kHz. One object serves one continuous stream.
public final class Resampler {
  public static let rate = 16000.0

  private let input: AVAudioFormat
  private let output: AVAudioFormat
  private let converter: AVAudioConverter?  // nil: the rate is right already

  public init?(from rate: Double) {
    guard rate >= 1000, let input = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
      let output = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1)
    else { return nil }
    (self.input, self.output) = (input, output)
    if rate == Self.rate {
      converter = nil
    } else {
      guard let converter = AVAudioConverter(from: input, to: output) else { return nil }
      converter.sampleRateConverterQuality = AVAudioQuality.high.rawValue
      self.converter = converter
    }
  }

  /// `last`: nothing follows, so give out what the filter still holds.
  public func convert(_ samples: [Float], last: Bool = false) -> [Float] {
    guard let converter else { return samples }
    var given = samples.isEmpty
    guard let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(max(1, samples.count))) else { return [] }
    source.frameLength = AVAudioFrameCount(samples.count)
    if let channel = source.floatChannelData?[0] {
      samples.withUnsafeBufferPointer { if let base = $0.baseAddress { channel.update(from: base, count: $0.count) } }
    }
    var result: [Float] = []
    let room = AVAudioFrameCount(Double(samples.count) * Self.rate / input.sampleRate) + 1024
    while let target = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: room) {
      var error: NSError?
      // the block runs inside this call, on this thread
      nonisolated(unsafe) let buffer = source
      nonisolated(unsafe) var done = given
      let status = converter.convert(to: target, error: &error) { _, state in
        if done {
          state.pointee = last ? .endOfStream : .noDataNow
          return nil
        }
        done = true
        state.pointee = .haveData
        return buffer
      }
      given = done
      if let channel = target.floatChannelData?[0] {
        result.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(target.frameLength)))
      }
      if status != .haveData || target.frameLength < room { break }
    }
    return result
  }
}
