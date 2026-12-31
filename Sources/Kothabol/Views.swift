import AppKit
import KothabolCore
import KothabolSystem
import ServiceManagement
import SwiftUI

/// What the windows need of the app.
@MainActor @Observable final class Home {
  let settings: Settings
  let downloads: Downloads
  @ObservationIgnored let history: History?
  var microphone = Permissions.microphone
  var accessibility = Permissions.accessibility
  @ObservationIgnored var accessibilityChanged: () -> Void = {}
  /// Applies the shortcuts; false if the system refuses one.
  @ObservationIgnored var applyShortcuts: () -> Bool = { true }
  @ObservationIgnored var finishSetup: () -> Void = {}

  init(settings: Settings, downloads: Downloads, history: History?) { (self.settings, self.downloads, self.history) = (settings, downloads, history) }

  #if DEBUG
    /// For pictures of a state that this Mac is not in.
    @ObservationIgnored var isFixed = false
  #endif

  func refresh() {
    #if DEBUG
      if isFixed { return }
    #endif
    microphone = Permissions.microphone
    let now = Permissions.accessibility
    if now != accessibility {
      accessibility = now
      accessibilityChanged()
    }
  }
}

// MARK: first start

struct SetupView: View {
  var home: Home
  @State private var attempt = ""
  @FocusState private var isTrying: Bool

  private var isReady: Bool { home.microphone == .allowed && home.accessibility && home.settings.languages.contains { home.downloads[$0] == .ready } }

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.large) {
      HStack(spacing: Theme.medium) {
        Stitches(level: 0.8, color: Theme.marigold).frame(width: 44, height: 24)
        Text("Speak, and it is written.").font(.title2.weight(.semibold))
      }
      VStack(spacing: 0) {
        row("Microphone", "To hear you. The sound never leaves this Mac.", done: home.microphone == .allowed) {
          Button(home.microphone == .refused ? "Open Settings" : "Allow…") {
            if home.microphone == .refused { return Permissions.openSettings(.microphone) }
            Task {
              _ = await Permissions.askForMicrophone()
              home.refresh()
            }
          }
        }
        Divider()
        row("Accessibility", "To write at your cursor and to notice \(home.settings.shortcut.name). Switch Kothabol on in the settings that macOS opens.", done: home.accessibility) {
          Button("Allow…") {
            Permissions.askForAccessibility()
          }
        }
        ForEach(["en", "bn"], id: \.self) { code in
          Divider()
          DownloadRow(downloads: home.downloads, code: code).padding(.vertical, 10)
        }
      }
      .padding(.horizontal, Theme.large)
      .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

      VStack(alignment: .leading, spacing: Theme.medium) {
        Text(isReady ? "Try it: hold \(home.settings.shortcut.name), say something, let go." : "Then you can try it here.").font(.headline)
        SwiftUI.TextField("", text: $attempt, prompt: Text("Your words appear here"), axis: .vertical).lineLimit(2...3).textFieldStyle(.roundedBorder).focused($isTrying)
          .accessibilityLabel("Try dictation here")
      }
      .disabled(!isReady)
      HStack {
        Text("Kothabol lives in the menu bar.").font(.callout).foregroundStyle(.secondary)
        Spacer()
        Button("Done", action: home.finishSetup).keyboardShortcut(attempt.isEmpty ? nil : .defaultAction).disabled(!isReady)
      }
    }
    .padding(Theme.huge)
    .frame(width: 480)
    .fixedSize()
    .task {
      // macOS does not tell when a permission is given
      while !Task.isCancelled {
        home.refresh()
        try? await Task.sleep(for: .seconds(1))
      }
    }
    .onChange(of: isReady) { if isReady { isTrying = true } }
  }

  private func row(_ title: String, _ reason: String, done: Bool, @ViewBuilder button: () -> some View) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(reason).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: Theme.large)
      if done { Done() } else { button() }
    }
    .padding(.vertical, 10)
    .accessibilityElement(children: .combine)
  }
}

private struct Done: View {
  var body: some View { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title3).accessibilityLabel("Done") }
}

/// One language with everything its download can be.
struct DownloadRow: View {
  var downloads: Downloads
  var code: String
  var canRemove = false

  var body: some View {
    HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(Language.name(code))
        switch downloads[code] {
        case .failed(let reason): Text(reason).font(.callout).foregroundStyle(Theme.alta)
        case .loading(let part): ProgressView(value: part).progressViewStyle(.linear).frame(maxWidth: 220).accessibilityLabel("Downloading \(Language.name(code))")
        case .paused: Text("Paused").font(.callout).foregroundStyle(.secondary)
        case .missing: Text("\(downloads.store.missingBytes(code).formatted(.byteCount(style: .file))) to download, once").font(.callout).foregroundStyle(.secondary)
        case .ready: Text("On this Mac").font(.callout).foregroundStyle(.secondary)
        }
      }
      Spacer(minLength: Theme.large)
      switch downloads[code] {
      case .missing: Button("Download") { downloads.start(code) }
      case .failed: Button("Try Again") { downloads.start(code) }
      case .loading: Button("Pause") { downloads.pause(code) }
      case .paused:
        Button("Cancel") { downloads.cancel(code) }
        Button("Resume") { downloads.start(code) }
      case .ready:
        if canRemove { Button("Remove") { downloads.remove(code) } } else { Done() }
      }
    }
  }
}

