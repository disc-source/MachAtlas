import SwiftUI

/// One option of a `SegmentedControl`.
public struct SegmentOption<ID: Hashable & Sendable>: Hashable, Sendable {
    public let id: ID
    public let label: String

    public init(_ id: ID, _ label: String) {
        self.id = id
        self.label = label
    }
}

/// The design's macOS-style segmented control (grey track, white raised thumb).
public struct SegmentedControl<ID: Hashable & Sendable>: View, Equatable {
    public let options: [SegmentOption<ID>]
    public let selected: ID
    public let accessibilityLabel: String
    public let onChange: Send<ID>

    public init(options: [SegmentOption<ID>], selected: ID, accessibilityLabel: String, onChange: Send<ID>) {
        self.options = options
        self.selected = selected
        self.accessibilityLabel = accessibilityLabel
        self.onChange = onChange
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { option in
                let on = option.id == selected
                Button { onChange(option.id) } label: {
                    Text(option.label)
                        .font(.system(size: 12.5))
                        .foregroundStyle(on ? Theme.textPrimary : Theme.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(Theme.segmentThumb)
                                    .shadow(color: .black.opacity(0.25), radius: 0.75, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7).fill(Theme.segmentTrack))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool {
        l.options == r.options && l.selected == r.selected
    }
}
