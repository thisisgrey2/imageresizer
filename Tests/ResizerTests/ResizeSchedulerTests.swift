import Foundation
import Testing
@testable import ImageResizer

struct ResizeSchedulerTests {
    private actor Log {
        var started: [Int] = []
        func record(_ index: Int) { started.append(index) }
    }

    private func waitFor(_ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !(await condition()) {
            guard ContinuousClock.now < deadline else { throw CocoaError(.coderInvalidValue) }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test
    func threeSlotsTakeTurnsAndReleaseAfterCancellationAndFailure() async throws {
        let scheduler = ResizeScheduler()
        let log = Log()
        let jobs = (0..<6).map { _ in UUID() }
        func submit(_ index: Int) -> Task<Void, Error> {
            Task {
                try await scheduler.run(job: jobs[index]) {
                    await log.record(index)
                    if index < 3 { try await Task.sleep(for: .seconds(10)) }
                    if index == 4 { throw CocoaError(.fileReadUnknown) }
                }
            }
        }
        let running = (0..<3).map(submit)
        defer { running.forEach { $0.cancel() } }
        try await waitFor { await log.started.count == 3 }
        let cancelled = submit(3)
        try await waitFor { await scheduler.waitingCount == 1 }
        let failing = submit(4)
        try await waitFor { await scheduler.waitingCount == 2 }
        let last = submit(5)
        try await waitFor { await scheduler.waitingCount == 3 }
        #expect(await log.started.count == 3)
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        running[0].cancel()
        await #expect(throws: CocoaError.self) { try await failing.value }
        try await last.value
        #expect(await log.started.suffix(2) == [4, 5])
    }

    @Test
    func oneSlotPerWindowEvenWithSpareCapacity() async throws {
        let scheduler = ResizeScheduler()
        let id = UUID()
        let log = Log()
        let active = Task {
            try await scheduler.run(job: id) {
                await log.record(1)
                try await Task.sleep(for: .seconds(10))
            }
        }
        defer { active.cancel() }
        try await waitFor { await log.started == [1] }
        let next = Task { try await scheduler.run(job: id) { await log.record(2) } }
        try await waitFor { await scheduler.waitingCount == 1 }
        try await scheduler.run(job: UUID()) { await log.record(3) }
        active.cancel()
        try await next.value
        #expect(await log.started == [1, 3, 2])
    }
}
