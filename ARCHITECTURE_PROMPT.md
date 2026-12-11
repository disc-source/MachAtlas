# Prompt: build a macOS app with the MachAtlas architecture and testing method

Fill in the `{{…}}` placeholders, then paste everything below the line into a new session in the new
project.

---

Build **{{APP_NAME}}**, a native macOS app (SwiftUI, macOS 14+, Swift 6, Swift Package Manager only, no
Xcode project) that {{ONE-SENTENCE PURPOSE, e.g. "explores SQLite database files page by page"}}.
The data comes from {{DATA SOURCE, e.g. "files the user opens" / "a third-party parser package" / "a REST API"}}.

Follow the architecture and testing method below exactly. Where it conflicts with a habit of yours,
the text below wins.

## 1. Package layout: four targets, dependencies point one way

```
{{Prefix}}Core     immutable models, formatting helpers, a built-in sample fixture. No UI, no third-party code.
{{Prefix}}UI       Theme tokens, State/Action/Reducer/Store, Selectors/, Components/, Screens/, the root window view.
{{Prefix}}Bridge   the ONLY target that imports the external data source/parser; maps its types onto Core models.
{{APP_NAME}}       thin executable: scenes, menu commands, open panels, launch options.
```

- UI depends on Core only. Bridge depends on Core plus the external package. The app depends on all three.
- Core and UI must build and test without the external dependency.
- One test target per library: `{{Prefix}}CoreTests`, `{{Prefix}}UITests`, `{{Prefix}}BridgeTests`.
- Put a comment above each target in `Package.swift` that says in one line what it holds.

## 2. Unidirectional data flow (React/Redux style)

```
Model (immutable, Sendable) ─┐
                             ├─► selectors (pure funcs) ─► Props (Hashable values) ─► pure Views
AppState (one struct) ───────┘                                                          │
      ▲                                                                                 │
      └──── Reducer.reduce(&state, action, model) ◄── Action ◄── Send<Event> ◄───────────┘
```

Rules:

1. **Components are pure.** Each one is `struct X: View, Equatable` and takes an `XProps: Hashable, Sendable`
   value plus typed callbacks of type `Send<T>`. Components never read the store and keep no app `@State`.
   The only allowed local state is purely visual (hover). `Send` always compares as equal, so `.equatable()`
   diffs on props only (like `React.memo`).
2. **One stateful view.** The root window view owns the single `@Observable @MainActor` store. It runs the
   selectors, passes props down, and maps component events onto actions.
3. **One reducer.** `Reducer.reduce(&state, action, model:)` is the only place state changes. It is pure,
   synchronous and testable without SwiftUI. If navigation has history, store it in the state as a list of
   location snapshots (back/forward stacks). Re-selecting the current item is a no-op that adds no history.
4. **Side effects live only in the store**, in `runEffects(after:)` after each `send`. Long work runs in a
   cancellable `Task` off the main thread and reports back through ordinary actions (in batches, not one
   action per item).
5. **Selectors are the view-model layer.** One file per screen area (`XSelectors.swift`), each exposing
   `screen(model, state) -> ScreenProps` plus small testable helpers. All formatting (hex, sizes, counts,
   plurals, captions, status-bar text) happens here, not in views. Memoize expensive selectors in a small
   `SelectorCache.memo(key) { … }` held by the store.
6. **Tokens, not literals.** Every colour, font and metric comes from `Theme`. Dark mode uses
   `Color(light:dark:)`.
7. **The store only assigns state when it changed** (`if next != state { state = next }`), so equal
   states trigger no re-render.
8. **Large data stays responsive.** Use lazy stacks/lists. Never build every row of a big table at once.
   Parse and map off the main thread. Treat damaged input as data: map what you can, collect warnings, show
   them in a banner, and never fail the whole load because one part fails.

## 3. The sample fixture

Put a small, realistic, **deterministic** sample (`Sample{{Thing}}`) in Core. Build it from real bytes or
records through a writer helper, so every derived view (fields, raw data, offsets) agrees by construction.
`ExplorerState(model:)`-style initial state should have a sensible default selection. Unit tests, previews
and UI flows all use this fixture.

## 4. Launch options and debug hooks (needed by the tests)

- `--sample` opens the fixture directly. `--open <path>` opens a file. `--view <name>` picks the starting screen.
- `{{PREFIX}}_TRACE_ACTIONS=1`: the store writes `action: <action>` to stderr for every dispatched action,
  summarising huge payloads. Also log other windows' events the same way.
- `{{PREFIX}}_TRACE_HITCHES=1`: log every main-thread stall over 25 ms (`hitch: 120 ms`).
- `{{PREFIX}}_DEFAULTS_SUITE=<name>`: keep settings and recent items in a separate defaults domain, so tests
  never touch the user's own.
- Give every interactive control an accessibility label (description) that is stable and unique enough to
  find, e.g. `"arm64, 0xC000"`. Make rows report `selected`. Expose disclosure triangles as named
  "Expand"/"Collapse" accessibility actions.

