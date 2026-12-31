import AppKit
import KothabolCore
import KothabolSystem
import os

/// Brings the parts together: gives the state machine its events and does what it answers.
@MainActor final class DictationController {
  enum Look { case idle, listening, working }

  let settings: Settings
  let store: ModelStore
  let keeper: ModelKeeper
  let history: History?
  let pill = PillWindow()
  let inserter = Inserter()
  let shortcuts = Shortcuts()
  /// For the menu bar icon.
  var lookChanged: (Look) -> Void = { _ in }
  var openModels: () -> Void = {}
  /// The last text, whatever became of it. It stays in memory only.
  private(set) var lastText = ""

  private var machine = DictationMachine()
  private let source: SoundSource
  // the audio system can take its time, and must not be asked from two threads
  private let audio = DispatchQueue(label: "kothabol.audio", qos: .userInteractive)
  private var recognizer: DictationRecognizer?
  private var field: Task<TextField?, Never>?
  private var meter: Timer?
  private var pressedAt = 0.0
  private var language = "en"

  private let ownFile = OwnFile()
  private static let longest = 20.0 * 60
  // times only, never what was said
  private static let log = Logger(subsystem: "io.github.rafayethrafi.kothabol", category: "dictation")

  init(settings: Settings, store: ModelStore, history: History?, source: SoundSource) {
    (self.settings, self.store, self.history, self.source) = (settings, store, history, source)
    keeper = ModelKeeper(store: store, threads: 2)
    shortcuts.pressed = { [weak self] in self?.pressed($0) }
    shortcuts.released = { [weak self] name in if name == .dictate { self?.send(.released(at: Self.now)) } }
    shortcuts.otherKey = { [weak self] in self?.send(.otherKey(at: Self.now)) }
    pill.copy = { [weak self] in self?.copyLast() }
    pill.press = { [weak self] in self?.pressed($0) }
    applyShortcuts()
    audio.async { if let microphone = source as? Microphone { _ = try? microphone.prepare(Microphone.pick(nil)) } }
  }

  private typealias App = (process: pid_t, name: String, bundle: String?)
  private static var frontApp: App? {
    NSWorkspace.shared.frontmostApplication.map { app in
      // the name in the Finder: some apps give their process another one, which nobody knows
      let name = app.bundleURL.map { FileManager.default.displayName(atPath: $0.path) }.map { $0.hasSuffix(".app") ? String($0.dropLast(4)) : $0 }
      return (app.processIdentifier, name ?? app.localizedName ?? "", app.bundleIdentifier)
    }
  }

  private static var now: Double { ProcessInfo.processInfo.systemUptime }

  /// False if the system refuses one of the combinations.
  @discardableResult func applyShortcuts() -> Bool {
    let first = shortcuts.set(.dictate, to: settings.shortcut), second = shortcuts.set(.language, to: settings.languageShortcut)
    return first && second
  }

  var isBusy: Bool { machine.state != .idle }

  // MARK: events

  private func pressed(_ name: Shortcuts.Name) {
    switch name {
    case .dictate: send(.pressed(at: Self.now))
    case .escape: send(.escape)
    case .language: nextLanguage()
    }
  }

  /// From the menu: like a tap on the shortcut.
  func toggle() {
    send(.pressed(at: Self.now))
    send(.released(at: Self.now))
  }

  func nextLanguage() {
    let ready = settings.languages.filter(store.isReady)
    guard ready.count > 1 else { return }
    let index = ready.firstIndex(of: settings.language).map { ($0 + 1) % ready.count } ?? 0
    choose(ready[index])
  }

  func choose(_ code: String) {
    settings.language = code
    pill.model.language = code
    if case .listening = machine.state {
      // also for what has been said already
      language = code
      pill.model.words = ""
      recognizer?.change(to: code)
    } else if !isBusy {
      pill.show(.language, for: .seconds(1))
    }
  }

  private func send(_ event: DictationMachine.Event) {
    for action in machine.handle(event) {
      switch action {
      case .start: start()
      case .showListening:
        Self.log.info("listening after \(Int((Self.now - self.pressedAt) * 1000)) ms")
        pill.show(.listening)
        lookChanged(.listening)
      case .finish: Task { await finish() }
      case .cancel: cancel()
      case .showMicrophoneProblem:
        let refused = Permissions.microphone != .allowed
        problem(.init(title: refused ? "Kothabol may not use the microphone." : "No sound from the microphone.", button: .microphone))
      }
    }
  }

  // MARK: actions

