import AVFAudio

/// Reads a recording as mono samples, for tests and for feeding a file instead of the microphone.
public enum WaveFile {
  public static func read(_ url: URL) throws -> (samples: [Float], rate: Double) {
    let file = try AVAudioFile(forReading: url)
    let format = file.processingFormat
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { return ([], format.sampleRate) }
    try file.read(into: buffer)
    guard let channels = buffer.floatChannelData else { return ([], format.sampleRate) }
    let count = Int(format.channelCount)
    let samples = (0..<Int(buffer.frameLength)).map { frame in
      (0..<count).reduce(Float(0)) { $0 + channels[$1][frame] } / Float(count)
    }
    return (samples, format.sampleRate)
  }
}
