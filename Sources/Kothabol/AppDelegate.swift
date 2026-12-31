import AppKit
import KothabolCore
import KothabolSystem
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private var status: NSStatusItem?
  private(set) var controller: DictationController!
  private let settings = Settings()
  private let windows = Windows()
  private var home: Home!

  static var folder: URL {
    #if DEBUG
      if let other = ProcessInfo.processInfo.environment["KOTHABOL_FOLDER"] { return URL(fileURLWithPath: other) }
    #endif
    return URL.applicationSupportDirectory.appending(path: "Kothabol")
  }

  func applicationDidFinishLaunching(_: Notification) {
    guard let list = Bundle.main.url(forResource: "models", withExtension: "json"), let manifest = try? Manifest(contentsOf: list) else {
      fatalError("models.json is missing in the app")
    }
    let store = ModelStore(manifest: manifest, folder: Self.folder.appending(path: "Models"))
    let history = try? History(file: Self.folder.appending(path: "History.db"))
    if settings.historyDays > 0 { try? history?.delete(olderThan: .now.addingTimeInterval(-86400 * Double(settings.historyDays))) }
    let downloads = Downloads(store)
    home = Home(settings: settings, downloads: downloads, history: history)
    #if DEBUG
      if let folder = ProcessInfo.processInfo.environment["KOTHABOL_SNAPSHOTS"] {
        NSApp.setActivationPolicy(.accessory)
        Snapshot.all(home, to: URL(fileURLWithPath: folder))
        exit(0)
      }
    #endif
    controller = DictationController(settings: settings, store: store, history: history, source: source())
    controller.lookChanged = { [weak self] in self?.show($0) }
    controller.openModels = { [weak self] in self?.openSettings(.languages) }
    downloads.arrived = { [weak self] code in
      // the first language that is there is the one to use
      guard let self else { return }
      if !settings.languages.contains(code) { settings.languages.append(code) }
      guard !store.isReady(settings.language) else { return }
      settings.language = code
    }
    home.applyShortcuts = { [weak self] in self?.controller.applyShortcuts() ?? true }
    home.accessibilityChanged = { [weak self] in
      guard let self else { return }
      controller.shortcuts.watchModifiers()
      // back from the system's settings, without looking for the window
      if home.accessibility { windows.raise("Welcome to Kothabol") }
    }
    home.showHistory = { [weak self] in self?.showHistory() }
    home.finishSetup = { [weak self] in
      self?.settings.isSetUp = true
      self?.windows.close("Welcome to Kothabol")
    }
    // sent by the system when the user changes the list; it arrives a moment before the change does
    DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self?.home.refresh() } }
    }

    NSApp.setActivationPolicy(.accessory)
    NSApp.mainMenu = MainMenu.make()
    if let own = NSApp.mainMenu?.items.first?.submenu {
      let quit = own.items
      own.removeAllItems()
      own.addItem(Item("About Kothabol") { [weak self] in self?.showAbout() })
      own.addItem(.separator())
      addWindows(to: own)
      own.addItem(.separator())
      quit.forEach(own.addItem)
    }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.autosaveName = "Kothabol"
    let menu = NSMenu()
    menu.delegate = self
    item.menu = menu
    status = item
    show(.idle)
    // also later: after an update or a change in the settings a permission can be missing, and then nothing works
    if needsSetup { openSetup() }
  }

  private var needsSetup: Bool { !settings.isSetUp || !Permissions.accessibility || Permissions.microphone != .allowed }

  private func openSetup() { windows.show("Welcome to Kothabol", SetupView(home: home)) }

  private func openSettings(_ tab: SettingsView.Tab = .general) {
    home.downloads.refresh()
    windows.close("Settings")
    windows.show("Settings", SettingsView(home: home, tab: tab))
  }

  private func showHistory() { windows.show("History", resizable: true, HistoryView(history: home.history)) }

  private func addWindows(to menu: NSMenu) {
    menu.addItem(Item("History…", key: "y") { [weak self] in self?.showHistory() })
    menu.addItem(Item("Settings…", key: ",") { [weak self] in self?.openSettings() })
  }

  /// The menu of the Dock icon, which is there while a window is open. macOS adds the rest.
  func applicationDockMenu(_: NSApplication) -> NSMenu? {
    let menu = NSMenu()
    addWindows(to: menu)
    return menu
  }

  private func showAbout() {
    let credits = NSMutableAttributedString(string: "Speech recognition by TinyASR and its authors, finding speech by Silero VAD. The models learned mainly from YODAS v3 by ESPnet.\n")
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    for (name, address) in [("TinyASR", "https://github.com/dkaraush/tinyasr"), ("Silero VAD", "https://github.com/snakers4/silero-vad"), ("YODAS v3", "https://huggingface.co/datasets/espnet/yodas3")] {
      credits.addAttribute(.link, value: address, range: (credits.string as NSString).range(of: name))
    }
    credits.addAttributes([.font: NSFont.systemFont(ofSize: 11), .paragraphStyle: style, .foregroundColor: NSColor.secondaryLabelColor], range: NSRange(location: 0, length: credits.length))
    NSApp.activate(ignoringOtherApps: true)
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
  }

  /// A second start from the Finder, when the icon cannot be found in the menu bar.
  func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows visible: Bool) -> Bool {
    if !visible { if needsSetup { openSetup() } else { openSettings() } }
    return true
  }

  private func source() -> SoundSource {
    #if DEBUG
      if let file = ProcessInfo.processInfo.environment["KOTHABOL_SOUND"], let source = try? RecordedSource(URL(fileURLWithPath: file)) { return source }
    #endif
    return Microphone()
  }

  private func show(_ look: DictationController.Look) {
    status?.button?.image = MenuBarIcon.image(look)
    status?.button?.setAccessibilityLabel(look == .idle ? "Kothabol" : look == .listening ? "Kothabol, listening" : "Kothabol, writing")
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    menu.autoenablesItems = false
    menu.addItem(Item("\(controller.isBusy ? "Stop" : "Start") Dictation  (\(settings.shortcut.name))") { [weak self] in self?.controller.toggle() })
    let last = Item("Copy Last Dictation") { [weak self] in self?.controller.copyLast() }
    last.isEnabled = !controller.lastText.isEmpty
    menu.addItem(last)
    menu.addItem(.separator())
    for code in settings.languages where controller.store.isReady(code) {
      let item = Item(Language.name(code)) { [weak self] in self?.controller.choose(code) }
      item.state = code == settings.language ? .on : .off
      menu.addItem(item)
    }
    menu.addItem(.separator())
    if needsSetup { menu.addItem(Item("Finish Setup…") { [weak self] in self?.openSetup() }) }
    addWindows(to: menu)
    menu.addItem(.separator())
    menu.addItem(Item("About Kothabol") { [weak self] in self?.showAbout() })
    menu.addItem(NSMenuItem(title: "Quit Kothabol", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
  }

  func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
    // the user's clipboard comes back first
    Task {
      await controller.inserter.settled()
      NSApp.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}

/// A menu item with a closure.
@MainActor final class Item: NSMenuItem {
  private let run: () -> Void

  init(_ title: String, key: String = "", run: @escaping () -> Void) {
    self.run = run
    super.init(title: title, action: #selector(chosen), keyEquivalent: key)
    target = self
  }

  @available(*, unavailable) required init(coder _: NSCoder) { fatalError() }
  @objc private func chosen() { run() }
}

/// Invisible for an app without a Dock icon, but Command-C and Command-V in its own windows need it.
@MainActor enum MainMenu {
  static func make() -> NSMenu {
    let main = NSMenu(), edit = NSMenu(title: "Edit"), window = NSMenu(title: "Window"), app = NSMenu(title: "Kothabol")
    app.addItem(withTitle: "Quit Kothabol", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    for menu in [app, edit, window] {
      let item = NSMenuItem()
      item.submenu = menu
      main.addItem(item)
    }
    return main
  }
}

/// Five stitches. A template when idle, so macOS colours it for every menu bar.
@MainActor enum MenuBarIcon {
  static func image(_ look: DictationController.Look) -> NSImage {
    let heights: [CGFloat] = look == .idle ? [4, 8, 12, 8, 4] : look == .listening ? [7, 12, 15, 12, 7] : [4, 4, 4, 4, 4]
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      (look == .listening ? NSColor(Theme.marigold) : .black).setFill()
      for (index, height) in heights.enumerated() {
        let center = NSPoint(x: 9 + (CGFloat(index) - 2) * 3.4, y: 9)
        let path = NSBezierPath(roundedRect: NSRect(x: -0.9, y: -height / 2, width: 1.8, height: height), xRadius: 0.9, yRadius: 0.9)
        var move = AffineTransform(translationByX: center.x, byY: center.y)
        move.rotate(byDegrees: -12)
        path.transform(using: move)
        path.fill()
      }
      return true
    }
    // the listening one keeps its colour
    image.isTemplate = look != .listening
    return image
  }
}
