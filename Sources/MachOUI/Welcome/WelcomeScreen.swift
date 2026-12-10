import SwiftUI

// MARK: - Props and events

/// Everything the welcome window shows. Built by `WelcomeSelectors.screen`.
public struct WelcomeProps: Equatable {
    public var version: String
    public var rows: [RecentRowProps]
    /// Recent files before filtering.
    public var totalRecents: Int
    public var selectedID: String?
    public var filter: String
    public var showAtLaunch: Bool
    public var dropTargeted: Bool

    public init(version: String, rows: [RecentRowProps], totalRecents: Int, selectedID: String?,
                filter: String, showAtLaunch: Bool, dropTargeted: Bool) {
        self.version = version
        self.rows = rows
        self.totalRecents = totalRecents
        self.selectedID = selectedID
        self.filter = filter
        self.showAtLaunch = showAtLaunch
        self.dropTargeted = dropTargeted
    }

    public var selectedRow: RecentRowProps? { rows.first { $0.id == selectedID } }
}

public struct RecentRowProps: Equatable, Identifiable {
    public let id: String
    public let name: String
    public let typeLabel: String
    public let path: String
    public let archs: [String]
    public let when: String
    public let badge: FileBadge
    /// The file is gone: the row is dimmed and opening it is refused.
    public let missing: Bool
}

public enum WelcomeEvent: Equatable {
    case chooseFile
    case openApp
    case goToPath
    case drop([URL])
    case dropTargeted(Bool)
    case filter(String)
    case select(String)
    /// Double-click, Return or the Open button on a row.
    case open(String)
    case showInFinder(String)
    case remove(String)
    case clearRecents
    case showAtLaunch(Bool)
}

public enum WelcomeSelectors {
    public static func screen(recents: [RecentFile], filter: String, selectedID: String?,
                              version: String, showAtLaunch: Bool, dropTargeted: Bool,
                              now: Date = Date(), home: String = NSHomeDirectory(),
                              exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> WelcomeProps {
        let rows = recents.filter { $0.matches(filter) }.map { r in
            RecentRowProps(id: r.id, name: r.name, typeLabel: r.typeLabel, path: r.displayPath(home: home),
                           archs: r.archs, when: r.whenLabel(now: now), badge: r.badge, missing: !exists(r.path))
        }
        // Keep the selection on a visible row: the first one when the selected row is filtered out.
        let selected = rows.contains { $0.id == selectedID } ? selectedID : rows.first?.id
        return WelcomeProps(version: version, rows: rows, totalRecents: recents.count, selectedID: selected,
                            filter: filter, showAtLaunch: showAtLaunch, dropTargeted: dropTargeted)
    }
}

// MARK: - Screen

/// The window shown at launch: open a file on the left, recent files on the right.
public struct WelcomeScreen: View {
    public let props: WelcomeProps
    public let send: Send<WelcomeEvent>

    public init(props: WelcomeProps, send: Send<WelcomeEvent>) {
        self.props = props
        self.send = send
    }

    public var body: some View {
        HStack(spacing: 0) {
            OpenPane(props: props, send: send)
                .frame(width: 420)
            RecentsPane(props: props, send: send)
                .frame(maxWidth: .infinity)
                .background(Theme.pane)
                .overlay(alignment: .leading) { Theme.separator.frame(width: 1) }
        }
        .background(Theme.content)
        .ignoresSafeArea()
    }
}

// MARK: Left pane

private struct OpenPane: View {
    let props: WelcomeProps
    let send: Send<WelcomeEvent>

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                AppIconTile()
                Text("MachAtlas")
                    .font(.system(size: 24, weight: .semibold))
                    .padding(.top, 14)
                Text(props.version)
                    .font(Theme.Font.small)
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(.top, 36)

            DropZone(targeted: props.dropTargeted, send: send)
                .padding(.top, 20)

            VStack(spacing: 2) {
                ActionRow(symbol: "square.grid.2x2", title: "Open an App…",
                          detail: "Inspect the main executable of an app", shortcut: "⇧⌘A") {
                    send(.openApp)
                }
                ActionRow(symbol: "text.line.first.and.arrowtriangle.forward", title: "Go to Path…",
                          detail: "Type or paste a path, e.g. /usr/lib/dyld", shortcut: "⇧⌘G") {
                    send(.goToPath)
                }
            }
            .padding(.top, 14)

            Spacer(minLength: 14)

