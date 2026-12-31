// Part of FluidAudio 0.18.8, Apache License 2.0, changed for Quorum; see NOTICE.
import Accelerate

/// What both models hear: the strength of 128 bands every 10 ms, as NVIDIA NeMo computes it (25 ms windows, pre-emphasis, Slaney filters,
/// natural logarithm). Any stretch can be computed alone, so an hour of sound never has to be held as bands.
struct LogMel {
    static let bands = 128
    /// Samples from one frame to the next.
    static let hop = 160
    private static let size = 512, window = 400, bins = size / 2 + 1, emphasis: Float = 0.97

    private let shape: [Float]
    /// What each frequency adds to a band; a frequency is in two of them at most.
    private let filters: [(bin: Int, band: Int, weight: Float)]
    private let fft = vDSP.FFT(log2n: 9, radix: .radix2, ofType: DSPSplitComplex.self)!

    init() {
        shape = (0..<Self.window).map { 0.5 * (1 - cos(2 * .pi * Float($0) / Float(Self.window - 1))) }
        filters = Self.slaney()
    }

    /// `frames` × 128 numbers, frame by frame. Frame n is centred on sample n × 160; before and after the sound there is silence.
    func callAsFunction(_ samples: [Int16], frames: Range<Int>) -> [Float] {
        let half = Self.size / 2, begin = frames.lowerBound * Self.hop - half
        var sound = [Float](repeating: 0, count: (frames.count - 1) * Self.hop + Self.size)
        // One sample earlier, which the pre-emphasis of the first one needs.
        let from = max(begin, 0), to = min(begin + sound.count, samples.count), before = max(from - 1, 0)
        if from < to {
            var plain = [Float](repeating: 0, count: to - before)
            samples.withUnsafeBufferPointer { vDSP_vflt16($0.baseAddress! + before, 1, &plain, 1, vDSP_Length(plain.count)) }
            vDSP.multiply(1 / 32768, plain, result: &plain)
            if before == from { sound[from - begin] = plain[0] }
            let first = before + 1, count = to - first
            if count > 0 {
                var minus = -Self.emphasis
                plain.withUnsafeBufferPointer { plain in
                    sound.withUnsafeMutableBufferPointer { vDSP_vsma(plain.baseAddress!, 1, &minus, plain.baseAddress! + 1, 1, $0.baseAddress! + (first - begin), 1, vDSP_Length(count)) }
                }
            }
        }

        var power = [Float](repeating: 0, count: frames.count * Self.bins)
        var real = [Float](repeating: 0, count: half), imaginary = real, piece = [Float](repeating: 0, count: Self.size)
        let margin = (Self.size - Self.window) / 2
        power.withUnsafeMutableBufferPointer { power in
            sound.withUnsafeBufferPointer { sound in
                real.withUnsafeMutableBufferPointer { real in
                    imaginary.withUnsafeMutableBufferPointer { imaginary in
                        var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                        for i in 0..<frames.count {
                            let row = power.baseAddress! + i * Self.bins
                            piece.withUnsafeMutableBufferPointer { piece in
                                vDSP_vmul(sound.baseAddress! + i * Self.hop + margin, 1, shape, 1, piece.baseAddress! + margin, 1, vDSP_Length(Self.window))
                                piece.withMemoryRebound(to: DSPComplex.self) { vDSP_ctoz($0.baseAddress!, 2, &split, 1, vDSP_Length(half)) }
                            }
                            fft.forward(input: split, output: &split)
                            // The highest frequency comes packed beside the lowest one.
                            let highest = split.imagp[0]
                            split.imagp[0] = 0
                            vDSP_zvmags(&split, 1, row, 1, vDSP_Length(half))
                            row[half] = highest * highest
                        }
                    }
                }
            }
        }

        var out = [Float](repeating: 0, count: frames.count * Self.bands)
        out.withUnsafeMutableBufferPointer { out in
            power.withUnsafeBufferPointer { power in
                for i in 0..<frames.count {
                    let bands = out.baseAddress! + i * Self.bands, bins = power.baseAddress! + i * Self.bins
                    for f in filters { bands[f.band] += f.weight * bins[f.bin] }
                }
            }
        }
        // vDSP counts everything double, so a power four times.
        var quarter: Float = 0.25, floor: Float = 0x1p-24, count = Int32(out.count)
        out.withUnsafeMutableBufferPointer { out in
            let all = out.baseAddress!
            vDSP_vsmsa(all, 1, &quarter, &floor, all, 1, vDSP_Length(out.count))
            vvlogf(all, all, &count)
        }
        return out
    }

    private static func slaney() -> [(bin: Int, band: Int, weight: Float)] {
        let linear: Float = 200 / 3, corner: Float = 1000, step = log(Float(6.4)) / 27
        func mel(_ hz: Float) -> Float { hz >= corner ? corner / linear + log(hz / corner) / step : hz / linear }
        func hz(_ mel: Float) -> Float { mel >= corner / linear ? corner * exp(step * (mel - corner / linear)) : linear * mel }
        let top = mel(8000), points = (0..<bands + 2).map { hz(Float($0) * top / Float(bands + 1)) }
        var out: [(bin: Int, band: Int, weight: Float)] = []
        for bin in 0..<bins {
            let f = Float(bin) * 16_000 / Float(size)
            for band in 0..<bands {
                let (left, middle, right) = (points[band], points[band + 1], points[band + 2])
                guard f > left, f < right else { continue }
                out.append((bin, band, 2 / (right - left) * (f < middle ? (f - left) / (middle - left) : (right - f) / (right - middle))))
            }
        }
        return out
    }
}
