import XCTest
@testable import MoxieTimer

/// Offline short circuits. ParallelTimerTests also exercises connected behaviour
/// with an in-memory mirror transport and no Keychain or network access.
@MainActor
final class MoxieLiveTimerTests: MoxieTestCase {
    func makeLive() -> MoxieLiveTimer {
        MoxieLiveTimer(skipKeychainForTesting: true)
    }

    func testNotConnectedByDefaultWithTestSeam() {
        let live = makeLive()
        XCTAssertFalse(live.isActive)
    }

    func testStartedIsNoOpWhenNotActive() {
        let live = makeLive()
        live.started(EntryDraft())
        // No crash, no network task spun up, and nothing about connection state changed.
        XCTAssertFalse(live.isActive)
        XCTAssertNil(live.pendingRemote)
    }

    func testPausedResumedDiscardedAreNoOpsWhenNotActive() {
        let live = makeLive()
        live.paused()
        live.resumed()
        live.discarded()
        XCTAssertFalse(live.isActive)
    }

    func testAbsenceIsDistinctFromMalformedAndPaused() throws {
        XCTAssertNil(try MoxieMCP.readTimer(["running": false]))
        XCTAssertThrowsError(try MoxieMCP.readTimer([:]))
        XCTAssertThrowsError(try MoxieMCP.readTimer(["running": true, "timer": ["timerStart":"?"]]))
        XCTAssertThrowsError(try MoxieMCP.decodeEntries(from: [:]))
        let now = Date.now.formatted(.iso8601)
        let paused = try MoxieMCP.readTimer(["running":false, "timer":["timerStart":now,"pausedAt":now]])
        XCTAssertTrue(paused?.isPaused == true)
    }

    func testPollIsNoOpWhenNotActive() {
        let live = makeLive()
        let timer = TimerStore(settings: makeSettings(), history: HistoryStore())
        live.timer = timer
        live.poll()
        // Nothing to assert beyond "didn't crash / didn't touch the network"; pendingRemote stays clear.
        XCTAssertNil(live.pendingRemote)
    }

    func testIgnoreAndDiscardPendingRemoteAreNoOpsWithNothingPending() {
        let live = makeLive()
        live.ignorePendingRemote()
        live.discardPendingRemote()
        XCTAssertNil(live.pendingRemote)
    }

    func testClearPendingOfferIsAlwaysSafe() {
        let live = makeLive()
        live.clearPendingOffer()
        XCTAssertNil(live.pendingRemote)
    }

    func testDisconnectResetsState() {
        let live = makeLive()
        live.disconnect()
        XCTAssertFalse(live.isConnected)
    }
}

extension MoxieLiveTimerTests {
    /// Exercise the wire format, including the confirmation the real server
    /// requires. A mock implementing only TimerMirrorService cannot catch this.
    func testReviewStopConfirmsMirrorReleaseAndChecksClockAndEntries() async throws {
        let start = Date.now.wholeSecond.addingTimeInterval(-3600)
        let paused = start.addingTimeInterval(2554)
        let clock: [String: Any] = ["id": "paused-clock", "clientId": "A", "clientName": "A",
                                    "timerStart": start.formatted(.iso8601), "pausedAt": paused.formatted(.iso8601)]
        var active = true
        var calls: [String] = []
        let client = MoxieMCP(auth: MCPAuth(skipKeychainForTesting: true)) { payload in
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
            var result: [String: Any] = [:]
            if request["method"] as? String == "tools/call" {
                let params = try XCTUnwrap(request["params"] as? [String: Any])
                let name = try XCTUnwrap(params["name"] as? String)
                calls.append(name)
                switch name {
                case "timer_get":
                    var state: [String: Any] = ["running": false]
                    if active { state["timer"] = clock }
                    result["structuredContent"] = state
                case "timer_discard":
                    let arguments = try XCTUnwrap(params["arguments"] as? [String: Any])
                    guard arguments["confirmDiscard"] as? Bool == true else {
                        throw MoxieMCP.MCPError.tool("confirmDiscard must be true")
                    }
                    active = false
                case "time_entries_list":
                    result["structuredContent"] = ["entries": []]
                default: XCTFail("Unexpected tool \(name)")
                }
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: MCPAuth.resource, statusCode: 200, httpVersion: nil,
                                                         headerFields: ["Content-Type": "application/json"]))
            let reply: [String: Any] = ["jsonrpc": "2.0", "id": request["id"] ?? 0, "result": result]
            return (try JSONSerialization.data(withJSONObject: reply), response)
        }
        let history = HistoryStore()
        let timer = TimerStore(settings: makeSettings(), history: history)
        let live = MoxieLiveTimer(skipKeychainForTesting: true, service: client)
        live.timer = timer
        timer.live = live
        live.poll()
        await live.waitForQueue()
        live.acceptPendingRemote()
        XCTAssertEqual(timer.selected?.session.isRunning, false)
        let outcome = await timer.stopAndSave()
        XCTAssertEqual(outcome, .held)
        XCTAssertEqual(calls, ["timer_get", "timer_get", "timer_discard", "timer_get", "time_entries_list"])
        XCTAssertNil(live.observed)
        XCTAssertFalse(active)
        let row = try XCTUnwrap(history.pending.first)
        XCTAssertTrue(row.editable)
        XCTAssertNil(row.moxieId)
        XCTAssertEqual(row.duration, 2554)
    }

    func testExpiredSessionDoesNotReplayConfirmedDiscard() async throws {
        var attempts = 0
        let client = MoxieMCP(auth: MCPAuth(skipKeychainForTesting: true)) { payload in
            let request = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
            if request["method"] as? String == "tools/call" {
                attempts += 1
                throw MoxieMCP.MCPError.http(404, "Session expired")
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: MCPAuth.resource, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8), response)
        }
        do {
            try await client.timerDiscard()
            XCTFail("An expired session must require a fresh ownership check")
        } catch MoxieMCP.MCPError.http(404, _) {}
        XCTAssertEqual(attempts, 1)
    }

    func testFractionalStartNeverAddsABillableSecond() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000.9)
        var clock = WorkClock(draft: EntryDraft(), session: TimerSession(runningSince: start))
        clock.session.pause(at: start.addingTimeInterval(2554.28))
        let rows = clock.entries(at: .now)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.duration, 2554)
        clock.session.resume(at: start.addingTimeInterval(3000))
        let end = start.addingTimeInterval(3020.8)
        XCTAssertEqual(Billing.tracked(clock.entries(at: end)), 2575)
    }
}
