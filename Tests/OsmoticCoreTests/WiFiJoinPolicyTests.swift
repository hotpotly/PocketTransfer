import Testing
@testable import OsmoticCore

@Suite struct WiFiJoinPolicyTests {
    @Test func missingNetworkRetriesWithoutDHCPWait() {
        #expect(!WiFiJoinPolicy.shouldWaitForReadiness(associated: false, fallbackAttempted: false, alreadyOnCamera: false))
        #expect(WiFiJoinPolicy.retryDelay < .seconds(1))
        #expect(WiFiJoinPolicy.readinessWindow == .seconds(8))
        #expect(WiFiJoinPolicy.pollInterval == .milliseconds(250))
    }

    @Test func retainsReadinessWindowAfterJoining() {
        #expect(WiFiJoinPolicy.shouldWaitForReadiness(associated: true, fallbackAttempted: false, alreadyOnCamera: false))
        #expect(WiFiJoinPolicy.shouldWaitForReadiness(associated: false, fallbackAttempted: true, alreadyOnCamera: false))
        #expect(WiFiJoinPolicy.shouldWaitForReadiness(associated: false, fallbackAttempted: false, alreadyOnCamera: true))
    }

    @Test func knownCameraNeedsSecuredAssociationAndAddress() {
        #expect(probe(ssid: "camera", secured: true, ip: "192.168.2.42"))
        #expect(!probe(ssid: "home", secured: true, ip: "192.168.2.42"))
        #expect(!probe(ssid: "camera", secured: false, ip: "192.168.2.42"))
    }

    @Test(
        arguments: [
            nil, "169.254.1.2", "192.168.50.42", "192.168.2.0", "192.168.2.1", "192.168.2.255", "192.168.2.256", "192.168.2.2.3",
        ] as [String?])
    func skipsTCPProbeUntilDHCPReady(_ ip: String?) {
        #expect(!probe(ssid: "camera", secured: true, ip: ip))
    }

    @Test func hiddenSSIDRequiresNetworkTransition() {
        for ssid in [nil, ""] as [String?] {
            #expect(!probe(ssid: ssid, secured: true, ip: "192.168.2.42"))
            #expect(probe(ssid: ssid, secured: true, ip: "192.168.2.43"))
            #expect(
                WiFiJoinPolicy.mayProbeCamera(
                    currentSSID: ssid, cameraSSID: "camera", secured: true,
                    ip: "192.168.2.42", previousIP: "192.168.50.42"))
            #expect(
                WiFiJoinPolicy.mayProbeCamera(
                    currentSSID: ssid, cameraSSID: "camera", secured: true,
                    ip: "192.168.2.42", previousIP: nil))
        }
    }

    @Test func returnsImmediatelyWhenReady() async throws {
        var calls = 0
        let ready = try await WiFiJoinPolicy.waitUntilReady(until: .now.advanced(by: .seconds(1))) {
            calls += 1
            return true
        }
        #expect(ready)
        #expect(calls == 1)
    }

    @Test func pollsUntilReadyWithoutWaitingFullWindow() async throws {
        var calls = 0
        let ready = try await WiFiJoinPolicy.waitUntilReady(
            until: .now.advanced(by: .seconds(1)), pollInterval: .milliseconds(1)
        ) {
            calls += 1
            return calls == 3
        }
        #expect(ready)
        #expect(calls == 3)
    }

    @Test func deadlineStopsReadinessPolling() async throws {
        let ready = try await WiFiJoinPolicy.waitUntilReady(
            until: .now.advanced(by: .milliseconds(10)), pollInterval: .milliseconds(1)
        ) { false }
        #expect(!ready)
        var calls = 0
        let expired = try await WiFiJoinPolicy.waitUntilReady(until: .now.advanced(by: .seconds(-1))) {
            calls += 1
            return true
        }
        #expect(!expired)
        #expect(calls == 0)
    }

    @Test func cancelledWaitStopsBeforeProbe() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await WiFiJoinPolicy.waitUntilReady(until: .now.advanced(by: .seconds(8))) {
                Issue.record("Cancelled attempt must not probe the camera")
                return true
            }
        }
        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test func cancellationDuringProbeDoesNotReportSuccess() async {
        let task = Task {
            try await WiFiJoinPolicy.waitUntilReady(until: .now.advanced(by: .seconds(8))) {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }
        }
        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    private func probe(ssid: String?, secured: Bool, ip: String?) -> Bool {
        WiFiJoinPolicy.mayProbeCamera(
            currentSSID: ssid, cameraSSID: "camera", secured: secured,
            ip: ip, previousIP: "192.168.2.42")
    }
}
