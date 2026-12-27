import Foundation

/// The on-disk format of a cached waveform: a fixed header, then level 0's minimums and maximums. Coarser levels
/// aren't stored; they're rebuilt on load (well under a millisecond). Little-endian, like every Apple platform.
///
/// | Offset | Size | Field |
/// |---|---|---|
/// | 0 | 4 | magic `SMPW` |
/// | 4 | 4 | format version (``version``) |
/// | 8 | 8 | sample rate (Float64) |
/// | 16 | 8 | frame count (Int64) |
/// | 24 | 4 | frames per bucket (UInt32) |
/// | 28 | 4 | bucket count *n* (UInt32) |
/// | 32 | 8 | track file size (Int64), from its ``FileStamp`` |
/// | 40 | 8 | track modification date, milliseconds since 1970 (Int64) |
/// | 48 | 8 | FNV-1a hash of bytes 0..<48 and the payload (UInt64) |
/// | 56 | 2*n* | minimums (Int16) |
/// | 56 + 2*n* | 2*n* | maximums (Int16) |
///
/// A 5-minute 44.1 kHz track has 51,680 buckets: 56 + 206,720 bytes.
enum WaveformCacheFile {
    static let version: UInt32 = 1
    static let headerSize = 56
    private static let magic = Array("SMPW".utf8)

    enum Invalid: Error, Equatable {
        /// Written for another version of the file (size or date differ): the track changed.
        case stale
        /// Not a waveform of this format version, truncated, or damaged.
        case corrupt
        /// Valid, but made with another base bucket size than the analyzer's.
        case otherBucketSize
    }

    static func encode(_ peaks: WaveformPeaks, stamp: FileStamp) -> Data {
        let level = peaks.levels[0]
        var data = Data(capacity: headerSize + 4 * level.count)
        data.append(contentsOf: magic)
        append(version, to: &data)
        append(peaks.sampleRate.bitPattern, to: &data)
        append(Int64(peaks.frameCount), to: &data)
        append(UInt32(clamping: level.framesPerBucket), to: &data)
        append(UInt32(clamping: level.count), to: &data)
        append(stamp.size, to: &data)
        append(milliseconds(stamp.modifiedAt), to: &data)
        var payload = Data(capacity: 4 * level.count)
        level.minimums.withUnsafeBytes { payload.append(contentsOf: $0) }
        level.maximums.withUnsafeBytes { payload.append(contentsOf: $0) }
        append(hash(data, payload), to: &data)
        data.append(payload)
        return data
    }

    /// The peaks in `data`, if it's a valid file for the track as `stamp` describes it, made with the analyzer's
    /// `bucketSize` as the base.
    ///
    /// The stored bucket size may be the base doubled any number of times: long tracks get coarser level-0 buckets
    /// (``WaveformPeaks/bucketSize(forFrameCount:base:maximumBuckets:)``), and the lookup happens before decoding,
    /// when the track's frame count isn't known (reading it would mean opening the audio file on every hit).
    /// Any such size is a valid pyramid of the track; other sizes come from an analyzer with another base.
    static func decode(_ data: Data, stamp: FileStamp, bucketSize: Int) throws(Invalid) -> WaveformPeaks {
        guard data.count >= headerSize, data.prefix(4).elementsEqual(magic), read(UInt32.self, at: 4, in: data) == version
        else { throw .corrupt }
        let sampleRate = Double(bitPattern: read(UInt64.self, at: 8, in: data))
        let frameCount = read(Int64.self, at: 16, in: data)
        let framesPerBucket = Int(read(UInt32.self, at: 24, in: data))
        let count = Int(read(UInt32.self, at: 28, in: data))
        guard sampleRate.isFinite, sampleRate > 0, frameCount > 0, framesPerBucket > 0,
              frameCount / Int64(framesPerBucket) + (frameCount % Int64(framesPerBucket) == 0 ? 0 : 1) == Int64(count),
              data.count == headerSize + 4 * count
        else { throw .corrupt }
        let payload = data.dropFirst(headerSize)
        guard hash(data.prefix(48), payload) == read(UInt64.self, at: 48, in: data) else { throw .corrupt }
        guard read(Int64.self, at: 32, in: data) == stamp.size, read(Int64.self, at: 40, in: data) == milliseconds(stamp.modifiedAt)
        else { throw .stale }
        guard isPyramidMultiple(framesPerBucket, of: bucketSize) else { throw .otherBucketSize }
        return WaveformPeaks(
            sampleRate: sampleRate, frameCount: Int(frameCount), bucketSize: framesPerBucket,
            quantizedMinimums: values(in: payload.prefix(2 * count)), quantizedMaximums: values(in: payload.suffix(2 * count))
        )
    }

    /// Whether `stored` is `base` × 2^k for some k ≥ 0.
    static func isPyramidMultiple(_ stored: Int, of base: Int) -> Bool {
        guard base > 0, stored >= base, stored % base == 0 else { return false }
        let ratio = stored / base
        return ratio & (ratio - 1) == 0
    }

    /// Milliseconds since 1970, the precision of the database's stamps (see `ArtworkDiskCache.key`).
    static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private static func append(_ value: some FixedWidthInteger, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    private static func read<T: FixedWidthInteger>(_: T.Type, at offset: Int, in data: Data) -> T {
        data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
    }

    private static func values(in bytes: Data) -> [Int16] {
        bytes.withUnsafeBytes { raw in
            [Int16](unsafeUninitializedCapacity: raw.count / 2) { buffer, initialized in
                let count = raw.count / 2
                UnsafeMutableRawBufferPointer(buffer).copyMemory(from: UnsafeRawBufferPointer(rebasing: raw[..<(2 * count)]))
                initialized = count
            }
        }
    }

    /// 64-bit FNV-1a of the header fields and the payload: cheap, and catches damage that leaves the sizes intact.
    private static func hash(_ header: Data, _ payload: Data) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for part in [header, payload] {
            part.withUnsafeBytes { raw in
                for byte in raw {
                    hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3
                }
            }
        }
        return hash
    }
}
