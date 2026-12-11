import CodexQuotaCore
import CodexQuotaModel
import Darwin
import Foundation

enum Check {
    nonisolated(unsafe) static var failures: [String] = []

    static func fail(_ message: String, file: StaticString = #fileID, line: UInt = #line) {
        failures.append("\(file):\(line) \(message)")
    }

    static func ok(_ condition: Bool, _ message: String = "expected true", file: StaticString = #fileID, line: UInt = #line) {
        if !condition { fail(message, file: file, line: line) }
    }

    static func equal<T: Equatable>(_ actual: T, _ expected: T, file: StaticString = #fileID, line: UInt = #line) {
        if actual != expected { fail("\(actual) != \(expected)", file: file, line: line) }
    }

    static func equal<T: Equatable>(_ actual: T?, _ expected: T, file: StaticString = #fileID, line: UInt = #line) {
        if actual != expected { fail("\(String(describing: actual)) != \(expected)", file: file, line: line) }
    }

    static func close(_ actual: Double, _ expected: Double, accuracy: Double, file: StaticString = #fileID, line: UInt = #line) {
        if abs(actual - expected) > accuracy { fail("\(actual) != \(expected) ± \(accuracy)", file: file, line: line) }
    }

    static func close(_ actual: Double?, _ expected: Double, accuracy: Double, file: StaticString = #fileID, line: UInt = #line) {
        guard let actual else {
            fail("nil != \(expected)", file: file, line: line)
            return
        }
        close(actual, expected, accuracy: accuracy, file: file, line: line)
    }

    static func isNil<T>(_ value: T?, file: StaticString = #fileID, line: UInt = #line) {
        if value != nil { fail("expected nil, got \(String(describing: value))", file: file, line: line) }
    }

    static func notNil<T>(_ value: T?, file: StaticString = #fileID, line: UInt = #line) {
        if value == nil { fail("expected a value", file: file, line: line) }
    }

    static func `throws`(_ operation: () throws -> Void, file: StaticString = #fileID, line: UInt = #line) {
        do {
            try operation()
            fail("expected an error", file: file, line: line)
        } catch {}
    }
}

@main
struct CodexQuotaChecks {
    static func main() async {
        PacingChecks.run()
        BudgetGuideChecks.run()
        UsageChecks.run()
        FormattingChecks.run()
        LibraryNoticeChecks.run()
        QuotaRefreshPolicyChecks.run()
        QuotaAlertChecks.run()
        HistoryChecks.run()
        await AppModelWorkflowChecks.run()
        await RefreshSchedulerChecks.run()
        await SessionChecks.run()
        await AccountDetailsChecks.run()
        if Check.failures.isEmpty {
            print("CodexQuotaChecks passed")
        } else {
            for failure in Check.failures { fputs(failure + "\n", stderr) }
            fputs("\(Check.failures.count) failed\n", stderr)
            exit(1)
        }
    }
}

@MainActor
private final class CheckNotifications: LocalNotificationControlling {
    var permission: LocalNotificationPermission = .authorized
    func refreshPermission() async {}
    func requestPermission() async -> Bool { true }
    func openNotificationSettings() {}
    func deliver(accountLabel: String, event: QuotaAlertEvent) async -> Bool { true }
}

@MainActor
private final class CheckLoginItem: LoginItemControlling {
    var error: String? { nil }
    var canConfigure: Bool { false }
    var isEnabled: Bool { false }
    var needsApproval: Bool { false }
    func refresh() {}
    func setEnabled(_ enabled: Bool) {}
    func openSettings() {}
}

private final class WorkflowState: @unchecked Sendable {
    private let lock = NSLock()
    var refreshResults: [Result<UsageReading, Error>] = []
    var signInResults: [Result<UsageReading, Error>] = []
    var suspendSignIn = false
    var saveFails = false
    var deletionFails = false
    var signInStarts = 0
    private var identifiers = ["account-a", "account-b"]

    func nextRefresh() throws -> UsageReading {
        lock.lock(); defer { lock.unlock() }
        return try refreshResults.removeFirst().get()
    }
    func nextSignIn() async throws -> UsageReading {
        let suspend = beginSignIn()
        if suspend { try await Task.sleep(nanoseconds: 60_000_000_000) }
        return try finishSignIn()
    }
    func beginSignIn() -> Bool {
        lock.lock(); defer { lock.unlock() }
        signInStarts += 1
        return suspendSignIn
    }
    func nextIdentifier() -> String {
        lock.lock(); defer { lock.unlock() }
        return identifiers.removeFirst()
    }
    func finishSignIn() throws -> UsageReading {
        lock.lock(); defer { lock.unlock() }
        return try signInResults.removeFirst().get()
    }
}

@MainActor
enum AppModelWorkflowChecks {
    static func run() async {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CodexQuota-AppModel-\(UUID().uuidString)")
        let historyStore = HistoryStore(directory: root)
        let state = WorkflowState()
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let reading = UsageReading(
            identity: .workflow(type: "chatgpt", email: "person@example.test", planType: "plus"),
            weekly: .workflow(limitId: "codex", limitName: "Codex", planType: "plus", usedPercent: 25, windowDurationMins: QuotaTiming.weeklyMinutes, resetsAt: now.addingTimeInterval(86_400), reached: nil)
        )
        state.refreshResults = [.success(reading), .success(reading)]
        var history = AppHistory(historyStore)
        history.save = { store in
            if state.saveFails { throw QuotaFailure.library("controlled save failure") }
            try historyStore.save(store)
        }
        history.removingAccount = { id, store in
            if state.deletionFails { throw QuotaFailure.library("controlled deletion failure") }
            return try historyStore.removingAccount(id, from: store)
        }
        let service = AppQuotaService(
            refresh: { _ in try state.nextRefresh() },
            signIn: { _, _ in try await state.nextSignIn() },
            signOut: { _ in }
        )
        let model = AppModel(
            history: history, service: service, notifications: CheckNotifications(), loginItem: CheckLoginItem(),
            openBrowser: { _ in Check.fail("workflow check opened a browser") }, now: { now },
            makeID: { state.nextIdentifier() }
        )
        defer { try? FileManager.default.removeItem(at: root) }

        model.addAccount(label: "Personal")
        let first = model.store.accounts[0]
        await waitUntil("initial account refresh") {
            model.latestSample(for: first.id) != nil && !model.isBusy(first.id)
        }
        Check.equal(first.id, "account-a")
        Check.equal(model.latestSample(for: first.id)?.usedPercent, 25)
        model.renameAccount(first.id, label: "Primary")
        Check.equal(model.store.accounts[0].codexHome, first.codexHome)

        state.saveFails = true
        model.renameAccount(first.id, label: "Unsaved")
        Check.notNil(model.libraryNote)
        state.saveFails = false
        model.renameAccount(first.id, label: "Recovered")
        Check.isNil(model.libraryNote)

        model.addAccount(label: "Work")
        let second = model.store.accounts[1]
        await waitUntil("second account refresh") {
            model.latestSample(for: second.id) != nil && !model.isBusy(second.id)
        }
        model.select(first.id)
        Check.equal(model.selectedAccount?.id, first.id)
        let healthyPresentation = model.menuBarPresentation
        state.refreshResults = [.failure(QuotaFailure.refused("controlled refresh"))]
        await model.refresh(first.id)
        Check.equal(model.latestSample(for: first.id)?.usedPercent, 25)
        Check.ok(model.phase[first.id] != .idle)
        Check.ok(model.refreshFailures.contains(first.id))
        Check.equal(model.menuBarPresentation.title, "\(healthyPresentation.title) ⚠︎")
        Check.ok(model.menuBarPresentation.toolTip.contains("Refresh failed; showing the retained reading."))

        state.refreshResults = [.success(reading)]
        await model.refresh(first.id)
        Check.ok(!model.refreshFailures.contains(first.id))
        Check.equal(model.menuBarPresentation, healthyPresentation)

        state.suspendSignIn = true
        model.signIn(first.id)
        await waitUntil("sign-in started") { state.signInStarts == 1 }
        model.cancelSignIn(first.id)
        await waitUntil("sign-in cancelled") { !model.isBusy(first.id) }
        Check.equal(model.latestSample(for: first.id)?.usedPercent, 25)
        Check.ok(!model.isBusy(first.id))
        state.suspendSignIn = false
        state.signInResults = [.success(reading)]
        model.signIn(first.id)
        await waitUntil("sign-in completed") { !model.isBusy(first.id) }
        Check.equal(model.phase[first.id], .idle)
        Check.equal(state.signInStarts, 2)

        model.select(second.id)
        await model.signOut(second.id)
        let beforeRemoval = model.store
        let beforeRemovalBanner = model.banners[second.id]
        Check.equal(model.selectedAccount?.id, second.id)
        Check.ok(model.authRequired.contains(second.id))
        Check.notNil(beforeRemovalBanner)
        state.deletionFails = true
        model.removeAccount(second.id)
        Check.equal(model.store, beforeRemoval)
        Check.equal(model.selectedAccount?.id, second.id)
        Check.equal(
            model.phase[second.id],
            .failed("Couldn't remove Work because its Codex home couldn't be deleted. Check that the home is accessible, then try Remove again.")
        )
        Check.equal(model.banners[second.id], beforeRemovalBanner)
        Check.ok(model.authRequired.contains(second.id))
        state.deletionFails = false
        model.removeAccount(second.id)
        Check.ok(!model.store.accounts.contains { $0.id == second.id })
        Check.equal(model.selectedAccount?.id, first.id)
        Check.isNil(model.phase[second.id])
        Check.isNil(model.banners[second.id])
        Check.ok(!model.authRequired.contains(second.id))
    }

