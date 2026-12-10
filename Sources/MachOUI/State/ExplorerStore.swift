import Foundation
import MachOCore
import Observation

/// Holds the immutable file and the window's UI state. The only mutable object in the UI layer;
/// all changes go through `send(_:)` → `ExplorerReducer.reduce`.
@Observable @MainActor
public final class ExplorerStore {
    public let file: MachOFile
    public private(set) var state: ExplorerState

    /// Selector results keyed by their inputs. Plays the role of `useMemo` for expensive selectors.
    @ObservationIgnored let cache = SelectorCache()

    /// The running page-hash verification (the window's only side effect).
    @ObservationIgnored private var verification: Task<Void, Never>?

    public init(file: MachOFile, state: ExplorerState? = nil) {
        self.file = file
        self.state = state ?? ExplorerState(file: file)
        runEffects(after: nil)
    }

    /// Set `MACH_TRACE_ACTIONS=1` to log every dispatched action (debugging aid).
    @ObservationIgnored private let trace = ProcessInfo.processInfo.environment["MACH_TRACE_ACTIONS"] != nil

    public func send(_ action: ExplorerAction) {
        if trace {
            // A batch of page results would print thousands of elements; log its extent instead.
            let line = if case .pagesChecked(let slice, let first, let results) = action {
                "pagesChecked(slice: \(slice), first: \(first), count: \(results.count))"
            } else {
                "\(action)"
            }
            FileHandle.standardError.write(Data("action: \(line)\n".utf8))
        }
        var next = state
        ExplorerReducer.reduce(&next, action, file: file)
        if next != state { state = next }
        runEffects(after: action)
    }

    /// Side effects that follow an action. Reducer and components stay pure; this is where page
    /// hashing starts: automatically the first time a slice's Signature window is shown, and again
    /// on `.verifySignature` (the verdict badge).
    private func runEffects(after action: ExplorerAction?) {
        if state.view == .signature, state.pageChecks[state.sliceIdx] == nil,
           slice.codeSignature.codeDirectory.nCodeSlots > 0 {
            send(.verifySignature)
            return
        }
        guard action == .verifySignature else { return }
        let sliceIdx = state.sliceIdx
        let slice = file.slices[sliceIdx]
        let count = slice.codeSignature.codeDirectory.nCodeSlots
        verification?.cancel()
        verification = Task { [weak self] in
            var first = 0
            while first < count {
                // Hash pages off the main thread for about a quarter second, then report them as one
                // action: a large binary has tens of thousands of pages, and one action per page
                // re-rendered the window for each.
                let start = first
                let results = await Task.detached(priority: .userInitiated) {
                    let clock = ContinuousClock(), began = clock.now
                    var out: [PageCheck] = []
                    for page in start..<count {
                        out.append(SignatureVerifier.check(slice, page: page))
                        if clock.now - began > .milliseconds(250) { break }
                    }
                    return out
                }.value
                guard !Task.isCancelled else { return }
                self?.send(.pagesChecked(slice: sliceIdx, first: start, results))
                first += results.count
            }
        }
    }

    /// Waits for the running verification (tests).
    public func awaitVerification() async { await verification?.value }

    public var slice: Slice { file.slices[state.sliceIdx] }
}

/// A tiny memo table: one cached value per key type, recomputed only when its inputs change.
@MainActor
final class SelectorCache {
    private var entries: [ObjectIdentifier: (key: AnyHashable, value: Any)] = [:]

    func memo<Key: Hashable, Value>(_ key: Key, _ compute: () -> Value) -> Value {
        let slot = ObjectIdentifier(Value.self)
        if let hit = entries[slot], hit.key == AnyHashable(key), let value = hit.value as? Value {
            return value
        }
        let value = compute()
        entries[slot] = (AnyHashable(key), value)
        return value
    }
}
