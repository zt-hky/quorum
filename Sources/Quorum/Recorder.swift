import AVFoundation
import AppKit
import CoreAudio
import QuorumCore

/// What is wrong with the running recording, and where.
struct RecordingWarning: Equatable {
    enum Place { case mine, theirs, disk }
    var place: Place, text: String

    /// Where the user can do something about it.
    @MainActor var fix: (() -> Void)? {
        switch place {
        case .mine: Permissions.openSoundInput
        case .theirs: Permissions.openSystemAudio
        case .disk: nil
        }
    }
}

/// Records the microphone and what the Mac plays as two files on one clock. Either side is started again for as long as it takes when
/// its device goes away or falls silent, and what is missing in between is noted.
final class Recorder: @unchecked Sendable {
    struct Levels { var mic: Float = 0, system: Float = 0 }

    /// Writes; never waits for a device.
    private let queue = DispatchQueue(label: "quorum.recorder", qos: .userInitiated)
    /// Open and close the device of one side each. Core Audio may hang in there for half a minute, which must hold up neither the other
    /// side nor the end of the recording.
    private let control = ["mic", "system"].reduce(into: [:]) { $0[$1] = DispatchQueue(label: "quorum.recorder.\($1)", qos: .userInitiated) }
    private let start: Double
    private let folder: URL
    private let writers: [String: TrackWriter]
    // On `queue`:
    private var levels = Levels()
    private var broken: (error: Error, at: Double)?
    private var listener: ((_ track: String, _ samples: [Int16], _ time: Double) -> Void)?
    private var watches: [String: SourceWatch]
    private var missing: [Gap] = []
    private var asleep: Double?
    private var refusal: String?
    private var isStopped = false
    private var sources: [String: SoundSource] = [:]

    private var timers: [DispatchSourceTimer] = []
    private var observers: [NSObjectProtocol] = []

    /// Creates the two files; `openDevices` starts the sound.
    init(library: Library, id: String) throws {
        start = Self.now
        folder = library.folder(id)
        writers = try [
            "mic": TrackWriter(url: library.audio(id, "mic"), start: start),
            "system": TrackWriter(url: library.audio(id, "system"), start: start),
        ]
        watches = ["mic": SourceWatch(now: start, alwaysSends: true), "system": SourceWatch(now: start)]
        watch()
    }

    /// Opens both devices, each on its own queue, so that one that hangs holds up neither the other nor the window. Throws when neither
    /// side can be recorded.
    func openDevices() async throws {
        async let system = openFirst("system")
        async let mic = openFirst("mic")
        // Without a microphone the others are still worth recording; it may be plugged in later.
        if await system != nil, let error = await mic { throw error }
    }

    private func openFirst(_ track: String) async -> Error? {
        await withCheckedContinuation { done in
            control[track]!.async { [self] in
                do {
                    try connect(track)
                    done.resume(returning: nil)
                } catch {
                    queue.sync {
                        if track == "system" { refusal = error.localizedDescription }
                        watches[track]!.failed(Self.now)
                    }
                    done.resume(returning: error)
                }
            }
        }
    }

    /// On the queue of the track. Sound may arrive as soon as a side is open, so everything shared is touched on `queue`.
    private func connect(_ track: String) throws {
        let new = try open(track)
        let isLate = queue.sync {
            if let gap = watches[track]!.opened(Self.now), !isStopped { note(track, gap) }
            if !isStopped { sources[track] = new }
            if track == "system" { refusal = nil }
            return isStopped
        }
        if isLate { new.stop() }
    }

    private func note(_ track: String, _ gap: Range<Double>) {
        missing.append(Gap(track == "mic" ? .microphone : .system, at: max(gap.lowerBound - start, 0), seconds: gap.upperBound - gap.lowerBound))
    }

    /// Set while the Mac refuses system audio, and the recording goes on with the microphone alone.
    var systemError: String? { queue.sync { refusal } }

    /// Runs on while the Mac is awake and stands still while it sleeps.
    static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    var elapsed: Double { Self.now - start }

    /// Peak of each side since the last call.
    func takeLevels() -> Levels {
        queue.sync {
            defer { levels = Levels() }
            return levels
        }
    }

    var error: Error? { failure?.error }
    /// The first write that failed, and when in the recording.
    var failure: (error: Error, at: Double)? { queue.sync { broken } }
    /// macOS hands out pure zeros while the system audio permission is missing.
    var systemIsSilent: Bool { queue.sync { !writers["system"]!.heardAnything } }

