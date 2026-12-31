import Foundation
import KothabolCore
import Observation

/// The downloads as the windows show them.
@MainActor @Observable final class Downloads {
  enum State: Equatable { case missing, loading(Double), paused, failed(String), ready }

  let store: ModelStore
  private(set) var states: [String: State] = [:]
  @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
  /// A language can be used from now on.
  @ObservationIgnored var arrived: (String) -> Void = { _ in }

  init(_ store: ModelStore) {
    self.store = store
    refresh()
  }

  /// All languages the engine has, English and Bangla first.
  var languages: [String] {
    let first = ["en", "bn"]
    return first + store.manifest.languages.keys.filter { !first.contains($0) }.sorted { Language.name($0) < Language.name($1) }
  }

  func refresh() { for code in store.manifest.languages.keys where tasks[code] == nil { states[code] = store.isReady(code) ? .ready : .missing } }

  subscript(_ code: String) -> State { states[code] ?? .missing }

  func start(_ code: String) {
    guard tasks[code] == nil else { return }
    states[code] = .loading(0)
    tasks[code] = Task { [store] in
      do {
        try await store.download(code) { part in
          Task { @MainActor in if case .loading = self[code] { self.states[code] = .loading(part) } }
        }
        states[code] = .ready
        arrived(code)
      } catch is CancellationError {
        if case .loading = self[code] { states[code] = .paused }
      } catch {
        states[code] = .failed(Self.explain(error))
      }
      tasks[code] = nil
      // one file can serve several languages
      refreshReady()
    }
  }

  func pause(_ code: String) { tasks[code]?.cancel() }

  func cancel(_ code: String) {
    let task = tasks[code]
    task?.cancel()
    Task {
      await task?.value
      store.discardPartial(code)
      states[code] = store.isReady(code) ? .ready : .missing
    }
  }

  func remove(_ code: String) {
    // languages that share its file go with it, so nothing is kept for them
    try? store.remove(code, keeping: [])
    refresh()
  }

  private func refreshReady() { for code in store.manifest.languages.keys where store.isReady(code) { states[code] = .ready } }

  private static func explain(_ error: Error) -> String {
    switch error as? ModelError {
    case .offline: "No connection. What has arrived is kept."
    case .diskFull: "The disk is full."
    case .damaged: "The file arrived damaged and was thrown away."
    case .server(let code): "The server answers with error \(code)."
    default: "The download failed."
    }
  }
}
