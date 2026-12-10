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
        if trace { FileHandle.standardError.write(Data("action: \(action)\n".utf8)) }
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
            for page in 0..<count {
                let result = await Task.detached(priority: .userInitiated) {
                    SignatureVerifier.check(slice, page: page)
                }.value
                guard !Task.isCancelled else { return }
                self?.send(.pageChecked(slice: sliceIdx, page: page, result))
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
