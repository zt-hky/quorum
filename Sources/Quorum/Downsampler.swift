import AVFoundation
import QuorumCore

/// Any input format to 16 kHz mono.
final class Downsampler {
    private let converter: AVAudioConverter
    private let mono: AVAudioFormat
    private let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(sampleRate), channels: 1, interleaved: true)!

    init?(_ input: AVAudioFormat) {
        guard input.sampleRate > 0, input.channelCount > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: mono, to: output) else { return nil }
        self.mono = mono
        self.converter = converter
    }

    func convert(_ list: UnsafeMutableAudioBufferListPointer, frames: Int) -> [Int16] {
        guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)),
              let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(Double(frames) * output.sampleRate / mono.sampleRate) + 32)
        else { return [] }
        input.frameLength = AVAudioFrameCount(frames)
        let target = input.floatChannelData![0]
        target.update(repeating: 0, count: frames)
        let channels = list.reduce(0) { $0 + Int($1.mNumberChannels) }
        for buffer in list {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let stride = Int(buffer.mNumberChannels), count = min(frames, Int(buffer.mDataByteSize) / 4 / max(stride, 1))
            for c in 0..<stride { for i in 0..<count { target[i] += data[i * stride + c] } }
        }
        if channels > 1 { for i in 0..<frames { target[i] /= Float(channels) } }
        var fed = false
        converter.convert(to: out, error: nil) { _, status in
            status.pointee = fed ? .noDataNow : .haveData
            defer { fed = true }
            return fed ? nil : input
        }
        return Array(UnsafeBufferPointer(start: out.int16ChannelData![0], count: Int(out.frameLength)))
    }
}
