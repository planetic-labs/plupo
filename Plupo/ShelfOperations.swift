import Foundation
import Combine

protocol ActionRetryPolicy: Error { var allowsRetry: Bool { get } }

struct ActionContext: Sendable {
    let id: UUID
    let report: @MainActor @Sendable (Double?, String?) -> Void

    let copied: @MainActor @Sendable () -> Void

    nonisolated func update(_ fraction: Double?, _ message: String? = nil) {
        Task { @MainActor in report(fraction, message) }
    }

    // Keep the slot occupied until the background worker actually finishes.
    func worker<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let worker = Task.detached(priority: .userInitiated, operation: body)
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: { worker.cancel() }
    }
}

@MainActor final class ShelfOperations: ObservableObject {
    enum Phase: Equatable {
        case waiting, running, stopping, failed(String), done(String)
    }

    struct Card: Identifiable {
        let id: UUID
        let title, symbol: String
        let external: Bool
        var phase = Phase.waiting
        var allowsRetry = true
        var fraction: Double?
        var message: String?
    }

    typealias Work = @MainActor (ActionContext) async throws -> [ShelfItem]
    final class Inputs {
        var items: [ShelfItem]
        init(_ items: [ShelfItem] = []) { self.items = items }
    }

    var retainedInputs: [ShelfItem] { jobs.values.flatMap { $0.inputs.items } }
    var running: Bool { !tasks.isEmpty }

    struct Job {
        var inputs = Inputs()
        let title, symbol: String
        var external = false
        var copied = false
        let run: Work
    }

    @Published private(set) var cards: [Card] = []
    private var jobs: [UUID: Job] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    var limit = 3 { didSet { pump() } }
    var reveal: (() -> Void)?
    var changed: (() -> Void)?
    var deliver: (([ShelfItem]) -> Void)?

    @discardableResult
    func submit(_ job: Job) -> UUID {
        let id = UUID()
        jobs[id] = job
        cards.append(Card(id: id, title: job.title, symbol: job.symbol, external: job.external))
        pump()
        reveal?()
        return id
    }

    private func pump() {
        while tasks.count < min(8, max(1, limit)),
              let i = cards.firstIndex(where: { $0.phase == .waiting }) {
            let id = cards[i].id
            guard let job = jobs[id] else { return }
            cards[i].phase = .running
            let context = ActionContext(id: id, report: { [weak self] fraction, message in
                guard let self, let index = self.cards.firstIndex(where: { $0.id == id && $0.phase == .running }) else { return }
                self.cards[index].fraction = fraction
                self.cards[index].message = message
            }, copied: { [weak self] in self?.jobs[id]?.copied = true })
            tasks[id] = Task { [weak self] in
                do {
                    try Task.checkCancellation()
                    let output = try await job.run(context)
                    try Task.checkCancellation()
                    self?.finish(id, output: output, error: nil)
                } catch {
                    self?.finish(id, output: [], error: error)
                }
            }
        }
    }

    private func finish(_ id: UUID, output: [ShelfItem], error: Error?) {
        guard let i = cards.firstIndex(where: { $0.id == id }) else { return }
        tasks[id] = nil
        defer { pump(); changed?() }
        if cards[i].phase == .stopping || error is CancellationError {
            dismiss(id)
        } else if let error {
            cards[i].allowsRetry = (error as? ActionRetryPolicy)?.allowsRetry ?? true
            cards[i].phase = .failed(error.localizedDescription)
        } else if !output.isEmpty {
            deliver?(output)
            dismiss(id)
        } else {
            let copied = jobs[id]?.copied == true
            jobs[id] = nil
            cards[i].phase = .done(copied
                ? String(localized: "operations.copied", defaultValue: "Copied to Clipboard")
                : String(localized: "operations.done", defaultValue: "Completed"))
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                self?.dismiss(id)
            }
        }
    }

    func dismiss(_ id: UUID) {
        if let task = tasks[id] {
            if let i = cards.firstIndex(where: { $0.id == id }) { cards[i].phase = .stopping }
            task.cancel()
            return
        }
        jobs[id] = nil
        cards.removeAll { $0.id == id }
        changed?()
    }

    func retry(_ id: UUID) {
        guard let job = jobs[id], let card = cards.first(where: { $0.id == id }),
              card.allowsRetry, case .failed = card.phase else { return }
        dismiss(id)
        submit(job)
    }
}