## 5. Testing method: three layers

### 5a. Unit tests (Swift Testing, `scripts/test.sh`)

- Use `import Testing`, `@Suite`, `@Test`, `#expect` and `#require`. Do not use XCTest.
- `scripts/test.sh` wraps `swift test` and, when only the Command Line Tools are installed, adds the
  `-F`/`-rpath` flags for `Testing.framework` under `$(xcode-select -p)/Library/Developer/Frameworks`.
- **Reducer tests:** a `run(_ actions: Action..., from:)` helper folds actions over a state. Test initial
  state, every action, history (back/forward), no-op re-selection and cross-screen jumps.
- **Selector tests:** call `XSelectors.screen(sample, state)` and assert the **exact** strings and rows the
  user will see (captions, status bar, row values, counts, selection index). These are the design spec.
- **Core tests:** the fixture is self-consistent, and verification/compute logic is correct, including a
  tampered or invalid case.
- **Bridge tests:** generate real inputs at test time with system tools (for example `xcrun clang`, or
  {{TOOL FOR THIS DOMAIN}}) into a temp directory, map them, and compare against what the system tool reports.
  Skip gracefully when the tool is missing. Include damaged and truncated inputs.
- **Previews:** every component gets a `PreviewProvider` with hand-written props.

### 5b. GUI flow tests (`scripts/ui_flows.sh`): drive the real app

A standalone Swift program in `scripts/ui/`:

- `runner.swift` holds shared helpers: a `Session` that launches `.build/debug/{{APP_NAME}}` with
  `TRACE_ACTIONS=1` and its stderr sent to a temp log, waits for the window, pins its frame to a fixed size,
  and drops the launch noise. Also `nodes()` (a flattened AX tree), `find(label, role:, prefix:)`,
  `has(text:)`, `press` (AXPress), `click`/`doubleClick`/`drag`/`scroll` (real CGEvents), `key`, `type`
  (set modifier flags explicitly on every event), `wait(seconds) { condition }`, `newActions()` (new
  `action:` lines since the last call), `screenshot(name)`; and `flow(name, args:, env:) { s in … }`,
  `check(step, ok, detail)`, `expectActions(s, step, [expected])`, and `report()`, which prints pass/fail
  and exits non-zero on failure.
- `flows.swift` holds one `flow("F<n> <Name>")` per user flow on the sample. **After every step, check two
  things:**
  1. **Exactly the expected actions** were dispatched (a click that does nothing or does two things fails).
  2. **The visible result** in the accessibility tree: selected rows, texts, enabled state, which panels exist.
  Save screenshots of key states to `.build/ui-shots/F<n>-<state>.png`.
- `{{large}}_flows.swift` runs the same kind of flows on a **large real input** ({{e.g. a big system file}}).
  Read its expected values from system tools at run time, not hard-coded, and use it to catch views that
  build every row at once, squeezed controls and hitches.
- `axdump.swift` prints the AX tree of a running app, to help write new flows.
- `scripts/ui_flows.sh [--{{large}}] [shots-dir]` builds the app, copies runner + suite into
  `.build/ui-src/<suite>/` (the suite as `main.swift`), compiles them with `swiftc -O`, kills stale
  instances, and runs them. `FLOWS_ONLY=F3,F7` runs a subset. It needs Accessibility permission for the terminal.

### 5c. The flow document (`UI_FLOWS.md`)

Keep it current. Sections: 1 how it was tested, 2 summary table (GUI checks passed, unit tests passed, bugs
fixed), 3 window anatomy (ASCII diagram), 4 flows (per flow: a table of *click → action → result → ✓*),
5 shortcuts and menus, 6 bugs found and fixed (cause, fix, file, and the regression check added),
7 observations (by design, or worth a decision), 8 not covered, 9 how to run.

## 6. Workflow for every feature

1. Add `XProps` and `struct X: View, Equatable` under `Components/<Area>/`, with a preview.
2. Add the selector and a selector test with exact expected strings.
3. If it emits events, add an action, map it in the root view, handle it in the reducer, and add a reducer test.
4. Add or extend a GUI flow that clicks it and checks both the action and the visible result.
5. Run `scripts/test.sh` and `scripts/ui_flows.sh` (and the large-input suite if the change affects
   scale). Update `UI_FLOWS.md`. Report the actual pass counts. Don't claim a pass you didn't see.

## 7. Also include

- A `README.md` with features, requirements, getting started, usage and shortcut table, development
  commands, an environment-variable table, the architecture diagram, the rules above, and "Adding a
  component" steps.
- `scripts/package_app.sh`, which writes `dist/{{APP_NAME}}.app` and a zip.
- An icon drawn in code (`AppIconArt`) and rendered by `scripts/make_icon.sh`.

Start with the package skeleton, the Core models and the sample fixture, then the state, reducer and
selectors with their tests, then the components, and the GUI flows last.
