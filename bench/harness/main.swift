// ovbench: drives a dictation app the way a person would, and times it.
//
// It plays a recording into a virtual input device (BlackHole), presses the
// app's shortcut, and watches the text appear in TextEdit through the
// Accessibility API. Every time is DispatchTime uptime in nanoseconds, the
// same clock as Python's time.monotonic_ns() on macOS, so the Python driver
// can line them up with its own samples.
//
// Commands:
//   ovbench devices
//   ovbench input get | input set <device name>
//   ovbench loopback [--device "BlackHole 2ch"] [--count 10]
//   ovbench textedit <file>            open a file in TextEdit and check its text area can be read
//   ovbench dictate --wav F --speech-end-ms N --key SPEC [--trigger tap|hold] ...
//
// Prints one JSON object on stdout. Needs Accessibility for the process that
// runs it (to post keys and read TextEdit).

import AVFoundation
import AppKit
import ApplicationServices
import CoreAudio
import Foundation

// MARK: - time

var timebase = mach_timebase_info_data_t()
_ = mach_timebase_info(&timebase)
func nowNs() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
func hostToNs(_ h: UInt64) -> UInt64 { h * UInt64(timebase.numer) / UInt64(timebase.denom) }
func nsToHost(_ n: UInt64) -> UInt64 { n * UInt64(timebase.denom) / UInt64(timebase.numer) }
func sleepMs(_ ms: Double) { usleep(useconds_t(max(0, ms) * 1000)) }

struct Failure: Error { let message: String }
func fail(_ m: String) -> Failure { Failure(message: m) }

func emit(_ obj: [String: Any]) {
    let data = try! JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write("\n".data(using: .utf8)!)
}

// MARK: - arguments

struct Args {
    var positional: [String] = []
    var options: [String: String] = [:]
    init(_ argv: ArraySlice<String>) {
        var it = argv.makeIterator()
        while let a = it.next() {
            if a.hasPrefix("--") { options[String(a.dropFirst(2))] = it.next() ?? "" } else { positional.append(a) }
        }
    }
    func string(_ k: String, _ d: String? = nil) throws -> String {
        if let v = options[k] { return v }
        if let d = d { return d }
        throw fail("missing --\(k)")
    }
    func double(_ k: String, _ d: Double? = nil) throws -> Double {
        if let v = options[k] { guard let x = Double(v) else { throw fail("--\(k) is not a number") }; return x }
        if let d = d { return d }
        throw fail("missing --\(k)")
    }
}

// MARK: - audio devices

func property<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector,
                 _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: inout T) -> OSStatus {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value)
}

func allDevices() -> [AudioDeviceID] {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
    var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
    return ids
}

func deviceName(_ id: AudioDeviceID) -> String {
    var name: Unmanaged<CFString>?
    var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let n = name else { return "?" }
    return n.takeRetainedValue() as String
}

func channels(_ id: AudioDeviceID, input: Bool) -> Int {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                          mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput,
                                          mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
    let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
    defer { raw.deallocate() }
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
    let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
    return list.reduce(0) { $0 + Int($1.mNumberChannels) }
}

func findDevice(_ name: String, input: Bool) throws -> AudioDeviceID {
    for id in allDevices() where deviceName(id) == name && channels(id, input: input) > 0 { return id }
    throw fail("no \(input ? "input" : "output") device named \(name)")
}

func defaultInput() -> AudioDeviceID {
    var id = AudioDeviceID(0)
    _ = property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, &id)
    return id
}

func setDefaultInput(_ id: AudioDeviceID) throws {
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var v = id
    let st = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &v)
    if st != noErr { throw fail("could not set the default input: \(st)") }
}

func useDevice(_ unit: AudioUnit, _ id: AudioDeviceID) throws {
    var dev = id
    let st = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                  &dev, UInt32(MemoryLayout<AudioDeviceID>.size))
    if st != noErr { throw fail("could not route audio to device \(id): \(st)") }
}

// MARK: - playback into the virtual device

final class Player {
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    var connected: AVAudioFormat?

