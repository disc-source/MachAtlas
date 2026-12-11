<p align="center">
  <img src="Assets/AppIcon.png" width="128" alt="MachAtlas icon">
</p>

# MachAtlas

A native macOS app for exploring Mach-O binaries: executables, universal binaries, dylibs, bundles and object files. It maps every byte of a file, links each field to its bytes, and checks the code signature page by page.

## Features

- **Four views of one file.**
  - **Structure:** the header, load commands, sections, dyld info, symbols and signature as an outline, with a field table and a hex view. Selecting a field highlights its bytes, and clicking a byte selects its field.
  - **Layout:** segments and sections drawn to scale, with a byte map that can show entropy to reveal compressed, encrypted or padded areas.
  - **Symbols:** imported, exported and local symbols, grouped by library and filterable.
  - **Signature:** the code-signing SuperBlob and CodeDirectory, decoded. MachAtlas recomputes the SHA-256 of every code page in the background and shows which match.
- **File layout strip.** The whole slice drawn as proportional regions (header, load commands, zero fill, sections, `__LINKEDIT`, signature). Click a region to jump to it.
- **Real files, safely.** Files are memory-mapped and parsed off the main thread. `.app`, `.framework` and other bundles open their main executable. Damaged or unusual files still open, with the problems listed in a banner.
- **Universal binaries.** Switch slices from the sidebar. When you open one from the welcome window, MachAtlas asks which slice to inspect, or opens the one that matches your Mac.
- **Welcome window.** Drop a file, choose one, open an app from /Applications, or type a path, and get back to recent files quickly.
- **A Mac app.** SwiftUI, light and dark mode, drag and drop, back/forward history, and keyboard shortcuts for nearly everything.

## Requirements

- macOS 14 or later
- Swift 6 (Xcode, or the Command Line Tools alone)

## Getting started

```bash
git clone https://github.com/disc-source/MachAtlas.git
cd MachAtlas
swift run MachAtlas
```

