import Foundation

/// Where the tests run.
enum TestEnvironment {
    /// `SMP_CI` is set to anything but `0` (scripts/ci-test.sh sets it): a hosted runner, a 3-core shared VM without
    /// audio hardware, so hardware-dependent checks (real-time audio, timing bounds) are off there.
    static var isCI: Bool {
        guard let value = ProcessInfo.processInfo.environment["SMP_CI"] else { return false }
        return !value.isEmpty && value != "0"
    }
}
