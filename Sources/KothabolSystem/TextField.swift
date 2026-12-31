import AppKit
import ApplicationServices
import Carbon.HIToolbox
import KothabolCore

/// The place in another app where the text shall go: whatever has the focus when it is asked for.
///
/// All of this asks the other app, which can be slow or stuck: never on the main thread.
public struct TextField: @unchecked Sendable {
  public enum Obstacle: Equatable, Sendable {
    /// A password field.
    case password
    /// The app keeps the keyboard to itself all the time, as Terminal does with "Secure Keyboard Entry".
    case secureInput
    /// macOS does not let us control this app. Since macOS 27.3 that is decided for each app.
    case notAllowed
  }

  public let process: pid_t
  public let app: String
  public let bundle: String?
  let element: AXUIElement?  // nil: the app does not tell
  let window: AXUIElement?
  public let obstacle: Obstacle?

  /// `running`: the app in front, asked for on the main thread.
  public init(in running: (process: pid_t, name: String, bundle: String?)) {
    let process = running.process
    (self.process, app, bundle) = running
    let application = AXUIElementCreateApplication(process)
    AXUIElementSetMessagingTimeout(application, 0.4)
    var value: CFTypeRef?
    let answer = AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &value)
    let element = answer == .success ? value.map { $0 as! AXUIElement } : nil
    if let element { AXUIElementSetMessagingTimeout(element, 0.4) }
    self.element = element
    window = (application[kAXFocusedWindowAttribute] as CFTypeRef?).map { $0 as! AXUIElement }

    if !AXIsProcessTrusted() || answer == .apiDisabled {
      obstacle = .notAllowed
    } else if element?[kAXSubroleAttribute] as String? == kAXSecureTextFieldSubrole {
      obstacle = .password
    } else if IsSecureEventInputEnabled(), Self.secureInputOwner().map({ Self.belongs($0, to: process) }) ?? true {
      // a browser does not tell what has the focus, but it switches secure input on for a password
      obstacle = element?[kAXRoleAttribute] as String? == kAXTextAreaRole ? .secureInput : .password
    } else {
      obstacle = nil
    }
  }

  /// Whether `other` is the same place. Unknown fields are compared by their window.
  public func isSame(as other: TextField) -> Bool {
    guard process == other.process else { return false }
    if let element, let its = other.element { return CFEqual(element, its) }
    if let window, let its = other.window { return CFEqual(window, its) }
    return true
  }

  /// Some text on both sides of the cursor. It is used for spaces and capitals at once, and kept nowhere.
  public func surroundings() -> Surroundings {
    guard !isTerminal, let element, let range = selection() else { return Surroundings(before: nil) }
    let start = max(0, range.location - 200)
    guard let before = text(CFRange(location: start, length: range.location - start)) else { return Surroundings(before: nil) }
    let end = range.location + range.length
    let length = (element[kAXNumberOfCharactersAttribute] as Int?) ?? end
    let after = length > end ? text(CFRange(location: end, length: min(40, length - end))) : ""
    return Surroundings(before: before, after: after)
  }

  /// Whether the field surely takes no text, for example a list of files.
  public var takesNoText: Bool {
    guard let element, let role = element[kAXRoleAttribute] as String? else { return false }
    let deaf: Set = [
      kAXButtonRole, kAXOutlineRole, kAXTableRole, kAXListRole, kAXBrowserRole, kAXImageRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole, kAXSliderRole, kAXMenuItemRole,
      kAXScrollAreaRole, kAXWindowRole,
    ]
    return deaf.contains(role)
  }

  /// The names that a web page gives the field; nil if it is no part of a web page.
  private var webNames: [String]? { element?["AXDOMClassList"] }

  /// The terminal of editors such as VS Code shows others only a hidden field, which knows nothing of the real text.
  private var isTerminal: Bool { webNames?.contains("xterm-helper-textarea") == true }

  /// Whether the cursor has moved since `before`; nil if the app does not tell, or cannot be relied on: fields in web
  /// pages often report an old place.
  public func hasMoved(since before: CFRange?) -> Bool? {
    guard webNames == nil, let before, let now = selection() else { return nil }
    return now.location != before.location || now.length != before.length
  }

  public func selection() -> CFRange? {
    guard let value = element?[kAXSelectedTextRangeAttribute] as CFTypeRef?, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var range = CFRange()
    guard AXValueGetValue(value as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0 else { return nil }
    return range
  }

  private func text(_ range: CFRange) -> String? {
    guard let element else { return nil }
    if range.length == 0 { return "" }
    var range = range, value: CFTypeRef?
    guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
    guard AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value) == .success else { return nil }
    return value as? String
  }

  /// Puts the text in through accessibility, without the clipboard. Only native fields can do it, and the answer alone
  /// proves nothing, so the cursor must have moved.
  public func insertDirectly(_ text: String) -> Bool {
    guard let element, let before = selection() else { return false }
    var settable: DarwinBoolean = false
    guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success, settable.boolValue,
      AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    else { return false }
    return selection().map { $0.location != before.location } ?? false
  }

  private static func secureInputOwner() -> pid_t? {
    let root = IORegistryGetRootEntry(kIOMainPortDefault)
    defer { IOObjectRelease(root) }
    let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]]
    return users?.lazy.compactMap { $0["kCGSSessionSecureInputPID"] as? pid_t }.first
  }

  /// A browser's password field can belong to one of its helper processes.
  private static func belongs(_ owner: pid_t, to process: pid_t) -> Bool {
    var current = owner
    for _ in 0..<5 {
      if current == process { return true }
      var info = proc_bsdinfo()
      guard proc_pidinfo(current, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0, info.pbi_ppid > 1 else { return false }
      current = pid_t(info.pbi_ppid)
    }
    return false
  }
}

extension AXUIElement {
  fileprivate subscript<T>(_ attribute: String) -> T? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success ? value as? T : nil
  }
}
