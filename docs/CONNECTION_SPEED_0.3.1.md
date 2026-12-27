# Pocket Transfer 0.3.1 connection changes

This local build changes Wi-Fi retry scheduling, not Bluetooth pairing or the camera media protocol.

- A failed scan or association without a fallback attempt waits 750 ms before retrying, instead of entering eight readiness checks.
- After association, the readiness window remains eight seconds. Polling pauses are 250 ms instead of one second.
- TCP readiness checks wait for a usable camera-side address and network identity. Their one-second timeout is unchanged.
- Retry and polling deadlines use a monotonic clock and respect cancellation.
- Logs include preparation, Bluetooth pairing, Wi-Fi, camera listing, storage resolution and library-display timings.
- Wi-Fi restoration, VPN settings, media files and download behavior are unchanged.

Validation: 138 Swift tests passed, including 10 connection-policy tests. Release build and local signature verification passed. New files passed formatting checks using a compatible local configuration; the repository's existing configuration is not readable by the installed Swift 6.1.2 formatter.

Hardware validation is pending renewed macOS Bluetooth authorization after local signing. No measured connection-speed improvement is claimed yet. Previous logs show that camera registration and media listing also consume time; their protocol pacing is unchanged in this build.
