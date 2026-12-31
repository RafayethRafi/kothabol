import Foundation

/// Notices that the app's file was replaced or moved while it runs, as an update does. macOS then compares the
/// permissions with the new file, and can refuse everything without a word until the app is started again.
public struct OwnFile: Sendable {
  private let path: String
  private let before: [Int]?

  public init(path: String? = Bundle.main.executablePath) {
    self.path = path ?? ""
    before = Self.mark(self.path)
  }

  public var hasChanged: Bool { Self.mark(path) != before }

  private static func mark(_ path: String) -> [Int]? {
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return [Int(info.st_dev), Int(info.st_ino), info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, Int(info.st_size)]
  }
}
