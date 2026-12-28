import CoreAudio
import Foundation

/// Where sound goes: the default output device, and whether it's personal listening (the headphone jack,
/// AirPods or other Bluetooth audio), which pauses when it goes away. Only leaving a personal route pauses, whatever
/// takes over (a display's speakers too), so a configuration change on the same speakers doesn't.
public struct OutputRoute: Equatable, Sendable {
    public var deviceID: UInt32?
    public var isPersonal: Bool

    public init(deviceID: UInt32?, isPersonal: Bool) {
        self.deviceID = deviceID
        self.isPersonal = isPersonal
    }

    /// The route a controller assumes when it can't query devices (tests): nothing personal.
    public static let unknown = OutputRoute(deviceID: nil, isPersonal: false)
}

/// Queries about the system's audio output devices.
public enum AudioDevices {
    /// The current default output and whether it's headphones or Bluetooth audio.
    public static func currentRoute() -> OutputRoute {
        guard let device = defaultOutputDevice() else { return .unknown }
        let transport: UInt32? = property(kAudioDevicePropertyTransportType, of: device, scope: kAudioObjectPropertyScopeGlobal)
        let isPersonal: Bool = switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            true
        case kAudioDeviceTransportTypeBuiltIn:
            // The built-in device also drives the headphone jack; its data source tells them apart.
            property(kAudioDevicePropertyDataSource, of: device, scope: kAudioDevicePropertyScopeOutput) == fourCharCode("hdpn")
        default:
            false
        }
        return OutputRoute(deviceID: device, isPersonal: isPersonal)
    }

    static func defaultOutputDevice() -> AudioDeviceID? {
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

/// Reports output routing changes that `AVAudioEngineConfigurationChange` can miss: a new default output
/// device, and the default device's data source changing (built-in speakers ⇄ headphone jack), which
/// keeps the same device and format.
///
/// Callbacks arrive on the main queue. Create it on the main actor and keep it alive while needed.
@MainActor
public final class OutputDeviceMonitor {
    private let onChange: @MainActor () -> Void
    /// The device whose data source is being watched.
    private(set) var watchedDevice: AudioDeviceID?
    // Stored as blocks so the same block object is passed when removing the listeners.
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var dataSourceListener: AudioObjectPropertyListenerBlock?

    private static let defaultDeviceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private static let dataSourceAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyDataSource,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    public init(onChange: @escaping @MainActor () -> Void) {
        self.onChange = onChange
        let defaultDeviceListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.defaultDeviceDidChange() }
        }
        var address = Self.defaultDeviceAddress
        let status = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, defaultDeviceListener)
        if status == noErr {
            self.defaultDeviceListener = defaultDeviceListener
        } else {
            Log.playback.error("Can't observe the default output device (\(status))")
        }
        watchDataSource(of: AudioDevices.defaultOutputDevice())
    }

    isolated deinit {
        watchDataSource(of: nil)
        if let defaultDeviceListener {
            var address = Self.defaultDeviceAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, defaultDeviceListener)
        }
    }

    func defaultDeviceDidChange() {
        watchDataSource(of: AudioDevices.defaultOutputDevice())
        onChange()
    }

    func dataSourceDidChange() {
        onChange()
    }

    /// Moves the data-source listener to `device` (only devices that have one, like the built-in output).
    private func watchDataSource(of device: AudioDeviceID?) {
        guard device != watchedDevice else { return }
        var address = Self.dataSourceAddress
        if let watchedDevice, let dataSourceListener {
            AudioObjectRemovePropertyListenerBlock(watchedDevice, &address, .main, dataSourceListener)
        }
        watchedDevice = nil
        dataSourceListener = nil
        guard let device, AudioObjectHasProperty(device, &address) else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.dataSourceDidChange() }
        }
        guard AudioObjectAddPropertyListenerBlock(device, &address, .main, listener) == noErr else { return }
        watchedDevice = device
        dataSourceListener = listener
    }
}