    /// What the user should know now: a side that does not come back, or a disk that fills up.
    var warning: RecordingWarning? {
        let lost = queue.sync { watches.filter { $0.value.isLost(Self.now) }.keys }
        if lost.contains("mic") { return .init(place: .mine, text: tr("Your microphone is not heard. Quorum keeps trying.")) }
        let refusal = systemError
        if lost.contains("system"), refusal == nil { return .init(place: .theirs, text: tr("The others are not heard. Quorum keeps trying.")) }
        if case .low(let minutes) = room { return .init(place: .disk, text: tr("The disk is almost full: about \(minutes) minutes are left.")) }
        return refusal.map { .init(place: .theirs, text: $0) }
    }

    /// Read from the disk each time: other apps fill it too.
    var room: DiskRoom {
        let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return free.map(DiskRoom.init) ?? .fine
    }

    /// What the recording does not have so far.
    var gaps: [Gap] {
        let now = elapsed
        return queue.sync {
            missing + watches.compactMap { track, watch in
                guard let since = watch.lostSince(Self.now) else { return nil }
                return Gap(track == "mic" ? .microphone : .system, at: max(since - start, 0), seconds: now - max(since - start, 0))
            }.sorted { $0.at < $1.at }
        }
    }

    private func take(_ track: String, _ samples: [Int16], _ time: Double) {
        guard !samples.isEmpty else { return }
        queue.async { [self] in
            guard !isStopped else { return }
            let peak = Float(samples.reduce(0) { max($0, $1 == .min ? .max : abs($1)) }) / 32767
            if track == "mic" { levels.mic = max(levels.mic, peak) } else { levels.system = max(levels.system, peak) }
            if let gap = watches[track]!.heard(time) { note(track, gap) }
            do { try writers[track]!.append(samples, at: time) } catch { broken = broken ?? (error, max(time - start, 0)) }
            listener?(track, samples, time - start)
        }
    }

    /// Hands every piece of sound on after it is written, with its time in the recording. The listener must return at once.
    func listen(_ listener: ((_ track: String, _ samples: [Int16], _ time: Double) -> Void)?) { queue.async { self.listener = listener } }

    // MARK: Devices

    #if DEBUG
        private var refusals: [String: Int] = [:]
        /// For the benchmark: the device goes silent without a word, and then refuses to open some times.
        func breakDown(_ track: String, refusing times: Int) {
            queue.sync { refusals[track] = times }
            control[track]!.async { [self] in queue.sync { sources[track] }?.stop() }
        }
    #endif

    private func open(_ track: String) throws -> SoundSource {
        #if DEBUG
            let left = queue.sync { refusals[track, default: 0] }
            if left > 0 {
                queue.sync { refusals[track] = left - 1 }
                throw ServiceError("refused for the benchmark")
            }
        #endif
        let handler: AudioHandler = { [weak self] in self?.take(track, $0, $1) }
        let changed: () -> Void = { [weak self] in self?.changed(track) }
        return track == "mic" ? try Microphone(handler, changed) : try SystemTap(handler, changed)
    }

    private func changed(_ track: String) { queue.async { [self] in watches[track]!.changed(Self.now) } }

    private func watch() {
        timers = control.map { track, queue in
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
            timer.setEventHandler { [weak self] in self?.check(track) }
            timer.resume()
            return timer
        }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { self?.asleep = Date.now.timeIntervalSince1970 }
            },
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { [weak self] _ in self?.woke() },
        ]
    }

    /// Devices often come back dead from sleep without saying so.
    private func woke() {
        queue.async { [self] in
            if let asleep { missing.append(Gap(.sleep, at: elapsed, seconds: Date.now.timeIntervalSince1970 - asleep)) }
            asleep = nil
            for track in watches.keys { watches[track]!.changed(Self.now) }
        }
    }

    /// On the queue of the track.
    private func check(_ track: String) {
        let expected = track == "mic" || AudioProcess.othersArePlaying
        let old: SoundSource?? = queue.sync {
            // A system side that never opened is tried again by the clock of its failures, not by silence.
            guard !isStopped, watches[track]!.isDue(Self.now, expected: expected && sources[track] != nil) else { return nil }
            return .some(sources.removeValue(forKey: track))
        }
        guard let old else { return }
        old?.stop()
        queue.sync { watches[track]!.restarted(Self.now) }
        do { try connect(track) } catch {
            queue.sync { watches[track]!.failed(Self.now) }
        }
    }

    /// Ends the recording and returns its length in seconds. Whatever goes wrong here, the sound already written stays.
    func stop(library: Library, id: String) -> Double {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        timers.forEach { $0.cancel() }
        return queue.sync {
            isStopped = true
            for (track, source) in sources { control[track]!.async { source.stop() } }
            sources = [:]
            // After a failed write the recording ends where the sound does; silence up to now would claim more.
            let written = writers.values.map(\.frames).max() ?? 0
            let frames = broken == nil ? max(Int(elapsed * Double(sampleRate)), written) : written
            for (track, writer) in writers {
                writer.finish(frames: frames)
                try? writer.peaks.write(to: library.peaks(id, track))
            }
            return Double(writers.values.map(\.frames).max() ?? 0) / Double(sampleRate)
        }
    }
}

