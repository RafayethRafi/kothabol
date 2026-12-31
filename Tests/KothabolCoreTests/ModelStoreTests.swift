import CryptoKit
import Foundation
import Network
import Testing

@testable import KothabolCore

/// A web server for one file that can cut, change and refuse.
private final class Server: @unchecked Sendable {
  enum Mode { case good, cut(Int, after: Double), changed, status(Int), endless, ignoresRanges, insecureRedirect }
  private let listener: NWListener, body: Data, lock = NSLock()
  private var mode = Mode.good, asked: [String] = []

  init(_ body: Data) async throws {
    self.body = body
    listener = try NWListener(using: .tcp, on: .any)
    let ready = AsyncStream<Void> { stream in listener.stateUpdateHandler = { if case .ready = $0 { stream.yield(); stream.finish() } } }
    listener.newConnectionHandler = { [weak self] in self?.answer($0) }
    listener.start(queue: .global())
    for await _ in ready {}
  }
  deinit { listener.cancel() }

  var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/file.gz")! }
  func set(_ new: Mode) { lock.withLock { mode = new } }
  var ranges: [String] { lock.withLock { asked } }

  private func answer(_ connection: NWConnection) {
    connection.start(queue: .global())
    connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, _, _ in
      let request = String(decoding: data ?? Data(), as: UTF8.self)
      let range = request.split(separator: "\r\n").first { $0.lowercased().hasPrefix("range:") }.map(String.init) ?? "none"
      let mode = lock.withLock { () -> Mode in asked.append(range); return self.mode }
      var from = Int(range.split(separator: "=").last?.split(separator: "-").first ?? "") ?? 0
      var head = "", content = body
      switch mode {
      case .status(let code): head = "HTTP/1.1 \(code) No\r\nContent-Length: 0\r\n"; content = Data()
      case .insecureRedirect: head = "HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:1/other\r\nContent-Length: 0\r\n"; content = Data()
      default:
        if case .ignoresRanges = mode { from = 0 }
        if case .changed = mode { content[content.count / 2] ^= 1 }
        if case .endless = mode { content += Data(count: 1 << 20) }
        content = content.dropFirst(from)
        head = "HTTP/1.1 \(from > 0 ? "206 Partial" : "200 OK")\r\nContent-Length: \(content.count)\r\n"
        if case .cut(let count, _) = mode { content = content.prefix(count) }
      }
      connection.send(content: Data((head + "Connection: close\r\n\r\n").utf8) + content, completion: .contentProcessed { _ in
        if case .cut(_, let time) = mode { DispatchQueue.global().asyncAfter(deadline: .now() + time) { connection.cancel() } } else { connection.cancel() }
      })
    }
  }
}

private func hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