    private static func waitUntil(_ description: String, condition: () -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition() {
            guard ContinuousClock.now < deadline else {
                Check.fail("Timed out waiting for \(description)")
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }
}

enum QuotaAlertChecks {
    static func run() {
        defaultsAndOlderStoresAreCompatible()
        thresholdCrossingsRequireATransitionAndDeduplicate()
        reachedAndReceiptPruningAreWindowScoped()
    }

    static func defaultsAndOlderStoresAreCompatible() {
        let preferences = QuotaAlertPreferences()
        Check.ok(!preferences.enabled)
        Check.equal(preferences.weeklyThreshold, 80)
        Check.equal(QuotaAlertPreferences(enabled: true, weeklyThreshold: 0).weeklyThreshold, 1)
        let json = #"{"version":1,"accounts":[],"samples":[],"appearance":"system"}"#.data(using: .utf8)!
        do {
            let decoded = try JSONDecoder().decode(StoreFile.self, from: json)
            Check.ok(!decoded.alertPreferences.enabled)
            Check.equal(decoded.alertReceipts, [])
        } catch {
            Check.fail("older alert-free store did not decode: \(error)")
        }
    }

    static func thresholdCrossingsRequireATransitionAndDeduplicate() {
        let reset = Date(timeIntervalSince1970: 2_000_000_000)
        let prior = UsageSample.make(accountId: "a", sampledAt: reset.addingTimeInterval(-100), usedPercent: 79, resetsAt: reset)
        let current = UsageSample.make(accountId: "a", sampledAt: reset.addingTimeInterval(-50), usedPercent: 80, resetsAt: reset)
        let preferences = QuotaAlertPreferences(enabled: true, weeklyThreshold: 80)
        let crossing = QuotaAlerts.candidates(
            accountId: "a", previousSample: prior, previousPace: nil, sample: current, pace: nil,
            preferences: preferences, receipts: []
        )
        Check.equal(crossing.map(\.event), [.weeklyThreshold(80)])
        Check.equal(
            QuotaAlerts.candidates(
                accountId: "a", previousSample: nil, previousPace: nil, sample: current, pace: nil,
                preferences: preferences, receipts: []
            ),
            []
        )
        let receipts = QuotaAlerts.addingReceipt(for: crossing[0], deliveredAt: current.sampledAt, to: [], activeResetDates: [reset])
        Check.equal(
            QuotaAlerts.candidates(
                accountId: "a", previousSample: prior, previousPace: nil, sample: current, pace: nil,
                preferences: preferences, receipts: receipts
            ),
            []
        )
        Check.equal(
            QuotaAlerts.candidates(
                accountId: "b", previousSample: UsageSample.make(accountId: "b", sampledAt: prior.sampledAt, usedPercent: 79, resetsAt: reset),
                previousPace: nil,
                sample: UsageSample.make(accountId: "b", sampledAt: current.sampledAt, usedPercent: 80, resetsAt: reset),
                pace: nil, preferences: preferences, receipts: receipts
            ).count,
            1
        )
    }

    static func reachedAndReceiptPruningAreWindowScoped() {
        let reset = Date(timeIntervalSince1970: 2_100_000_000)
        let previous = UsageSample.make(accountId: "a", sampledAt: reset.addingTimeInterval(-100), usedPercent: 90, resetsAt: reset)
        let reached = UsageSample.make(accountId: "a", sampledAt: reset.addingTimeInterval(-50), usedPercent: 100, resetsAt: reset, reached: "limit reached")
        let candidates = QuotaAlerts.candidates(
            accountId: "a", previousSample: previous, previousPace: nil, sample: reached, pace: nil,
            preferences: QuotaAlertPreferences(enabled: true), receipts: []
        )
        Check.equal(candidates.map(\.event), [.reached])
        let obsolete = QuotaAlertReceipt(accountId: "a", resetAt: reset.addingTimeInterval(-604_800), eventId: "reached", deliveredAt: previous.sampledAt)
        Check.equal(QuotaAlerts.prunedReceipts([obsolete], activeResetDates: [reset]), [])
    }
}

enum QuotaRefreshPolicyChecks {
    static func run() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let exactlyStale = now.addingTimeInterval(-QuotaTiming.staleInterval)
        let stale = exactlyStale.addingTimeInterval(-1)
        let fresh = exactlyStale.addingTimeInterval(1)

        Check.ok(shouldRefresh(selectionChanged: true, latestSampledAt: nil, isBusy: false, now: now))
        Check.ok(shouldRefresh(selectionChanged: true, latestSampledAt: stale, isBusy: false, now: now))
        Check.ok(!shouldRefresh(selectionChanged: true, latestSampledAt: fresh, isBusy: false, now: now))
        Check.ok(!shouldRefresh(selectionChanged: true, latestSampledAt: exactlyStale, isBusy: false, now: now))
        Check.ok(!shouldRefresh(selectionChanged: false, latestSampledAt: stale, isBusy: false, now: now))
        Check.ok(
            !shouldRefresh(selectionChanged: true, latestSampledAt: stale, isBusy: true, now: now),
            "an account already refreshing should not refresh again"
        )
        Check.ok(
            !shouldRefresh(selectionChanged: true, latestSampledAt: nil, isBusy: true, now: now),
            "an account already signing in should not refresh"
        )
    }

    private static func shouldRefresh(
        selectionChanged: Bool,
        latestSampledAt: Date?,
        isBusy: Bool,
        now: Date
    ) -> Bool {
        QuotaRefreshPolicy.shouldRefreshAfterSelection(
            selectionChanged: selectionChanged,
            latestSampledAt: latestSampledAt,
            isBusy: isBusy,
            now: now
        )
    }
}

enum LibraryNoticeChecks {
    static func run() {
        saveFailurePersistsUntilAConfirmedRecovery()
        durableNoticesReappearAfterRecovery()
    }

    static func saveFailurePersistsUntilAConfirmedRecovery() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var notice = LibraryNoticeState()
        do {
            try Data().write(to: directory)
            let history = HistoryStore(directory: directory)

            save(.empty(), with: history, notice: &notice)
            Check.equal(notice.displayedNotice, LibraryNoticeState.saveFailureNotice)

            save(.empty(), with: history, notice: &notice)
            Check.equal(notice.displayedNotice, LibraryNoticeState.saveFailureNotice)

            try FileManager.default.removeItem(at: directory)
            save(.empty(), with: history, notice: &notice)
            Check.isNil(notice.displayedNotice)
            Check.ok(FileManager.default.fileExists(atPath: history.fileURL.path))
        } catch {
            Check.fail("save notice recovery failed: \(error)")
        }
    }

    static func durableNoticesReappearAfterRecovery() {
        let durableNotices = [
            "This library uses an unsupported version.",
            "Codex Quota couldn't safely read the library.",
            "The previous library couldn't be read. It was kept for inspection."
        ]
        for durableNotice in durableNotices {
            var notice = LibraryNoticeState(durableNotice: durableNotice)
            Check.equal(notice.displayedNotice, durableNotice)
            notice.saveFailed()
            Check.equal(notice.displayedNotice, LibraryNoticeState.saveFailureNotice)
            notice.saveSucceeded()
            Check.equal(notice.displayedNotice, durableNotice)
        }
    }

    private static func save(_ store: StoreFile, with history: HistoryStore, notice: inout LibraryNoticeState) {
        do {
            try history.save(store)
            notice.saveSucceeded()
        } catch {
            notice.saveFailed()
        }
    }
}

enum RefreshSchedulerChecks {
    static func run() async {
        await selectedRunsFirstAndBackgroundWorkIsBounded()
        await absentSelectionAndEmptyLibraryFollowProductionPolicy()
    }

    static func selectedRunsFirstAndBackgroundWorkIsBounded() async {
        let probe = SchedulerProbe()
        let scheduling = Task {
            await RefreshScheduler.run(
                accountIDs: ["background-1", "selected", "background-2", "background-1", "background-3"],
                selectedID: "selected"
            ) { id in
                await probe.run(id)
            }
        }

        await probe.waitForStartCount(1)
        var snapshot = await probe.snapshot()
        Check.equal(snapshot.started, ["selected"])
        Check.equal(snapshot.active, 1)

        await probe.release("selected")
        await probe.waitForStartCount(3)
        snapshot = await probe.snapshot()
        Check.equal(Set(snapshot.started), Set(["selected", "background-1", "background-2"]))
        Check.equal(snapshot.active, 2)

        await probe.release("background-1")
        await probe.waitForStartCount(4)
        snapshot = await probe.snapshot()
        Check.equal(Set(snapshot.started), Set(["selected", "background-1", "background-2", "background-3"]))
        Check.equal(snapshot.maximumActive, 2)

        await probe.releaseAll()
        await scheduling.value
        snapshot = await probe.snapshot()
        Check.equal(snapshot.started.count, 4)
        Check.equal(snapshot.active, 0)
    }

    static func absentSelectionAndEmptyLibraryFollowProductionPolicy() async {
        let recorder = SchedulerRecorder()
        await RefreshScheduler.run(accountIDs: ["first", "second", "first"], selectedID: "missing") { id in
            await recorder.append(id)
        }
        Check.equal(Set(await recorder.ids), Set(["first", "second"]))
        Check.equal((await recorder.ids).count, 2)

        await RefreshScheduler.run(accountIDs: [], selectedID: "missing") { id in
            await recorder.append(id)
        }
        Check.equal((await recorder.ids).count, 2)
    }
}

actor SchedulerProbe {
    struct Snapshot: Sendable {
        let started: [String]
        let active: Int
        let maximumActive: Int
    }

    private var started: [String] = []
    private var active = 0
    private var maximumActive = 0
    private var gates: [String: CheckedContinuation<Void, Never>] = [:]
    private var startWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func run(_ id: String) async {
        started.append(id)
        active += 1
        maximumActive = max(maximumActive, active)
        resumeSatisfiedStartWaiters()
        await withCheckedContinuation { continuation in
            gates[id] = continuation
        }
        active -= 1
    }

    func waitForStartCount(_ count: Int) async {
        if started.count >= count { return }
        await withCheckedContinuation { continuation in
            startWaiters.append((count, continuation))
        }
    }

    func release(_ id: String) {
        gates.removeValue(forKey: id)?.resume()
    }

    func releaseAll() {
        let continuations = gates.values
        gates.removeAll()
        for continuation in continuations {
            continuation.resume()
        }
    }

    func snapshot() -> Snapshot {
        Snapshot(started: started, active: active, maximumActive: maximumActive)
    }

    private func resumeSatisfiedStartWaiters() {
        var pending: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
        for waiter in startWaiters {
            if started.count >= waiter.count {
                waiter.continuation.resume()
            } else {
                pending.append(waiter)
            }
        }
        startWaiters = pending
    }
}

actor SchedulerRecorder {
    private(set) var ids: [String] = []

    func append(_ id: String) {
        ids.append(id)
    }
}

enum PacingChecks {
    static func run() {
        midnightLondonExample()
        usageStaysOnItsCalendarDay()
        resetDayBudgetUsesHoursUntilReset()
        daylightSavingDaysUseTheirActualHours()
        midnightResetHasNoEmptyDay()
        firstDayStartsAtTheWeeklyReset()
        todayCanBeAheadWhileLaterDaysStillHaveRoom()
        laterDaysAreShort()
        resetInstantIsOutsideTheWindow()
        windowStartIsTheFirstSlice()
        tokenEstimateFillsAnUnknownSlice()
        measuredHistoryBeatsTokenEstimate()
        partialSliceOnlyCountsAsOverWhenTheMinimumAlreadyIs()
        menuTitles()
        menuBarPresentations()
        weekTotalsDeduplicateBuckets()
        completedWeekAverageExcludesCurrentWeek()
        openWeekProvidesFallbackState()
    }

    static func midnightLondonExample() {
        let reset = london(2026, 11, 25, 17)
        let now = london(2026, 11, 24, 12)
        let baseline = UsageSample.make(sampledAt: london(2026, 11, 24, 0), usedPercent: 55, resetsAt: reset)
        let current = UsageSample.make(sampledAt: now, usedPercent: 62, resetsAt: reset)
        let report = Pace.evaluate(now: now, usedPercent: 62, resetsAt: reset, windowDurationMins: 10_080, samples: [baseline, current], buckets: [])
        Check.equal(report?.todayIndex, 6)
        Check.equal(report?.slices.map(\.londonDate), [
            "2026-11-18", "2026-11-19", "2026-11-20", "2026-11-21", "2026-11-22", "2026-11-23", "2026-11-24", "2026-11-25"
        ])
        Check.close(report?.slices[0].end.timeIntervalSince(report!.slices[0].start), 7 * 3_600, accuracy: 0.001)
        Check.close(report?.todayWeeklyPoints, 7, accuracy: 0.001)
        Check.close(report?.todaySlicePercent, 49, accuracy: 0.001)
        Check.equal(report?.todayKind, .measured)
        Check.equal(report?.dayStatus, .on)
        Check.close(report?.expectedTodayPoints, (12.0 / 24.0) * (100.0 / 7.0), accuracy: 0.001)
        Check.equal(report?.futureDays, 1)
        Check.equal(report?.weekHasRoom, true)
        Check.equal(report?.weekLinearStatus, .under)
        Check.equal(LondonClock.calendar().component(.weekday, from: reset), 4)
        Check.ok(LondonClock.resetLine(reset).contains("25 Nov"))
        Check.ok(LondonClock.resetLine(reset).contains("17:00"))
    }

