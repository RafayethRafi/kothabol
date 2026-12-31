import Compression
import Foundation

enum Gzip {
  /// Unpacks a .gz file piece by piece and returns the size. It stops above `limit`, so a small file cannot fill the
  /// disk. The caller compares checksums, so the one inside the file is not looked at.
  static func unpack(_ source: URL, to target: URL, limit: Int) throws -> Int {
    let input = try FileHandle(forReadingFrom: source)
    defer { try? input.close() }
    guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
    let output = try FileHandle(forWritingTo: target)
    defer { try? output.close() }

    var pending = try input.read(upToCount: 1 << 16) ?? Data()
    guard let header = headerLength(pending) else { throw ModelError.damaged(source.lastPathComponent) }
    pending = pending.dropFirst(header)

    var written = 0
    let filter = try InputFilter(.decompress, using: .zlib) { (count: Int) -> Data? in
      if !pending.isEmpty {
        let part = Data(pending.prefix(count))
        pending = pending.dropFirst(part.count)
        return part
      }
      return try input.read(upToCount: count)
    }
    while let block = try autoreleasepool(invoking: { try filter.readData(ofLength: 1 << 18) }), !block.isEmpty {
      written += block.count
      guard written <= limit else { throw ModelError.damaged(source.lastPathComponent) }
      try output.write(contentsOf: block)
    }
    return written
  }

  private static func headerLength(_ data: Data) -> Int? {
    let bytes = [UInt8](data)
    guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { return nil }
    let flags = bytes[3]
    var index = 10
    if flags & 4 != 0 { index += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
    for flag in [UInt8(8), 16] where flags & flag != 0 {
      guard index < bytes.count, let end = bytes[index...].firstIndex(of: 0) else { return nil }
      index = end + 1
    }
    if flags & 2 != 0 { index += 2 }
    return index < bytes.count ? index : nil
  }
}
