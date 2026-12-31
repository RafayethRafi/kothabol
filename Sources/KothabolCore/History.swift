import Foundation
import SQLite3

/// What was said, on this Mac only: a small database that the user can search, empty or switch off.
public final class History: @unchecked Sendable {
  public struct Entry: Equatable, Identifiable, Sendable {
    public var id: Int64
    public var date: Date
    public var language: String
    /// The app it was dictated into.
    public var app: String
    public var text: String
  }

  private var database: OpaquePointer?
  private let lock = NSLock()

  /// nil: in memory only.
  public init(file: URL?) throws {
    if let file { try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true) }
    guard sqlite3_open_v2(file?.path ?? ":memory:", &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else { throw problem() }
    // nobody else on this Mac needs to read it
    if let file { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
    // deleted text is overwritten, not only forgotten
    try run("PRAGMA secure_delete = ON")
    try run("CREATE TABLE IF NOT EXISTS entry (id INTEGER PRIMARY KEY, date REAL NOT NULL, language TEXT NOT NULL, app TEXT NOT NULL, text TEXT NOT NULL)")
    try run("CREATE INDEX IF NOT EXISTS entry_date ON entry (date)")
  }

  deinit { sqlite3_close_v2(database) }

  @discardableResult public func add(_ text: String, language: String, app: String, date: Date = .now) throws -> Int64 {
    try lock.withLock {
      try run("INSERT INTO entry (date, language, app, text) VALUES (?, ?, ?, ?)", date.timeIntervalSince1970, language, app, text)
      return sqlite3_last_insert_rowid(database)
    }
  }

  /// The newest first. `search`: every word of it must occur, in any order.
  public func entries(matching search: String = "", limit: Int = 200, before: Date = .distantFuture) throws -> [Entry] {
    let words = search.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace)
    let filter = words.map { _ in " AND text LIKE ? ESCAPE '\\'" }.joined()
    let patterns = words.map { word in "%" + word.reduce(into: "") { if "\\%_".contains($1) { $0 += "\\" }; $0.append($1) } + "%" }
    return try lock.withLock {
      var found: [Entry] = []
      let values: [Any] = [before.timeIntervalSince1970] + patterns + [limit]
      try query("SELECT id, date, language, app, text FROM entry WHERE date < ?\(filter) ORDER BY date DESC, id DESC LIMIT ?", values) { row in
        func text(_ column: Int32) -> String { sqlite3_column_text(row, column).map { String(cString: $0) } ?? "" }
        found.append(
          Entry(id: sqlite3_column_int64(row, 0), date: Date(timeIntervalSince1970: sqlite3_column_double(row, 1)), language: text(2), app: text(3), text: text(4)))
      }
      return found
    }
  }

  public func delete(_ id: Int64) throws { try lock.withLock { try run("DELETE FROM entry WHERE id = ?", id) } }
  public func deleteAll() throws { try lock.withLock { try run("DELETE FROM entry") } }
  public func delete(olderThan date: Date) throws { try lock.withLock { try run("DELETE FROM entry WHERE date < ?", date.timeIntervalSince1970) } }

  private func run(_ statement: String, _ values: Any...) throws { try query(statement, values) { _ in } }

  private func query(_ statement: String, _ values: [Any], row: (OpaquePointer) -> Void) throws {
    var prepared: OpaquePointer?
    guard sqlite3_prepare_v2(database, statement, -1, &prepared, nil) == SQLITE_OK, let prepared else { throw problem() }
    defer { sqlite3_finalize(prepared) }
    for (index, value) in values.enumerated() {
      let place = Int32(index + 1)
      switch value {
      case let value as Double: sqlite3_bind_double(prepared, place, value)
      case let value as Int64: sqlite3_bind_int64(prepared, place, value)
      case let value as Int: sqlite3_bind_int64(prepared, place, Int64(value))
      default: sqlite3_bind_text(prepared, place, "\(value)".precomposedStringWithCanonicalMapping, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
      }
    }
    while true {
      switch sqlite3_step(prepared) {
      case SQLITE_ROW: row(prepared)
      case SQLITE_DONE: return
      default: throw problem()
      }
    }
  }

  private func problem() -> Error { ModelError.other(String(cString: sqlite3_errmsg(database))) }
}
