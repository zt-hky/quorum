import Foundation

public let sampleRate = 16_000
/// Waveform peaks per second.
public let peakRate = 10

/// 16 kHz mono 16-bit WAV that stays playable after a crash: the header is refreshed every few seconds, and `Wav.repair`
/// fixes the rest from the file size.
public final class TrackWriter {
    private let file: FileHandle
    private let start: Double
    private var sinceHeader = 0
    private var peak: Int16 = 0
    private var peakFill = 0
    public private(set) var frames = 0
    public private(set) var peaks = Data()
    /// False until a sample other than digital silence arrives; macOS delivers pure zeros when it withholds system audio.
    public private(set) var heardAnything = false

    /// `start` is the moment both tracks count from, on the same clock as `append(_:at:)`.
    public init(url: URL, start: Double) throws {
        FileManager.default.createFile(atPath: url.path, contents: Wav.header(frames: 0))
        file = try FileHandle(forWritingTo: url)
        // Held until the file is closed, also by a crash: tells another copy of the app that this recording is alive.
        flock(file.fileDescriptor, LOCK_EX | LOCK_NB)
        try file.seekToEnd()
        self.start = start
    }

    /// Late or missing buffers (device change, silent app) become silence, so both tracks stay aligned to the clock.
    public func append(_ samples: [Int16], at time: Double) throws {
        let expected = Int((time - start) * Double(sampleRate))
        if expected > frames + sampleRate / 10 { try fill(to: expected) }
        try write(samples)
    }

    /// Silence up to `end`, to the sample: joined recordings must stay aligned.
    func pad(to end: Int) throws {
        if end > frames { try fill(to: end) }
    }

    /// Fills the track up to `total` when there is room, and closes it. What was written stays whatever happens.
    public func finish(frames total: Int) {
        if total > frames { try? fill(to: total) }
        if peakFill > 0 { closePeak() }
        try? writeHeader()
        try? file.close()
    }

    /// Silence is a hole in the file: a side may have been away for hours, on a disk that is full.
    private func fill(to end: Int) throws {
        do { try file.truncate(atOffset: UInt64(Wav.headerSize + end * 2)) } catch {
            try? file.truncate(atOffset: UInt64(Wav.headerSize + frames * 2))
            throw error
        }
        let block = sampleRate / peakRate
        var left = end - frames
        if peakFill > 0 {
            let taken = min(left, block - peakFill)
            peakFill += taken
            left -= taken
            if peakFill == block { closePeak() }
        }
        peaks.append(Data(count: left / block))
        peakFill += left % block
        try wrote(end - frames)
    }

    private func write(_ samples: [Int16]) throws {
        guard !samples.isEmpty else { return }
        do { try samples.withUnsafeBytes { try file.write(contentsOf: $0) } } catch {
            // A full disk may take half a sample, and all that follows would be noise.
            try? file.truncate(atOffset: UInt64(Wav.headerSize + frames * 2))
            throw error
        }
        for s in samples {
            let a = s == .min ? .max : abs(s)
            if a > peak { peak = a }
            peakFill += 1
            if peakFill == sampleRate / peakRate { closePeak() }
        }
        try wrote(samples.count)
    }

    private func wrote(_ count: Int) throws {
        frames += count
        sinceHeader += count
        if sinceHeader > sampleRate * 5 {
            try writeHeader()
            // Also safe when the battery runs empty.
            try file.synchronize()
        }
    }

    private func closePeak() {
        if peak > 0 { heardAnything = true }
        peaks.append(Wav.level(peak))
        peak = 0
        peakFill = 0
    }

    private func writeHeader() throws {
        sinceHeader = 0
        try file.seek(toOffset: 0)
        try file.write(contentsOf: Wav.header(frames: frames))
        try file.seekToEnd()
    }
}

public enum Wav {
    static let headerSize = 44

    static func header(frames: Int) -> Data {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(clamping: v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: "RIFF".utf8); u32(36 + frames * 2)
        d.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(1); u32(sampleRate); u32(sampleRate * 2); u16(2); u16(16)
        d.append(contentsOf: "data".utf8); u32(frames * 2)
        return d
    }

    /// Perceptual level: quiet speech must still be visible in the waveform.
    static func level(_ peak: Int16) -> UInt8 {
        UInt8((Double(peak) / 32767).squareRoot() * 255)
    }

    /// True while a recorder has the file open, in whatever process.
    static func isBeingWritten(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard flock(file.fileDescriptor, LOCK_SH | LOCK_NB) != 0 else {
            flock(file.fileDescriptor, LOCK_UN)
            return false
        }
        return errno == EWOULDBLOCK
    }

    /// Rewrites the header from the real file size and returns the number of frames.
    @discardableResult
    public static func repair(_ url: URL) throws -> Int {
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let frames = max(0, (Int(try file.seekToEnd()) - headerSize) / 2)
        try file.seek(toOffset: 0)
        try file.write(contentsOf: header(frames: frames))
        return frames
    }

    /// Samples of a file written by `TrackWriter`.
    public static func read(_ url: URL) throws -> [Int16] {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let count = max(0, (data.count - headerSize) / 2)
        // Without room on the disk a file may not even have a header.
        guard count > 0 else { return [] }
        return [Int16](unsafeUninitializedCapacity: count) { buffer, initialized in
            data.copyBytes(to: UnsafeMutableRawBufferPointer(buffer), from: headerSize..<headerSize + count * 2)
            initialized = count
        }
    }

    /// A track nothing was heard on, as long as the other one. The file stays sparse on disk.
    static func writeSilence(frames: Int, to url: URL) throws {
        try header(frames: frames).write(to: url)
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.truncate(atOffset: UInt64(headerSize + frames * 2))
    }

    public static func write(_ samples: [Int16], to url: URL) throws {
        var data = header(frames: samples.count)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        try data.write(to: url)
    }

    public static func peaks(of samples: [Int16]) -> Data {
        let step = sampleRate / peakRate
        return Data(stride(from: 0, to: samples.count, by: step).map { i in
            level(samples[i..<min(i + step, samples.count)].reduce(0) { max($0, $1 == .min ? .max : abs($1)) })
        })
    }

    /// The peaks of a file, a minute at a time: a recording of hours does not have to fit in memory.
    public static func peaks(in url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: UInt64(headerSize))
        var out = Data()
        while let part = try file.read(upToCount: sampleRate * 60 * 2), !part.isEmpty {
            out += peaks(of: part.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) })
        }
        return out
    }

    public static func floats(_ samples: some Collection<Int16>) -> [Float] { samples.map { Float($0) / 32768 } }
}
