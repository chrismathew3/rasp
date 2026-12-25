import CoreAudio
import Foundation

/// Small, typed reads of CoreAudio's properties. None of these need permission.
enum AudioHardware {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector, input: Bool = false) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func value<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, input: Bool = false, or zero: T) -> T? {
        var address = address(selector, input: input), value = zero, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func isOn(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Bool { value(object, selector, or: UInt32(0)) == 1 }

    static func text(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var text: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &text) == noErr else { return nil }
        return text?.takeRetainedValue() as String?
    }

    /// Every app CoreAudio knows about.
    static func processes() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static func pid(of process: AudioObjectID) -> pid_t { value(process, kAudioProcessPropertyPID, or: pid_t(-1)) ?? -1 }

    static func device(uid: String) -> AudioDeviceID? {
        var address = address(kAudioHardwarePropertyTranslateUIDToDevice), name = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(system, &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    static func defaultDevice(input: Bool) -> AudioDeviceID? {
        value(system, input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice, or: AudioDeviceID(kAudioObjectUnknown))
            .flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
    }

    static func inputFormat(of device: AudioDeviceID) -> AudioStreamBasicDescription? {
        value(device, kAudioDevicePropertyStreamFormat, input: true, or: AudioStreamBasicDescription())
    }

    static func rate(of device: AudioDeviceID) -> Double { value(device, kAudioDevicePropertyNominalSampleRate, or: 0.0) ?? 0 }
}

/// Calls back when one property changes, for as long as it's kept.
final class PropertyListener: @unchecked Sendable {
    private let object: AudioObjectID
    private let selector: AudioObjectPropertySelector
    private let queue: DispatchQueue
    private let block: AudioObjectPropertyListenerBlock

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, on queue: DispatchQueue, changed: @escaping @Sendable () -> Void) {
        self.object = object; self.selector = selector; self.queue = queue
        block = { _, _ in changed() }
        var address = AudioHardware.address(selector)
        AudioObjectAddPropertyListenerBlock(object, &address, queue, block)
    }

    deinit {
        var address = AudioHardware.address(selector)
        AudioObjectRemovePropertyListenerBlock(object, &address, queue, block)
    }
}