    init(device: AudioDeviceID) throws {
        try useDevice(engine.outputNode.audioUnit!, device)
        engine.attach(node)
    }

    /// Starts `buffer` at a fixed host time `leadMs` from now and returns that time in ns.
    func play(_ buffer: AVAudioPCMBuffer, leadMs: Double = 30) throws -> UInt64 {
        if connected != buffer.format {
            engine.stop()
            engine.connect(node, to: engine.mainMixerNode, format: buffer.format)
            connected = buffer.format
        }
        if !engine.isRunning { engine.prepare(); try engine.start() }
        node.stop()
        node.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
        let startHost = mach_absolute_time() + nsToHost(UInt64(leadMs * 1e6))
        node.play(at: AVAudioTime(hostTime: startHost))
        return hostToNs(startHost)
    }
}

func loadWav(_ path: String) throws -> AVAudioPCMBuffer {
    let f = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else {
        throw fail("could not allocate a buffer for \(path)")
    }
    try f.read(into: b)
    return b
}

func clickTrain(count: Int, gapMs: Double, sampleRate: Double = 48000) -> AVAudioPCMBuffer {
    let fmt = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
    let gap = Int(gapMs / 1000 * sampleRate), burst = Int(0.01 * sampleRate)
    let n = AVAudioFrameCount(gap * (count + 1))
    let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: n)!
    b.frameLength = n
    let p = b.floatChannelData![0]
    for i in 0..<Int(n) { p[i] = 0 }
    for k in 0..<count {
        let s = gap * (k + 1)
        for i in 0..<burst { p[s + i] = 0.5 * sin(2 * .pi * 1000 * Float(i) / Float(sampleRate)) }
    }
    return b
}

// MARK: - keys

struct KeySpec {
    var modifiers: CGEventFlags = []
    var key: CGKeyCode?             // nil: a modifier-only shortcut
    var modifierKey: CGKeyCode?     // the physical modifier for a modifier-only shortcut

    static let modifierKeys: [String: (CGKeyCode, UInt64)] = [
        // name: (key code, device-dependent bit | generic flag)
        "rightoption": (61, 0x40 | CGEventFlags.maskAlternate.rawValue),
        "leftoption": (58, 0x20 | CGEventFlags.maskAlternate.rawValue),
        "rightcommand": (54, 0x10 | CGEventFlags.maskCommand.rawValue),
        "leftcommand": (55, 0x08 | CGEventFlags.maskCommand.rawValue),
        "rightcontrol": (62, 0x2000 | CGEventFlags.maskControl.rawValue),
        "leftcontrol": (59, 0x01 | CGEventFlags.maskControl.rawValue),
        "rightshift": (60, 0x04 | CGEventFlags.maskShift.rawValue),
        "leftshift": (56, 0x02 | CGEventFlags.maskShift.rawValue),
    ]
    static let named: [String: CGKeyCode] = ["space": 49, "return": 36, "escape": 53, "f1": 122, "f2": 120, "f3": 99]
    static let letters = Array("asdfhgzxcvbqweryt123465=97-80]ou[ip")   // US layout, key code = index
    static let generic: [String: CGEventFlags] = ["control": .maskControl, "ctrl": .maskControl, "option": .maskAlternate,
                                                  "opt": .maskAlternate, "alt": .maskAlternate, "command": .maskCommand,
                                                  "cmd": .maskCommand, "shift": .maskShift]

    init(_ spec: String) throws {
        let parts = spec.lowercased().split(separator: "+").map(String.init)
        for (i, p) in parts.enumerated() {
            let last = i == parts.count - 1
            if let (code, bits) = KeySpec.modifierKeys[p] {
                modifiers.insert(CGEventFlags(rawValue: bits))
                if parts.count == 1 { modifierKey = code }
            } else if let g = KeySpec.generic[p], !last {
                modifiers.insert(g)
            } else if let c = KeySpec.named[p] {
                key = c
            } else if p.count == 1, let idx = KeySpec.letters.firstIndex(of: Character(p)) {
                key = CGKeyCode(idx)
            } else {
                throw fail("unknown key \(p) in \(spec)")
            }
        }
        if key == nil && modifierKey == nil { throw fail("\(spec) has no key") }
    }

