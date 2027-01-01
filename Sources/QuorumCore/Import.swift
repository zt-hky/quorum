import AVFoundation

public struct NoSound: LocalizedError {
    public var errorDescription: String? { tr("This file has no sound.") }
}

extension Library {
    /// An audio or video file as a new meeting recorded in a room: its sound is the microphone track, the call track is silent.
    public func importRecording(_ url: URL) async throws -> Meeting {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { throw NoSound() }
        // When it was recorded, if the file says so; a copy keeps the older of its two file dates.
        var date = try await asset.load(.creationDate)?.load(.dateValue)
        if date == nil {
            let values = try url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            date = [values.creationDate, values.contentModificationDate].compactMap { $0 }.min()
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? NoSound() }

        var meeting = try create(title: url.deletingPathExtension().lastPathComponent, app: nil, at: date ?? .now)
        do {
            let writer = try TrackWriter(url: audio(meeting.id, "mic"), start: 0)
            while let buffer = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let samples = try block.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
                try writer.append(samples, at: Double(writer.frames) / Double(sampleRate))
            }
            if reader.status == .failed { throw reader.error ?? NoSound() }
            writer.finish(frames: writer.frames)
            guard writer.frames > 0 else { throw NoSound() }
            // Like a recording without system audio.
            try Wav.writeSilence(frames: writer.frames, to: audio(meeting.id, "system"))
            try writer.peaks.write(to: peaks(meeting.id, "mic"))
            try Data(count: writer.peaks.count).write(to: peaks(meeting.id, "system"))
            // A title from a file is as good as typed: the minutes must not replace it.
            meeting.titleEdited = true
            meeting.duration = Double(writer.frames) / Double(sampleRate)
            meeting.state = .recorded
            try save(meeting)
            return meeting
        } catch {
            try? FileManager.default.removeItem(at: folder(meeting.id))
            throw error
        }
    }
}
