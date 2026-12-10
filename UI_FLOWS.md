# MachAtlas: UI flows, functionality and click-by-click results

Tested 2026-12-10, macOS (arm64), debug build, Swift 6.3 from the Command Line Tools. The system
was in dark mode, so the screenshots also check the dark theme tokens.

This document lists everything the app lets you do, what each click is supposed to change, and the
result of driving the real app through all of it with `scripts/ui_flows.sh`.

## Contents

- [1. How it was tested](#1-how-it-was-tested)
- [2. Summary](#2-summary)
- [3. Window anatomy](#3-window-anatomy)
- [4. Flows](#4-flows)
- [5. Keyboard shortcuts and menus](#5-keyboard-shortcuts-and-menus)
- [6. Bugs found and fixed](#6-bugs-found-and-fixed)
- [7. Observations (by design, or worth a decision)](#7-observations-by-design-or-worth-a-decision)
- [8. Not covered](#8-not-covered)
- [9. Running the flows](#9-running-the-flows)

## 1. How it was tested

`scripts/ui_flows.sh` builds the app and `scripts/ui/flows.swift`, then runs 11 flows. Each flow
launches a fresh `.build/debug/MachAtlas` with `MACH_TRACE_ACTIONS=1` and drives it through the macOS
Accessibility API:

- **Buttons and rows** are pressed with `AXPress`.
- **Disclosure triangles, strip regions, byte-map cells and the search field** get real mouse clicks.
- **Shortcuts and typing** are real key events.

After every step it checks two things:

1. **The action the app dispatched.** It reads the reducer trace on stderr and requires exactly the expected actions, so a click that does nothing, or does two things, fails.
2. **What the window now shows.** It reads the accessibility tree: which rows are selected, the path bar, the inspector, the status bar, enabled state, and which panels exist.

Screenshots of key states are saved to `.build/ui-shots/` (`F1-launch.png`, `F6-strip-signature.png`, …).

`scripts/ui/axdump.swift` prints the full accessibility tree of a running app, which is useful when
adding a flow.

## 2. Summary

| | Result |
|---|---|
| GUI flows (`scripts/ui_flows.sh`) | **234 / 234 checks passed**, stable across repeat runs |
| Unit tests (`scripts/test.sh`) | 44 / 44 passed |
| App bugs found and fixed | 2 (§6) |
| Test-runner bugs found and fixed | 1 (§6) |

Every clickable control in the window was exercised, and each produced the expected action and the
expected visible change.

## 3. Window anatomy

```
┌ Sidebar (248) ─────┬ Toolbar: ‹ › · title/subtitle · [Structure|Layout|Symbols|Signature] · Search · ▢ ┐
│ ▢ hide sidebar      ├────────────────────────────────────────────────────────┬ Inspector (260) ─────┤
│ Slices              │  Screen for the current view                            │  per view            │
│  x86_64   0x4000    │  (Structure: path bar, File Layout strip, fields,       │  (hidden in          │
│  arm64    0xC000    │   sections, hex)                                        │   Signature)         │
│ <slice> outline     │                                                         │                      │
│  ▶ groups / nodes   ├─────────────────────────────────────────────────────────┴──────────────────────┤
│                     │ Status bar: offset · VA · selection size …                          segment · prot │
└─────────────────────┴────────────────────────────────────────────────────────────────────────────────┘
```

Every interaction is one `ExplorerAction` handled by `ExplorerReducer.reduce`. The action names below
are the ones the trace prints.

## 4. Flows

Each flow says what you click, the action it sends, and what changes on screen. "✓" means the runner
checked it in the real app.

### F1. Launch defaults

The window opens titled "MachAtlas", in the Structure view, on the arm64 slice. Only the Load
Commands group is expanded, `LC_SEGMENT_64 (__TEXT)` is selected, and its Segment Name field is
selected.

| What the runner checked | ✓ |
|---|---|
| Subtitle "Universal · arm64 · 33,432 bytes" | ✓ |
| Strip caption "`__TEXT` 0x0 – 0x4000 contains this command at 0x68" | ✓ |
| Inspector shows Segment Name, range 0x70 – 0x7F (16 B) | ✓ |
| Status bar shows Offset 0x70 · VA 0x100000070 · 16 B selected | ✓ |
| Back and Forward are disabled | ✓ |

### F2. Slices (sidebar, top)

| Click | Action | Result | ✓ |
|---|---|---|---|
| x86_64 | `selectSlice(0)` | x86_64 highlighted. The subtitle reads 8,856 bytes, the outline header reads "x86_64", the same node (`__TEXT`) stays selected, and Back becomes enabled. | ✓ |
| x86_64 again | `selectSlice(0)` | No change, and no history entry: Forward stays disabled. | ✓ |
| arm64 | `selectSlice(1)` | Back to arm64. | ✓ |

### F3. Outline: every node

The runner opens the four collapsed groups by clicking their triangles, which sends
`toggle(sectionsGroup | dyldInfoGroup | symbolsGroup | signatureGroup)`. It then clicks every row
(44 of them). Each click sends exactly one `selectNode(…)`.

| Rows | Result | ✓ |
|---|---|---|
| Mach Header; Load Commands and its 17 commands; Sections and its 5 sections; Dynamic Loader Info and its 3 blobs; Code Signature and its 3 blobs | The row is highlighted. The path bar, field table, hex, inspector and status bar follow it, and the view stays Structure. | ✓ |
| Symbols, `__mh_execute_header`, `_main`, `_printf` | Switches to the Symbols view. A symbol row also selects that symbol, and the inspector names it. | ✓ |

Clicking a group row selects the group; it does not toggle it. A selected group shows a summary
message, for example "17 load commands. Select one to decode its fields."

### F4. Expanding and collapsing groups

| Interaction | Action | Result | ✓ |
|---|---|---|---|
| Click ▼ on Load Commands | `toggle(loadCommandsGroup)` | The children are hidden. The selection stays on `__TEXT`: the path bar still shows it. | ✓ |
| Click ▶ again | `toggle(loadCommandsGroup)` | The children are shown again. | ✓ |
| Click the group row itself | `selectNode(loadCommandsGroup)` | The group is selected and stays expanded. | ✓ |
| VoiceOver "Collapse" / "Expand" action on a group row | `toggle(loadCommandsGroup)` | Same as the triangle. *(New, §6.)* | ✓ |

### F5. Field table (Structure)

The runner clicks each of the 11 fields of `__TEXT`, from Command to Flags. Each click sends
`selectField(i)`. The row highlights, and the inspector title, range, VM address and value, the
hex highlight, and the status bar offset all follow it.

Selecting Mach Header shows its 8 fields with field 0 (magic `FEEDFACF`) selected, and the caption
becomes "… contains this header at 0x0".

### F6. File Layout strip (Structure)

Clicking a region sends `selectOffset(start)` and jumps to the most specific item at that offset.
The jump is added to history, and the group containing the item is expanded.

| Region clicked | Action | Jumps to (path bar) | ✓ |
|---|---|---|---|
| `mach_header_64`, 32 B | `selectOffset(0)` | Mach Header | ✓ |
| Load commands, 1,056 B | `selectOffset(32)` | `LC_SEGMENT_64 (__PAGEZERO)` | ✓ |
| Zero fill, 15,128 B | `selectOffset(1088)` | `LC_SEGMENT_64 (__TEXT)`, the command of the segment the padding belongs to | ✓ |
| `__TEXT` sections, 168 B | `selectOffset(16216)` | `__TEXT,__text` | ✓ |
| `__DATA_CONST`, 16 KiB | `selectOffset(16384)` | `__DATA_CONST,__got` | ✓ |
| `__LINKEDIT`, 256 B | `selectOffset(32768)` | Chained fixups | ✓ |
| Code signature, 408 B | `selectOffset(33024)` | Code Signature | ✓ |

After these jumps:

- The caption reads "`__LINKEDIT` 0x8000 – 0x8298 contains this signature at 0x8100", and the bracket moves under `__LINKEDIT` (see `F6-strip-signature.png`). ✓
- Back (`back`) returns to Chained fixups. ✓

Hovering a region shows a tooltip with its name and size. Regions smaller than 6 px are drawn at
6 px.

### F7. Toolbar

| Click | Action | Result | ✓ |
|---|---|---|---|
| Structure / Layout / Symbols / Signature | `setView(…)` | That segment is selected and the screen and inspector swap. Re-selecting the current view adds no history entry. | ✓ |
| ‹ Back | `back` | Returns to the previous location, including the view. Forward becomes enabled. | ✓ |
| › Forward | `forward` | Goes forward again, then becomes disabled at the end of history. | ✓ |
| Search: click and type "dylib" | `setQuery("d")` … `setQuery("dylib")` | The outline is filtered to `LC_LOAD_DYLIB` (see `F7-search.png`). Clearing the field restores the full outline. | ✓ |
| ▢ Toggle inspector | `toggleInspector` | The inspector is hidden or shown. | ✓ |
| ▢ Hide sidebar (in the sidebar header) | `toggleSidebar` | The sidebar is hidden and a "Show sidebar" button appears in the toolbar. That button sends `toggleSidebar` and brings it back. | ✓ |

### F8. Layout view (`--view layout`)

The view opens with `__TEXT` focused: its row is selected, the status bar shows 256 cells, and the
sidebar highlights `LC_SEGMENT_64 (__TEXT)`.

| Click | Action | Result | ✓ |
|---|---|---|---|
| Cell size 256 B / Entropy / 64 B | `setCellSize(b256 / entropy / b64)` | The map subtitle changes to "1 cell = 256 B", "shade = entropy" or "1 cell = 64 B". | ✓ |
| Segment rows `__PAGEZERO`, `__TEXT`, `__DATA_CONST`, `__LINKEDIT` | `selectSegment(i)` | The row is selected and the map focus, the inspector and the cell count (0 / 256 / 256 / 11) follow it. `__PAGEZERO` shows "No bytes on disk." | ✓ |
| Byte-map cell at 0x4140 | `selectCell(offset: 16704)` | Focuses `__DATA_CONST`. | ✓ |
| Past the last cell | none | Nothing happens. | ✓ |
| Sidebar: a segment command (`__LINKEDIT`) | `selectNode(loadCommand(3))` | Stays in Layout and focuses that segment. | ✓ |
| Sidebar: any other node (`LC_MAIN`) | `selectNode(loadCommand(12))` | Switches to Structure on that node. | ✓ |

### F9. Symbols view (`--view symbols`)

The view opens with `_printf` selected and the status bar showing "3 of 3 symbols". The symbol table
sits above a detail pane with three tabs, Strings, Imports and Fixups, behind a draggable divider (F15).

| Click | Action | Result | ✓ |
|---|---|---|---|
| Filter chips All 3 / Exported 2 / Imported 1 / Local 0 | `setSymbolFilter(…)` | The rows and the status count change ("2 of 3", "1 of 3", "0 of 3", "3 of 3"), and the chip is selected. | ✓ |
| Symbol rows | `selectSymbol(i)` | The row is highlighted. The inspector, string-pool chip, trie path and status bar follow it. `_main` lists the reference "LC_MAIN entryoff 0x3F58". | ✓ |
| Imports tab, then the library disclosure (`/usr/lib/libSystem.B.dylib`) | `setSymbolDetail(.imports)`, then `toggleLibrary(path)` | The imported symbol row ("bound in …") is hidden or shown. | ✓ |
| A symbol hidden by the filter | none | Not clickable. The previous selection is kept. | ✓ |

### F15. Symbols detail pane and divider (`--view symbols`)

The table and the detail pane scroll separately. The detail pane follows the selected symbol: its
string chip, its import row and the fixups that bind it are highlighted and scrolled into view.

| Click | Action | Result | ✓ |
|---|---|---|---|
| (on open) | | The Strings tab is selected, and `_printf`'s chip is highlighted. | ✓ |
| Symbol row `_main` | `selectSymbol(1)` | The highlight moves to `_main`'s chip. | ✓ |
| Fixups tab | `setSymbolDetail(.fixups)` | The fixup that binds `_printf` is highlighted only while `_printf` is selected, and the pane header adds "1 binds the selected symbol". | ✓ |
| Imports tab | `setSymbolDetail(.imports)` | `_printf`'s row is highlighted. | ✓ |
| Drag the divider down 150 pt | one `setSymbolSplit(…)`, on release | The table grows, and the divider moves with the pointer. | ✓ |
| Divider, VoiceOver decrement | `setSymbolSplit(…)` | The divider moves up 5 %. | ✓ |
| Structure, then Symbols | | The tab and the divider position are kept. Neither adds history. | ✓ |

The Calculator suite (C11) checks the same following on a big binary: after scrolling the table to
its end and selecting a symbol there, each tab brings that symbol's entry into view.

### F16. Inspector divider

The inspector column has a draggable divider on its leading edge. Its width is one setting for the
window, shared by every view.

| Click | Action | Result | ✓ |
|---|---|---|---|
| (on open) | | The inspector is 260 pt wide. | ✓ |
| Drag the divider left 150 pt | one `setInspectorWidth(…)`, on release | The inspector widens to about 410 pt, following the pointer. | ✓ |
| Drag far left, then far right | `setInspectorWidth(…)` | The width stops at 560 pt, then at 220 pt. | ✓ |
| Divider, VoiceOver increment | `setInspectorWidth(240.0)` | The inspector widens 20 pt. | ✓ |
| Symbols | | The width is kept. | ✓ |
| Double-click the divider | `setInspectorWidth(260.0)` | Back to the default width. | ✓ |

### F10. Signature view (`--view signature`)

The window opens with the sidebar highlighting Code Signature and page 0 selected. Opening the view
starts verification right away: each 4 KiB page is re-hashed with SHA-256 off the main thread and
compared with its CodeDirectory slot. The header chip then reads `valid · 9/9 pages`. ✓

| Part | What it shows | ✓ |
|---|---|---|
| Header | Chips "ad-hoc", "linker-signed" and the verdict; on the right "LC_CODE_SIGNATURE · 0x8100 · 408 B · big-endian" | ✓ |
| SuperBlob | "magic 0xFADE0CC0 · length 402 · count 1 · padding 6 B". Five slot rows: CodeDirectory present (0x14, 382 B); Requirements, Entitlements and DER Entitlements absent; CMS Signature "absent · no certificate" | ✓ |
| CodeDirectory | "version 0x20400 · @0x14" and a 3-column grid: flags, identifier, hashType, hashSize, pageSize, codeLimit, nCodeSlots, nSpecialSlots, hashOffset | ✓ |
| Page Hashes | 9 page buttons sized by bytes hashed and tinted by segment, with bands for `__TEXT · pages 0–3`, `__DATA_CONST · 4–7` and `__LINKEDIT · 8`; then the slot table, with every row "✓ match" | ✓ |
| Inspector | Signature (type, signer, identifier, team "none", flags, CDHash, "Valid · 9 of 9 pages"), Selected Page, and Executable Segment (execSegBase, execSegLimit, MAIN_BINARY) | ✓ |

| Click | Action | Result | ✓ |
|---|---|---|---|
| A slot row (Requirements) | `selectSlot(1)` | The row is selected. | ✓ |
| Page 8 in the strip | `selectPage(8)` | The strip button and table row are selected. The inspector shows 0x8000 – 0x80FF, 256 B, `__LINKEDIT`, CD + 0x15E. The status bar shows "Page 8 · 0x8000 – 0x80FF · `__LINKEDIT`". | ✓ |
| Table row 4 | `selectPage(4)` | Page 4 is selected in the strip, and the status bar shows `__DATA_CONST`. | ✓ |
| (either) | | Selecting slots or pages adds no history: Back still returns to the view the window opened from. | ✓ |
| The verdict chip | `verifySignature` | Re-hashes every page. The chip shows "verifying · n/9" while it runs, then "valid · 9/9" again. | ✓ |
| Sidebar: ▶ Code Signature, then CodeDirectory | `toggle(signatureGroup)`, `selectNode(signatureBlob(1))` | Stays in Signature and selects the CodeDirectory slot row. | ✓ |
| Sidebar: x86_64 | `selectSlice(0)`, `verifySignature` | That slice is verified the first time it is shown ("valid · 3/3 pages"). The selected page is clamped to 2. | ✓ |
| Sidebar: `LC_MAIN` | `selectNode(loadCommand(12))` | Switches to Structure. | ✓ |

**Verification is the window's only side effect.** The store starts it in `ExplorerStore.runEffects`: automatically the first time a slice's Signature view is shown, and again on `verifySignature`. Results come back in batches as `pagesChecked(slice:first:_)` actions, about four a second, so the reducer and every component stay pure.

**About the sample data.** The signature is real. `SampleHello` writes a genuine SuperBlob and version-0x20400 CodeDirectory, whose slots are the SHA-256 of the sample's own pages; the CDHash is the hash of that CodeDirectory. The design's hash strings were placeholders, so the hash values on screen differ from the mock-up. Pages that are all zeros share one hash (`AD7FACB2…`), which is expected.

## 5. Keyboard shortcuts and menus

**View menu:**

| Item | Shortcut | ✓ |
|---|---|---|
| Structure | ⌘1 | ✓ |
| Layout | ⌘2 | ✓ |
| Symbols | ⌘3 | ✓ |
| Signature | ⌘4 | ✓ |
| Hide/Show Structure Sidebar | **⌃⌘S** | ✓ (tested twice in a row) |
| Hide/Show Inspector | ⌥⌘I | ✓ |

**Navigate menu:**

| Item | Shortcut | ✓ |
|---|---|---|
| Back | ⌘[ | ✓ |
| Forward | ⌘] | ✓ (does nothing at the end of history) |

## 6. Bugs found and fixed

1. **⌥⌘S toggled the sidebar only once.** After the first use, AppKit removed the key equivalent from the menu item. The menu read back with no shortcut, and later presses did nothing. Moving the item out of the system `.sidebar` command group did not help.
   - **Fix:** the shortcut is now ⌃⌘S, which is also the standard macOS sidebar shortcut. The menu titles now say Hide or Show to match the current state. See `Sources/Mach/MachApp.swift`.
   - F11 now presses it twice in a row to catch a regression.
2. **Group rows could not be expanded or collapsed with VoiceOver.** `.accessibilityElement(children: .combine)` folded the triangle button into the row, so the toggle was not reachable.
   - **Fix:** `DisclosureAction` adds named "Expand"/"Collapse" accessibility actions to group rows. See `Components/Shared/Sidebar.swift`.
3. **Test-runner bug, not an app bug: search typing failed intermittently.** Key events from a `.hidSystemState` source inherit modifier flags left over from earlier shortcut events. So "dylib" was sometimes received as ⌘D…⌥⌘I, which hid the inspector, and the field got no text.
   - **Fix:** `type()` now sets the flags explicitly on every event.

## 7. Observations (by design, or worth a decision)

- **Re-clicking the current selection still sends an action** (`selectField`, `selectSegment`, `selectSymbol`, `setView`, `selectSlice`). The reducer treats it as a no-op and adds no history, so nothing visible happens. This is harmless.
- **Collapsing a group that contains the selection** keeps the selection on the hidden node. The path bar and main pane still show it, but nothing in the sidebar is highlighted. Finder and Xcode behave the same way.
- **Search filters the outline only.** It doesn't move the selection, so the selected node can be filtered out while the main pane still shows it. Group counts, such as "17", show totals rather than the number of matches.
- **Zero fill in the strip** has no node of its own, so clicking it selects the load command of the segment that owns the padding (`__TEXT`).

## 8. Not covered

- **Mouse hover** states and tooltips: these were checked by eye only.
- **Scroll position** of long tables after a jump. The sample is small enough that nothing scrolls off-screen.
- **Light mode screenshots.** This run used dark mode. Light mode was checked by eye in earlier screenshots.
- **A failing signature in the GUI.** The sample is always valid. The mismatch path is covered by unit tests (`CodeSignatureTests.tamperedPageIsAMismatch`, `SignatureTests.verdictWording`).
- **Opening real files,** because the app only loads the sample data (UI-only scope).
- **Window resizing** below the default size.

## 9. Running the flows

```bash
scripts/ui_flows.sh                 # build + all flows; screenshots in .build/ui-shots
scripts/ui_flows.sh /tmp/shots      # screenshots elsewhere
scripts/ui_flows.sh --calculator    # the flows on macOS Calculator; screenshots in .build/ui-shots-calculator
swift scripts/ui/axdump.swift       # dump the accessibility tree of a running Mach
```

There are two suites, sharing the helpers in `scripts/ui/runner.swift`:

- **`scripts/ui/flows.swift`**: the flows in this document, on the built-in sample binary. Its checks use the sample's exact values.
- **`scripts/ui/calculator_flows.swift`**: flows C1–C11 on `/System/Applications/Calculator.app`, a universal binary with about 2,000 symbols, thousands of chained fixups and hundreds of code pages. They catch what the small sample cannot: views that build every row at once (the Symbols view once stalled for 11 s on this binary), and controls that squeeze when there are hundreds of items (the page-hash strip). The expected values are read from the binary with `lipo`, `otool` and `codesign`, so the suite keeps working after a macOS update changes Calculator. Set `CALCULATOR_BINARY` to run it on another universal binary.

Both suites use a throwaway defaults domain, so they neither read your preferences nor add files to your recent list.

**Requirements:**

- The terminal needs **Accessibility** permission (System Settings › Privacy & Security › Accessibility).
- Don't use the mouse or keyboard while the flows run (about 2 minutes); they take over both.
- The runner quits any `MachAtlas` already running before it starts.

The script exits 0 when every check passes, and prints `FAIL [flow] step: detail` for each failure.

**To add a flow:** add a `flow("Fn …") { s in … }` block to `scripts/ui/flows.swift`, or a `calcFlow("Cn …") { s in … }` block to `scripts/ui/calculator_flows.swift`.

- Use `s.press(label)` for buttons and rows, and `s.click(point)` for things that need a real mouse click.
- Use `s.key(code, flags)` for shortcuts and `s.type(text)` for typing.
- After each interaction, call `expectActions(s, step, [...])` and `check(step, condition)`.
