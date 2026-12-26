import Foundation

/// Where the tests run.
enum TestEnvironment {
    /// `SMP_CI` is set to anything but `0` (scripts/ci-test.sh sets it): a hosted runner, a 3-core shared VM with only
    /// a virtual audio device, so hardware-dependent checks (real-time audio, timing bounds) are off there.
    static var isCI: Bool {
        guard let value = ProcessInfo.processInfo.environment["SMP_CI"] else { return false }
        return !value.isEmpty && value != "0"
    }

    /// One cooperative thread (`LIBDISPATCH_COOPERATIVE_POOL_STRICT=1`, scripts/ci-test.sh core-strict): every test
    /// shares that thread, so wall-clock bounds measure queueing behind other tests, not the code under test.
    static var isStrictPool: Bool {
        ProcessInfo.processInfo.environment["LIBDISPATCH_COOPERATIVE_POOL_STRICT"] == "1"
    }
}
