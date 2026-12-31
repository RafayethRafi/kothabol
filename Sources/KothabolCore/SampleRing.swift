import CSampleRing

/// Takes samples from one audio callback to one reader; see sample_ring.h.
public final class SampleRing: @unchecked Sendable {
  /// For the audio callback, which must not touch Swift objects. Valid as long as this object.
  public let pointer: OpaquePointer

  public init(capacity: Int) {
    guard let ring = sample_ring_new(capacity) else { fatalError("no memory for \(capacity) samples") }
    pointer = ring
  }

  deinit { sample_ring_free(pointer) }

  public func write(_ samples: [Float]) {
    samples.withUnsafeBufferPointer { if let base = $0.baseAddress { sample_ring_write(pointer, base, $0.count, 1) } }
  }

  /// Everything written since the last call, at most `limit` samples.
  public func read(limit: Int = 1 << 16) -> [Float] {
    [Float](unsafeUninitializedCapacity: limit) { buffer, count in
      count = buffer.baseAddress.map { sample_ring_read(pointer, $0, limit) } ?? 0
    }
  }

  public func clear() { sample_ring_clear(pointer) }
  public var written: UInt64 { sample_ring_written(pointer) }
  public var dropped: UInt64 { sample_ring_dropped(pointer) }
  /// The loudest sample since the last call, for a level meter.
  public func takePeak() -> Float { sample_ring_take_peak(pointer) }
}