// MARK: settings

/// The explanation below a group.
private struct Note: View {
  var text: String
  var isWarning = false
  init(_ text: String, isWarning: Bool = false) { (self.text, self.isWarning) = (text, isWarning) }

  var body: some View {
    Text(text).foregroundStyle(isWarning ? AnyShapeStyle(Theme.alta) : AnyShapeStyle(.secondary)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// The one window of the app: what was dictated comes first, what can be changed is beside it.
struct MainView: View {
  enum Tab: String, CaseIterable { case history = "History", dictation = "Dictation", text = "Text", languages = "Languages", privacy = "Privacy" }
  var home: Home
  @State var tab = Tab.history

  var body: some View {
    VStack(spacing: 0) {
      Picker("Page", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
        .pickerStyle(.segmented).labelsHidden().padding(.horizontal, Theme.large).padding(.top, Theme.large).padding(.bottom, Theme.medium)
      Group {
        switch tab {
        case .history: HistoryView(history: home.history, isKept: home.settings.keepsHistory)
        case .dictation: GeneralSettings(home: home)
        case .text: TextSettings(settings: home.settings)
        case .languages: LanguageSettings(home: home)
        case .privacy: PrivacySettings(home: home)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .frame(minWidth: 520, minHeight: 460)
  }
}

struct GeneralSettings: View {
  @Bindable var home: Home
  @State private var devices: [InputDevice] = []
  @State private var warning = ""
  @State private var startsAtLogin = SMAppService.mainApp.status == .enabled

  var body: some View {
    @Bindable var settings = home.settings
    Form {
      Section {
        LabeledContent("Dictate") { ShortcutPicker(shortcut: Binding { settings.shortcut } set: { set(\.shortcut, $0) }, offersModifiers: true) }
        LabeledContent("Next language") { ShortcutPicker(shortcut: Binding { settings.languageShortcut ?? .combination(keyCode: 37, modifiers: 0xC0000) } set: { set(\.languageShortcut, $0) }) }
      } footer: {
        Note(warning.isEmpty ? "Hold it while you speak, or tap it to start and again to stop. Escape cancels." : warning, isWarning: !warning.isEmpty)
      }
      Section {
        Picker("Microphone", selection: $settings.microphone) {
          Text("Automatic").tag(String?.none)
          ForEach(devices) { Text($0.name).tag(String?.some($0.id)) }
        }
        Toggle(isOn: $settings.writesWhileSpeaking) {
          Text("Write while I speak")
          Text("Each sentence appears after a short pause. Undo then removes one sentence at a time.")
        }
        Toggle("Show the words in the indicator", isOn: $settings.showsWords)
        Toggle("Start at login", isOn: $startsAtLogin).onChange(of: startsAtLogin) {
          do { if startsAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { startsAtLogin = SMAppService.mainApp.status == .enabled }
        }
      }
    }
    .formStyle(.grouped)
    .task { devices = await Task.detached { Microphone.devices() }.value }
  }

  private func set<T>(_ path: ReferenceWritableKeyPath<Settings, T>, _ new: T) {
    let old = home.settings[keyPath: path]
    home.settings[keyPath: path] = new
    let shortcut = new as? Shortcut
    if home.settings.shortcut == home.settings.languageShortcut {
      warning = "Both shortcuts would be the same."
    } else if shortcut?.isUsedBySystem == true {
      warning = "macOS uses \(shortcut?.name ?? "it") already."
    } else if !home.applyShortcuts() {
      warning = "macOS does not give away \(shortcut?.name ?? "it")."
    } else {
      warning = ""
      return
    }
    home.settings[keyPath: path] = old
    _ = home.applyShortcuts()
  }
}

/// Shows a shortcut and takes a new one: from the keyboard, or one of the modifier keys that work alone.
struct ShortcutPicker: View {
  @Binding var shortcut: Shortcut
  var offersModifiers = false
  @State private var monitor: Any?

  var body: some View {
    Menu(monitor == nil ? shortcut.name : "Press the keys…") {
      if offersModifiers {
        ForEach(Shortcut.modifierKeys, id: \.self) { key in Button(Shortcut.modifier(keyCode: key).name) { shortcut = .modifier(keyCode: key) } }
        Divider()
      }
      Button("Other keys…", action: listen)
    }
    .fixedSize()
    .onDisappear(perform: stop)
  }

  private func listen() {
    stop()
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      let flags = event.modifierFlags.intersection([.command, .option, .control, .shift]), isFunction = event.specialKey.map { (0xF704...0xF726).contains($0.unicodeScalar.value) } ?? false
      if event.keyCode == 53 { stop(); return nil }
      // a letter alone, or with Shift, is needed for writing
      guard isFunction || !flags.subtracting(.shift).isEmpty else { return nil }
      stop()
      shortcut = .combination(keyCode: event.keyCode, modifiers: flags.rawValue)
      return nil
    }
  }

  private func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }
}

struct TextSettings: View {
  @Bindable var settings: Settings

  var body: some View {
    Form {
      Section {
        Toggle("Leave out “um” and “uh”", isOn: $settings.removesFillers)
        Toggle("Spoken commands, such as “new line”", isOn: $settings.hearsCommands)
      }
      Section {
        TextEditor(text: $settings.dictionary).font(.body).frame(height: 56).accessibilityLabel("Names and rare words")
      } header: { Text("Names and rare words") } footer: { Note("One per line. They are recognized more easily.") }
      Section("Replacements") {
        ForEach(settings.replacements.indices, id: \.self) { index in
          HStack {
            SwiftUI.TextField("", text: $settings.replacements[index].spoken, prompt: Text("my address")).accessibilityLabel("Spoken")
            Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
            SwiftUI.TextField("", text: $settings.replacements[index].written, prompt: Text("12 Lake Road, Dhaka")).accessibilityLabel("Written")
            Button { settings.replacements.remove(at: index) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Remove")
          }
          .labelsHidden()
        }
        Button("Add") { settings.replacements.append(.init(spoken: "", written: "")) }
      }
    }
    .formStyle(.grouped)
  }
}

struct LanguageSettings: View {
  var home: Home

  var body: some View {
    Form {
      Section {
        ForEach(home.downloads.languages, id: \.self) { DownloadRow(downloads: home.downloads, code: $0, canRemove: true) }
      } footer: { Note("Some languages share one file. For Bangla with English words in it, use Bangla.") }
    }
    .formStyle(.grouped)
  }
}

struct PrivacySettings: View {
  @Bindable var home: Home
  @State private var asks = false

  var body: some View {
    @Bindable var settings = home.settings
    Form {
      Section {
        Toggle("Keep a history of what I dictate", isOn: $settings.keepsHistory)
        Picker("Delete it after", selection: $settings.historyDays) {
          Text("1 day").tag(1)
          Text("1 week").tag(7)
          Text("30 days").tag(30)
          Text("1 year").tag(365)
          Text("Never").tag(0)
        }
        .disabled(!settings.keepsHistory)
        Button("Delete the History…", role: .destructive) { asks = true }
      } footer: {
        Note("Speech is recognized on this Mac. Sound is never saved and nothing is sent anywhere. The network is used only when you download a language.")
      }
    }
    .formStyle(.grouped)
    .confirmationDialog("Delete everything you have dictated?", isPresented: $asks) { Button("Delete", role: .destructive) { try? home.history?.deleteAll() } } message: { Text("This cannot be undone.") }
  }
}

// MARK: history

struct HistoryView: View {
  var history: History?
  var isKept = true
  @State private var search = ""
  @State private var entries: [History.Entry] = []
  @State private var copied: Int64?

  var body: some View {
    VStack(spacing: 0) {
      if !entries.isEmpty || !search.isEmpty {
        SwiftUI.TextField("", text: $search, prompt: Text("Search")).textFieldStyle(.roundedBorder).labelsHidden().padding(.horizontal, Theme.large).padding(.bottom, Theme.medium).accessibilityLabel("Search the history")
      }
      if entries.isEmpty {
        ContentUnavailableView(
          search.isEmpty ? "Nothing yet" : "Nothing found", systemImage: search.isEmpty ? "text.quote" : "magnifyingglass",
          description: Text(!search.isEmpty ? "Try another word." : isKept ? "What you dictate is kept here, on this Mac only." : "No history is kept. You can change that under Privacy."))
      } else {
        List(entries) { entry in
          VStack(alignment: .leading, spacing: Theme.small) {
            Text(entry.text).textSelection(.enabled).lineLimit(6)
            HStack(spacing: Theme.medium) {
              Text(entry.date.formatted(.relative(presentation: .named)))
              if !entry.app.isEmpty { Text(entry.app) }
              Spacer()
              Button(copied == entry.id ? "Copied" : "Copy") { copy(entry) }
              Button("Delete") {
                try? history?.delete(entry.id)
                load()
              }
            }
            .font(.callout).foregroundStyle(.secondary).buttonStyle(.link)
          }
          .padding(.vertical, Theme.small)
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear(perform: load)
    .onChange(of: search) { load() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in load() }
  }

  private func load() { entries = (try? history?.entries(matching: search)) ?? [] }

  private func copy(_ entry: History.Entry) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(entry.text, forType: .string)
    copied = entry.id
  }
}
