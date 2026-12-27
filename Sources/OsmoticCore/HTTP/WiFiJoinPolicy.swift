import Foundation

public enum WiFiJoinPolicy {
    public static let retryDelay: Duration = .milliseconds(750)
    public static let readinessWindow: Duration = .seconds(8)
    public static let pollInterval: Duration = .milliseconds(250)

    public static func shouldWaitForReadiness(associated: Bool, fallbackAttempted: Bool, alreadyOnCamera: Bool) -> Bool {
        associated || fallbackAttempted || alreadyOnCamera
    }

    public static func mayProbeCamera(
        currentSSID: String?, cameraSSID: String, secured: Bool, ip: String?, previousIP: String?
    ) -> Bool {
        guard let ip, ip.hasPrefix("192.168.2."),
            let host = UInt8(ip.dropFirst("192.168.2.".count)), host > 1, host < 255
        else { return false }
        if let currentSSID, !currentSSID.isEmpty { return currentSSID == cameraSSID && secured }
        guard let previousIP else { return true }
        return !previousIP.hasPrefix("192.168.2.") || ip != previousIP
    }

    public static func waitUntilReady(
        until deadline: ContinuousClock.Instant,
        pollInterval: Duration = pollInterval,
        isReady: () -> Bool
    ) async throws -> Bool {
        let clock = ContinuousClock()
        while clock.now < deadline {
            try Task.checkCancellation()
            let ready = isReady()
            try Task.checkCancellation()
            if ready { return true }
            try await clock.sleep(until: min(deadline, clock.now.advanced(by: pollInterval)))
        }
        try Task.checkCancellation()
        return false
    }
}
