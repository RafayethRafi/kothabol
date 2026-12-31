import AppKit
import Carbon.HIToolbox

/// A key to hold or press: one modifier key alone, or an ordinary combination.
public enum Shortcut: Codable, Hashable, Sendable {
  case modifier(keyCode: UInt16)
  case combination(keyCode: UInt16, modifiers: UInt)

  public static let rightCommand = Shortcut.modifier(keyCode: UInt16(kVK_RightCommand))
  /// The modifier keys that can be used alone.
  public static let modifierKeys: [UInt16] = [kVK_RightCommand, kVK_RightOption, kVK_RightControl, kVK_Function].map(UInt16.init)

  /// The bit of the event's flags that says whether this very key is down: left and right have their own.
  static func bit(_ keyCode: UInt16) -> UInt {
    switch Int(keyCode) {
    case kVK_RightCommand: 0x10
    case kVK_RightOption: 0x40
    case kVK_RightControl: 0x2000
    case kVK_Function: NSEvent.ModifierFlags.function.rawValue
    default: 0
    }
  }

  /// Whether macOS itself uses the combination. Other apps' shortcuts cannot be found out.
  public var isUsedBySystem: Bool {
    guard case .combination(let key, let modifiers) = self else { return false }
    var list: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return false }
    let wanted = Self.carbon(NSEvent.ModifierFlags(rawValue: modifiers))
    return entries.contains {
      $0[kHISymbolicHotKeyEnabled as String] as? Bool == true && $0[kHISymbolicHotKeyCode as String] as? Int == Int(key)
        && ($0[kHISymbolicHotKeyModifiers as String] as? Int).map { $0 & 0x1f00 } == Int(wanted)
    }
  }

  static func carbon(_ flags: NSEvent.ModifierFlags) -> UInt32 {
    var result = 0
    if flags.contains(.command) { result |= cmdKey }
    if flags.contains(.option) { result |= optionKey }
    if flags.contains(.control) { result |= controlKey }
    if flags.contains(.shift) { result |= shiftKey }
    return UInt32(result)
  }
}

/// Watches for the app's shortcuts in all apps. Modifier keys come through a passive monitor (needs Accessibility),
/// combinations and Escape through system hot keys (need nothing). There is no event tap that could hold up typing.
@MainActor public final class Shortcuts {
  public enum Name: UInt32, CaseIterable { case dictate = 1, language, escape }

  public var pressed: (Name) -> Void = { _ in }
  public var released: (Name) -> Void = { _ in }
  /// Another key, while a modifier shortcut is held.
  public var otherKey: () -> Void = {}

  private var shortcuts: [Name: Shortcut] = [:]
  private var hotKeys: [Name: EventHotKeyRef] = [:]
  private var monitors: [Any] = []
  private var keyMonitor: Any?
  private var down: Name?
  private var handler: EventHandlerRef?
  private static weak var current: Shortcuts?

  public init() {
    Self.current = self
    var kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
    let received: EventHandlerUPP = { _, event, _ in
      var id = EventHotKeyID()
      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
      let isDown = GetEventKind(event) == UInt32(kEventHotKeyPressed), number = id.id
      // hot keys are delivered on the main thread
      MainActor.assumeIsolated {
        guard let name = Name(rawValue: number) else { return }
        if isDown { Shortcuts.current?.pressed(name) } else { Shortcuts.current?.released(name) }
      }
      return noErr
    }
    InstallEventHandler(GetApplicationEventTarget(), received, 2, &kinds, nil, &handler)
  }

  /// Returns false if the system refuses the combination.
  @discardableResult public func set(_ name: Name, to shortcut: Shortcut?) -> Bool {
    if let old = hotKeys.removeValue(forKey: name) { UnregisterEventHotKey(old) }
    shortcuts[name] = shortcut
    watchModifiers()
    guard case .combination(let key, let modifiers) = shortcut else { return true }
    var hotKey: EventHotKeyRef?
    let status = RegisterEventHotKey(
      UInt32(key), Shortcut.carbon(NSEvent.ModifierFlags(rawValue: modifiers)), EventHotKeyID(signature: 0x4B42_4F4C, id: name.rawValue),
      GetApplicationEventTarget(), 0, &hotKey)
    hotKeys[name] = hotKey
    return status == noErr
  }

  /// Sets the monitors up again: those made without the permission stay deaf when it is given.
  public func watchModifiers() {
    monitors.forEach(NSEvent.removeMonitor)
    monitors = []
    guard shortcuts.values.contains(where: { if case .modifier = $0 { true } else { false } }) else { return }
    if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] in self?.modifiersChanged($0) }) { monitors.append(monitor) }
    if let monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { [weak self] in self?.modifiersChanged($0); return $0 }) { monitors.append(monitor) }
  }

  private func modifiersChanged(_ event: NSEvent) {
    if let name = down, case .modifier(let key) = shortcuts[name] {
      if event.modifierFlags.rawValue & Shortcut.bit(key) == 0 {
        down = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        released(name)
      } else if event.keyCode != key {
        otherKey()
      }
      return
    }
    for (name, shortcut) in shortcuts {
      guard case .modifier(let key) = shortcut, event.keyCode == key, event.modifierFlags.rawValue & Shortcut.bit(key) != 0 else { continue }
      // with another modifier it is the beginning of an ordinary combination
      let others = event.modifierFlags.intersection([.command, .option, .control, .shift]).subtracting(Self.family(key))
      guard others.isEmpty else { continue }
      down = name
      keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
        if event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Inserter.ownMark { self?.otherKey() }
      }
      pressed(name)
    }
  }

  private static func family(_ key: UInt16) -> NSEvent.ModifierFlags {
    switch Int(key) {
    case kVK_RightCommand: .command
    case kVK_RightOption: .option
    case kVK_RightControl: .control
    default: .function
    }
  }
}
