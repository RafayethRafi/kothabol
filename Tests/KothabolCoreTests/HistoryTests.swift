import Foundation
import Testing

@testable import KothabolCore

@Suite struct HistoryTests {
  @Test func findsInBothLanguages() throws {
    let history = try History(file: nil)
    try history.add("Send the 100% report.", language: "en", app: "Mail", date: .init(timeIntervalSince1970: 1))
    try history.add("আমি বাংলায় কথা বলি।", language: "bn", app: "Notes", date: .init(timeIntervalSince1970: 2))
    #expect(try history.entries().map(\.app) == ["Notes", "Mail"])
    #expect(try history.entries(matching: "REPORT send").count == 1)
    #expect(try history.entries(matching: "বাংলায়").count == 1)
    // the same letter written as one sign or as two
    #expect(try history.entries(matching: "বাংলা\u{09DF}").count == 1 && history.entries(matching: "বাংলা\u{09AF}\u{09BC}").count == 1)
    #expect(try history.entries(matching: "100%").count == 1 && history.entries(matching: "%x").isEmpty && history.entries(matching: "'; DROP").isEmpty)
  }

  @Test func deletes() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "kothabol-\(UUID().uuidString)/history.db")
    let history = try History(file: file), first = try history.add("secret words", language: "en", app: "", date: .init(timeIntervalSince1970: 1))
    try history.add("two", language: "en", app: "", date: .init(timeIntervalSince1970: 100))
    try history.delete(first)
    #expect(try history.entries().map(\.text) == ["two"])
    #expect(try Data(contentsOf: file).range(of: Data("secret words".utf8)) == nil)
    try history.delete(olderThan: .init(timeIntervalSince1970: 101))
    #expect(try history.entries().isEmpty)
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
  }
}
