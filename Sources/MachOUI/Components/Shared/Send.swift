import SwiftUI

/// A callback passed to a pure component. It always compares equal, so a component's `Equatable`
/// conformance (and SwiftUI's `.equatable()` diffing) depends on its props only, like `React.memo`.
public struct Send<Action>: Equatable {
    private let handler: @MainActor (Action) -> Void

    public init(_ handler: @escaping @MainActor (Action) -> Void) { self.handler = handler }

    @MainActor public func callAsFunction(_ action: Action) { handler(action) }

    /// Adapts a parent's callback to a child's action type.
    public func map<Child>(_ transform: @escaping @MainActor (Child) -> Action) -> Send<Child> {
        let h = handler
        return Send<Child> { h(transform($0)) }
    }

    /// A callback that ignores every action, for previews.
    public static var noop: Send<Action> { Send { _ in } }

    public static func == (lhs: Send<Action>, rhs: Send<Action>) -> Bool { true }
}
