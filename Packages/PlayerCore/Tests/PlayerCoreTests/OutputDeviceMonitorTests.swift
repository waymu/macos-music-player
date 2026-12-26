import CoreAudio
import Testing
@testable import PlayerCore

/// Real device switches can't be simulated; these check the listener wiring and what a change reports.
@MainActor
@Suite("OutputDeviceMonitor")
struct OutputDeviceMonitorTests {
    private final class Counter { var count = 0 }

    /// Reads the real default output device, so it's off where real-time tests are (CI, no device).
    @Test(.enabled(if: TestAudio.realTimeTestsEnabled))
    func reportsRouteChangesAndWatchesTheDefaultDevice() {
        let counter = Counter()
        let monitor = OutputDeviceMonitor { counter.count += 1 }
        if let device = AudioDevices.defaultOutputDevice() {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDataSource, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain
            )
            #expect(monitor.watchedDevice == (AudioObjectHasProperty(device, &address) ? device : nil))
        }
        monitor.defaultDeviceDidChange()
        monitor.dataSourceDidChange()
        #expect(counter.count == 2)
    }

    @Test func monitorsCanComeAndGo() {
        for _ in 0..<3 {
            let counter = Counter()
            _ = OutputDeviceMonitor { counter.count += 1 }
        }
    }

    @Test func engineForwardsRouteChangesToItsDelegate() throws {
        let (engine, spy) = try TestAudio.makeEngine()
        engine.outputRouteDidChange()
        #expect(spy.deviceChanges == 1)
    }
}
