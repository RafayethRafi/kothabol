import CryptoKit
import Foundation

/// The official model files: models.json, with the pinned revision, sizes and checksums.
public struct Manifest: Decodable, Sendable {
  public struct File: Decodable, Equatable, Sendable {
    public var size: Int
    public var sha256: String
    public var packedSize: Int
    public var packedSHA256: String

    enum CodingKeys: String, CodingKey { case size, sha256, packedSize = "gz_size", packedSHA256 = "gz_sha256" }

    public init(size: Int, sha256: String, packedSize: Int, packedSHA256: String) {
      (self.size, self.sha256, self.packedSize, self.packedSHA256) = (size, sha256, packedSize, packedSHA256)
    }
  }

  public static let voiceActivity = "silero_vad.onnx"

  public var repository: String
  public var revision: String
  public var files: [String: File]
  /// Language code to the file that has it.
  public var languages: [String: String]

  public init(repository: String, revision: String, files: [String: File], languages: [String: String]) {
    (self.repository, self.revision, self.files, self.languages) = (repository, revision, files, languages)
  }

  public init(contentsOf url: URL) throws { self = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url)) }

  func url(_ name: String) -> URL { URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/models/\(name).gz")! }
}

public enum ModelError: Error, Equatable, Sendable {
  case unknown(String)
  case missing(String)
  /// The file is not the official one: cut, changed or damaged.
  case damaged(String)
  case server(Int)
  case offline
  case diskFull
  case other(String)
}

/// The model files on this Mac. Nothing here uses the network but `download`.
public final class ModelStore: Sendable {
  public let manifest: Manifest
  public let folder: URL
  private let address: @Sendable (String) -> URL

  /// `address`: where a file is, for tests.
  public init(manifest: Manifest, folder: URL, address: (@Sendable (String) -> URL)? = nil) {
    (self.manifest, self.folder) = (manifest, folder)
    self.address = address ?? { manifest.url($0) }
  }

  /// The files a language needs.
  public func files(for language: String) -> [String] { manifest.languages[language].map { [$0, Manifest.voiceActivity] } ?? [] }

  // the checksum is part of the path: another version is another file, and none changes under a running recognition
  public func path(_ name: String) -> URL {
    folder.appending(path: manifest.files[name].map { String($0.sha256.prefix(16)) } ?? "unknown").appending(path: name)
  }

  /// Whether the file is there with the right size. `verified` tells more and takes longer.
  public func has(_ name: String) -> Bool { size(path(name)) == manifest.files[name]?.size }

  public func isReady(_ language: String) -> Bool {
    let needed = files(for: language)
    return !needed.isEmpty && needed.allSatisfy(has)
  }

  /// Bytes still to download for a language.
  public func missingBytes(_ language: String) -> Int {
    files(for: language).filter { !has($0) }.reduce(0) { $0 + (manifest.files[$1]?.packedSize ?? 0) }
  }

  /// The path of a file whose checksum is right. The engine would run damaged weights without a word, so this is asked
  /// before each load. A damaged file is removed.
  public func verified(_ name: String) throws -> URL {
    guard let file = manifest.files[name] else { throw ModelError.unknown(name) }
    let url = path(name)
    guard FileManager.default.fileExists(atPath: url.path) else { throw ModelError.missing(name) }
    guard size(url) == file.size, try checksum(url) == file.sha256 else {
      try? FileManager.default.removeItem(at: url)
      throw ModelError.damaged(name)
    }
    return url
  }

  /// Removes the files only this language needs. `keeping`: languages that stay.
  public func remove(_ language: String, keeping: [String]) throws {
    let kept = Set(keeping.flatMap(files) + [Manifest.voiceActivity])
    for name in files(for: language) where !kept.contains(name) {
      try? FileManager.default.removeItem(at: partial(name))
      if FileManager.default.fileExists(atPath: path(name).path) { try FileManager.default.removeItem(at: path(name)) }
    }
  }

  /// Downloads what is missing for a language. Cancelling the task pauses: the next call goes on where this one ended.
  public func download(_ language: String, progress: @escaping @Sendable (Double) -> Void) async throws {
    let missing = files(for: language).filter { !has($0) }
    guard !files(for: language).isEmpty else { throw ModelError.unknown(language) }
    let total = missing.reduce(0) { $0 + (manifest.files[$1]?.packedSize ?? 0) }
    var before = 0
    for name in missing {
      guard let file = manifest.files[name] else { throw ModelError.unknown(name) }
      let start = before
      try await fetch(name, file) { progress(Double(start + $0) / Double(max(1, total))) }
      before += file.packedSize
    }
    progress(1)
  }

  /// Forgets a download that was begun.
  public func discardPartial(_ language: String) { files(for: language).forEach { try? FileManager.default.removeItem(at: partial($0)) } }

