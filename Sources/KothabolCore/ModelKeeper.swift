import Foundation

/// Loads the model of a language when it is needed and frees it some time after its last use, so that an idle app is
/// small. Loading takes about as long as a word, and the audio of that time waits in the buffer.
public final class ModelKeeper: @unchecked Sendable {
  private let store: ModelStore
  private let threads: Int
  private let patience: TimeInterval
  private let lock = NSLock()
  private var loaded: (file: String, model: SpeechModel)?
  private var use = 0

  public init(store: ModelStore, threads: Int, patience: TimeInterval = 300) { (self.store, self.threads, self.patience) = (store, threads, patience) }

  /// Checks and loads the file unless it is loaded. Blocks meanwhile: not for the main thread.
  public func model(for language: String) throws -> SpeechModel {
    try lock.withLock {
      guard let file = store.manifest.languages[language] else { throw ModelError.unknown(language) }
      use += 1
      let current = use
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + patience) { [weak self] in self?.free(unlessUsedSince: current) }
      if let loaded, loaded.file == file { return loaded.model }
      loaded = nil  // not two at once
      let model = try SpeechModel(
        recognizer: store.verified(file), voiceActivity: store.verified(Manifest.voiceActivity), threads: threads)
      loaded = (file, model)
      return model
    }
  }

  public var isLoaded: Bool { lock.withLock { loaded != nil } }

  public func free() { lock.withLock { loaded = nil } }

  private func free(unlessUsedSince last: Int) { lock.withLock { if use == last { loaded = nil } } }
}
