import Testing
@testable import ReaderCore

/// Specification 3.0 (refresh): besides launch and return to the app, the app refreshes every 10 minutes (#479).
struct AutomaticRefreshIntervalTests {
    @Test func theAutomaticRefreshRunsEveryTenMinutes() {
        #expect(FeedRefreshController.automaticInterval == .seconds(10 * 60))
    }
}
