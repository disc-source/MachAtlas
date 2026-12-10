# MachAtlas

A native macOS (SwiftUI) structure viewer for Mach-O binaries. It has four views: Structure, Layout, Symbols and Signature. The Structure view includes a File Layout strip: the whole slice drawn as proportional regions, with a bracket under the segment that holds the selection; clicking a region jumps there. The Signature view decodes the SuperBlob and CodeDirectory and verifies every code page's SHA-256 (the only side effect, run by the store and fed back as actions).

It opens real files through the sibling MachOParser package (executables, universal binaries, dylibs, bundles, object files; `.app` and `.framework` open their main executable). It starts on a welcome window with recent files; the built-in sample, the universal `hello` binary from the design, is under Help ▸ Open Sample Binary.

## Quick start

```bash
swift run MachAtlas                        # launch (opens the welcome window)
swift run MachAtlas --open /usr/lib/dyld   # open a file directly
swift run MachAtlas --sample               # open the sample binary, skipping the welcome window
swift run MachAtlas --view layout          # sample in layout | symbols | signature
scripts/test.sh                # Swift Testing suites (works with Command Line Tools only)
scripts/ui_flows.sh            # drive the real app through every click (needs Accessibility); see UI_FLOWS.md
scripts/make_icon.sh           # render the icon to Assets/AppIcon.icns (from AppIconArt)
scripts/package_app.sh         # dist/MachAtlas.app + zip
open Package.swift             # Xcode
```

Set `MACH_TRACE_ACTIONS=1` to log every dispatched action to stderr.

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
| `MachOCore` | Immutable `Sendable` models (`MachOFile`, `Slice`, `LoadCommand`, `Segment`, `Section`, `Symbol`, …), `Fmt`, `MachOFileSource`, and the `SampleHello` fixture. The fixture writes real bytes through `ByteWriter`, so the field list and the hex always agree. No UI. |
| `MachOUI` | `Theme` tokens, `ExplorerState` / `ExplorerAction` / `ExplorerReducer` / `ExplorerStore`, `Selectors/`, `Components/`, `Screens/`, `ExplorerWindow`. |
| `Mach` | The app: the window scene and menu commands (⌘1–4 views, ⌘[ ⌘] history, ⌃⌘S sidebar, ⌥⌘I inspector). |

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