SwiftPM fetches [MachOParser](https://github.com/disc-source/MachOParser) from GitHub on the first build; the package tracks its `main` branch. To work on the parser alongside the app, run `swift package edit MachOParser --path ../MachOParser` (and `swift package unedit MachOParser` to go back).

To build an app you can keep in /Applications:

```bash
scripts/package_app.sh   # writes dist/MachAtlas.app and dist/MachAtlas-macos-arm64.zip
```

## Usage

Open a file from the welcome window, with File ▸ Open (⌘O), or by dropping it on any window. Help ▸ Open Sample Binary shows the built-in universal `hello` binary.

| Shortcut | Action |
|---|---|
| ⌘O | Open a file |
| ⇧⌘A | Open an app from /Applications |
| ⇧⌘G | Go to a typed or pasted path |
| ⇧⌘1 | Show the welcome window |
| ⌘1 – ⌘4 | Structure, Layout, Symbols, Signature |
| ⌘[ / ⌘] | Back / Forward |
| ⌃⌘S | Show or hide the structure sidebar |
| ⌥⌘I | Show or hide the inspector |

Launch options, mainly for scripting and screenshots:

```bash
swift run MachAtlas --open /usr/lib/dyld   # open a file directly
swift run MachAtlas --sample               # open the sample binary, skipping the welcome window
swift run MachAtlas --view layout          # sample in layout | symbols | signature
```

Pass `--sample` on its own. AppKit reads `-key value` pairs from the command line, so `--sample --view layout` makes it treat `layout` as a document to open, and no window appears.

## Development

```bash
scripts/test.sh        # unit tests (Swift Testing; works with the Command Line Tools alone)
scripts/ui_flows.sh    # drive the real app through every flow (needs Accessibility permission)
scripts/ui_flows.sh --calculator   # the same kind of flows on macOS Calculator, a large real binary
scripts/make_icon.sh   # render the icon to Assets/AppIcon.icns and Assets/AppIcon.png
open Package.swift     # open in Xcode
```

- **UI flows.** `scripts/ui_flows.sh` launches the app and clicks through it with the Accessibility API, checking both the actions it logs and what appears on screen. `FLOWS_ONLY=F12,F13,F14 .build/ui-flows` runs selected flows. [UI_FLOWS.md](UI_FLOWS.md) describes every flow.
- **The icon** is drawn in code by `AppIconArt` (`Sources/MachOUI/Theme/AppIconArt.swift`). Edit it there and run `scripts/make_icon.sh`; `package_app.sh` copies the `.icns` into the app.

| Environment variable | Effect |
|---|---|
| `MACH_TRACE_ACTIONS=1` | Log every dispatched action, and every welcome-window event, to stderr. |
| `MACH_TRACE_HITCHES=1` | Log every main-thread stall over 25 ms, scrolling included, to stderr (`hitch: 120 ms`). |
| `MACH_DEFAULTS_SUITE=<name>` | Keep settings and recent files in a separate defaults domain (the UI flows use this). |

## Architecture

The UI is built from **pure components**, as in React. Data flows one way:

```
MachOFile (immutable model) ─┐
                             ├─► selectors (pure funcs) ─► Props (Hashable values) ─► pure Views
ExplorerState (one struct) ──┘                                                          │
      ▲                                                                                 │
      └──── ExplorerReducer.reduce(state, action) ◄── ExplorerAction ◄── Send<Event> ◄───┘
```

| Module | Contents |
|---|---|
| `MachOCore` | Immutable `Sendable` models (`MachOFile`, `Slice`, `LoadCommand`, `Segment`, `Section`, `Symbol`, …), `Fmt`, `MachOFileSource`, `SignatureVerifier` and the `SampleHello` fixture. The fixture writes real bytes through `ByteWriter`, so the field list and the hex always agree. No UI. |
| `MachOUI` | `Theme` tokens and the `AppIconArt` icon, `ExplorerState` / `ExplorerAction` / `ExplorerReducer` / `ExplorerStore`, `Selectors/`, `Components/`, `Screens/`, `ExplorerWindow`, and `Welcome/` (the welcome screen, `RecentFilesStore`, the slice chooser). |
| `MachOBridge` | The only module that sees MachOParser. `ParserFileSource` loads a file and `MachOFileMapper` maps the parser's 1:1 structures onto `MachOCore` models; `FilePeek` reads just the fat header to list a file's slices. |
| `MachAtlas` | The app: the welcome and explorer window scenes, open panels, launch options and menu commands. |

### Rules

1. **Components are pure.** Each component is `struct X: View, Equatable` that takes a `props` value and typed callbacks (`Send<T>`).
   - Components never read the store and have no app `@State`.
   - The only exception is visual hover in `HoverButtonStyle`.
   - `Send` always compares as equal, so `.equatable()` diffs on props only. This works like `React.memo`.
2. **One stateful view.** `ExplorerWindow` owns the `ExplorerStore`. It runs the selectors, passes the props down, and maps component events onto `ExplorerAction`.
3. **One reducer.** `ExplorerReducer.reduce` is the only place state changes. It is pure and tested without SwiftUI. Back/forward history is a list of `NavLocation` snapshots.
4. **Selectors are the view-model layer.** `ChromeSelectors`, `StructureSelectors`, `LayoutSelectors`, `SymbolSelectors` and `NodeResolver` turn `(file, state)` into props. Expensive selectors, such as the byte map, are memoized in `SelectorCache`.
5. **Tokens, not literals.** Every colour, font and metric comes from `Theme`.
   - Light mode uses the design's exact hexes.
   - Dark mode uses tuned values through `Color(light:dark:)`.

### How it differs from Archer

- **One reducer instead of many feature stores.** Archer uses several `@Observable` feature stores joined by a weak session protocol.
- **Selector files instead of a container per panel.** Archer pairs a `*Presentation.make` with a `*Container` for each panel.
- **Swift Testing instead of an XCTest stand-in.** Tests use `swift test` through `scripts/test.sh` rather than Archer's hand-written XCTest replacement.
- **Equatable views.** These let SwiftUI skip re-rendering a component when its props haven't changed.

## Adding a component

1. Define `XProps: Hashable, Sendable` and `struct X: View, Equatable` under `Components/<Area>/`.
2. Add a `selectX(file, state) -> XProps` function to the area's selector file and test it in `Tests/MachOUITests/SelectorTests.swift`.
3. If the component emits events, add an event case. Map it in `ExplorerWindow` and handle it in `ExplorerReducer`, then add a reducer test.
4. Add a `PreviewProvider` that uses hand-written props.
