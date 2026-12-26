import CoreAudio
import Foundation

/// Queries about the system's audio output devices.
public enum AudioDevices {
    /// `true` when sound currently goes to the Mac's built-in speakers (not headphones, AirPods,
    /// displays or other external devices). Used to pause when headphones are disconnected.
    public static func isOutputBuiltInSpeaker() -> Bool {
        guard let device = defaultOutputDevice(),
              let transport: UInt32 = property(kAudioDevicePropertyTransportType, of: device, scope: kAudioObjectPropertyScopeGlobal),
              transport == kAudioDeviceTransportTypeBuiltIn
        else { return false }
        // The built-in device also drives the headphone jack; its data source tells them apart.
        guard let source: UInt32 = property(kAudioDevicePropertyDataSource, of: device, scope: kAudioDevicePropertyScopeOutput) else {
            return true
        }
        return source == fourCharCode("ispk")
    }

    private static func defaultOutputDevice() -> AudioDeviceID? {
        let device: AudioDeviceID? = property(kAudioHardwarePropertyDefaultOutputDevice, of: AudioObjectID(kAudioObjectSystemObject), scope: kAudioObjectPropertyScopeGlobal)
        return device.flatMap { $0 == kAudioObjectUnknown ? nil : $0 }
    }

    private static func property<T: FixedWidthInteger>(_ selector: AudioObjectPropertySelector, of object: AudioObjectID, scope: AudioObjectPropertyScope) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func fourCharCode(_ string: String) -> UInt32 {
        string.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