  private func start() {
    pressedAt = Self.now
    language = settings.language
    guard store.isReady(language) else {
      stopListening()
      _ = machine.handle(.escape)
      return problem(.init(title: "\(Language.name(language)) has to be downloaded first.", button: .models))
    }
    if pill.model.state != nil { pill.hide() }
    pill.model.language = language
    shortcuts.set(.escape, to: .combination(keyCode: 53, modifiers: 0))

    // the field first: it is the one that has the focus now
    let front = Self.frontApp
    field = Task.detached(priority: .userInitiated) { () -> TextField? in front.map { TextField(in: $0) } }

    let keeper = keeper, source = source, chosen = settings.microphone
    var preview: (@Sendable (String) -> Void)?
    if settings.showsWords {
      preview = { [weak self] words in Task { @MainActor in self?.show(words) } }
    }
    let recognizer = DictationRecognizer(ring: source.ring, language: language, context: settings.dictionary, preview: preview) { try keeper.model(for: $0) }
    self.recognizer = recognizer
    let before = source.ring.written
    audio.async {
      do { recognizer.start(rate: try source.start(chosen)) } catch { Task { @MainActor in self.send(.audioFailed) } }
    }
    watch(from: before)

    // no use in speaking into a password field
    Task { [weak self] in
      guard let self, let field = await self.field?.value, self.recognizer === recognizer, let obstacle = field.obstacle, obstacle != .notAllowed else { return }
      send(.escape)
      problem(.init(title: Self.explain(obstacle, field)))
    }
  }

  private func show(_ words: String) {
    guard case .listening = machine.state else { return }
    pill.model.words = words
    pill.layout()
  }