/// Any input format to 16 kHz mono.
private final class Downsampler {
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

typealias AudioHandler = (_ samples: [Int16], _ time: Double) -> Void

private protocol SoundSource: AnyObject { func stop() }

/// Calls back when a setting of the audio system changes, until it is released.
private final class SystemListener {
    private var address: AudioObjectPropertyAddress
    private let object: AudioObjectID, action: () -> Void
    private var block: AudioObjectPropertyListenerBlock = { _, _ in }

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ action: @escaping () -> Void) {
        self.object = object
        self.action = action
        address = AudioProcess.address(selector)
        // Weak, because Swift may hand over another block object at removal, and then this one stays registered.
        block = { [weak self] _, _ in self?.action() }
        AudioObjectAddPropertyListenerBlock(object, &address, .global(), block)
    }

    deinit { AudioObjectRemovePropertyListenerBlock(object, &address, .global(), block) }
}

/// The default input. A new one is made after every change: an engine that lost its device keeps the old format.
private final class Microphone: SoundSource {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?, listener: SystemListener?

    init(_ handler: @escaping AudioHandler, _ changed: @escaping () -> Void) throws {
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard let downsampler = Downsampler(format) else { throw ServiceError(tr("No microphone was found. Connect one and try again.")) }
        engine.inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, when in
            let list = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            handler(downsampler.convert(list, frames: Int(buffer.frameLength)), AVAudioTime.seconds(forHostTime: when.hostTime))
        }
        engine.prepare()
        do { try engine.start() } catch {
            engine.inputNode.removeTap(onBus: 0)
            throw error
        }
        // Plugging in headphones stops the engine; the recorder goes on with the new default input.
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in changed() }
        listener = SystemListener(AudioProcess.system, kAudioHardwarePropertyDefaultInputDevice, changed)
    }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        listener = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Everything the Mac plays except this app, through a Core Audio process tap (no virtual driver, no screen recording).
private final class SystemTap: SoundSource {
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var listeners: [SystemListener] = []
    private let queue = DispatchQueue(label: "quorum.tap", qos: .userInteractive)

    init(_ handler: @escaping AudioHandler, _ changed: @escaping () -> Void) throws {
        do { try begin(handler) } catch {
            stop()
            throw error
        }
        // Another output may play at another rate, and the tap would go on with the old one.
        listeners = [SystemListener(AudioProcess.system, kAudioHardwarePropertyDefaultOutputDevice, changed),
                     SystemListener(tap, kAudioTapPropertyFormat, changed)]
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw ServiceError(tr("macOS did not allow recording system audio (\(step), code \(status)).")) }
    }

    private func begin(_ handler: @escaping AudioHandler) throws {
        let own = AudioProcess.object(pid: getpid())
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: own.map { [$0] } ?? [])
        description.name = "Quorum"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap), "tap")

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format), "format")
        guard let input = AVAudioFormat(streamDescription: &format), let downsampler = Downsampler(input) else {
            throw ServiceError(tr("The format of the system audio could not be read."))
        }

        // The tap is the only input: with the output device in the list, a headset would add its own microphone here.
        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Quorum",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        try check(AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device), "device")
        try check(AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, data, time, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: data))
            guard let first = list.first, first.mNumberChannels > 0 else { return }
            let frames = Int(first.mDataByteSize) / 4 / Int(first.mNumberChannels)
            handler(downsampler.convert(list, frames: frames), AVAudioTime.seconds(forHostTime: time.pointee.mHostTime))
        }, "proc")
        try check(AudioDeviceStart(device, proc), "start")
    }

    func stop() {
        listeners = []
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        proc = nil
        device = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
    }
}

/// Audio clients as Core Audio sees them: who uses the microphone, without listening to it.
enum AudioProcess {
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func object(pid: pid_t) -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid, object = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    static func all() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }

    static func flag(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool {
        var address = address(selector), value: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    static func pid(_ object: AudioObjectID) -> pid_t {
        var address = address(kAudioProcessPropertyPID), value: pid_t = 0, size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : 0
    }

    static func bundleID(_ object: AudioObjectID) -> String {
        var address = address(kAudioProcessPropertyBundleID), value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return "" }
        return value?.takeRetainedValue() as String? ?? ""
    }

    static var othersArePlaying: Bool {
        all().contains { pid($0) != getpid() && flag($0, kAudioProcessPropertyIsRunningOutput) }
    }
}
