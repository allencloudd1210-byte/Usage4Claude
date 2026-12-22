import XCTest
@testable import Usage4ClaudeCore

final class CodexAccountRefreshPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func shouldFetch(
        _ trigger: CodexAccountRefreshPolicy.Trigger,
        inFlight: Bool = false,
        needsLogin: Bool = false,
        secondsSinceAttempt: TimeInterval? = nil,
        backingOff: Bool = false
    ) -> Bool {
        CodexAccountRefreshPolicy.shouldFetch(
            trigger: trigger,
            isInFlight: inFlight,
            needsLogin: needsLogin,
            lastAttemptAt: secondsSinceAttempt.map { now.addingTimeInterval(-$0) },
            backoff: backingOff
                ? .init(consecutiveFailures: 1, retryNotBefore: now.addingTimeInterval(600))
                : .initial,
            now: now
        )
    }

    func testFirstFetchIsAllowed() {
        XCTAssertTrue(shouldFetch(.automatic))
        XCTAssertTrue(shouldFetch(.userInitiated))
    }

    func testMinimumIntervals() {
        XCTAssertFalse(shouldFetch(.automatic, secondsSinceAttempt: 30))
        XCTAssertTrue(shouldFetch(.automatic, secondsSinceAttempt: 60))
        XCTAssertFalse(shouldFetch(.userInitiated, secondsSinceAttempt: 5))
        XCTAssertTrue(shouldFetch(.userInitiated, secondsSinceAttempt: 30))
    }

    func testOnlyAutomaticFetchesHonourBackoffAndExpiredLogin() {
        XCTAssertFalse(shouldFetch(.automatic, secondsSinceAttempt: 120, backingOff: true))
        XCTAssertFalse(shouldFetch(.automatic, needsLogin: true, secondsSinceAttempt: 120))
        XCTAssertTrue(shouldFetch(.userInitiated, needsLogin: true, secondsSinceAttempt: 120, backingOff: true))
    }

    func testAccountChangeSupersedesInFlightRequest() {
        XCTAssertFalse(shouldFetch(.userInitiated, inFlight: true, secondsSinceAttempt: 20))
        XCTAssertTrue(shouldFetch(.accountChanged, inFlight: true, needsLogin: true, secondsSinceAttempt: 0, backingOff: true))
    }
}