@Suite(.serialized) struct ModelStoreTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: "kothabol-\(UUID().uuidString)")
  private let plain: Data, packed: Data

  init() throws {
    plain = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 7)) })
    // gzip, written by the system's own tool
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: "plain")
    try plain.write(to: file)
    let gzip = Process()
    gzip.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
    gzip.arguments = [file.path]
    try gzip.run()
    gzip.waitUntilExit()
    packed = try Data(contentsOf: folder.appending(path: "plain.gz"))
  }

  private func store(_ server: Server, size: Int? = nil) -> ModelStore {
    let file = Manifest.File(size: size ?? plain.count, sha256: hex(plain), packedSize: packed.count, packedSHA256: hex(packed))
    let manifest = Manifest(repository: "r", revision: "v", files: ["a.tzf": file, Manifest.voiceActivity: file], languages: ["en": "a.tzf"])
    let url = server.url
    return ModelStore(manifest: manifest, folder: folder.appending(path: UUID().uuidString), address: { _ in url })
  }

  @Test func aDownloadIsCheckedAndUnpacked() async throws {
    let server = try await Server(packed), store = store(server), steps = Steps()
    defer { withExtendedLifetime(server) {} }
    #expect(!store.isReady("en") && store.missingBytes("en") == 2 * packed.count)
    try await store.download("en") { steps.add($0) }
    #expect(store.isReady("en") && store.missingBytes("en") == 0)
    #expect(try Data(contentsOf: store.verified("a.tzf")) == plain)
    #expect(steps.all.last == 1 && steps.all == steps.all.sorted())
    try store.remove("en", keeping: [])
    #expect(!store.isReady("en") && store.has(Manifest.voiceActivity))
  }

  /// If the connection breaks at once, macOS can throw away what had arrived but was not handed over yet. Then there is
  /// less to go on from, but it must be exactly what is in the file.
  @Test(arguments: [0, 0.5]) func aCutDownloadGoesOnWhereItEnded(time: Double) async throws {
    let server = try await Server(packed), store = store(server)
    defer { withExtendedLifetime(server) {} }
    server.set(.cut(1000, after: time))
    await #expect(throws: ModelError.offline) { try await store.download("en") { _ in } }
    #expect(!store.has("a.tzf"))
    let part = try #require(try FileManager.default.contentsOfDirectory(at: store.folder.appending(path: "Partial"), includingPropertiesForKeys: nil).first)
    let kept = try Data(contentsOf: part)
    #expect(kept == packed.prefix(kept.count) && (kept.count == 1000 || time == 0))
    server.set(.good)
    try await store.download("en") { _ in }
    #expect(try Data(contentsOf: store.verified("a.tzf")) == plain)
    #expect(server.ranges[1].lowercased() == (kept.isEmpty ? "none" : "range: bytes=\(kept.count)-"))
  }

  @Test func aServerWithoutRangesStartsAgain() async throws {
    let server = try await Server(packed), store = store(server)
    server.set(.cut(1000, after: 0.5))
    try? await store.download("en") { _ in }
    server.set(.ignoresRanges)
    try await store.download("en") { _ in }
    #expect(try Data(contentsOf: store.verified("a.tzf")) == plain)
  }

  @Test func wrongFilesAreNeverInstalled() async throws {
    let server = try await Server(packed), store = store(server)
    server.set(.changed)
    await #expect(throws: ModelError.damaged("a.tzf")) { try await store.download("en") { _ in } }
    server.set(.endless)
    await #expect(throws: ModelError.self) { try await store.download("en") { _ in } }
    server.set(.status(404))
    await #expect(throws: ModelError.server(404)) { try await store.download("en") { _ in } }
    server.set(.insecureRedirect)
    await #expect(throws: ModelError.self) { try await store.download("en") { _ in } }
    #expect(!store.has("a.tzf"))
    // it unpacks to more than was promised
    let small = self.store(server, size: 1000)
    server.set(.good)
    await #expect(throws: ModelError.damaged("a.tzf")) { try await small.download("en") { _ in } }
    #expect(!small.has("a.tzf"))
  }

  @Test func damageOnTheDiskIsFoundBeforeLoading() async throws {
    let server = try await Server(packed), store = store(server)
    defer { withExtendedLifetime(server) {} }
    try await store.download("en") { _ in }
    var bytes = plain
    bytes[1234] ^= 4
    try bytes.write(to: store.path("a.tzf"))
    #expect(throws: ModelError.damaged("a.tzf")) { try store.verified("a.tzf") }
    #expect(throws: ModelError.missing("a.tzf")) { try store.verified("a.tzf") }
    #expect(throws: ModelError.unknown("b.tzf")) { try store.verified("b.tzf") }
  }

  @Test func cancellingPauses() async throws {
    let server = try await Server(packed), store = store(server)
    let task = Task { try await store.download("en") { _ in } }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    try await store.download("en") { _ in }
    #expect(store.isReady("en"))
  }

  /// About 35 MB from the real server, so only when asked for.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["KOTHABOL_TEST_NETWORK"] != nil)) func theRealServerAnswers() async throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let store = ModelStore(manifest: try Manifest(contentsOf: root.appending(path: "Resources/models.json")), folder: folder.appending(path: "real"))
    let half = Steps(), task = Task { try await store.download("en") { half.add($0) } }
    while (half.all.last ?? 0) < 0.3, !task.isCancelled { try await Task.sleep(for: .milliseconds(20)) }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    let rest = Steps()
    try await store.download("en") { rest.add($0) }
    #expect((rest.all.first ?? 0) > 0.25, "it goes on, and does not begin again")
    _ = try (store.verified("en-ru-uk.tzf"), store.verified(Manifest.voiceActivity))
    try FileManager.default.removeItem(at: folder)
  }

  @Test func theOfficialListIsComplete() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let manifest = try Manifest(contentsOf: root.appending(path: "Resources/models.json"))
    #expect(manifest.languages["en"] == "en-ru-uk.tzf" && manifest.languages["bn"] == "bn.tzf")
    #expect(manifest.languages.values.allSatisfy { manifest.files[$0] != nil } && manifest.files[Manifest.voiceActivity] != nil)
    #expect(manifest.files.values.allSatisfy { $0.sha256.count == 64 && $0.packedSHA256.count == 64 && $0.size > 0 })
  }
}

private final class Steps: @unchecked Sendable {
  private let lock = NSLock()
  private var steps: [Double] = []
  func add(_ step: Double) { lock.withLock { steps.append(step) } }
  var all: [Double] { lock.withLock { steps } }
}
