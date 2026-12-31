import AppKit
import KothabolCore
import SwiftUI

/// The few windows. The app has a Dock icon only while one of them is open.
@MainActor final class Windows: NSObject, NSWindowDelegate {
  private var open: [String: NSWindow] = [:]

  func show(_ name: String, resizable: Bool = false, _ view: some View) {
    if open[name] == nil {
      let window = NSWindow(contentViewController: NSHostingController(rootView: view))
      window.title = name
      window.styleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
      window.isReleasedWhenClosed = false
      window.delegate = self
      if resizable { window.setContentSize(NSSize(width: 540, height: 520)) }
      window.center()
      if resizable { window.setFrameAutosaveName(name) }
      open[name] = window
    }
    NSApp.setActivationPolicy(.regular)
    NSApp.activate(ignoringOtherApps: true)
    open[name]?.makeKeyAndOrderFront(nil)
  }

  /// To the front, if it is open.
  func raise(_ name: String) {
    guard let window = open[name] else { return }
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  func close(_ name: String) { open[name]?.close() }

  func windowWillClose(_ notification: Notification) {
    open = open.filter { $0.value !== notification.object as? NSWindow }
    if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
  }
}

#if DEBUG
  /// Draws views into files without showing a window: to look at them while somebody else uses the screen.
  @MainActor enum Snapshot {
    static func write(_ view: some View, _ name: String, to folder: URL, dark: Bool = false) {
      let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
      let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
      window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      window.contentView = host
      window.setContentSize(host.fittingSize)
      host.layoutSubtreeIfNeeded()
      RunLoop.main.run(until: .now.addingTimeInterval(0.4))
      host.layoutSubtreeIfNeeded()
      guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
      host.cacheDisplay(in: host.bounds, to: image)
      try? image.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "\(name).png"))
    }

    static func all(_ home: Home, to folder: URL) {
      write(SetupView(home: home), "setup", to: folder)
      write(SetupView(home: home), "setup-dark", to: folder, dark: true)
      let new = Home(settings: home.settings, downloads: Downloads(ModelStore(manifest: home.downloads.store.manifest, folder: folder.appending(path: "none"))), history: nil)
      (new.microphone, new.accessibility, new.isFixed) = (.unknown, false, true)
      write(SetupView(home: new), "setup-new", to: folder)
      write(GeneralSettings(home: home).frame(width: 500, height: 430), "general", to: folder)
      write(TextSettings(settings: home.settings).frame(width: 500, height: 400), "text", to: folder)
      write(LanguageSettings(home: home).frame(width: 500, height: 400), "languages", to: folder)
      write(PrivacySettings(home: home).frame(width: 500, height: 400), "privacy", to: folder, dark: true)
      let history = try? KothabolCore.History(file: nil)
      _ = try? history?.add("Please send the report before Friday, and copy me in.", language: "en", app: "Mail", date: .now.addingTimeInterval(-90))
      _ = try? history?.add("আমি আগামীকাল সকালে ঢাকায় যাব, তারপর কথা হবে।", language: "bn", app: "Notes", date: .now.addingTimeInterval(-4000))
      write(HistoryView(history: history).frame(width: 460, height: 320), "history", to: folder)
      let full = Home(settings: home.settings, downloads: home.downloads, history: history)
      write(MainView(home: full).frame(width: 540, height: 480), "main", to: folder)
      write(MainView(home: full, tab: .dictation).frame(width: 540, height: 480), "main-dictation", to: folder, dark: true)
      write(HistoryView(history: nil).frame(width: 460, height: 320), "history-empty", to: folder)
      let states: [(String, PillModel.State, String, String)] = [
        ("listening", .listening, "en", ""), ("listening-bn", .listening, "bn", ""), ("words", .listening, "en", "and so my fellow Americans ask not what your country"), ("working", .working, "bn", ""),
        ("language", .language, "bn", ""), ("password", .problem(.init(title: "This is a password field. Kothabol never writes there.")), "en", ""),
        ("updated", .problem(.init(title: "Kothabol was updated or moved while it was running. It has to start again.", text: "Hello, hello, how are you?", button: .restart)), "en", ""),
        ("moved", .problem(.init(title: "The cursor has moved, so nothing was written.", text: "Please send the report before Friday, and copy me in.", button: .insertHere)), "en", ""),
      ]
      for (name, state, language, words) in states {
        let model = PillModel()
        (model.state, model.language, model.words, model.level) = (state, language, words, 0.8)
        write(PillView(model: model, copy: {}, press: { _ in }, close: {}), "pill-\(name)", to: folder)
      }
    }
  }
#endif
