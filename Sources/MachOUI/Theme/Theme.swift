import AppKit
import MachOCore
import SwiftUI

/// Design tokens: the single source for every colour, type size and metric used by components.
/// Light values are the design's exact hexes; dark values are tuned to the same roles.
public enum Theme {
    // MARK: Surfaces
    public static let sidebar = Color(light: 0xEEEDF0, dark: 0x2A2A2E)
    public static let sidebarBorder = Color(light: 0xD9D9DD, dark: 0x3A3A3F)
    public static let toolbar = Color(light: 0xFBFBFC, dark: 0x26262A)
    public static let content = Color(light: 0xFFFFFF, dark: 0x1E1E21)
    public static let stripe = Color(light: 0xF4F5F5, dark: 0x252529)
    public static let pane = Color(light: 0xF6F6F7, dark: 0x232327)
    public static let inspector = Color(light: 0xFBFBFC, dark: 0x232327)
    public static let separator = Color(light: 0xE0E0E3, dark: 0x38383D)
    public static let columnSeparator = Color(light: 0xECECEE, dark: 0x303035)
    public static let controlFill = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.06, darkAlpha: 0.08)
    public static let segmentTrack = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.10)
    public static let segmentThumb = Color(light: 0xFFFFFF, dark: 0x5A5A5F)
    public static let barTrack = Color(light: 0xE5E5EA, dark: 0x3A3A3F)

    // MARK: Text
    public static let textPrimary = Color(light: 0x1D1D1F, dark: 0xF2F2F5)
    public static let textSecondary = Color(light: 0x3C3C43, dark: 0xC7C7CC)
    public static let textTertiary = Color(light: 0x5F5F64, dark: 0x9C9CA3)
    public static let textMuted = Color(light: 0x6E6E73, dark: 0x8E8E93)
    public static let textDisabled = Color(light: 0xA1A1A6, dark: 0x636366)
    public static let chevron = Color(light: 0x8E8E93, dark: 0x8E8E93)

    // MARK: Accent / selection
    public static let accent = Color(light: 0x0064E1, dark: 0x2D84F5)
    public static let onAccent = Color.white
    public static let highlight = Color(light: 0xDCEBFF, dark: 0x1F3A5E)

    // MARK: Hex view tints
    public static let hexLoadCommand = Color(light: 0xFFEBD1, dark: 0x4A3417)
    public static let hexSection = Color(light: 0xE1EEFF, dark: 0x1C3150)

    // MARK: Symbols view
    public static let stringChip = Color(light: 0xF3EDFF, dark: 0x332A4A)
    public static let stringChipText = Color(light: 0x4B2A8A, dark: 0xD2BEFF)
    public static let paddingChip = Color(light: 0xF2F2F4, dark: 0x2C2C30)
    public static let fixupChip = Color(light: 0xE3F5E8, dark: 0x1D3A26)
    public static let fixupChipText = Color(light: 0x1E5631, dark: 0x9BE0AF)
    public static let gotText = Color(light: 0x1E7B3E, dark: 0x5FD38A)
    public static let stubText = Color(light: 0x0050B5, dark: 0x6AAEFF)

    // Signature window
    public static let badgeSignature = Color(light: 0xFFE4EC, dark: 0x4A1E2B)
    public static let badgeSignatureText = Color(light: 0xA3123F, dark: 0xFF9DB8)
    public static let badgeNegative = Color(light: 0xFDE7E6, dark: 0x4A1E1E)
    public static let positive = gotText
    public static let negative = Color(light: 0xC4261D, dark: 0xFF6B60)

    // Welcome window
    public static let dropZone = Color(light: 0xF7F7F8, dark: 0x26262A)
    public static let dropZoneTargeted = Color(light: 0xEAF2FF, dark: 0x1F3A5E)
    public static let dropZoneBorder = Color(light: 0xB5B5BA, dark: 0x5A5A5F)
    public static let iconTile = Color(light: 0xEDEDF0, dark: 0x3A3A3F)

    /// Fill of a recent file's document-icon badge.
    public static func fileBadge(_ badge: FileBadge) -> Color {
        switch badge {
        case .executable: Color(light: 0x0064E1, dark: 0x0064E1)
        case .app: Color(light: 0x5856D6, dark: 0x5856D6)
        case .dylib: Color(light: 0xB35C00, dark: 0xB35C00)
        case .framework: Color(light: 0x1E7B3E, dark: 0x1E7B3E)
        case .bundle: Color(light: 0x8E44D9, dark: 0x8E44D9)
        case .object, .other: Color(light: 0x5F5F64, dark: 0x5F5F64)
        }
    }

    /// Light tint of a page in the Page Hashes strip, by the segment it belongs to.
    public static func pageTint(_ kind: RegionKind) -> Color {
        switch kind {
        case .textSection: highlight
        case .dataSection: Color(light: 0xDDF3E4, dark: 0x1D3A26)
        case .linkedit: Color(light: 0xEFE3FA, dark: 0x3A2A4A)
        default: barTrack
        }
    }

    /// Colour tag for each kind of byte range.
    public static func region(_ kind: RegionKind) -> Color {
        switch kind {
        case .header: Color(light: 0x5856D6, dark: 0x6E6CF0)
        case .loadCommands: Color(light: 0xFF9500, dark: 0xFF9F0A)
        case .textSection: Color(light: 0x007AFF, dark: 0x0A84FF)
        case .dataSection: Color(light: 0x34C759, dark: 0x30D158)
        case .linkedit: Color(light: 0xAF52DE, dark: 0xBF5AF2)
        case .codeSignature: Color(light: 0xFF2D55, dark: 0xFF375F)
        case .zeroFill: Color(light: 0xD1D1D6, dark: 0x48484A)
        case .textPadding: Color(light: 0xE5E5EA, dark: 0x3A3A3C)
        case .dataPadding: Color(light: 0xE3F5E8, dark: 0x1F3326)
        }
    }

    // MARK: Type scale
    public enum Font {
        public static let body = SwiftUI.Font.system(size: 13)
        public static let bodyStrong = SwiftUI.Font.system(size: 13, weight: .semibold)
        public static let table = SwiftUI.Font.system(size: 12.5)
        public static let small = SwiftUI.Font.system(size: 12)
        public static let smallStrong = SwiftUI.Font.system(size: 12, weight: .semibold)
        public static let caption = SwiftUI.Font.system(size: 11.5)
        public static let captionStrong = SwiftUI.Font.system(size: 11.5, weight: .semibold)
        public static let micro = SwiftUI.Font.system(size: 11)
        public static let sectionHeader = SwiftUI.Font.system(size: 11, weight: .semibold)
        public static let title = SwiftUI.Font.system(size: 15, weight: .semibold)

        public static func mono(_ size: CGFloat, _ weight: SwiftUI.Font.Weight = .regular) -> SwiftUI.Font {
            .system(size: size, weight: weight, design: .monospaced)
        }
    }

    // MARK: Metrics
    public enum Metric {
        public static let sidebarWidth: CGFloat = 248
        public static let inspectorWidth: CGFloat = 260
        public static let toolbarHeight: CGFloat = 52
        public static let statusBarHeight: CGFloat = 24
        public static let rowHeight: CGFloat = 24
        public static let headerRowHeight: CGFloat = 26
        public static let paneHeaderHeight: CGFloat = 26
        public static let cornerRadius: CGFloat = 6
        public static let tagSize: CGFloat = 9
        public static let kvLabelWidth: CGFloat = 96
    }
}

public extension Color {
    /// An appearance-adaptive colour from two `0xRRGGBB` values, without an asset catalog.
    init(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(rgb: isDark ? dark : light, alpha: isDark ? darkAlpha : lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(rgb: UInt32, alpha: Double) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                  green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255,
                  alpha: alpha)
    }
}