  private func partial(_ name: String) -> URL { folder.appending(path: "Partial").appending(path: "\(manifest.files[name]?.packedSHA256.prefix(16) ?? "")-\(name).gz") }

  private func fetch(_ name: String, _ file: Manifest.File, progress: @escaping @Sendable (Int) -> Void) async throws {
    let part = partial(name), target = path(name)
    do {
      try FileManager.default.createDirectory(at: part.deletingLastPathComponent(), withIntermediateDirectories: true)
      try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
      if (size(part) ?? 0) > file.packedSize { try FileManager.default.removeItem(at: part) }
      if size(part) != file.packedSize { try await Transfer(to: part, limit: file.packedSize, progress: progress).run(address(name)) }
      try Task.checkCancellation()
      guard size(part) == file.packedSize, try checksum(part) == file.packedSHA256 else {
        try? FileManager.default.removeItem(at: part)
        throw ModelError.damaged(name)
      }
      // unpacked under another name first: a file under its own name is always complete
      let fresh = target.deletingLastPathComponent().appending(path: ".\(UUID().uuidString)")
      defer { try? FileManager.default.removeItem(at: fresh) }
      guard try Gzip.unpack(part, to: fresh, limit: file.size) == file.size, try checksum(fresh) == file.sha256 else {
        try? FileManager.default.removeItem(at: part)
        throw ModelError.damaged(name)
      }
      guard rename(fresh.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
      try? FileManager.default.removeItem(at: part)
    } catch {
      // the pieces below know only their temporary files
      if case ModelError.damaged = error { throw ModelError.damaged(name) }
      throw Self.readable(error)
    }
  }

  static func readable(_ error: Error) -> Error {
    switch error {
    case is ModelError, is CancellationError: return error
    case let error as URLError where error.code == .cancelled: return CancellationError()
    case let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut, .dnsLookupFailed, .dataNotAllowed].contains(error.code):
      return ModelError.offline
    case let error as CocoaError where error.code == .fileWriteOutOfSpace: return ModelError.diskFull
    case let error as POSIXError where error.code == .ENOSPC || error.code == .EDQUOT: return ModelError.diskFull
    default: return ModelError.other(error.localizedDescription)
    }
  }
}

private func size(_ url: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil }

func checksum(_ url: URL) throws -> String {
  let file = try FileHandle(forReadingFrom: url)
  defer { try? file.close() }
  var hash = SHA256()
  while let block = try autoreleasepool(invoking: { try file.read(upToCount: 1 << 20) }), !block.isEmpty { hash.update(data: block) }
  return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

/// One download into a file that may have a beginning already. Follows only https, and never writes more than `limit`.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let url: URL
  private let limit: Int
  private let progress: @Sendable (Int) -> Void
  // the session's queue is serial, and `run` touches these only before the task starts
  private var file: FileHandle?
  private var received = 0
  private var problem: Error?
  private var continuation: CheckedContinuation<Void, Error>?

  init(to url: URL, limit: Int, progress: @escaping @Sendable (Int) -> Void) { (self.url, self.limit, self.progress) = (url, limit, progress) }

  func run(_ address: URL) async throws {
    if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
    file = try FileHandle(forWritingTo: url)
    received = Int(try file?.seekToEnd() ?? 0)
    defer { try? file?.close() }
    var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
    request.setValue("Kothabol", forHTTPHeaderField: "User-Agent")
    // the file is packed already; another layer would make its size and the ranges meaningless
    request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    if received > 0 { request.setValue("bytes=\(received)-", forHTTPHeaderField: "Range") }
    let settings = URLSessionConfiguration.ephemeral
    settings.httpCookieStorage = nil
    let session = URLSession(configuration: settings, delegate: self, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }
    let task = session.dataTask(with: request)
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        continuation = $0
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }

  func urlSession(
    _: URLSession, task: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    let secure = newRequest.url?.scheme == "https"
    if !secure { problem = ModelError.other("redirected to an address without https") }
    completionHandler(secure ? newRequest : nil)
  }

  func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    do {
      switch status {
      case 206 where received > 0: break
      case 200:
        // the whole file, whatever was asked for
        try file?.truncate(atOffset: 0)
        received = 0
      default: throw ModelError.server(status)
      }
      completionHandler(.allow)
    } catch {
      problem = problem ?? error
      completionHandler(.cancel)
    }
  }

  func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    do {
      guard received + data.count <= limit else { throw ModelError.damaged(url.lastPathComponent) }
      try file?.write(contentsOf: data)
      received += data.count
      progress(received)
    } catch {
      problem = problem ?? error
      dataTask.cancel()
    }
  }

  func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
    if let error = problem ?? error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    continuation = nil
  }
}