  /// The level meter, which also notices when sound comes, or does not.
  private func watch(from start: UInt64) {
    let begin = Self.now
    var last = (count: start, time: begin)
    meter = .scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        let ring = self.source.ring, written = ring.written, now = Self.now
        if written != last.count {
          if last.count == start { self.send(.audioArrives) }
          last = (written, now)
        } else if now - last.time > (last.count == start ? 3 : 1) {
          // never began, or the microphone was unplugged: then what has been said is kept
          return self.send(last.count == start ? .audioFailed : .limit)
        }
        // about -50 dB to -10 dB
        let level = max(0, min(1, (20 * log10(max(1e-5, Double(ring.takePeak()))) + 50) / 40))
        self.pill.model.level = max(level, self.pill.model.level * 0.8)
        if now - begin > Self.longest { self.send(.limit) }
      }
    }
    // also while a menu is open
    if let meter { RunLoop.main.add(meter, forMode: .common) }
  }

  private func stopListening() {
    meter?.invalidate()
    meter = nil
    shortcuts.set(.escape, to: nil)
  }

  private func cancel() {
    stopListening()
    let recognizer = recognizer, source = source
    self.recognizer = nil
    audio.async {
      source.stop()
      recognizer?.cancel()
    }
    pill.hide()
    lookChanged(.idle)
  }

  private func finish() async {
    let released = Self.now
    stopListening()
    pill.show(.working)
    lookChanged(.working)
    defer {
      lookChanged(.idle)
      send(.done)
    }
    guard let recognizer else { return pill.hide() }
    self.recognizer = nil
    let source = source
    await withCheckedContinuation { done in
      // people let go of the key while the last sound still rings
      audio.asyncAfter(deadline: .now() + 0.1) {
        source.stop()
        done.resume()
      }
    }

    let result: DictationRecognizer.Result
    do { result = try await recognizer.finish() } catch {
      return problem(.init(title: "The speech model cannot be used. Please download it again.", button: .models))
    }
    let recognized = Self.now
    if result.silent, result.seconds > 1 { return problem(.init(title: "The microphone gives only silence. Is it muted?", button: .microphone)) }
    let script = Script(language: language), text = polish(result.text, script)
    guard !text.isEmpty else { return pill.hide() }
    let field = await field?.value
    // before anything can go wrong with putting it in
    lastText = text
    if settings.keepsHistory { _ = try? history?.add(text, language: language, app: field?.app ?? "") }
    let arrived = await put(text, into: field, script)
    Self.log.info("\(Int(result.seconds)) s of speech: recognized after \(Int((recognized - released) * 1000)) ms, \(arrived ? "inserted" : "NOT inserted", privacy: .public) after \(Int((Self.now - released) * 1000)) ms")
  }

  private func polish(_ recognized: String, _ script: Script) -> String {
    var text = Cleanup.finished(recognized, script: script)
    if settings.removesFillers { text = Cleanup.withoutFillers(text, language: language) }
    if settings.hearsCommands { text = Cleanup.withSpokenCommands(text, language: language) }
    return Cleanup.replacing(settings.replacements, in: text)
  }

  /// `field`: where the dictation began. True only if the text went in, as far as the app tells.
  @discardableResult private func put(_ text: String, into field: TextField?, _ script: Script) async -> Bool {
    func fail(_ title: String, _ button: PillModel.Problem.Button? = nil) -> Bool {
      problem(.init(title: title, text: text, button: button))
      return false
    }
    guard let field else { return fail("There is no app to write into.") }
    let front = Self.frontApp
    let (now, place, deaf, cursor) = await Task.detached(priority: .userInitiated) { () -> (TextField?, Surroundings, Bool, CFRange?) in
      guard let now = front.map({ TextField(in: $0) }) else { return (nil, Surroundings(before: nil), false, nil) }
      return (now, now.surroundings(), now.takesNoText, now.selection())
    }.value
    guard let now, now.isSame(as: field) else { return fail("The cursor has moved, so nothing was written.", .insertHere) }
    let outdated = "Kothabol was updated or moved while it was running. It has to start again."
    if now.obstacle == .notAllowed, ownFile.hasChanged { return fail(outdated, .restart) }
    if let obstacle = now.obstacle { return fail(Self.explain(obstacle, now), obstacle == .notAllowed ? .accessibility : nil) }
    guard !deaf else { return fail("There is no text field here.", .insertHere) }
    // asking took a moment, in which the user may have gone elsewhere
    guard Self.frontApp?.process == now.process else { return fail("The cursor has moved, so nothing was written.", .insertHere) }
    let fitted = Joiner.fit(text, into: place, script: script)
    guard await inserter.insert(fitted, direct: { now.insertDirectly(fitted) }) != .refused else {
      // macOS can withhold the paste without telling: look for its reasons before blaming the other app
      if ownFile.hasChanged { return fail(outdated, .restart) }
      if !Permissions.accessibility { return fail(Self.explain(.notAllowed, now), .accessibility) }
      return fail("\(now.app) did not take the text.", .insertHere)
    }
    // another program can have read the clipboard, so where the app tells its cursor, that must have moved
    let moved = await Task.detached { () -> Bool in
      for _ in 0..<20 {
        if now.hasMoved(since: cursor) ?? true { return true }
        try? await Task.sleep(for: .milliseconds(30))
      }
      return false
    }.value
    guard moved else { return fail("The text may not have arrived in \(now.app).") }
    pill.hide()
    return true
  }

  private static func explain(_ obstacle: TextField.Obstacle, _ field: TextField) -> String {
    switch obstacle {
    case .password: "This is a password field. Kothabol never writes there."
    case .secureInput: "\(field.app) keeps the keyboard to itself (Secure Keyboard Entry), so nothing can be written there."
    case .notAllowed: "Kothabol may not write in \(field.app) yet."
    }
  }

  // MARK: after a problem

  private func problem(_ problem: PillModel.Problem) {
    pill.show(.problem(problem), for: .seconds(problem.text == nil ? 6 : 20))
    NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: problem.title, .priority: NSAccessibilityPriorityLevel.high.rawValue])
  }

  func copyLast() {
    guard !lastText.isEmpty else { return }
    inserter.copy(lastText)
    pill.hide()
  }

  /// Where the cursor is now.
  func insertLast() {
    guard !lastText.isEmpty, !isBusy else { return }
    let text = lastText, script = Script(language: language)
    let front = Self.frontApp
    Task { await put(text, into: await Task.detached { () -> TextField? in front.map { TextField(in: $0) } }.value, script) }
  }

  private func restart() {
    // the text is only in memory when no history is kept
    if !settings.keepsHistory { copyLast() }
    let options = NSWorkspace.OpenConfiguration()
    options.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { app, _ in
      Task { @MainActor in if app != nil { NSApp.terminate(nil) } }
    }
  }

  private func pressed(_ button: PillModel.Problem.Button) {
    switch button {
    case .accessibility:
      Permissions.askForAccessibility()
      Permissions.openSettings(.accessibility)
      pill.hide()
    case .microphone:
      Permissions.openSettings(.microphone)
      pill.hide()
    case .models:
      openModels()
      pill.hide()
    case .insertHere: insertLast()
    case .restart: restart()
    }
  }
}
