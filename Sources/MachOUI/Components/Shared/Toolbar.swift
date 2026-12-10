import SwiftUI

/// Props of the window toolbar.
public struct ToolbarProps: Hashable, Sendable {
    public let title: String
    public let subtitle: String
    public let view: ExplorerView
    public let canBack: Bool
    public let canForward: Bool
    public let query: String
    public let inspectorOpen: Bool
    public let sidebarOpen: Bool

    public init(title: String, subtitle: String, view: ExplorerView, canBack: Bool, canForward: Bool,
                query: String, inspectorOpen: Bool, sidebarOpen: Bool) {
        self.title = title
        self.subtitle = subtitle
        self.view = view
        self.canBack = canBack
        self.canForward = canForward
        self.query = query
        self.inspectorOpen = inspectorOpen
        self.sidebarOpen = sidebarOpen
    }
}

/// Events the toolbar emits.
public enum ToolbarEvent: Hashable, Sendable {
    case back, forward, view(ExplorerView), query(String), toggleInspector, showSidebar
}

/// Back/forward, title, view switcher, search and the inspector toggle. Pure.
public struct Toolbar: View, Equatable {
    public let props: ToolbarProps
    public let send: Send<ToolbarEvent>

    public init(props: ToolbarProps, send: Send<ToolbarEvent>) {
        self.props = props
        self.send = send
    }

    public var body: some View {
        HStack(spacing: 10) {
            if !props.sidebarOpen {
                // Leave room for the traffic lights when the sidebar is hidden.
                Spacer().frame(width: 64)
                IconButton(systemName: "sidebar.left", label: "Show sidebar") { send(.showSidebar) }
            }
            HStack(spacing: 0) {
                IconButton(systemName: "chevron.left", label: "Back", enabled: props.canBack) { send(.back) }
                IconButton(systemName: "chevron.right", label: "Forward", enabled: props.canForward) { send(.forward) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(props.title).font(Theme.Font.bodyStrong).foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(props.subtitle).font(Theme.Font.micro).foregroundStyle(Theme.textTertiary)
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            SegmentedControl(options: ExplorerView.allCases.map { SegmentOption($0, $0.title) },
                             selected: props.view, accessibilityLabel: "View",
                             onChange: send.map { .view($0) })
                .equatable()
            Spacer(minLength: 12)
            SearchField(text: props.query, onChange: send.map { .query($0) })
            IconButton(systemName: "sidebar.right", label: "Toggle inspector") { send(.toggleInspector) }
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .frame(height: Theme.Metric.toolbarHeight)
        .background(Theme.toolbar)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// The rounded search field. The text lives in app state; this view only reports edits.
public struct SearchField: View {
    let text: String
    let onChange: Send<String>

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
            TextField("Search", text: Binding(get: { text }, set: { onChange($0) }))
                .textFieldStyle(.plain)
                .font(Theme.Font.body)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityLabel("Search")
        }
        .padding(.horizontal, 8)
        .frame(width: 200, height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.controlFill))
    }
}

#if DEBUG
struct Toolbar_Previews: PreviewProvider {
    static var previews: some View {
        Toolbar(props: ToolbarProps(title: "hello", subtitle: "Universal · arm64 · 33,432 bytes", view: .structure,
                                    canBack: true, canForward: false, query: "", inspectorOpen: true, sidebarOpen: true),
                send: .noop)
            .frame(width: 1000)
    }
}
#endif