    static func usageStaysOnItsCalendarDay() {
        let reset = london(2026, 12, 4, 17)
        let baseline = UsageSample.make(sampledAt: london(2026, 11, 30, 0), usedPercent: 19, resetsAt: reset)
        let afternoon = UsageSample.make(sampledAt: london(2026, 11, 30, 16), usedPercent: 23, resetsAt: reset)
        let evening = UsageSample.make(sampledAt: london(2026, 11, 30, 20), usedPercent: 23, resetsAt: reset)
        let samples = [baseline, afternoon, evening]
        for now in [afternoon.sampledAt, evening.sampledAt] {
            let report = Pace.evaluate(now: now, usedPercent: 23, resetsAt: reset, windowDurationMins: 10_080, samples: samples, buckets: [])!
            Check.equal(report.slices[report.todayIndex].londonDate, "2026-11-30")
            Check.close(report.todaySlicePercent, 28, accuracy: 0.001)
        }
        let midnight = london(2026, 12, 1, 0)
        let newDay = UsageSample.make(sampledAt: midnight.addingTimeInterval(600), usedPercent: 24, resetsAt: reset)
        let atMidnight = Pace.evaluate(now: midnight, usedPercent: 23, resetsAt: reset, windowDurationMins: 10_080, samples: samples, buckets: [])!
        Check.equal(atMidnight.slices[atMidnight.todayIndex].londonDate, "2026-12-01")
        Check.isNil(atMidnight.todaySlicePercent)
        let report = Pace.evaluate(now: newDay.sampledAt, usedPercent: 24, resetsAt: reset, windowDurationMins: 10_080, samples: samples + [newDay], buckets: [])!
        Check.close(report.todaySlicePercent, 7, accuracy: 0.001)
    }

