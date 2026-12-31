import AVFoundation
import AppKit
import ApplicationServices

public enum Permissions {
  public enum Microphone { case unknown, allowed, refused }

  public static var microphone: Microphone {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: .allowed
    case .notDetermined: .unknown
    default: .refused
    }
  }

  public static func askForMicrophone() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

  /// Allows typing into other apps and seeing a modifier key that is pressed in them. Since macOS 27.3 it can be true
  /// although only some apps are allowed; see TextField.Obstacle.notAllowed.
  public static var accessibility: Bool { AXIsProcessTrusted() }

  /// Shows the system's question, once; later it does nothing.
  public static func askForAccessibility() {
    // the constant is a global variable to the compiler, so its text is written out
    _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
  }

  public enum Pane: String { case microphone = "Privacy_Microphone", accessibility = "Privacy_Accessibility", systemAudio = "Privacy_AudioCapture" }

  @MainActor public static func openSettings(_ pane: Pane) {
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") { NSWorkspace.shared.open(url) }
  }
}
