import Foundation
import Testing

@testable import KothabolSystem

@Suite struct OwnFileTests {
  @Test func noticesAnUpdateAndAMove() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "kothabol-\(UUID().uuidString)"), other = file.appendingPathExtension("new")
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("one".utf8).write(to: file)
    let own = OwnFile(path: file.path)
    #expect(!own.hasChanged)
    // the same size, in the place of the old one
    try Data("two".utf8).write(to: other)
    _ = try FileManager.default.replaceItemAt(file, withItemAt: other)
    #expect(own.hasChanged)
    let next = OwnFile(path: file.path)
    #expect(!next.hasChanged)
    try FileManager.default.removeItem(at: file)
    #expect(next.hasChanged)
  }
}