    static func resetDayBudgetUsesHoursUntilReset() {
        let reset = london(2026, 11, 25, 17)
        let now = london(2026, 11, 25, 12)
        let samples = [
            UsageSample.make(sampledAt: london(2026, 11, 25, 0), usedPercent: 55, resetsAt: reset),
            UsageSample.make(sampledAt: now, usedPercent: 62, resetsAt: reset)
        ]
        let report = Pace.evaluate(now: now, usedPercent: 62, resetsAt: reset, windowDurationMins: 10_080, samples: samples, buckets: [])!
        Check.close(report.sliceBudget, 100 * 17.0 / 168, accuracy: 0.001)
        Check.close(report.todaySlicePercent, 7 / (100 * 17.0 / 168) * 100, accuracy: 0.001)
        Check.close(report.expectedTodayPoints, 100 * 12.0 / 168, accuracy: 0.001)
        Check.equal(report.slices[report.todayIndex].end, reset)
        Check.equal(report.futureDays, 0)
        let previousDay = Pace.evaluate(now: london(2026, 11, 24, 23), usedPercent: 89, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!
        Check.equal(previousDay.weekHasRoom, true) // 11 points cover the final 17 hours, not a full 24-hour day.
        let tooLittle = Pace.evaluate(now: london(2026, 11, 24, 23), usedPercent: 90, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!
        Check.equal(tooLittle.weekHasRoom, false)
    }

    static func daylightSavingDaysUseTheirActualHours() {
        for (reset, day, hours) in [
            (london(2026, 4, 1, 17), london(2026, 3, 29, 12), 23.0),
            (london(2026, 10, 28, 17), london(2026, 10, 25, 12), 25.0)
        ] {
            let report = Pace.evaluate(now: day, usedPercent: 20, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!
            let today = report.slices[report.todayIndex]
            Check.equal(today.start, LondonClock.calendar().startOfDay(for: day))
            Check.close(today.end.timeIntervalSince(today.start), hours * 3_600, accuracy: 0.001)
            Check.close(report.sliceBudget, hours / 168 * 100, accuracy: 0.001)
            Check.equal(Set(report.slices.map(\.londonDate)).count, report.slices.count)
            Check.close(report.slices.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) } / (168 * 3_600) * 100, 100, accuracy: 0.001)
            for pair in zip(report.slices, report.slices.dropFirst()) {
                Check.equal(pair.0.end, pair.1.start)
            }
        }
    }

    static func midnightResetHasNoEmptyDay() {
        let reset = london(2026, 11, 25, 0)
        let report = Pace.evaluate(now: reset.addingTimeInterval(-1), usedPercent: 20, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!
        Check.equal(report.slices.count, 7)
        Check.equal(report.slices.last?.londonDate, "2026-11-24")
        Check.close(report.sliceBudget, 100.0 / 7, accuracy: 0.001)
    }

    static func firstDayStartsAtTheWeeklyReset() {
        let reset = london(2026, 11, 25, 17)
        let start = london(2026, 11, 18, 17)
        let sample = UsageSample.make(sampledAt: start.addingTimeInterval(3_600), usedPercent: 2, resetsAt: reset)
        let report = Pace.evaluate(now: sample.sampledAt, usedPercent: 2, resetsAt: reset, windowDurationMins: 10_080, samples: [sample], buckets: [])!
        Check.equal(report.slices.first?.start, start)
        Check.close(report.sliceBudget, 100 * 7.0 / 168, accuracy: 0.001)
        Check.close(report.todayWeeklyPoints, 2, accuracy: 0.001)
        Check.equal(report.todayKind, .measured)
    }

    static func todayCanBeAheadWhileLaterDaysStillHaveRoom() {
        let reset = london(2026, 11, 25, 17)
        let now = london(2026, 11, 24, 12)
        let samples = [
            UsageSample.make(sampledAt: london(2026, 11, 23, 17), usedPercent: 40, resetsAt: reset),
            UsageSample.make(sampledAt: now, usedPercent: 62, resetsAt: reset)
        ]
        let report = Pace.evaluate(now: now, usedPercent: 62, resetsAt: reset, windowDurationMins: 10_080, samples: samples, buckets: [])
        Check.close(report?.todayWeeklyPoints, 22, accuracy: 0.001)
        Check.equal(report?.dayStatus, .over)
        Check.equal(report?.weekHasRoom, true)
        Check.equal(Pace.menuTitle(todaySlicePercent: report?.todaySlicePercent, todayKind: .measured, dayStatus: .over, weeklyUsed: 62), "154% over")
    }

    static func laterDaysAreShort() {
        let reset = london(2026, 11, 25, 17)
        let now = london(2026, 11, 24, 12)
        let samples = [
            UsageSample.make(sampledAt: london(2026, 11, 23, 17), usedPercent: 68, resetsAt: reset),
            UsageSample.make(sampledAt: now, usedPercent: 90, resetsAt: reset)
        ]
        let report = Pace.evaluate(now: now, usedPercent: 90, resetsAt: reset, windowDurationMins: 10_080, samples: samples, buckets: [])
        Check.equal(report?.dayStatus, .over)
        Check.equal(report?.weekHasRoom, false)
        Check.close(report?.remainingPercent, 10, accuracy: 0.001)
    }

    static func resetInstantIsOutsideTheWindow() {
        let reset = london(2026, 11, 25, 17)
        Check.isNil(Pace.evaluate(now: reset, usedPercent: 10, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: []))
    }

    static func windowStartIsTheFirstSlice() {
        let reset = london(2026, 11, 25, 17)
        let start = reset.addingTimeInterval(-7 * 86_400)
        let report = Pace.evaluate(now: start, usedPercent: 0, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])
        Check.equal(report?.todayIndex, 0)
        Check.equal(report?.slices[0].londonDate, "2026-11-18")
    }

    static func tokenEstimateFillsAnUnknownSlice() {
        let reset = london(2026, 11, 25, 17)
        let now = london(2026, 11, 24, 12)
        let buckets = [
            DailyBucket(startDate: "2026-11-23", tokens: 9_300),
            DailyBucket(startDate: "2026-11-24", tokens: 700)
        ]
        let report = Pace.evaluate(now: now, usedPercent: 62, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: buckets)
        Check.equal(report?.todayKind, .estimated)
        Check.close(report?.todayWeeklyPoints, 62 * 700 / 10_000, accuracy: 0.001)
        Check.equal(report?.dayStatus, .under)
    }

    static func measuredHistoryBeatsTokenEstimate() {
        let reset = london(2026, 11, 25, 17)
        let now = london(2026, 11, 24, 12)
        let samples = [
            UsageSample.make(sampledAt: london(2026, 11, 23, 17), usedPercent: 55, resetsAt: reset),
            UsageSample.make(sampledAt: now, usedPercent: 62, resetsAt: reset)
        ]
        let buckets = [DailyBucket(startDate: "2026-11-24", tokens: 1)]
        let report = Pace.evaluate(now: now, usedPercent: 62, resetsAt: reset, windowDurationMins: 10_080, samples: samples, buckets: buckets)
        Check.equal(report?.todayKind, .measured)
        Check.close(report?.todayWeeklyPoints, 7, accuracy: 0.001)
    }

    static func partialSliceOnlyCountsAsOverWhenTheMinimumAlreadyIs() {
        let reset = london(2026, 11, 25, 17)
        let now = london(2026, 11, 24, 12)
        let quiet = [
            UsageSample.make(sampledAt: london(2026, 11, 24, 1), usedPercent: 60, resetsAt: reset),
            UsageSample.make(sampledAt: now, usedPercent: 62, resetsAt: reset)
        ]
        let quietReport = Pace.evaluate(now: now, usedPercent: 62, resetsAt: reset, windowDurationMins: 10_080, samples: quiet, buckets: [])
        Check.equal(quietReport?.todayKind, .partial)
        Check.equal(quietReport?.dayStatus, .unknown)
        let loud = [
            UsageSample.make(sampledAt: london(2026, 11, 24, 1), usedPercent: 42, resetsAt: reset),
            UsageSample.make(sampledAt: now, usedPercent: 62, resetsAt: reset)
        ]
        let loudReport = Pace.evaluate(now: now, usedPercent: 62, resetsAt: reset, windowDurationMins: 10_080, samples: loud, buckets: [])
        Check.close(loudReport?.todayWeeklyPoints, 20, accuracy: 0.001)
        Check.equal(loudReport?.dayStatus, .over)
    }

    static func menuTitles() {
        Check.equal(Pace.menuTitle(todaySlicePercent: 49, todayKind: .measured, dayStatus: .under, weeklyUsed: 62), "49%")
        Check.equal(Pace.menuTitle(todaySlicePercent: 14, todayKind: .partial, dayStatus: .unknown, weeklyUsed: 62), "62% wk")
        Check.equal(Pace.menuTitle(todaySlicePercent: nil, todayKind: .unknown, dayStatus: .unknown, weeklyUsed: nil), "Quota")
    }

    static func menuBarPresentations() {
        let single = MenuBarPresentation(selectedAccountLabel: "Personal", accountCount: 1, stateTitle: "49%")
        Check.equal(single.title, "49%")
        Check.equal(single.toolTip, "Personal — 49%. Click to view usage.")
        Check.equal(single.accessibilityLabel, "Codex Quota, Personal, 49%. Show usage.")

        let stale = MenuBarPresentation(
            selectedAccountLabel: "Personal",
            accountCount: 1,
            stateTitle: "49%",
            health: .stale
        )
        Check.equal(stale.title, "49% ⚠︎")
        Check.equal(stale.toolTip, "Personal — 49%. This reading is older than 15 minutes. Click to view usage.")
        Check.equal(stale.accessibilityLabel, "Codex Quota, Personal, 49%. This reading is older than 15 minutes. Show usage.")

        let refreshFailed = MenuBarPresentation(
            selectedAccountLabel: "Work",
            accountCount: 2,
            stateTitle: "62% wk",
            health: .refreshFailed
        )
        Check.equal(refreshFailed.title, "Work · 62% wk ⚠︎")
        Check.equal(refreshFailed.toolTip, "Work — 62% wk. Refresh failed; showing the retained reading. Click to view usage.")
        Check.equal(refreshFailed.accessibilityLabel, "Codex Quota, Work, 62% wk. Refresh failed; showing the retained reading. Show usage.")

        let measured = MenuBarPresentation(selectedAccountLabel: "Personal", accountCount: 2, stateTitle: "154% over")
        Check.equal(measured.title, "Personal · 154% over")
        let weekly = MenuBarPresentation(selectedAccountLabel: "Work", accountCount: 2, stateTitle: "62% wk")
        Check.equal(weekly.title, "Work · 62% wk")
        Check.equal(MenuBarPresentation(selectedAccountLabel: "Work", accountCount: 2, stateTitle: "Sign in").title, "Work · Sign in")
        Check.equal(MenuBarPresentation(selectedAccountLabel: "Work", accountCount: 2, stateTitle: "Quota").title, "Work · Quota")
        Check.equal(measured.toolTip, "Personal — 154% over. Click to view usage.")
        Check.equal(measured.accessibilityLabel, "Codex Quota, Personal, 154% over. Show usage.")

        let composedLabel = "👨‍👩‍👧‍👦12345678901Z"
        let long = MenuBarPresentation(selectedAccountLabel: composedLabel, accountCount: 2, stateTitle: "49%")
        Check.equal(long.title, "👨‍👩‍👧‍👦1234567890… · 49%")
        Check.equal(long.toolTip, "\(composedLabel) — 49%. Click to view usage.")
        Check.equal(long.accessibilityLabel, "Codex Quota, \(composedLabel), 49%. Show usage.")

        let empty = MenuBarPresentation(selectedAccountLabel: nil, accountCount: 0, stateTitle: "Quota")
        Check.equal(empty.title, "Quota")
        Check.equal(empty.toolTip, "Codex Quota — click to view usage")
        Check.equal(empty.accessibilityLabel, "Codex Quota, Quota. Show usage.")

        let emptyFailed = MenuBarPresentation(
            selectedAccountLabel: nil,
            accountCount: 0,
            stateTitle: "Quota",
            health: .refreshFailed
        )
        Check.equal(emptyFailed, empty)
    }

    static func weekTotalsDeduplicateBuckets() {
        let now = london(2026, 11, 24, 12)
        let openReset = london(2026, 11, 25, 17)
        let closedReset = london(2026, 11, 18, 17)
        let samples = [
            UsageSample.make(sampledAt: london(2026, 11, 17, 12), usedPercent: 40, resetsAt: closedReset, lifetimeTokens: 10, dailyBuckets: [DailyBucket(startDate: "2026-11-17", tokens: 5)]),
            UsageSample.make(sampledAt: london(2026, 11, 18, 12), usedPercent: 80, resetsAt: closedReset, lifetimeTokens: 20, dailyBuckets: [DailyBucket(startDate: "2026-11-17", tokens: 9)]),
            UsageSample.make(sampledAt: now, usedPercent: 62, resetsAt: openReset, lifetimeTokens: 30, peakDailyTokens: 12, dailyBuckets: [DailyBucket(startDate: "2026-11-24", tokens: 4)])
        ]
        let weeks = UsageStats.weeks(samples: samples, now: now)
        Check.equal(weeks.map(\.usedPercent), [62, 80])
        Check.equal(weeks.map(\.complete), [false, true])
        let totals = UsageStats.totals(samples: samples, now: now)
        Check.equal(totals.lifetimeTokens, Int64(30))
        Check.equal(totals.peakDailyTokens, Int64(12))
        Check.equal(totals.recordedTokens, Int64(13))
        Check.equal(totals.weeks, 2)
        Check.close(totals.completedWeekAveragePercent, 80, accuracy: 0.001)
        Check.close(totals.currentWeekPercent, 62, accuracy: 0.001)
    }

    static func completedWeekAverageExcludesCurrentWeek() {
        let now = london(2026, 11, 24, 12)
        let samples = [
            UsageSample.make(sampledAt: london(2026, 11, 11, 12), usedPercent: 60, resetsAt: london(2026, 11, 12, 17)),
            UsageSample.make(sampledAt: london(2026, 11, 18, 12), usedPercent: 80, resetsAt: london(2026, 11, 19, 17)),
            UsageSample.make(sampledAt: now, usedPercent: 10, resetsAt: london(2026, 11, 26, 17))
        ]
        let initial = UsageStats.totals(samples: samples, now: now)
        Check.close(initial.completedWeekAveragePercent, 70, accuracy: 0.001)
        Check.close(initial.currentWeekPercent, 10, accuracy: 0.001)

        let changedCurrentWeek = samples + [
            UsageSample.make(sampledAt: london(2026, 11, 24, 13), usedPercent: 25, resetsAt: london(2026, 11, 26, 17))
        ]
        let updated = UsageStats.totals(samples: changedCurrentWeek, now: now)
        Check.close(updated.completedWeekAveragePercent, 70, accuracy: 0.001)
        Check.close(updated.currentWeekPercent, 25, accuracy: 0.001)
    }

    static func openWeekProvidesFallbackState() {
        let now = london(2026, 11, 24, 12)
        let openOnly = [
            UsageSample.make(sampledAt: now, usedPercent: 18, resetsAt: london(2026, 11, 26, 17))
        ]
        let totals = UsageStats.totals(samples: openOnly, now: now)
        Check.isNil(totals.completedWeekAveragePercent)
        Check.close(totals.currentWeekPercent, 18, accuracy: 0.001)

        let unavailable = UsageStats.totals(samples: [], now: now)
        Check.isNil(unavailable.completedWeekAveragePercent)
        Check.isNil(unavailable.currentWeekPercent)
    }

    static func london(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) -> Date {
        LondonClock.calendar().date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
}

enum BudgetGuideChecks {
    static func run() {
        let london = PacingChecks.london
        let reset = london(2026, 12, 4, 17).addingTimeInterval(24 * 60 + 16)
        let now = london(2026, 11, 30, 20)
        let week = 7.0 * 86_400
        let fullDay = 100.0 / 7
        let tomorrow = london(2026, 12, 1, 0)
        let futureSeconds = reset.timeIntervalSince(tomorrow)
        // Earlier days exactly used their base budgets; today leaves 72% of a day.
        let unused = fullDay * 0.72
        let used = 100 - (futureSeconds / week * 100 + unused)
        let samples = [
            UsageSample.make(sampledAt: london(2026, 11, 30, 0), usedPercent: used - fullDay * 0.28, resetsAt: reset),
            UsageSample.make(sampledAt: now, usedPercent: used, resetsAt: reset)
        ]
        let pace = Pace.evaluate(now: now, usedPercent: used, resetsAt: reset, windowDurationMins: 10_080, samples: samples, buckets: [])!
        let guide = DailyBudgetGuide(pace: pace)
        let future = guide.days.filter(\.isFuture)
        Check.equal(guide.days.count, 8)
        Check.equal(guide.days.first?.start, pace.windowStart)
        Check.equal(guide.days.filter { !$0.isToday && !$0.isFuture }.count, 3)
        Check.close(guide.days.first { $0.isToday }?.usedPercent, 28, accuracy: 0.001)
        Check.close(guide.bufferWeeklyPoints / fullDay * 100, 72, accuracy: 0.001)
        Check.close(future.first?.guidePercent, 119.328, accuracy: 0.01)
        Check.close(future.last?.guidePercent, 86.534, accuracy: 0.01)
        Check.close(future.reduce(0) { $0 + ($1.guidePercent ?? 0) / 100 * fullDay }, 100 - used, accuracy: 0.001)
        Check.ok(future.allSatisfy { $0.usedPercent == nil })

        // A subsequent 115% day spends 15% of that buffer, leaving 57%.
        let nextUsed = used + fullDay * 1.15
        let nextNow = london(2026, 12, 1, 20)
        let nextSamples = samples + [UsageSample.make(sampledAt: nextNow, usedPercent: nextUsed, resetsAt: reset)]
        let nextPace = Pace.evaluate(now: nextNow, usedPercent: nextUsed, resetsAt: reset, windowDurationMins: 10_080, samples: nextSamples, buckets: [])!
        let nextGuide = DailyBudgetGuide(pace: nextPace)
        Check.close(nextGuide.bufferWeeklyPoints / fullDay * 100, 57, accuracy: 0.001)
        Check.close(nextGuide.days.first { $0.isToday }?.usedPercent, 115, accuracy: 0.001)

        // All previous days count, even if their individual readings are missing.
        let realPace = Pace.evaluate(now: now, usedPercent: 23, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!
        let realGuide = DailyBudgetGuide(pace: realPace)
        Check.isNil(realGuide.days.first { $0.isToday }?.usedPercent)
        Check.close(realGuide.days.filter(\.isFuture).reduce(0) { $0 + ($1.guidePercent ?? 0) / 100 * fullDay }, 77, accuracy: 0.001)

        // Overspending reduces the guide; it must not invent more allowance.
        let tight = DailyBudgetGuide(pace: Pace.evaluate(now: now, usedPercent: 90, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!)
        Check.ok(tight.bufferWeeklyPoints < 0)
        Check.ok(tight.days.filter(\.isFuture).allSatisfy { ($0.guidePercent ?? 0) < $0.basePercent })
        Check.close(tight.days.filter(\.isFuture).reduce(0) { $0 + ($1.guidePercent ?? 0) / 100 * fullDay }, 10, accuracy: 0.001)
        let exhausted = DailyBudgetGuide(pace: Pace.evaluate(now: now, usedPercent: 100, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!)
        Check.ok(exhausted.days.filter(\.isFuture).allSatisfy { $0.guidePercent == 0 })

        let last = DailyBudgetGuide(pace: Pace.evaluate(now: reset.addingTimeInterval(-1), usedPercent: 80, resetsAt: reset, windowDurationMins: 10_080, samples: [], buckets: [])!)
        Check.equal(last.days.count, 8)
        Check.equal(last.days.first?.start, pace.windowStart)
        Check.ok(last.days.allSatisfy { $0.guidePercent == nil })

        // Future clock-change days get the same hourly share, using actual hours.
        let springReset = london(2026, 4, 1, 17)
        let spring = DailyBudgetGuide(pace: Pace.evaluate(now: london(2026, 3, 28, 12), usedPercent: 40, resetsAt: springReset, windowDurationMins: 10_080, samples: [], buckets: [])!)
        let short = spring.days.first { LondonClock.isoDate($0.start) == "2026-03-29" }!
        let normal = spring.days.first { LondonClock.isoDate($0.start) == "2026-03-30" }!
        Check.close(short.guidePercent! / normal.guidePercent!, 23.0 / 24, accuracy: 0.001)
    }
}

enum UsageChecks {
    static func run() {
        summaryStatsAndLegacySamples()
        partialUsageMergesAndRecovers()
        weeklyWindowIgnoresTheFiveHourWindow()
        codexBucketWinsOverAnotherWeeklyWindow()
        millisecondResetAndClampedPercent()
        missingWeeklyWindowLeavesTheShortWindow()
        signedOutAccountAndLoginLink()
        initializeAndLoginPayloads()
        codexBinaryHonoursCODEXBIN()
        codexBinaryFindsVSCodeExtension()
    }

    static func summaryStatsAndLegacySamples() {
        do {
            let usage = try json(#"{"summary":{"lifetimeTokens":44194077000,"peakDailyTokens":1712023700,"longestRunningTurnSec":7322,"currentStreakDays":4,"longestStreakDays":19},"dailyUsageBuckets":[{"startDate":"2026-11-24","tokens":700},{"startDate":"2026-11-25","tokens":0}]}"#)
            let reading = UsageParsing.reading(account: try json(account), limits: try json(limits), usage: usage)
            Check.equal(reading.longestRunningTurnSec, Int64(7322))
            Check.equal(reading.currentStreakDays, Int64(4))
            Check.equal(reading.longestStreakDays, Int64(19))
            Check.equal(reading.dailyBuckets.count, 2)
            let missing = UsageParsing.reading(account: try json(account), limits: try json(limits), usage: .object([:]))
            Check.isNil(missing.currentStreakDays)
            Check.isNil(missing.longestStreakDays)
            Check.isNil(missing.longestRunningTurnSec)
            let oldSample = Data(#"{"accountId":"legacy","sampledAt":0,"dailyBuckets":[]}"#.utf8)
            let decoded = try JSONDecoder().decode(UsageSample.self, from: oldSample)
            Check.isNil(decoded.currentStreakDays)
            Check.isNil(decoded.optionalStatisticsSampledAt)
            Check.isNil(decoded.optionalStatisticsArePartial)
            var sample = decoded
            sample.currentStreakDays = reading.currentStreakDays
            sample.longestStreakDays = reading.longestStreakDays
            sample.longestRunningTurnSec = reading.longestRunningTurnSec
            let restored = try JSONDecoder().decode(UsageSample.self, from: JSONEncoder().encode(sample))
            Check.equal(restored, sample)
        } catch {
            Check.fail("summary stats or legacy sample failed: \(error)")
        }
    }

    static func partialUsageMergesAndRecovers() {
        let firstTime = Date(timeIntervalSince1970: 1_800_000_000)
        let partialTime = firstTime.addingTimeInterval(300)
        let recoveredTime = partialTime.addingTimeInterval(300)
        let oldBuckets = [DailyBucket(startDate: "2026-11-24", tokens: 700)]
        let previous = UsageSample.make(
            sampledAt: firstTime,
            usedPercent: 10,
            lifetimeTokens: 123_456,
            peakDailyTokens: 999,
            shortUsedPercent: 25,
            shortDurationMins: 300,
            dailyBuckets: oldBuckets,
            longestRunningTurnSec: 7_322,
            currentStreakDays: 4,
            longestStreakDays: 19,
            optionalStatisticsSampledAt: firstTime,
            optionalStatisticsArePartial: false
        )
        var failed = UsageReading(
            identity: .workflow(type: "chatgpt", email: "new@example.com", planType: "plus"),
            weekly: .workflow(limitId: "codex", limitName: "Codex", planType: "plus", usedPercent: 20, windowDurationMins: 10_080, resetsAt: recoveredTime, reached: nil),
            shortWindow: ShortWindow(usedPercent: 30, windowDurationMins: 300, resetsAt: recoveredTime),
            lifetimeTokens: nil,
            peakDailyTokens: nil,
            dailyBuckets: []
        )
        failed.optionalUsageSucceeded = false
        let partial = UsageSample.merging(accountId: "account", sampledAt: partialTime, reading: failed, previous: previous)
        Check.close(partial?.usedPercent, 20, accuracy: 0.001)
        Check.close(partial?.shortUsedPercent, 30, accuracy: 0.001)
        Check.equal(partial?.lifetimeTokens, Int64(123_456))
        Check.equal(partial?.peakDailyTokens, Int64(999))
        Check.equal(partial?.dailyBuckets, oldBuckets)
        Check.equal(partial?.longestRunningTurnSec, Int64(7_322))
        Check.equal(partial?.currentStreakDays, Int64(4))
        Check.equal(partial?.longestStreakDays, Int64(19))
        Check.equal(partial?.optionalStatisticsSampledAt, firstTime)
        Check.equal(partial?.optionalStatisticsArePartial, true)
        do {
            let reloaded = try JSONDecoder().decode(UsageSample.self, from: JSONEncoder().encode(partial))
            Check.equal(reloaded.optionalStatisticsSampledAt, firstTime)
            Check.equal(reloaded.optionalStatisticsArePartial, true)
        } catch {
            Check.fail("partial sample persistence failed: \(error)")
        }

        let noPrior = UsageSample.merging(accountId: "account", sampledAt: partialTime, reading: failed, previous: nil)
        Check.isNil(noPrior?.lifetimeTokens)
        Check.equal(noPrior?.dailyBuckets, [])
        Check.isNil(noPrior?.optionalStatisticsSampledAt)
        Check.equal(noPrior?.optionalStatisticsArePartial, true)

        var recovered = failed
        recovered.lifetimeTokens = 222_222
        recovered.peakDailyTokens = 1_111
        recovered.dailyBuckets = [DailyBucket(startDate: "2026-11-25", tokens: 800)]
        recovered.longestRunningTurnSec = 8_000
        recovered.currentStreakDays = 5
        recovered.longestStreakDays = 20
        recovered.optionalUsageSucceeded = true
        let complete = UsageSample.merging(accountId: "account", sampledAt: recoveredTime, reading: recovered, previous: partial)
        Check.equal(complete?.lifetimeTokens, Int64(222_222))
        Check.equal(complete?.dailyBuckets, recovered.dailyBuckets)
        Check.equal(complete?.optionalStatisticsSampledAt, recoveredTime)
        Check.equal(complete?.optionalStatisticsArePartial, false)

        var successfulEmpty = recovered
        successfulEmpty.lifetimeTokens = nil
        successfulEmpty.peakDailyTokens = nil
        successfulEmpty.dailyBuckets = []
        successfulEmpty.longestRunningTurnSec = nil
        successfulEmpty.currentStreakDays = nil
        successfulEmpty.longestStreakDays = nil
        let empty = UsageSample.merging(accountId: "account", sampledAt: recoveredTime, reading: successfulEmpty, previous: partial)
        Check.isNil(empty?.lifetimeTokens)
        Check.equal(empty?.dailyBuckets, [])
        Check.equal(empty?.optionalStatisticsSampledAt, recoveredTime)
        Check.equal(empty?.optionalStatisticsArePartial, false)
    }

    static func weeklyWindowIgnoresTheFiveHourWindow() {
        do {
            let reading = UsageParsing.reading(account: try json(account), limits: try json(limits), usage: try json(usage))
            Check.equal(reading.identity?.email, "person@example.com")
            Check.equal(reading.identity?.planType, "plus")
            Check.equal(reading.weekly?.limitId, "codex")
            Check.close(reading.weekly?.usedPercent, 10, accuracy: 0.001)
            Check.close(reading.weekly?.windowDurationMins, 10_080, accuracy: 0.001)
            Check.equal(reading.weekly?.resetsAt, Date(timeIntervalSince1970: 1_800_000_000))
            Check.close(reading.shortWindow?.usedPercent, 25, accuracy: 0.001)
            Check.close(reading.shortWindow?.windowDurationMins, 300, accuracy: 0.001)
            Check.equal(reading.lifetimeTokens, Int64(123_456))
            Check.equal(reading.dailyBuckets, [DailyBucket(startDate: "2026-11-24", tokens: 700)])
        } catch {
            Check.fail("parse failed")
        }
    }

    static func codexBucketWinsOverAnotherWeeklyWindow() {
        let limits = """
        {"rateLimitsByLimitId":{
          "image":{"limitId":"image","limitName":"Images","primary":null,"secondary":{"usedPercent":80,"windowDurationMins":10080,"resetsAt":1800000000}},
          "codex":{"limitId":"codex","limitName":"Codex","primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1800000000},"secondary":{"usedPercent":10,"windowDurationMins":10080,"resetsAt":1800000000}}
        }}
        """
        do {
            let reading = UsageParsing.reading(account: try json(account), limits: try json(limits), usage: .object([:]))
            Check.close(reading.weekly?.usedPercent, 10, accuracy: 0.001)
            Check.equal(reading.weekly?.limitId, "codex")
        } catch {
            Check.fail("parse failed")
        }
    }

    static func millisecondResetAndClampedPercent() {
        let limits = """
        {"rateLimits":{"limitId":"codex","limitName":"Codex","primary":null,"secondary":{"usedPercent":140,"windowDurationMins":10080,"resetsAt":1800000000000}}}
        """
        do {
            let reading = UsageParsing.reading(account: try json(account), limits: try json(limits), usage: .object([:]))
            Check.close(reading.weekly?.usedPercent, 100, accuracy: 0.001)
            Check.equal(reading.weekly?.resetsAt, Date(timeIntervalSince1970: 1_800_000_000))
        } catch {
            Check.fail("parse failed")
        }
    }

    static func missingWeeklyWindowLeavesTheShortWindow() {
        let limits = """
        {"rateLimits":{"limitId":"codex","primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1800000000},"secondary":null}}
        """
        do {
            let reading = UsageParsing.reading(account: try json(account), limits: try json(limits), usage: .object([:]))
            Check.isNil(reading.weekly)
            Check.close(reading.shortWindow?.windowDurationMins, 300, accuracy: 0.001)
        } catch {
            Check.fail("parse failed")
        }
    }

    static func signedOutAccountAndLoginLink() {
        do {
            Check.ok(!UsageParsing.isSignedIn(try json(#"{"account":null,"requiresOpenaiAuth":true}"#)))
            Check.ok(UsageParsing.isSignedIn(try json(account)))
            Check.equal(
                UsageParsing.loginURL(try json(#"{"type":"chatgpt","loginId":"login-1","authUrl":"https://example.test/login"}"#))?.absoluteString,
                "https://example.test/login"
            )
            Check.isNil(UsageParsing.loginURL(try json(#"{"type":"chatgpt","authUrl":"http://example.test/login"}"#)))
        } catch {
            Check.fail("parse failed")
        }
    }

    static func initializeAndLoginPayloads() {
        do {
            let line = try ProtocolCodec.requestLine(id: 1, method: "initialize", params: QuotaCalls.initializeParams)
            let message = try JSONValue.parse(Data(line.utf8))
            Check.equal(message.object?["method"]?.string, "initialize")
            Check.equal(message.object?["params"]?.object?["clientInfo"]?.object?["name"]?.string, "codexquota")
            Check.equal(message.object?["params"]?.object?["capabilities"]?.object?["experimentalApi"]?.bool, true)
            Check.equal(message.object?["params"]?.object?["capabilities"]?.object?["requestAttestation"]?.bool, false)
            let login = try ProtocolCodec.requestLine(id: 2, method: "account/login/start", params: QuotaCalls.loginParams)
            let loginMessage = try JSONValue.parse(Data(login.utf8))
            Check.equal(loginMessage.object?["params"]?.object?["type"]?.string, "chatgpt")
            Check.equal(loginMessage.object?["params"]?.object?["appBrand"]?.string, "codex")
            let logout = try ProtocolCodec.requestLine(id: 3, method: "account/logout", params: nil)
            Check.isNil(try JSONValue.parse(Data(logout.utf8)).object?["params"])
        } catch {
            Check.fail("payload failed")
        }
    }

    static func codexBinaryHonoursCODEXBIN() {
        let missing = CodexBinary.resolve(environment: ["CODEX_BIN": "/missing/codex"], isExecutable: { _ in false }, which: { _ in nil })
        if case let .failure(error) = missing {
            Check.equal(error, .codexMissing("CODEX_BIN doesn't point at an executable."))
        } else {
            Check.fail("expected a missing binary")
        }
        let found = CodexBinary.resolve(environment: ["HOME": "/Users/dev"], isExecutable: { $0 == "/opt/homebrew/bin/codex" }, which: { _ in nil })
        if case let .success(path) = found {
            Check.equal(path, "/opt/homebrew/bin/codex")
        } else {
            Check.fail("expected a resolved binary")
        }
    }

    /// Finds the newest compatible bundled executable without relying on the shell path.
    static func codexBinaryFindsVSCodeExtension() {
        #if arch(arm64)
        let platform = "darwin-arm64"
        let binaryDirectory = "macos-aarch64"
        #else
        let platform = "darwin-x64"
        let binaryDirectory = "macos-x86_64"
        #endif
        let root = "/Users/dev/.vscode/extensions"
        let older = "openai.chatgpt-26.9.1-\(platform)"
        let newer = "openai.chatgpt-26.10.1-\(platform)"
        let newest = "openai.chatgpt-26.11.1-\(platform)"
        let expected = "\(root)/\(newer)/bin/\(binaryDirectory)/codex"
        let result = CodexBinary.resolve(
            environment: ["HOME": "/Users/dev"],
            isExecutable: { $0 == expected || $0 == "\(root)/\(older)/bin/\(binaryDirectory)/codex" },
            which: { _ in nil },
            extensionDirectories: { directory in
                Check.equal(directory, root)
                return [older, newest, newer, "other.chatgpt-99-\(platform)"]
            }
        )
        Check.equal(result, .success(expected))
    }

    static func json(_ text: String) throws -> JSONValue {
        try JSONValue.parse(Data(text.utf8))
    }

    static let account = #"{"account":{"type":"chatgpt","email":"person@example.com","planType":"plus"},"requiresOpenaiAuth":false}"#
    static let limits = """
    {"rateLimitsByLimitId":{"codex":{"limitId":"codex","limitName":"Codex","primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1800000000},"secondary":{"usedPercent":10,"windowDurationMins":10080,"resetsAt":1800000000},"planType":"plus","rateLimitReachedType":null}}}
    """
    static let usage = #"{"summary":{"lifetimeTokens":123456,"peakDailyTokens":999},"dailyUsageBuckets":[{"startDate":"2026-11-24","tokens":700}]}"#
}

enum HistoryChecks {
    static func run() {
        accountLabelsNormalizeAndRenameRoundTrips()
        roundTripPermissionsAndCoalescing()
        corruptLibraryIsKeptBesideAnEmptyOne()
        unsupportedLibraryIsBlockedAndUnchanged()
        failedQuarantineIsBlockedAndUnchanged()
        oldSamplesAreDropped()
        failedHomeRemovalPreservesAccountStateForRetry()
        removingHomesStaysInsideTheOwnedDirectory()
        appearanceSurvivesAndOlderLibrariesStaySystem()
    }

    static func accountLabelsNormalizeAndRenameRoundTrips() {
        Check.equal(AccountRecord.normalizedLabel("  Work  ", retaining: "Personal"), "Work")
        Check.equal(AccountRecord.normalizedLabel(String(repeating: "a", count: 41), retaining: "Personal"), String(repeating: "a", count: 40))
        Check.equal(AccountRecord.normalizedLabel(" \n\t ", retaining: "Personal"), "Personal")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = HistoryStore(directory: directory)
        do {
            let createdAt = Date(timeIntervalSince1970: 1_800_000_000)
            let account = AccountRecord(id: "selected", label: "Personal", codexHome: try history.makeHome(id: "selected"), createdAt: createdAt)
            let sample = UsageSample.make(accountId: account.id, sampledAt: createdAt.addingTimeInterval(60), usedPercent: 25)
            var store = StoreFile.empty()
            store.accounts = [account]
            store.samples = [sample]
            store.selectedAccountId = account.id
            store.accounts[0].label = AccountRecord.normalizedLabel("  Work account  ", retaining: account.label)

            try history.save(store)
            let loaded = try history.load(now: sample.sampledAt).store
            Check.equal(loaded.accounts[0].label, "Work account")
            Check.equal(loaded.accounts[0].id, account.id)
            Check.equal(loaded.accounts[0].codexHome, account.codexHome)
            Check.equal(loaded.accounts[0].createdAt, account.createdAt)
            Check.equal(loaded.selectedAccountId, account.id)
            Check.equal(loaded.samples, [sample])
        } catch {
            Check.fail("account rename round trip failed \(error)")
        }
    }

    static func roundTripPermissionsAndCoalescing() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = HistoryStore(directory: directory)
        var store = StoreFile.empty()
        let reset = Date(timeIntervalSince1970: 1_800_000_000)
        let first = UsageSample.make(sampledAt: reset.addingTimeInterval(-86_400), usedPercent: 10, resetsAt: reset, lifetimeTokens: 5)
        history.record(first, into: &store, now: first.sampledAt)
        let replaced = UsageSample.make(sampledAt: first.sampledAt.addingTimeInterval(30), usedPercent: 10, resetsAt: reset, lifetimeTokens: 5)
        history.record(replaced, into: &store, now: replaced.sampledAt)
        Check.equal(store.samples.count, 1)
        Check.equal(store.samples[0].sampledAt, replaced.sampledAt)
        let later = UsageSample.make(sampledAt: replaced.sampledAt.addingTimeInterval(180), usedPercent: 12, resetsAt: reset, lifetimeTokens: 5)
        history.record(later, into: &store, now: later.sampledAt)
        Check.equal(store.samples.count, 2)
        do {
            try history.save(store)
            let loaded = try history.load(now: later.sampledAt)
            Check.equal(loaded.store.samples.count, 2)
            let fileMode = try FileManager.default.attributesOfItem(atPath: history.fileURL.path)[.posixPermissions] as? NSNumber
            let directoryMode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber
            Check.equal((fileMode?.intValue ?? 0) & 0o777, 0o600)
            Check.equal((directoryMode?.intValue ?? 0) & 0o777, 0o700)
        } catch {
            Check.fail("history save failed \(error)")
        }
    }

    static func corruptLibraryIsKeptBesideAnEmptyOne() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let history = HistoryStore(directory: directory)
            try Data("not json".utf8).write(to: history.fileURL)
            let loaded = try history.load()
            Check.equal(loaded.store, .empty())
            if case let .writableAfterQuarantine(kept) = loaded.access {
                Check.ok(FileManager.default.fileExists(atPath: kept.path))
                let original = try Data(contentsOf: kept)
                try history.save(.empty())
                Check.equal(try Data(contentsOf: kept), original)
                Check.ok(FileManager.default.fileExists(atPath: history.fileURL.path))
            } else {
                Check.fail("corrupt library was not quarantined")
            }
        } catch {
            Check.fail("corrupt library failed \(error)")
        }
    }

    static func unsupportedLibraryIsBlockedAndUnchanged() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let original = Data("{\"version\":2,\"accounts\":[],\"samples\":[]}".utf8)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let history = HistoryStore(directory: directory)
            try original.write(to: history.fileURL)
            let loaded = try history.load()
            Check.ok(!loaded.access.isWritable, "unsupported library was not blocked")
            Check.equal(try Data(contentsOf: history.fileURL), original)
        } catch {
            Check.fail("unsupported library check failed \(error)")
        }
    }

    static func failedQuarantineIsBlockedAndUnchanged() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let original = Data("not json".utf8)
        let history = HistoryStore(directory: directory, moveItem: { _, _ in
            throw CocoaError(.fileWriteNoPermission)
        })
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try original.write(to: history.fileURL)
            let loaded = try history.load()
            Check.ok(!loaded.access.isWritable, "failed quarantine was not blocked")
            Check.equal(try Data(contentsOf: history.fileURL), original)
            Check.equal(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["store.json"])
        } catch {
            Check.fail("failed quarantine check failed \(error)")
        }
    }

    static func appearanceSurvivesAndOlderLibrariesStaySystem() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = HistoryStore(directory: directory)
        let older = """
        {"version":1,"accounts":[],"samples":[]}
        """
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(older.utf8).write(to: history.fileURL)
            let loaded = try history.load()
            Check.equal(loaded.store.appearance, .system)
            var store = loaded.store
            store.appearance = .dark
            try history.save(store)
            let saved = try history.load()
            Check.equal(saved.store.appearance, .dark)
        } catch {
            Check.fail("appearance library failed \(error)")
        }
    }

    static func removingHomesStaysInsideTheOwnedDirectory() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = HistoryStore(directory: directory)
        let sibling = directory.appendingPathComponent("homes-unrelated", isDirectory: true)
        do {
            let owned = try history.makeHome(id: "owned")
            try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
            Check.throws { try history.removeHome(sibling.path) }
            Check.ok(FileManager.default.fileExists(atPath: sibling.path))
            Check.throws { try history.removeHome(history.homesURL.path) }
            Check.ok(FileManager.default.fileExists(atPath: history.homesURL.path))
            let link = history.homesURL.appendingPathComponent("linked")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: sibling)
            Check.throws { try history.removeHome(link.path) }
            Check.ok(FileManager.default.fileExists(atPath: link.path))
            Check.ok(FileManager.default.fileExists(atPath: sibling.path))
            let internalTarget = try history.makeHome(id: "internal-target")
            let internalLink = history.homesURL.appendingPathComponent("internal-linked")
            try FileManager.default.createSymbolicLink(
                at: internalLink,
                withDestinationURL: URL(fileURLWithPath: internalTarget, isDirectory: true)
            )
            let linkedAccount = AccountRecord(
                id: "internal-linked",
                label: "Linked",
                codexHome: internalLink.path,
                createdAt: Date()
            )
            let linkedSample = UsageSample.make(accountId: linkedAccount.id, sampledAt: Date())
            var linkedStore = StoreFile.empty()
            linkedStore.accounts = [linkedAccount]
            linkedStore.samples = [linkedSample]
            linkedStore.selectedAccountId = linkedAccount.id
            Check.throws { _ = try history.removingAccount(linkedAccount.id, from: linkedStore) }
            Check.ok(FileManager.default.fileExists(atPath: internalLink.path))
            Check.ok(FileManager.default.fileExists(atPath: internalTarget))
            Check.equal(linkedStore.accounts, [linkedAccount])
            Check.equal(linkedStore.samples, [linkedSample])
            Check.equal(linkedStore.selectedAccountId, linkedAccount.id)
            try history.removeHome(owned)
            Check.ok(!FileManager.default.fileExists(atPath: owned))
        } catch {
            Check.fail("home removal boundary failed: \(error)")
        }
    }

    static func failedHomeRemovalPreservesAccountStateForRetry() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        final class RemovalControl: @unchecked Sendable {
            var failure: Error? = CocoaError(.fileWriteNoPermission)
        }
        let control = RemovalControl()
        let history = HistoryStore(directory: directory, removeItem: { url in
            if let failure = control.failure { throw failure }
            try FileManager.default.removeItem(at: url)
        })
        do {
            let accountID = "selected"
            let home = try history.makeHome(id: accountID)
            let account = AccountRecord(id: accountID, label: "Work", codexHome: home, createdAt: Date())
            let remainingAccount = AccountRecord(id: "personal", label: "Personal", codexHome: try history.makeHome(id: "personal"), createdAt: Date())
            let sample = UsageSample.make(accountId: accountID, sampledAt: Date(), usedPercent: 25, resetsAt: Date().addingTimeInterval(86_400))
            let remainingSample = UsageSample.make(accountId: remainingAccount.id, sampledAt: Date(), usedPercent: 10, resetsAt: Date().addingTimeInterval(86_400))
            var store = StoreFile.empty()
            store.accounts = [remainingAccount, account]
            store.samples = [remainingSample, sample]
            store.selectedAccountId = accountID

            Check.throws { _ = try history.removingAccount(accountID, from: store) }
            Check.equal(store.accounts, [remainingAccount, account])
            Check.equal(store.samples, [remainingSample, sample])
            Check.equal(store.selectedAccountId, accountID)
            Check.ok(FileManager.default.fileExists(atPath: home))

            control.failure = nil
            store = try history.removingAccount(accountID, from: store)
            Check.ok(!FileManager.default.fileExists(atPath: home))
            Check.equal(store.accounts, [remainingAccount])
            Check.equal(store.samples, [remainingSample])
            Check.equal(store.selectedAccountId, remainingAccount.id)
        } catch {
            Check.fail("failed home removal retry failed: \(error)")
        }
    }

    static func oldSamplesAreDropped() {
        let history = HistoryStore(directory: URL(fileURLWithPath: "/tmp"))
        var store = StoreFile.empty()
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let old = UsageSample.make(sampledAt: now.addingTimeInterval(-(QuotaTiming.historyWeeks + 86_400)), usedPercent: 1, resetsAt: now)
        history.record(old, into: &store, now: now)
        Check.ok(store.samples.isEmpty)
    }
}

enum SessionChecks {
    static func run() async {
        await refreshReadsTheMockAppServer()
        await optionalUsageFailureStillReturnsQuota()
        await cancellingSignInStopsTheSessionAndAllowsRetry()
        await signInOpensTheReturnedLinkAndDoesNotFetchIt()
    }

    static func optionalUsageFailureStillReturnsQuota() async {
        let service = QuotaService(launch: { launch() }, extraEnvironment: ["CODEX_QUOTA_MOCK": "usage-failure"])
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).path
        do {
            let reading = try await service.refresh(home: home)
            Check.close(reading.weekly?.usedPercent, 10, accuracy: 0.001)
            Check.close(reading.shortWindow?.usedPercent, 25, accuracy: 0.001)
            Check.equal(reading.optionalUsageSucceeded, false)
            Check.isNil(reading.lifetimeTokens)
            Check.equal(reading.dailyBuckets, [])
        } catch {
            Check.fail("partial refresh failed \(error)")
        }
    }

    static func refreshReadsTheMockAppServer() async {
        let service = QuotaService(launch: { launch() }, extraEnvironment: [:])
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).path
        do {
            let reading = try await service.refresh(home: home)
            Check.equal(reading.identity?.email, "person@example.com")
            Check.close(reading.weekly?.usedPercent, 10, accuracy: 0.001)
            Check.close(reading.weekly?.windowDurationMins, 10_080, accuracy: 0.001)
            Check.close(reading.shortWindow?.usedPercent, 25, accuracy: 0.001)
            Check.equal(reading.lifetimeTokens, Int64(123_456))
            Check.equal(reading.dailyBuckets.first?.tokens, Int64(700))
            Check.equal(reading.currentStreakDays, Int64(4))
            Check.equal(reading.longestStreakDays, Int64(19))
            Check.equal(reading.longestRunningTurnSec, Int64(7322))
        } catch {
            Check.fail("refresh failed \(error)")
        }
    }

    static func signInOpensTheReturnedLinkAndDoesNotFetchIt() async {
        let box = URLBox()
        let service = QuotaService(launch: { launch() }, extraEnvironment: ["CODEX_QUOTA_MOCK": "login"])
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).path
        do {
            let reading = try await service.signIn(home: home) { box.add($0) }
            Check.equal(box.all.map(\.absoluteString), ["https://example.test/login"])
            Check.close(reading.weekly?.usedPercent, 10, accuracy: 0.001)
        } catch {
            Check.fail("sign-in failed \(error)")
        }
    }

