import Foundation
import os

/// The oldest eligible window gets the next slot. Discovery and resizing
/// compete for the same slots, including when more drops arrive mid-batch.
actor ResizeScheduler {
    static let shared = ResizeScheduler()

    private struct Request {
        let id: UUID
        let job: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private let limit: Int
    private var active = Set<UUID>()
    private var waiting: [Request] = []
    var waitingCount: Int { waiting.count }

    init(limit: Int = 3) {
        precondition(limit > 0)
        self.limit = limit
    }

    nonisolated func run<T: Sendable>(
        job: UUID, operation: @Sendable () async throws -> T
    ) async throws -> T {
        try await acquire(job)
        do {
            try Task.checkCancellation()
            let value = try await operation()
            await release(job)
            return value
        } catch {
            await release(job)
            throw error
        }
    }

    private func acquire(_ job: UUID) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { continuation in
                waiting.append(Request(id: id, job: job, continuation: continuation))
                admit()
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            waiting.remove(at: index).continuation.resume(throwing: CancellationError())
        }
    }

    private func release(_ job: UUID) {
        active.remove(job)
        // A drop submitted during this turn must yield to other waiting windows.
        let nextTurn = waiting.filter { $0.job == job }
        if !nextTurn.isEmpty {
            waiting.removeAll { $0.job == job }
            waiting.append(contentsOf: nextTurn)
        }
        admit()
    }

    private func admit() {
        while active.count < limit,
              let index = waiting.firstIndex(where: { !active.contains($0.job) }) {
            let request = waiting.remove(at: index)
            active.insert(request.job)
            request.continuation.resume()
        }
    }
}

struct ResizeConflict: LocalizedError {
    var errorDescription: String? {
        "Another window is using these files or folders. Try again when it finishes."
    }
}

/// Originals are replaced in place. Keep paths across inode changes and
/// file identities across aliases. Only roots need ancestor comparisons.
final class ResizeReservations: Sendable {
    static let shared = ResizeReservations()

    private struct Claim {
        let job: UUID
        var paths = Set<String>()
        var parents = Set<String>()
        var identities = Set<String>()

        mutating func include(_ urls: [URL], roots: Bool) throws {
            for url in urls {
                try Task.checkCancellation()
                let resolved = url.resolvingSymlinksInPath().standardizedFileURL
                var path = resolved.path.lowercased()
                paths.insert(path)
                if let attrs = try? FileManager.default.attributesOfItem(atPath: resolved.path),
                   let device = attrs[.systemNumber], let inode = attrs[.systemFileNumber] {
                    identities.insert("\(device):\(inode)")
                }
                if roots {
                    while path != "/" && !path.isEmpty {
                        path = (path as NSString).deletingLastPathComponent
                        parents.insert(path)
                    }
                }
            }
        }

        func overlaps(_ other: Claim) -> Bool {
            !paths.isDisjoint(with: other.paths) || !paths.isDisjoint(with: other.parents)
                || !parents.isDisjoint(with: other.paths) || !identities.isDisjoint(with: other.identities)
        }
    }

    private let claims = OSAllocatedUnfairLock(initialState: [UUID: Claim]())

    func discover(_ items: [URL], job: UUID) throws -> [URL] {
        let id = UUID()
        var claim = Claim(job: job)
        func reserve(_ claim: Claim) throws {
            try claims.withLock { entries in
                guard !entries.values.contains(where: { $0.job != job && claim.overlaps($0) }) else {
                    throw ResizeConflict()
                }
                entries[id] = claim
            }
        }
        try claim.include(items, roots: true)
        try reserve(claim)
        do {
            let images = try ImageBatchProcessor().discoverImageFiles(in: items)
            try claim.include(images, roots: false)
            try reserve(claim)
            if images.isEmpty { claims.withLock { $0[id] = nil } }
            return images
        } catch {
            claims.withLock { $0[id] = nil }
            throw error
        }
    }

    func release(job: UUID) {
        claims.withLock { $0 = $0.filter { $0.value.job != job } }
    }
}
