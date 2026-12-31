import AppKit
import Carbon.HIToolbox
import KothabolSystem

extension Shortcut {
  /// As the keys are labelled: "right ⌘", "⌃⌥L".
  var name: String {
    switch self {
    case .modifier(let key):
      switch Int(key) {
      case kVK_RightCommand: return "right ⌘"
      case kVK_RightOption: return "right ⌥"
      case kVK_RightControl: return "right ⌃"
      default: return "fn"
      }
    case .combination(let key, let modifiers):
      let flags = NSEvent.ModifierFlags(rawValue: modifiers)
      let signs = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
      return signs + Self.label(key)
    }
  }

  private static func label(_ key: UInt16) -> String {
    let special = [
      kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
      kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11",
      kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]
    if let name = special[Int(key)] { return name }
    guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return "key \(key)" }
    let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
    return data.withUnsafeBytes { raw in
      var dead = UInt32(0), length = 0, characters = [UniChar](repeating: 0, count: 4)
      UCKeyTranslate(
        raw.bindMemory(to: UCKeyboardLayout.self).baseAddress, key, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length,
        &characters)
      return String(utf16CodeUnits: characters, count: length).uppercased()
    }
  }
}