    static func cancellingSignInStopsTheSessionAndAllowsRetry() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let pidFile = directory.appendingPathComponent("pid")
        let loginFile = directory.appendingPathComponent("login")
        let home = directory.appendingPathComponent("home", isDirectory: true).path
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let service = QuotaService(launch: { launch() }, extraEnvironment: [
                "CODEX_QUOTA_MOCK": "login-held",
                "CODEX_QUOTA_MOCK_PID_FILE": pidFile.path,
                "CODEX_QUOTA_MOCK_LOGIN_FILE": loginFile.path,
            ])
            let task = Task {
                try await service.signIn(home: home) { _ in }
            }
            guard await waitForFile(loginFile, timeout: 2),
                  let text = try? String(contentsOf: pidFile, encoding: .utf8),
                  let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                task.cancel()
                _ = try? await task.value
                Check.fail("held sign-in did not establish a mock session")
                return
            }
            let cancelledAt = Date()
            task.cancel()
            do {
                _ = try await task.value
                Check.fail("cancelled sign-in unexpectedly succeeded")
            } catch is CancellationError {
                Check.ok(Date().timeIntervalSince(cancelledAt) < 2, "sign-in cancellation was not prompt")
            } catch {
                Check.fail("cancelled sign-in returned \(error)")
            }
            Check.ok(kill(pid, 0) != 0 && errno == ESRCH, "mock app-server remained alive after cancellation")

            let retryService = QuotaService(launch: { launch() }, extraEnvironment: ["CODEX_QUOTA_MOCK": "login"])
            let reading = try await retryService.signIn(home: home) { _ in }
            Check.close(reading.weekly?.usedPercent, 10, accuracy: 0.001)
        } catch {
            Check.fail("sign-in cancellation check failed \(error)")
        }
    }

    static func waitForFile(_ url: URL, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: url.path) { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return false
    }

    static func launch() -> CodexLaunch {
        let script = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Tests/Fixtures/mock_app_server.py")
            .path
        return CodexLaunch(executable: "/usr/bin/python3", arguments: [script])
    }
}