    let source = CGEventSource(stateID: .hidSystemState)

    func down() {
        if let m = modifierKey {
            let e = CGEvent(keyboardEventSource: source, virtualKey: m, keyDown: true)!
            e.type = .flagsChanged; e.flags = modifiers; e.post(tap: .cghidEventTap)
        } else {
            let e = CGEvent(keyboardEventSource: source, virtualKey: key!, keyDown: true)!
            e.flags = modifiers; e.post(tap: .cghidEventTap)
        }
    }

    func up() {
        if let m = modifierKey {
            let e = CGEvent(keyboardEventSource: source, virtualKey: m, keyDown: false)!
            e.type = .flagsChanged; e.flags = []; e.post(tap: .cghidEventTap)
        } else {
            let e = CGEvent(keyboardEventSource: source, virtualKey: key!, keyDown: false)!
            e.flags = modifiers; e.post(tap: .cghidEventTap)
        }
    }

    func tap() { down(); sleepMs(40); up() }
}

// MARK: - TextEdit through Accessibility

func axAttr(_ el: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}

final class TextTarget {
    let app: NSRunningApplication
    let area: AXUIElement

    init() throws {
        guard AXIsProcessTrusted() else { throw fail("this process has no Accessibility permission") }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first else {
            throw fail("TextEdit is not running: run `ovbench textedit <file>` first")
        }
        self.app = app
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let wins = axAttr(root, kAXWindowsAttribute) as? [AXUIElement], !wins.isEmpty else { throw fail("TextEdit has no window") }
        // Search document windows only: macOS can put other windows in front, such as
        // the input-source indicator shown after the input source changes.
        let docs = wins.filter { (axAttr($0, kAXSubroleAttribute) as? String) == "AXStandardWindow" }
        var queue: [AXUIElement] = docs.isEmpty ? wins : docs, found: AXUIElement?
        while !queue.isEmpty && found == nil {
            let el = queue.removeFirst()
            if (axAttr(el, kAXRoleAttribute) as? String) == "AXTextArea" { found = el; break }
            queue += (axAttr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        guard let a = found else { throw fail("no text area in any TextEdit document window") }
        area = a
    }

    var text: String? { axAttr(area, kAXValueAttribute) as? String }

    func clearAndFocus() throws {
        app.activate()
        AXUIElementSetAttributeValue(area, kAXValueAttribute as CFString, "" as CFString)
        AXUIElementSetAttributeValue(area, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        for _ in 0..<100 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier && text == "" { return }
            sleepMs(10)
        }
        throw fail("TextEdit did not come to the front with an empty document")
    }
}

// MARK: - commands

func cmdDevices() {
    let def = defaultInput()
    emit(["devices": allDevices().map { id -> [String: Any] in
        ["id": Int(id), "name": deviceName(id), "inputs": channels(id, input: true),
         "outputs": channels(id, input: false), "default_input": id == def]
    }])
}

func cmdInput(_ a: Args) throws {
    let sub = a.positional.dropFirst().first ?? "get"
    if sub == "set" {
        guard let name = a.positional.dropFirst(2).first else { throw fail("input set <device name>") }
        let before = deviceName(defaultInput())
        try setDefaultInput(try findDevice(name, input: true))
        emit(["default_input": deviceName(defaultInput()), "was": before])
    } else {
        emit(["default_input": deviceName(defaultInput())])
    }
}

/// Plays clicks into the device and records them back from its input side.
/// The offset is how much later a sample shows up, by its input timestamp,
/// than the host time it was scheduled to play at.
func cmdLoopback(_ a: Args) throws {
    let name = try a.string("device", "BlackHole 2ch"), count = Int(try a.double("count", 10)), gap = 500.0
    let out = try findDevice(name, input: false), inp = try findDevice(name, input: true)
    let rec = AVAudioEngine()
    try useDevice(rec.inputNode.audioUnit!, inp)
    let fmt = rec.inputNode.outputFormat(forBus: 0)
    var onsets: [UInt64] = []
    var armed = true
    let lock = NSLock()
    rec.inputNode.installTap(onBus: 0, bufferSize: 256, format: fmt) { buf, when in
        guard when.isHostTimeValid, let p = buf.floatChannelData?[0] else { return }
        for i in 0..<Int(buf.frameLength) {
            let loud = abs(p[i]) > 0.1
            if loud && armed {
                let t = hostToNs(when.hostTime) + UInt64(Double(i) / fmt.sampleRate * 1e9)
                lock.lock(); onsets.append(t); lock.unlock(); armed = false
            } else if !loud && !armed {
                // re-arm only after 100 ms of quiet
                lock.lock(); let last = onsets.last ?? 0; lock.unlock()
                if hostToNs(when.hostTime) + UInt64(Double(i) / fmt.sampleRate * 1e9) > last + 100_000_000 { armed = true }
            }
        }
    }
    rec.prepare(); try rec.start()
    sleepMs(300)
    let player = try Player(device: out)
    let train = clickTrain(count: count, gapMs: gap)
    let start = try player.play(train, leadMs: 50)
    sleepMs(gap * Double(count + 1) + 400)
    rec.stop()
    lock.lock(); let got = onsets; lock.unlock()
    let expected = (1...count).map { start + UInt64(Double($0) * gap * 1e6) }
    var offsets: [Double] = []
    for e in expected {
        if let o = got.first(where: { $0 + 50_000_000 >= e && $0 < e + 200_000_000 }) { offsets.append((Double(o) - Double(e)) / 1e6) }
    }
    let sorted = offsets.sorted()
    emit(["device": name, "input_sample_rate": fmt.sampleRate, "clicks": count, "detected": offsets.count,
          "offset_ms": offsets, "median_ms": sorted.isEmpty ? NSNull() : sorted[sorted.count / 2],
          "min_ms": sorted.first ?? NSNull(), "max_ms": sorted.last ?? NSNull()])
}

func cmdTextEdit(_ a: Args) throws {
    guard let path = a.positional.dropFirst().first else { throw fail("textedit <file>") }
    let url = URL(fileURLWithPath: path)
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: Data()) }
    let cfg = NSWorkspace.OpenConfiguration()
    cfg.activates = true
    let done = DispatchSemaphore(value: 0)
    var err: Error?
    NSWorkspace.shared.open([url], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                            configuration: cfg) { _, e in err = e; done.signal() }
    done.wait()
    if let e = err { throw fail("could not open TextEdit: \(e)") }
    var target: TextTarget?
    for _ in 0..<50 { if let t = try? TextTarget() { target = t; break }; sleepMs(100) }
    guard let t = target else { throw fail("TextEdit opened but its text area could not be read") }
    try t.clearAndFocus()
    emit(["textedit_pid": Int(t.app.processIdentifier), "text": t.text ?? NSNull()])
}

