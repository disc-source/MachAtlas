import SwiftUI

/// One status-bar segment.
public struct StatusItem: Hashable, Sendable {
    public let text: String
    public let mono: Bool

    public init(_ text: String, mono: Bool = true) {
        self.text = text
        self.mono = mono
    }
}

/// Props of the window footer.
public struct StatusBarProps: Hashable, Sendable {
    public let items: [StatusItem]
    public let trailing: String

    public init(items: [StatusItem], trailing: String) {
        self.items = items
        self.trailing = trailing
    }
}

/// 24 pt footer: selection facts on the left, context on the right. Pure.
public struct StatusBar: View, Equatable {
    public let props: StatusBarProps

    public init(props: StatusBarProps) { self.props = props }

    public var body: some View {
        HStack(spacing: 18) {
            ForEach(Array(props.items.enumerated()), id: \.offset) { _, item in
                Text(item.text).font(item.mono ? Theme.Font.mono(11) : Theme.Font.micro)
            }
            Spacer(minLength: 8)
            Text(props.trailing).font(Theme.Font.micro)
        }
        .foregroundStyle(Theme.textTertiary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: Theme.Metric.statusBarHeight)
        .background(Theme.pane)
        .overlay(alignment: .top) { Theme.separator.frame(height: 1) }
    }
}

#if DEBUG
struct StatusBar_Previews: PreviewProvider {
    static var previews: some View {
        StatusBar(props: StatusBarProps(items: [StatusItem("Offset 0x70"), StatusItem("VA 0x100000070"),
                                                StatusItem("16 B selected", mono: false)],
                                        trailing: "__TEXT · r-x"))
            .frame(width: 800)
    }
}
#endif