final class URLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func add(_ url: URL) { lock.lock(); urls.append(url); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

enum FormattingChecks {
    static func run() {
        Check.equal(UsageFormatting.compact(nil), "—")
        Check.equal(UsageFormatting.compact(0), "0")
        Check.equal(UsageFormatting.compact(999), "999")
        Check.equal(UsageFormatting.compact(1000), "1K")
        Check.equal(UsageFormatting.compact(1250), "1.3K")
        Check.equal(UsageFormatting.compact(999_949), "999.9K")
        Check.equal(UsageFormatting.compact(999_950), "1M")
        Check.equal(UsageFormatting.compact(1_500_000), "1.5M")
        Check.equal(UsageFormatting.compact(44_194_077_000), "44.2B")
        Check.equal(UsageFormatting.compact(1_712_023_700), "1.7B")
        Check.equal(UsageFormatting.compact(1_500_000_000_000), "1.5T")
        Check.equal(UsageFormatting.compact(Int64.max), "9,223.4Q")
        Check.equal(UsageFormatting.exact(44_194_077_000), "44,194,077,000")
        Check.equal(UsageFormatting.duration(nil), "—")
        Check.equal(UsageFormatting.duration(0), "0s")
        Check.equal(UsageFormatting.duration(59), "59s")
        Check.equal(UsageFormatting.duration(60), "1m 0s")
        Check.equal(UsageFormatting.duration(7322), "2h 2m")
        Check.equal(UsageFormatting.duration(90_000), "1d 1h")
    }
}

@MainActor
private final class DetailsCheckNotifications: LocalNotificationControlling {
    var permission: LocalNotificationPermission = .authorized
    func refreshPermission() async {}
    func requestPermission() async -> Bool { true }
    func openNotificationSettings() {}
    func deliver(accountLabel: String, event: QuotaAlertEvent) async -> Bool { true }
}

@MainActor
private final class DetailsCheckLoginItem: LoginItemControlling {
    var error: String? { nil }
    var canConfigure: Bool { false }
    var isEnabled: Bool { false }
    var needsApproval: Bool { false }
    func refresh() {}
    func setEnabled(_ enabled: Bool) {}
    func openSettings() {}
}

private actor WorkspaceGate {
    var continuation: CheckedContinuation<WorkspaceMessagesDetails, Error>?
    var usageContinuation: CheckedContinuation<ConversationUsageDetails?, Error>?
    var calls = 0
    var failConversations = false
    var holdUsage = false
    var conversationHomes: [String] = []
    var usageHomes: [String] = []
    var hasUsageWaiter: Bool { usageContinuation != nil }

    func holdUsageRequests() { holdUsage = true }

    func usage(service: QuotaService, home: String, id: String) async throws -> ConversationUsageDetails? {
        usageHomes.append(home)
        if holdUsage {
            return try await withCheckedThrowingContinuation { usageContinuation = $0 }
        }
        return try await service.conversationUsage(home: home, threadID: id)
    }

    func releaseUsage(id: String) throws {
        let value = try AccountDetailsParsing.conversationUsage(.object([
            "threadUsage": .object(["threadId": .string(id), "estimatedUsageCreditsMicros": .number(9_000_000)])
        ]), threadID: id)
        usageContinuation?.resume(returning: value)
        usageContinuation = nil
    }

    func failConversationRequests() { failConversations = true }

    func conversations(service: QuotaService, home: String, cursor: String?, archived: Bool) async throws -> ConversationPage {
        conversationHomes.append(home)
        if failConversations { throw QuotaFailure.refused("thread/list") }
        return try await service.conversations(home: home, cursor: cursor, archived: archived)
    }

    func load() async throws -> WorkspaceMessagesDetails {
        calls += 1
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func release() throws {
        let value = try AccountDetailsParsing.workspace(.object(["featureEnabled": .bool(true), "messages": .array([])]))
        continuation?.resume(returning: value)
        continuation = nil
    }
}

@MainActor
enum AccountDetailsChecks {
    static func run() async {
        await protocolAndPersistence()
        await loadingIsolation()
        parsingBoundaries()
    }

    private static func protocolAndPersistence() async {
        let service = QuotaService(launch: { SessionChecks.launch() }, extraEnvironment: ["CODEX_QUOTA_MOCK": "details"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("quota-details-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            let reading = try await service.refresh(home: directory.path)
            let details = reading.quotaDetails
            Check.equal(details?.buckets.count, 2)
            let codex = details?.buckets.first { $0.id == "codex" }
            Check.equal(codex?.credits?.balance, "12.50")
            Check.equal(codex?.credits?.unlimited, false)
            Check.equal(codex?.monthlyLimit?.remainingPercent, 68)
            Check.equal(codex?.spendControlReached, false)
            Check.equal(codex?.primary?.resetsAt, Date(timeIntervalSince1970: 1_800_000_000))
            Check.equal(details?.buckets.first { $0.id == "review" }?.primary?.usedPercent, 0)
            Check.isNil(details?.buckets.first { $0.id == "review" }?.primary?.durationMinutes)
            Check.equal(details?.availableResets, 2)
            Check.equal(details?.resets?.count, 1)
            Check.isNil(details?.resets?.first?.expiresAt)

            guard let sample = UsageSample.merging(accountId: "account", sampledAt: Date(), reading: reading, previous: nil) else {
                Check.fail("details reading failed to make a sample")
                return
            }
            let history = HistoryStore(directory: directory)
            var store = StoreFile.empty()
            store.samples = [sample]
            try history.save(store)
            Check.equal(try history.load().store.samples.first?.quotaDetails, details)
            var empty = reading
            empty.quotaDetails = AccountDetailsParsing.quota(.object([:]))
            let replaced = UsageSample.merging(accountId: "account", sampledAt: Date(), reading: empty, previous: sample)
            Check.equal(replaced?.quotaDetails?.buckets.count, 0)
            Check.isNil(replaced?.quotaDetails?.availableResets)

            let messages = try await service.workspaceMessages(home: directory.path)
            Check.equal(messages.messages.first?.body, "Test workspace notice")
            let page1 = try await service.conversations(home: directory.path, cursor: nil, archived: false)
            Check.equal(page1.conversations.first?.title, "Test conversation 1")
            Check.equal(page1.nextCursor, "page-2")
            let page2 = try await service.conversations(home: directory.path, cursor: page1.nextCursor, archived: false)
            Check.equal(page2.conversations.first?.title, "Test conversation 2")
            Check.isNil(page2.nextCursor)
            let archived = try await service.conversations(home: directory.path, cursor: nil, archived: true)
            Check.equal(archived.conversations.first?.title, "Archived Test conversation 1")
            let threadID = "01900000-0000-7000-8000-000000000001"
            let usage = try await service.conversationUsage(home: directory.path, threadID: threadID)
            Check.equal(usage?.creditsMicros, 1_250_000)
            Check.isNil(usage?.usdMicros)
            Check.equal(usage?.groups.first?.model, "test-model")
            Check.equal(usage?.groups.first?.cachedInputTokens, 900)
            Check.equal(usage?.groups.first?.totalTokens, 1020)
            let zeroCost = try await service.conversationUsage(home: directory.path, threadID: "01900000-0000-7000-8000-000000000002")
            Check.equal(zeroCost?.usdMicros, 0)
        } catch {
            Check.fail("details protocol/persistence check failed: \(error)")
        }
    }

    private static func parsingBoundaries() {
        do {
            let multiple = try JSONValue.parse(Data(#"{"rateLimitsByLimitId":{"review":{"primary":{"usedPercent":95,"windowDurationMins":300}},"codex":{"primary":{"usedPercent":25,"windowDurationMins":300}}}}"#.utf8))
            let overview = UsageParsing.reading(account: .object([:]), limits: multiple, usage: .object([:]))
            Check.equal(overview.shortWindow?.usedPercent, 25)
            Check.equal(overview.quotaDetails?.buckets.count, 2)
            let nilDetails = AccountDetailsParsing.quota(.object(["rateLimitResetCredits": .null]))
            Check.isNil(nilDetails.availableResets)
            Check.isNil(nilDetails.resets)
            let zeroDetails = AccountDetailsParsing.quota(.object([
                "rateLimitResetCredits": .object(["availableCount": .number(0), "credits": .array([])])
            ]))
            Check.equal(zeroDetails.availableResets, 0)
            Check.equal(zeroDetails.resets?.count, 0)
            let disabled = try AccountDetailsParsing.workspace(.object(["featureEnabled": .bool(false), "messages": .array([])]))
            Check.equal(disabled.featureEnabled, false)
            Check.throws { _ = try AccountDetailsParsing.workspace(.object([:])) }
            Check.throws { _ = try AccountDetailsParsing.conversations(.object([:])) }
            let titled = try AccountDetailsParsing.conversations(.object([
                "data": .array([
                    .object(["id": .string("named"), "name": .string("  Session title  "), "preview": .string("First message")]),
                    .object(["id": .string("preview"), "name": .string(" \n "), "preview": .string("  First message  ")]),
                    .object(["id": .string("untitled"), "preview": .string(" \n ")])
                ])
            ]))
            Check.equal(titled.conversations.map(\.title), ["Session title", "First message", "Untitled conversation"])
            Check.equal(titled.conversations.map(\.id), ["named", "preview", "untitled"])
            Check.equal(ConversationSource.localHome(environment: ["CODEX_HOME": "/tmp/custom-codex"]), "/tmp/custom-codex")
            let missing = try AccountDetailsParsing.conversationUsage(.object(["threadUsage": .null]), threadID: "test")
            Check.isNil(missing)
            Check.throws {
                _ = try AccountDetailsParsing.conversationUsage(.object([
                    "threadUsage": .object(["threadId": .string("different")])
                ]), threadID: "test")
            }
        } catch {
            Check.fail("details parsing boundaries failed: \(error)")
        }
    }

    private static func loadingIsolation() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("quota-details-model-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let history = HistoryStore(directory: directory)
        let gate = WorkspaceGate()
        let realService = QuotaService(launch: { SessionChecks.launch() }, extraEnvironment: ["CODEX_QUOTA_MOCK": "details"])
        do {
            let homeA = try history.makeHome(id: "a")
            let homeB = try history.makeHome(id: "b")
            let localHome = directory.appendingPathComponent("local-history").path
            try FileManager.default.createDirectory(atPath: localHome, withIntermediateDirectories: true)
            var store = StoreFile.empty()
            store.accounts = [
                AccountRecord(id: "a", label: "First", codexHome: homeA, createdAt: Date()),
                AccountRecord(id: "b", label: "Second", codexHome: homeB, createdAt: Date())
            ]
            store.selectedAccountId = "a"
            try history.save(store)
            var dependencies = AppQuotaService(realService)
            dependencies.workspaceMessages = { _ in try await gate.load() }
            dependencies.conversations = { home, cursor, archived in
                try await gate.conversations(service: realService, home: home, cursor: cursor, archived: archived)
            }
            dependencies.conversationUsage = { home, id in
                try await gate.usage(service: realService, home: home, id: id)
            }
            dependencies.signOut = { _ in }
            let model = AppModel(history: AppHistory(history), service: dependencies,
                                 notifications: DetailsCheckNotifications(), loginItem: DetailsCheckLoginItem(), openBrowser: { _ in },
                                 localConversationHome: localHome)
            let task = Task { await model.loadWorkspaceDetails("a") }
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while await gate.calls == 0, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard await gate.calls == 1 else {
                task.cancel()
                Check.fail("workspace request did not start within five seconds")
                return
            }
            Check.ok(model.workspaceDetails["a"]?.isLoading == true)
            await model.loadWorkspaceDetails("a")
            Check.equal(await gate.calls, 1)
            Check.isNil(model.workspaceDetails["b"])
            await model.signOut("a")
            try await gate.release()
            await task.value
            Check.isNil(model.workspaceDetails["a"])
            Check.ok(model.authRequired.contains("a"))

            let localKey = AppModel.conversationsKey("b", archived: false, source: .local)
            let missingHome = directory.appendingPathComponent("missing-history").path
            let missingModel = AppModel(history: AppHistory(history), service: dependencies,
                                        notifications: DetailsCheckNotifications(), loginItem: DetailsCheckLoginItem(), openBrowser: { _ in },
                                        localConversationHome: missingHome)
            await missingModel.loadConversations("b", archived: false, source: .local)
            Check.notNil(missingModel.conversationDetails[localKey]?.error)
            Check.equal(missingModel.conversationDetails[localKey]?.isLoading, false)
            Check.ok(!FileManager.default.fileExists(atPath: missingHome))
            Check.equal(await gate.conversationHomes.count, 0)
            await model.loadConversations("b", archived: false, source: .local)
            Check.equal(await gate.conversationHomes.last, localHome)
            Check.equal(model.conversationDetails[localKey]?.value?.conversations.first?.title, "Test conversation 1")
            await model.loadConversations("b", archived: false, source: .local, more: true)
            Check.equal(model.conversationDetails[localKey]?.value?.conversations.count, 2)
            await model.loadConversations("b", archived: true, source: .local)
            let archivedLocalKey = AppModel.conversationsKey("b", archived: true, source: .local)
            Check.equal(model.conversationDetails[archivedLocalKey]?.value?.conversations.first?.title, "Archived Test conversation 1")
            await model.loadConversations("b", archived: false)
            Check.equal(await gate.conversationHomes.last, homeB)
            let key = AppModel.conversationsKey("b", archived: false)
            Check.equal(model.conversationDetails[key]?.value?.conversations.count, 1)
            Check.equal(model.conversationDetails[localKey]?.value?.conversations.count, 2)
            await model.loadConversations("b", archived: false, more: true)
            Check.equal(model.conversationDetails[key]?.value?.conversations.count, 2)
            Check.isNil(model.conversationDetails[key]?.value?.nextCursor)
            await gate.failConversationRequests()
            await model.loadConversations("b", archived: false, force: true)
            Check.notNil(model.conversationDetails[key]?.error)
            Check.equal(model.conversationDetails[key]?.value?.conversations.count, 2)
            Check.equal(model.conversationDetails[key]?.isLoading, false)
            Check.isNil(model.conversationDetails[AppModel.conversationsKey("b", archived: true)])
            let threadID = "01900000-0000-7000-8000-000000000001"
            await model.loadConversationUsage("b", threadID: threadID)
            Check.equal(await gate.usageHomes.last, homeB)
            let usageKey = AppModel.conversationUsageKey("b", threadID: threadID)
            Check.notNil(model.conversationUsageDetails[usageKey]?.value)
            await gate.holdUsageRequests()
            let cancelledUsage = Task { await model.loadConversationUsage("b", threadID: threadID, force: true) }
            let usageDeadline = ContinuousClock.now.advanced(by: .seconds(5))
            while !(await gate.hasUsageWaiter), ContinuousClock.now < usageDeadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            guard await gate.hasUsageWaiter else {
                cancelledUsage.cancel()
                Check.fail("conversation usage request did not start within five seconds")
                return
            }
            cancelledUsage.cancel()
            try await gate.releaseUsage(id: threadID)
            await cancelledUsage.value
            Check.equal(model.conversationUsageDetails[usageKey]?.value?.creditsMicros, 1_250_000)
            Check.notNil(model.conversationUsageDetails[usageKey]?.error)
            model.removeAccount("b")
            Check.isNil(model.conversationDetails[key])
            Check.isNil(model.conversationDetails[localKey])
            Check.isNil(model.conversationDetails[archivedLocalKey])
            Check.isNil(model.conversationUsageDetails[usageKey])
            Check.ok(model.refreshFailures.isEmpty)
        } catch {
            Check.fail("details model isolation failed: \(error)")
        }
    }
}