/// One dictation: press, play, press again (or hold and release), then watch
/// TextEdit until the text has not changed for --settle-ms.
func cmdDictate(_ a: Args) throws {
    let wav = try a.string("wav"), speechEndMs = try a.double("speech-end-ms")
    let key = try KeySpec(try a.string("key")), trigger = try a.string("trigger", "tap")
    let device = try a.string("device", "BlackHole 2ch")
    let pressLeadMs = try a.double("press-lead-ms", 500)       // shortcut to first sample
    let stopAfterMs = try a.double("stop-after-ms", 0)         // end of file to the stop press
    let settleMs = try a.double("settle-ms", 2000), timeoutMs = try a.double("timeout-ms", 30000)
    let loopbackMs = try a.double("loopback-ms", 0)            // from `ovbench loopback`

    let target = try TextTarget()
    let player = try Player(device: try findDevice(device, input: false))
    let buf = try loadWav(wav)
    let durationMs = Double(buf.frameLength) / buf.format.sampleRate * 1000
    let leftover = target.text ?? ""   // text that arrived after the last dictation was done with
    try target.clearAndFocus()
    sleepMs(200)

    var changes: [[String: Any]] = []
    var last = target.text ?? ""
    func poll() {
        let t = nowNs()
        if let s = target.text, s != last {
            last = s
            changes.append(["t_ns": t, "len": s.count, "text": s])
        }
    }
    func waitUntil(_ deadline: UInt64) { while nowNs() < deadline { poll(); usleep(2000) } }

    func front() -> String { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }
    let frontAtPress = front()
    let tPress = nowNs()
    if trigger == "hold" { key.down() } else { key.tap() }
    waitUntil(tPress + UInt64(pressLeadMs * 1e6))
    let tPlay = try player.play(buf)
    let tSpeechEnd = tPlay + UInt64((speechEndMs + loopbackMs) * 1e6)
    let tAudioEnd = tPlay + UInt64((durationMs + loopbackMs) * 1e6)
    waitUntil(tAudioEnd + UInt64(stopAfterMs * 1e6))
    let frontAtStop = front()
    let tStop = nowNs()
    if trigger == "hold" { key.up() } else { key.tap() }
    let tTimeout = tStop + UInt64(timeoutMs * 1e6)
    var status = "timeout"
    while nowNs() < tTimeout {
        poll()
        if let lastChange = changes.last?["t_ns"] as? UInt64, lastChange > tStop || !last.isEmpty,
           nowNs() > max(lastChange, tStop) + UInt64(settleMs * 1e6) {
            status = last.isEmpty ? "no_text" : "ok"; break
        }
        usleep(2000)
    }
    if status == "timeout" && changes.isEmpty { status = "no_text" }
    let first = changes.first?["t_ns"] as? UInt64, final_ = changes.last?["t_ns"] as? UInt64
    func rel(_ t: UInt64?) -> Any { t.map { (Double($0) - Double(tSpeechEnd)) / 1e6 } ?? NSNull() }
    emit(["status": status, "text": last, "wav": wav, "trigger": trigger,
          "front_at_press": frontAtPress, "front_at_stop": frontAtStop, "front_at_end": front(),
          "t_press_ns": tPress, "t_play_ns": tPlay, "t_speech_end_ns": tSpeechEnd, "t_audio_end_ns": tAudioEnd,
          "t_stop_ns": tStop, "t_first_text_ns": first ?? NSNull(), "t_final_text_ns": final_ ?? NSNull(),
          "first_text_after_speech_end_ms": rel(first), "final_text_after_speech_end_ms": rel(final_),
          "final_text_after_stop_ms": final_.map { (Double($0) - Double(tStop)) / 1e6 } ?? NSNull(),
          "loopback_ms": loopbackMs, "leftover": leftover,
          "change_times_after_stop_ms": changes.map { (Double($0["t_ns"] as! UInt64) - Double(tStop)) / 1e6 },
          "changes": changes.count > 200 ? Array(changes.suffix(200)) : changes,
          "change_count": changes.count])
}

// MARK: - main

let args = Args(CommandLine.arguments.dropFirst())
do {
    switch args.positional.first {
    case "devices": cmdDevices()
    case "input": try cmdInput(args)
    case "loopback": try cmdLoopback(args)
    case "textedit": try cmdTextEdit(args)
    case "key":   // one tap of a key or shortcut, e.g. to cancel a session that is out of step
        guard let spec = args.positional.dropFirst().first else { throw fail("key SPEC") }
        try KeySpec(spec).tap(); emit(["status": "ok"])
    case "dictate": try cmdDictate(args)
    default: throw fail("usage: ovbench devices | input get|set NAME | loopback | textedit FILE | dictate --wav F --speech-end-ms N --key SPEC")
    }
} catch let f as Failure {
    emit(["status": "error", "error": f.message]); exit(1)
} catch {
    emit(["status": "error", "error": "\(error)"]); exit(1)
}