            Toggle("Show this window when MachAtlas opens", isOn: Binding(
                get: { props.showAtLaunch }, set: { send(.showAtLaunch($0)) }))
                .toggleStyle(.checkbox)
                .font(Theme.Font.small)
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 20)
        .frame(maxHeight: .infinity)
    }
}

/// The app icon, as in the Dock.
struct AppIconTile: View {
    var body: some View {
        AppIconArt()
            .frame(width: 88, height: 88)
            .shadow(color: .black.opacity(0.22), radius: 8, y: 6)
    }
}

private struct DropZone: View {
    let targeted: Bool
    let send: Send<WelcomeEvent>

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(targeted ? Theme.accent : Theme.textMuted)
            Text(targeted ? "Release to open" : "Drop a Mach-O file here")
                .font(Theme.Font.bodyStrong)
                .foregroundStyle(targeted ? Theme.stubText : Theme.textPrimary)
            Text("Executables, universal binaries, .dylib, .bundle, .o, .app and .framework (the main executable is opened)")
                .font(Theme.Font.caption)
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 300)
                .fixedSize(horizontal: false, vertical: true)
            Button("Choose File…") { send(.chooseFile) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 6)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .background(targeted ? Theme.dropZoneTargeted : Theme.dropZone,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(targeted ? Theme.accent : Theme.dropZoneBorder,
                              style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
        .dropDestination(for: URL.self) { urls, _ in
            send(.drop(urls))
            return !urls.isEmpty
        } isTargeted: { send(.dropTargeted($0)) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop a Mach-O file here")
    }
}

private struct ActionRow: View {
    let symbol: String
    let title: String
    let detail: String
    let shortcut: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(Theme.iconTile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(Theme.Font.bodyStrong).foregroundStyle(Theme.textPrimary)
                    Text(detail).font(Theme.Font.caption).foregroundStyle(Theme.textTertiary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(shortcut).font(Theme.Font.caption).foregroundStyle(Theme.textTertiary)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .contentShape(Rectangle())
            .background(hovered ? Theme.controlFill : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

// MARK: Right pane

private struct RecentsPane: View {
    let props: WelcomeProps
    let send: Send<WelcomeEvent>
    @FocusState private var listFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("Recent").font(Theme.Font.bodyStrong)
                Text(props.totalRecents == 1 ? "1 file" : "\(props.totalRecents) files")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
                FilterField(text: props.filter) { send(.filter($0)) }
                    .frame(width: 190)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            list
                .frame(maxHeight: .infinity)

            HStack(spacing: 8) {
                Button("Clear Recents") { send(.clearRecents) }
                    .buttonStyle(.link)
                    .disabled(props.totalRecents == 0)
                Spacer()
                Button("Show in Finder") { if let id = props.selectedID { send(.showInFinder(id)) } }
                    .disabled(props.selectedRow?.missing ?? true)
                Button("Open") { if let id = props.selectedID { send(.open(id)) } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(props.selectedRow?.missing ?? true)
            }
            .controlSize(.large)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .top) { Theme.separator.frame(height: 1) }
        }
    }

    @ViewBuilder
    private var list: some View {
        if props.rows.isEmpty {
            EmptyMessage(props.totalRecents == 0 ? "Files you open appear here." : "No recent files match “\(props.filter)”.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(props.rows) { row in
                            RecentRow(row: row, selected: row.id == props.selectedID)
                                .id(row.id)
                                .onTapGesture(count: 2) { send(.open(row.id)) }
                                .simultaneousGesture(TapGesture().onEnded {
                                    listFocused = true
                                    send(.select(row.id))
                                })
                                .contextMenu {
                                    Button("Open") { send(.open(row.id)) }.disabled(row.missing)
                                    Button("Show in Finder") { send(.showInFinder(row.id)) }.disabled(row.missing)
                                    Divider()
                                    Button("Remove from Recents") { send(.remove(row.id)) }
                                }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($listFocused)
                .onKeyPress(.upArrow) { move(-1, proxy) }
                .onKeyPress(.downArrow) { move(1, proxy) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Recent files")
            }
        }
    }

    private func move(_ delta: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let ids = props.rows.map(\.id)
        guard !ids.isEmpty else { return .ignored }
        let current = props.selectedID.flatMap { ids.firstIndex(of: $0) } ?? (delta > 0 ? -1 : ids.count)
        let next = ids[max(0, min(ids.count - 1, current + delta))]
        send(.select(next))
        proxy.scrollTo(next)
        return .handled
    }
}

private struct FilterField: View {
    let text: String
    let onChange: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.textTertiary)
            TextField("Filter", text: Binding(get: { text }, set: { if $0 != text { onChange($0) } }))
                .textFieldStyle(.plain)
                .font(Theme.Font.table)
                .accessibilityLabel("Filter recent files")
            if !text.isEmpty {
                Button { onChange("") } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.textMuted)
                    .accessibilityLabel("Clear filter")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(Theme.controlFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

private struct RecentRow: View {
    let row: RecentRowProps
    let selected: Bool

    var body: some View {
        let sub = selected ? Color.white.opacity(0.82) : Theme.textTertiary
        HStack(spacing: 12) {
            DocumentIcon(badge: row.badge)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(row.name).font(Theme.Font.bodyStrong).lineLimit(1)
                    Text(row.typeLabel).font(Theme.Font.mono(11)).foregroundStyle(sub).lineLimit(1)
                }
                Text(row.missing ? "Not found: \(row.path)" : row.path)
                    .font(Theme.Font.mono(11))
                    .foregroundStyle(sub)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(row.archs, id: \.self) { arch in
                        Text(arch)
                            .font(Theme.Font.mono(10.5))
                            .padding(.horizontal, 5)
                            .frame(height: 16)
                            .foregroundStyle(selected ? Theme.onAccent : Theme.textSecondary)
                            .background(selected ? Color.white.opacity(0.22) : Theme.barTrack,
                                        in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                }
                Text(row.when).font(Theme.Font.micro).foregroundStyle(sub)
            }
        }
        .foregroundStyle(selected ? Theme.onAccent : Theme.textPrimary)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 54)
        .background(selected ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .opacity(row.missing ? 0.5 : 1)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name), \(row.typeLabel), \(row.archs.joined(separator: " and ")), \(row.when)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct DocumentIcon: View {
    let badge: FileBadge

    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.white)
            .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
            .overlay {
                RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5)
            }
            .overlay(alignment: .bottom) {
                Text(badge.rawValue)
                    .font(Theme.Font.mono(8, .semibold))
                    .padding(.horizontal, 3)
                    .padding(.vertical, 1)
                    .foregroundStyle(.white)
                    .background(Theme.fileBadge(badge), in: RoundedRectangle(cornerRadius: 2))
                    .padding(.bottom, 4)
            }
            .frame(width: 32, height: 38)
    }
}

// MARK: - Slice chooser

/// The sheet asking which slice of a universal binary to open.
public struct SliceChooser: View {
    public let fileName: String
    public let archs: [String]
    @Binding public var selection: Int
    @Binding public var alwaysNative: Bool
    public let onCancel: () -> Void
    public let onOpen: () -> Void

    public init(fileName: String, archs: [String], selection: Binding<Int>, alwaysNative: Binding<Bool>,
                onCancel: @escaping () -> Void, onOpen: @escaping () -> Void) {
        self.fileName = fileName
        self.archs = archs
        _selection = selection
        _alwaysNative = alwaysNative
        self.onCancel = onCancel
        self.onOpen = onOpen
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("“\(fileName)” is a universal binary").font(.system(size: 14, weight: .semibold))
            Text("Choose the architecture slice to inspect. You can switch slices later from the sidebar.")
                .font(Theme.Font.table)
                .foregroundStyle(Theme.textSecondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
                .padding(.bottom, 14)

            VStack(spacing: 4) {
                ForEach(Array(archs.enumerated()), id: \.offset) { i, arch in
                    let on = i == selection
                    Button { selection = i } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .strokeBorder(on ? Theme.accent : Theme.textDisabled, lineWidth: on ? 5 : 1)
                                .background(Circle().fill(Color.white))
                                .frame(width: 16, height: 16)
                            Text(arch).font(Theme.Font.mono(13, .medium))
                            Text(HostArch.note(for: arch)).font(Theme.Font.caption).foregroundStyle(Theme.textTertiary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                        .background(on ? Theme.highlight : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(arch), \(HostArch.note(for: arch))")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(4)
            .background(Theme.content, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.separator, lineWidth: 0.5)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Architecture")

            Toggle("Always open the slice that matches this Mac", isOn: $alwaysNative)
                .toggleStyle(.checkbox)
                .font(Theme.Font.small)
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 12)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Open \(archs.indices.contains(selection) ? archs[selection] : "")", action: onOpen)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 16)
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .padding(.bottom, 18)
        .frame(width: 440)
    }
}
