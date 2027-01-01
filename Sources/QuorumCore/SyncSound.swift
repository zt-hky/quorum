import AVFoundation

/// The tracks a meeting may have.
let soundTracks = ["mic", "system"]

extension Library {
    /// The track that is on disk: the recording itself, or the small copy another device sent.
    public func sound(_ id: String, _ track: String) -> URL? {
        [audio(id, track), folder(id).appending(path: "\(track).m4a")].first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Everything said in a meeting as one track of samples: a call that came from the Mac has the others on a track of their own.
    public func spoken(_ id: String) throws -> [Int16] {
        var mix = try sound(id, "mic").map(Self.samples) ?? []
        guard let url = sound(id, "system") else { return mix }
        // Piece by piece: hours of both sides beside each other are more than a phone gives one app.
        var at = 0
        func add(_ part: some Collection<Int16>) {
            if mix.count < at + part.count { mix += repeatElement(0, count: at + part.count - mix.count) }
            for sample in part {
                mix[at] = Int16(clamping: Int(mix[at]) + Int(sample))
                at += 1
            }
        }
        if url.pathExtension == "wav" { add(try Wav.read(url)) } else { try Mixdown.read(url) { add($0) } }
        return mix
    }

    private static func samples(_ url: URL) throws -> [Int16] {
        if url.pathExtension == "wav" { return try Wav.read(url) }
        var out: [Int16] = []
        try Mixdown.read(url) { out += $0 }
        return out
    }
}

public enum Mixdown {
    private static let step: AVAudioFrameCount = 65_536

    /// Both sides of a meeting in one small file: an hour is 14 MB, below what services for speech accept.
    public static func m4a(_ tracks: [URL]) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        try write(tracks, to: url)
        return try Data(contentsOf: url)
    }

    /// The tracks added up, as AAC. False when all of it is digital silence. Read a little at a time, because three hours of samples
    /// would not fit in memory beside the next call.
    @discardableResult
    static func write(_ tracks: [URL], to url: URL) throws -> Bool {
        var isHeard = false
        let inputs = try tracks.map { try AVAudioFile(forReading: $0, commonFormat: .pcmFormatFloat32, interleaved: false) }
        // The file is whole once the writer is gone.
        do {
            let output = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate,
                                                                     AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000])
            let length = inputs.map(\.length).max() ?? 0
            let mix = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: step)!
            let part = AVAudioPCMBuffer(pcmFormat: output.processingFormat, frameCapacity: step)!
            for from in stride(from: 0, to: length, by: Int(step)) {
                try Task.checkCancellation()
                let count = Int(min(AVAudioFramePosition(step), length - from)), sum = mix.floatChannelData![0]
                mix.frameLength = AVAudioFrameCount(count)
                sum.update(repeating: 0, count: count)
                for input in inputs where input.framePosition < input.length {
                    try input.read(into: part, frameCount: AVAudioFrameCount(count))
                    let samples = part.floatChannelData![0]
                    for i in 0..<Int(part.frameLength) {
                        if samples[i] != 0 { isHeard = true }
                        sum[i] = max(-1, min(1, sum[i] + samples[i]))
                    }
                }
                try output.write(from: mix)
            }
        }
        return isHeard
    }

    /// The samples of a sound file at the rate of the app, a piece at a time.
    static func read(_ url: URL, _ take: (UnsafeBufferPointer<Int16>) throws -> Void) throws {
        let input = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: step)!
        while input.framePosition < input.length {
            try input.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            try take(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
        }
    }

    /// Back into the file of a recording, cut or padded to `frames`: AAC does not keep the exact length. More than `slack` samples
    /// short is a file that is not whole. Returns the peaks.
    static func wav(_ m4a: URL, frames: Int, slack: Int, to url: URL) throws -> Data {
        let writer = try TrackWriter(url: url, start: 0)
        var decoded = 0
        try read(m4a) { samples in
            decoded += samples.count
            let count = min(samples.count, frames - writer.frames)
            if count > 0 { try writer.append(Array(samples.prefix(count)), at: Double(writer.frames) / Double(sampleRate)) }
        }
        guard decoded >= frames - slack else { throw CocoaError(.fileReadCorruptFile) }
        writer.finish(frames: frames)
        // Filling up fails quietly on a full disk.
        guard writer.frames == frames else { throw CocoaError(.fileWriteOutOfSpace) }
        return writer.peaks
    }
}
