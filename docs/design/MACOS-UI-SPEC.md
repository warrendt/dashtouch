# macOS UI Spec — small menu-bar utilities

**Version:** 1.0 (2026-12-05)
**Applies to:** ChezBar (chezmoi-bar), DocVoice, StressBar, and any future menu-bar utility.
**Status:** Shared, app-agnostic. Copy this file verbatim into each repo at `docs/design/MACOS-UI-SPEC.md`. Put app-specific choices (tab names beyond the core four, menu items, colours for app states) in that app's own planning docs, not here.

This spec turns the patterns used by **CodexBar** (steipete) and **Sill** (Saffsanity/sill), plus Apple's Human Interface Guidelines, into rules we can check in code review. Rule IDs (`M-3`, `S-2`, …) let audits and plans point at a single rule.

Target: macOS 15+, SwiftUI first, AppKit where SwiftUI cannot do the job. On macOS 26+ the system's Liquid Glass appears through standard controls and materials; we do not build our own.

---

## 1. Principles

1. **Native first.** Use system controls, system materials, semantic colours and text styles. If a standard control exists, use it instead of drawing one.
2. **One look everywhere.** The menu, Settings and every secondary window share the same tokens and components. A user should not be able to tell which screen was written by whom.
3. **Small and calm.** Menu-bar apps are glanced at. Compact controls, short text, one clear primary action, no decoration that does not carry information.
4. **State is always text plus symbol.** Colour supports a state; it never carries it alone.
5. **Nothing writes without a click and a confirm.** Every write shows what will change, asks once, then reports the result.

---

## 2. Design tokens

Every app has one `DesignTokens.swift` (or `enum UI { … }`) holding these values. Views never hard-code a number or colour that has a token. CodexBar keeps per-surface `…Layout` enums next to the views; that is fine as long as the values come from this table.

### 2.1 Spacing scale (points)

| Token | Value | Use |
|---|---|---|
| `space.xxs` | 2 | Title ↔ subtitle inside one row |
| `space.xs` | 4 | Icon ↔ label in a pill; tight stacks |
| `space.s` | 6 | Row internal spacing; menu card vertical padding |
| `space.m` | 8 | Default `HStack` spacing; symbol ↔ text in a row |
| `space.l` | 12 | Between rows in a card; between groups in a window |
| `space.xl` | 16 | Window content padding; between sections in a panel |
| `space.xxl` | 20 | Secondary-window outer padding |
| `space.xxxl` | 24 | Hero spacing (About pane) only |

No other spacing values. If a layout seems to need 10 or 14, use 8/12 or 12/16.

Exception: **menu card horizontal padding is 14** (`menu.cardPaddingH`), so card text lines up with native `NSMenuItem` titles. This is the one off-scale value and it lives in its own token.

### 2.2 Sizes

| Token | Value | Source |
|---|---|---|
| `menu.cardWidth` | 310 (minimum; may grow to the widest native item) | CodexBar `menuCardBaseWidth` |
| `menu.cardPaddingH` / `menu.cardPaddingV` | 14 / 6 | Sill `StatusCard` |
| `menu.itemImage` | 16 × 16, template | CodexBar, HIG |
| `statusItem.icon` | 18 pt tall, template | CodexBar `IconRenderer`, HIG (bar is 24 pt) |
| `panel.width` | 340 (popover pattern only, §3.4) | — |
| `settings.width` | 540 | Trimmy 560, RepoBar 540, Sill 520 |
| `settings.minHeight` / `settings.maxHeight` | 320 / 640 (Form scrolls beyond) | Sill window-fit |
| `window.minSize` | 640 × 440 (secondary windows) | — |
| `row.symbolColumn` | 16 | Sill `StatusRow` |
| `row.minHeight` | 22 (menu), 28 (window lists) | CodexBar refresh row 24 |
| `pill.height` | 18 | — |
| `progressBar.height` | 6, fully rounded | CodexBar `UsageProgressBar` |
| `about.icon` | 92 × 92, corner radius 16 | CodexBar About |

### 2.3 Corner radii

| Token | Value | Use |
|---|---|---|
| `radius.s` | 6 | Copy-command box, code/diff box, small tiles |
| `radius.m` | 10 | Inline card inside a window or menu card (`secondary.opacity(0.08)` fill) |
| `radius.pill` | capsule | Status pills, progress bars |

Never use radii above 12 on content. Large rounded "glass cards" (18–22 pt) are not part of this system.

### 2.4 Typography

Only semantic text styles. macOS sizes are shown for reference; never type them.

| Role | Style | macOS size |
|---|---|---|
| Pane hero / About name | `.title3.weight(.semibold)` (About: `.bold`) | 15 |
| Card title, window section title | `.headline` | 13 bold |
| Row title, form labels, body text | `.body` | 13 |
| Card subtitle, secondary line under title | `.subheadline` + `.secondary` | 11 |
| Row detail, timestamps, footers | `.footnote` + `.secondary` | 10 |
| Form row subtitle | `.caption` + `.secondary` | 10 |
| Pill text | `.caption.weight(.semibold)` | 10 |
| Paths, commands, file names | `.callout.monospaced()` (in rows: `.body.monospaced()` only for the primary file name) | 12 |
| Diff / command output | `.callout.monospaced()` with `.textSelection(.enabled)` | 12 |
| Numbers that update | add `.monospacedDigit()` | — |

Rules:

- **T-1** No `.font(.system(size:))` anywhere except inside the status-item icon renderer.
- **T-2** Never `.textCase(.uppercase)` with tracking for section labels. Section headers use the native `Section` header (Forms) or `.headline`/`.subheadline` (cards).
- **T-3** Long paths truncate in the **middle** (`.truncationMode(.middle)`), one line, with the full path in `.help()` and selectable where shown in Settings.
- **T-4** Long reasons and errors wrap (`.fixedSize(horizontal: false, vertical: true)`) up to 3 lines in a menu; full text goes behind "Show Details".

### 2.5 Colour

Use semantic colours only: `.primary`, `.secondary`, `.tertiary`, `Color.accentColor`, and the system status colours.

| Token | Colour | Meaning |
|---|---|---|
| `status.ok` | `.green` | In sync, found, succeeded |
| `status.warn` | `.orange` | Needs attention, stale, partial |
| `status.error` | `.red` | Failed, cannot check, missing required tool |
| `status.neutral` | `.secondary` | Checking, unknown, idle |
| `status.info` | `.accentColor` | Running, informational |
| `fill.subtle` | `Color.secondary.opacity(0.08)` | Inline card / code box background |
| `stroke.hairline` | `Color.primary.opacity(0.08)` | Copy box / code box border |
| `track` | `Color(nsColor: .tertiaryLabelColor).opacity(0.22)` | Progress track |

- **C-1** No hard-coded `.white`, `.black`, hex colours or opacity-tinted glass. System colours already adapt to light and dark.
- **C-2** Tinted fills are limited to pills (`status.x.opacity(0.15)`) and the subtle card fill. Whole sections are never tinted by state.
- **C-3** In an `NSMenu`, hosted SwiftUI views switch to `selectedMenuItemTextColor` when highlighted (CodexBar `MenuHighlightStyle`). Do this for any hosted row that can be highlighted.

### 2.6 SF Symbols

- **Y-1** Use SF Symbols for every icon. Use `.symbolRenderingMode(.hierarchical)` for status symbols and the default (monochrome) for everything else.
- **Y-2** One symbol per meaning across the app. Shared set:

| Meaning | Symbol |
|---|---|
| OK / found / done | `checkmark.circle.fill` |
| Warning / attention | `exclamationmark.triangle.fill` |
| Error / failed | `xmark.octagon.fill` |
| Checking / running | `ProgressView` (never a static hourglass in content) |
| Refresh | `arrow.clockwise` |
| Settings | `gearshape` |
| About | `info.circle` |
| Copy | `doc.on.doc` |
| Open externally | `arrow.up.right` |
| Reveal in Finder | `folder` |
| Terminal | `terminal` |
| Encrypted | `lock.fill` |
| File | `doc` |

- **Y-3** In menus, give icons to **all items in a group or none** (HIG; CodexBar's bottom Settings/About/Quit group has none).
- **Y-4** No decorative circles or "orbs" around symbols. A symbol sits directly in a 16-pt column.

---

## 3. Menu bar

### 3.1 Status item icon

- **MB-1** Template image only (`isTemplate = true` or an SF Symbol in `MenuBarExtra`'s label). Never coloured.
- **MB-2** 18 pt tall, fits the 24-pt bar. Draw in code or use an SF Symbol.
- **MB-3** Each state has a different **shape**, not just a different colour (for example: filled, outlined, badge, slash). Keep it to 3–5 states.
- **MB-4** Optional: a "hide when idle/quiet" setting may switch to a quieter outline glyph; it never removes the item.

### 3.2 Menu pattern (default): `NSMenu` with one hosted status card

This is the CodexBar and Sill pattern and follows HIG ("display a menu, not a popover").

Build with `NSStatusItem` + `NSMenu`. Rich content is a SwiftUI view in `NSMenuItem.view` (via `NSHostingView`). Everything else is a native `NSMenuItem`.

Order, top to bottom:

1. **Status card** (hosted SwiftUI, §3.3).
2. **Attention items**, if any: native items with an orange `exclamationmark.triangle.fill` image and a sentence-case subtitle (`NSMenuItem.subtitle`, macOS 14.4+).
3. ── separator ──
4. **Primary actions group** (app-specific), each a native item, title case, with "…" when it opens a window or asks for confirmation. Example: `Preview Changes…`, `Apply…`, `Update…`.
5. ── separator ──
6. **Open/navigate group** (app-specific), submenus allowed: `Open Source ▸ Finder / Editor / Terminal`.
7. ── separator ──
8. `Refresh` (⌘R) — keeps the menu open if possible (CodexBar persistent refresh row), otherwise closes and refreshes.
9. `Settings…` (⌘,)
10. `About <App>`
11. ── separator ──
12. `Quit <App>` (⌘Q)

Rules:

- **M-1** Title case for item titles, sentence case for subtitles (Sill `MenuBuilder` doc comment).
- **M-2** Ellipsis on any item that opens a window, sheet or confirmation.
- **M-3** Disabled items stay visible and disabled (with a subtitle saying why) rather than disappearing, unless the whole group does not apply.
- **M-4** The menu never contains a button grid, tiles, or large buttons. Actions are menu items.
- **M-5** Build the menu from a data model (`[MenuEntry]`) so tests can assert its contents as text (Sill `MenuBuilder`).
- **M-6** Rebuild in `menuNeedsUpdate(_:)`; the card re-renders live while open.

### 3.3 Status card anatomy

```
┌──────────────────────────── 310 pt ────────────────────────────┐
│  ◉  Summary title (.headline)                    [Pill]  ⟳    │  ← 16-pt symbol column, optional small ProgressView
│     Subtitle / detail (.subheadline .secondary)                │
│     Checked 2 min ago (.footnote .secondary .monospacedDigit)  │
│  ───────────────────────────────────────────────────────────── │  ← Divider, only if a body follows
│  Label            value (.footnote / .body, trailing)          │  ← key–value rows, firstTextBaseline
│  ◦ item.name (mono, middle-truncated)                          │
│    reason (.footnote .secondary)                               │
└────────────────────────────────────────────────────────────────┘
padding: H 14, V 6   ·   VStack spacing 8   ·   title/subtitle spacing 2
```

- **K-1** At most **one** divider inside the card. More structure → native menu items or a submenu.
- **K-2** Show at most **5** list rows in the card; the rest go behind a native "Show All (N)…" item that opens a window.
- **K-3** Running state: a `ProgressView().controlSize(.small)` next to the title plus a verb subtitle ("Applying…"). Nothing else moves.
- **K-4** Error and stale text in the card uses `status.error` / `status.warn` for the subtitle line only, max 3 lines, with a copy button (`doc.on.doc`, `.borderless`, `.controlSize(.small)`, `.help("Copy")`).

### 3.4 Popover pattern (exception): `MenuBarExtra(.window)`

Use only when the content needs live interaction that a menu cannot hold (text entry, scrubbing, a long interactive list). If used:

- **P-1** Width `panel.width` (340). Height to content, max 520, inner `ScrollView`.
- **P-2** Same card anatomy (§3.3) at the top, then `Section`-like groups with `.headline` titles and plain rows; no tinted or glass cards.
- **P-3** Footer bar: `HStack` of `.borderless` `.controlSize(.small)` icon+label buttons — `Settings…`, `Quit` — with a leading timestamp. No tile grid of large buttons.
- **P-4** Padding `space.l` (12) outside, `space.m` (8) between rows, `space.xl` (16) between groups.

---

## 4. Settings window

### 4.1 Construction

- **S-1** A single Settings window with a **toolbar of panes** (HIG). SwiftUI:

```swift
Settings {
    SettingsView()          // TabView with .tabItem { Label("General", systemImage: "gearshape") }
}
.windowResizability(.contentSize)
```

  `SettingsView` is a `TabView(selection:)` whose selection is stored with `@AppStorage("settings.selectedTab")` so the last pane is restored (HIG; CodexBar, Sill).
- **S-2** Opens with **⌘,** and from the menu's `Settings…`. From SwiftUI use `SettingsLink` or `@Environment(\.openSettings)`. From an AppKit `NSMenu` in an accessory (no-Dock) app, call `NSApp.activate()` first, then trigger `openSettings` through a small hidden SwiftUI helper scene, or host the same panes in an `NSTabViewController(tabStyle: .toolbar)` window (Sill's approach). Either way the panes are the same SwiftUI views.
- **S-3** Window title follows the pane ("General", "Tools", …).
- **S-4** Width `settings.width` (540), fixed. Height follows the pane between `settings.minHeight` and `settings.maxHeight`; the Form scrolls beyond. Not resizable; minimize/zoom dimmed (`.windowResizability(.contentSize)`).
- **S-5** **No Save / Cancel.** Changes apply immediately, like System Settings. Invalid input shows an inline message and is not applied.

### 4.2 Panes

Core panes, in this order. Apps may add domain panes between Tools and Advanced (max 6 panes total).

| Pane | Symbol | Holds |
|---|---|---|
| **General** | `gearshape` | Launch at login, refresh/cadence, notifications, menu-bar icon options |
| **Tools** (CLI-wrapping apps) or **Integrations** (service apps) | `wrench.and.screwdriver` / `puzzlepiece.extension` | Detected tools/services with found/missing status (§5) |
| **Advanced** | `slider.horizontal.3` | Optional path overrides, editor/terminal choice, logs, reset, debug toggles |
| **About** | `info.circle` | Icon, name, version, links, updates |

### 4.3 Pane body

Every pane is:

```swift
Form {
    Section {
        Toggle("Launch at login", isOn: $launchAtLogin)
        Picker("Refresh every", selection: $interval) { … }   // .pickerStyle(.menu) default
        LabeledContent("Version") { Text(version).foregroundStyle(.secondary).textSelection(.enabled) }
    } header: {
        Text("Startup")
    } footer: {
        SectionFooter("Starts quietly in the menu bar. Off by default.")
    }
}
.formStyle(.grouped)
.toggleStyle(.switch)
.scrollContentBackground(.hidden)   // window background shows through, as in CodexBar
```

- **F-1** Only `Form` + `.formStyle(.grouped)`. No custom stacks of cards in Settings.
- **F-2** Toggles are `.switch`. Pickers are `.menu` (segmented only for 2–3 short mutually exclusive options that the user flips often).
- **F-3** Steppers only for small integer ranges; prefer a menu picker of sensible presets ("Every 5 minutes").
- **F-4** Read-only values use `LabeledContent` with `.secondary` trailing text, `lineLimit(2)`, `.textSelection(.enabled)`.
- **F-5** Two-line labels: `Text(title)` + `Text(subtitle)` inside the label closure; subtitle renders `.caption .secondary`.
- **F-6** Section footers use a `SectionFooter` component: `.footnote`, `.secondary`, leading-aligned, wrapping (CodexBar `SettingsSectionFooter`; macOS otherwise renders bare footers trailing at body size).
- **F-7** No free-text fields for things the app can detect or pick. Paths use a picker button (`Choose…`) plus `Reset to Automatic`; apps use an app picker.
- **F-8** Section headers are short, title case, no trailing colon.

### 4.4 About pane

Grouped Form, three sections (CodexBar About):

1. Hero (clear row background): app icon `about.icon` (92, radius 16) → name `.title3.bold()` → "Version x.y (build)" `.secondary` → one-line tagline `.footnote .secondary`. `VStack(spacing: space.s)`, vertical padding `space.s`.
2. Updates (if any): switches + `LabeledContent("Version x") { Button("Check for Updates…") }`.
3. Links: rows with an 18-pt symbol column, title, `Spacer`, trailing `arrow.up.right` in `.caption` (`.plain` button). Footer: copyright, centred.

---

## 5. Tools / Integrations pane (detection)

The app finds its own dependencies. The user never types a path for normal use.

- **D-1** Detect automatically on launch and on `Re-check`. Search order (CLI tools): override (Advanced) → `/opt/homebrew/bin` → `/usr/local/bin` → `~/.local/bin` → `~/bin` → mise shims → asdf shims → login-shell `PATH` → process `PATH`. Read the login-shell PATH once with a short timeout and no TTY (CodexBar `LoginShellPathCache`).
- **D-2** One row per tool:

```swift
LabeledContent {
    if tool.found {
        Label("Found", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
    } else if tool.required {
        Label("Missing", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
    } else {
        Label("Not installed", systemImage: "minus.circle").foregroundStyle(.secondary)
    }
} label: {
    Text(tool.name)                                  // "chezmoi"
    Text(tool.found ? "\(tool.version) · \(tool.path)" : tool.purpose)   // .caption .secondary, path middle-truncated
}
```

  (Pattern from Sill's Permissions pane; CodexBar shows "Version: not detected".)
- **D-3** **Install hint only when missing.** Under a missing tool, show a `CopyCommandBox` with the exact command (`brew install <tool>`): `.callout.monospaced()`, padding 8–10, `radius.s`, `fill.subtle`, `stroke.hairline`, trailing copy button (`doc.on.doc`, `.borderless`, `.controlSize(.small)`), "Copied" for 2 s. If the installer itself (Homebrew) is missing, show a `Link` to its website instead of a shell one-liner.
- **D-4** Footer explains where the app looked, in one sentence ("Searched Homebrew, ~/.local/bin, mise and asdf shims, and your login shell PATH.").
- **D-5** `Re-check` is a regular bordered button in the section footer or header area, `.controlSize(.small)`, with an inline small `ProgressView` while running.
- **D-6** Overrides live in **Advanced**, never in Tools.

---

## 6. Controls and buttons

### 6.1 Control size

| Context | Size |
|---|---|
| Menu card accessories (copy, refresh spinner) | `.small` |
| Popover footer buttons | `.small` |
| Settings form controls | default (`.regular`); inline row accessories `.small` |
| Secondary-window bottom bar | `.regular` |
| Spinners in dense lists | `.mini` |

- **B-1** Never `.large` or `.extraLarge`. Never a custom frame that makes a button taller than its control size, and never `.frame(maxWidth: .infinity)` on a button outside a sheet's full-width primary action.

### 6.2 Button styles

| Style | Use |
|---|---|
| `.borderedProminent` | The **one** most likely, non-destructive action on a surface (e.g. "Apply" in a confirmation). Also `.keyboardShortcut(.defaultAction)`. |
| default bordered (`.bordered` / automatic) | All other actions in windows and forms. |
| `.borderless` | Icon-only or toolbar-like buttons; always with `.help("…")`. |
| `.link` | "Show Details", "Open in System Settings…", website links. |
| `.plain` | Whole-row tap targets (link rows, list rows). |

- **B-2** At most **one** prominent button per surface (HIG allows two; we use one).
- **B-3** Never prominent: Quit, Cancel, Close, destructive actions. Destructive actions use `role: .destructive` and live in a confirmation (CodexBar's prominent Quit is a known anti-pattern — don't copy it).
- **B-4** "…" on every button that opens a window, sheet, picker or confirmation.
- **B-5** Button labels are verbs in title case: "Apply…", "Re-check", "Copy". Not "OK", not "Submit".
- **B-6** Bottom button bars in windows: trailing-aligned, Cancel/Close left of the primary, `space.m` between, `space.xl` from the edges.
- **B-7** No custom `buttonStyle` that draws tiles, cards, glass panels or vertical icon-over-label stacks.

---

## 7. Shared components

Each app implements these once (e.g. `Components.swift`) and uses them everywhere.

| Component | Purpose | Key rules |
|---|---|---|
| `StatusCard` | Top of menu/popover | §3.3 |
| `StatusPill(text, kind)` | Short state badge ("Stale", "Missing", "3 behind") | Capsule, `pill.height`, H padding `space.s`, `.caption.weight(.semibold)`, fg `status.x`, bg `status.x.opacity(0.15)`; optional leading symbol at `space.xs` |
| `KeyValueRow(label, value)` | Label–value read-outs outside Forms | `HStack(alignment: .firstTextBaseline)`, label `.secondary`, value trailing, `lineLimit(2)` |
| `ItemRow(symbol, title, detail)` | Lists (files, devices, tasks) | 16-pt symbol column, `space.m`; title one line middle-truncated; detail `.footnote .secondary` |
| `SectionFooter(text)` | Form footers | F-6 |
| `ToolStatusRow(tool)` | Tools pane | §5 D-2 |
| `CopyCommandBox(command)` | Install hints, commands | §5 D-3 |
| `InlineProgress(verb)` | Running state | `ProgressView().controlSize(.small)` + verb text `.subheadline .secondary` |
| `EmptyStateView(symbol, title, message, action?)` | Empty lists | §8 |
| `ErrorStateView(title, message, details?, retry?)` | Failures | §8 |
| `ResultBanner(kind, summary, details?)` | Success/failure after an action | §9 |
| `ProgressBar(value)` | Quotas/levels | `progressBar.height`, capsule, `track` |

---

## 8. States

Every surface handles all five. Use the same component and copy pattern each time.

| State | Look | Copy pattern |
|---|---|---|
| **Loading (first)** | `InlineProgress` in place of content; status icon neutral | "Checking…" |
| **Loading (refresh)** | Keep the last content; small spinner next to the title only | (no text change) |
| **Empty** | `EmptyStateView`: `.secondary` symbol (no larger than `.title3`), one-line title `.headline`, one-line message `.footnote .secondary`, optional bordered action | "No drift" / "Nothing to apply" |
| **Error** | `ErrorStateView`: `xmark.octagon.fill` red, title `.headline`, message `.footnote` (≤3 lines), `Show Details` (`.link`) revealing selectable monospaced output, optional `Try Again` (bordered, small) | "Can't check — chezmoi wasn't found." + what to do |
| **Stale** | Keep last content; `StatusPill("Stale", .warn)` beside the title; subtitle "Last refresh failed · showing results from 2 h ago" | — |
| **Success (after action)** | `ResultBanner(.ok)` one line, auto-clears on next refresh | "Applied 3 files." |

The forced refresh that finishes a write belongs to the write; the success banner clears on the first refresh after that, or on Dismiss.

- **E-1** Errors always say what happened **and** the next step, in plain words. Raw output only behind Show Details.
- **E-2** Never show an empty card frame. If there is nothing to show, show the empty state or omit the section.
- **E-3** Never replace good content with a spinner on refresh.

---

## 9. Actions: preview → confirm → run → result

For any action that writes to disk, the network, or system state:

1. **Preview.** Show exactly what will change (file list, diff, commit list) in a secondary window or sheet. Read-only previews need no confirmation.
2. **Confirm.** `confirmationDialog` or a sheet naming the action and scope: "Apply 3 files to your home folder?" Primary button = the action verb (`.borderedProminent`, `.defaultAction`); `Cancel` is `.cancelAction`. Destructive scope uses `role: .destructive` and is **not** the default.
3. **Run.** One action at a time. Menu card shows `InlineProgress("Applying…")`; other write items are disabled with a subtitle "Another action is running". Read-only items stay enabled.
4. **Result.** `ResultBanner`: success (green, one line) or failure (red, remediation sentence + `Show Output` disclosure with redacted, selectable monospaced text). Then one refresh.

- **A-1** No write ever happens from a single click on a menu item without step 2.
- **A-2** The same coordinator object drives all surfaces so they agree on state.

---

## 10. Secondary windows (review, diff, logs)

- **W-1** Single instance per purpose; reopening focuses the existing window.
- **W-2** Standard titled window, `window.minSize`; use `NavigationSplitView` or `HSplitView` for list + detail. Native `List` with `.sidebar` or `.inset` style.
- **W-3** Title in the window title bar only — no duplicate big title inside the content. A one-line `.subheadline .secondary` description is allowed.
- **W-4** Diff/output boxes: `.callout.monospaced()`, `fill.subtle`, `radius.s`, `stroke.hairline`, selectable, scrolls.
- **W-5** Bottom bar per B-6; one prominent action at most.
- **W-6** Accessory apps call `NSApp.activate()` when opening a window so it comes to the front.

---

## 11. Light, dark and Liquid Glass

- **L-1** Check every surface in both light and dark appearances before merge (screenshots in the PR or evidence folder).
- **L-2** Only semantic colours and system materials (§2.5). No custom blur stacks.
- **L-3** On macOS 26+, Liquid Glass comes from the system: menu, popover window, toolbar and standard buttons. **Do not** apply `.glassEffect` to content cards, rows or buttons, and do not use `.buttonStyle(.glass)`/`.glassProminent` for content buttons. Keep `.borderedProminent`/`.bordered`, which adopt the system look automatically.
- **L-4** If an app deliberately uses `glassEffect` (e.g. a floating HUD), it is one container per surface, never nested, and has a non-glass fallback for macOS 15.
- **L-5** Status colours must stay readable on both appearances; check pills and red/orange text in dark mode specifically.

---

## 12. Writing

- Title case: menu items, buttons, tab names, section headers.
- Sentence case: subtitles, footers, messages, errors.
- "…" when more input or another window follows.
- Short: card title ≤ 40 characters, subtitle ≤ 60, footer ≤ 2 sentences.
- Say what happened and what to do: "chezmoi wasn't found. Install it with Homebrew, then Re-check."
- Never show secrets, tokens or full home paths in notifications; use `~/…` in UI text.

---

## 13. Do / Don't

| Do | Don't | Reference |
|---|---|---|
| `NSMenu` with one hosted SwiftUI status card + native items | Popover with a grid of big tile buttons | CodexBar `StatusItemController+Menu`, Sill `StatusCard`; HIG menu bar extras |
| Status card 310 pt, padding 14/6, `.headline` + `.subheadline` | 46-pt orb, 15-pt hand-sized fonts, uppercase tracked labels | CodexBar `UsageMenuCardLayout`, Sill `StatusCard` |
| Settings scene with toolbar tabs General · Tools · Advanced · About | Ad-hoc `NSWindow`s with their own title text, Save/Cancel | steipete Trimmy/RepoBar/VibeMeter `SettingsView`; Sill `SettingsTabController`; HIG Settings |
| `Form { Section { … } footer: { SectionFooter } }.formStyle(.grouped)` | `VStack` of custom cards inside Settings | CodexBar `PreferencesGeneralPane`, Sill `SettingsPanes` |
| Detect tools; show Found/Missing + version + path; copyable `brew install` only when missing | Free-text fields asking for binary paths | Sill Permissions pane; CodexBar provider "Version: not detected" |
| One `.borderedProminent` default action per surface | Every button prominent; prominent Quit | HIG Buttons; CodexBar General footer (anti-pattern) |
| `.controlSize(.small)` for menu/popover accessories | `.controlSize(.large)` or custom 40-pt tall buttons | CodexBar `.small` copy/switch accessories |
| Semantic colours, system materials | `.glassEffect` on every card, tinted glass, hard-coded white/black | HIG Materials; CodexBar issue #805 (compositing on 26.x) |
| Template status icon whose shape changes per state | Coloured status icon | HIG; CodexBar `IconRenderer`, Sill `StatusGlyph` |
| Preview → confirm → run → result, one write at a time | Writes on single click; parallel writes | — |
| Middle-truncate paths; full path in `.help()` | Paths wrapping across 3 lines in a menu | Sill `LabeledContent("Running from")` |
| Constants in one tokens file / per-surface Layout enums | Magic numbers scattered through views | CodexBar `…Layout`/`…Metrics` enums |

---

## 14. Review checklist

Run before merging any UI change.

- [ ] No `.font(.system(size:))` outside the status-icon renderer (T-1).
- [ ] No `.controlSize(.large)`, no custom tile/glass button styles (B-1, B-7).
- [ ] At most one `.borderedProminent` per surface; it is not Quit/Cancel/destructive (B-2, B-3).
- [ ] Every button/menu item that opens something ends in "…" (B-4, M-2).
- [ ] Settings: toolbar tabs, grouped Forms, no Save/Cancel, last tab restored, ⌘, works (S-1…S-5).
- [ ] No free-text path fields outside Advanced; detection rows show Found/Missing (F-7, D-1…D-6).
- [ ] Loading, empty, error, stale and success states use the shared components (§8).
- [ ] No `.glassEffect` on content; semantic colours only (L-2, L-3, C-1).
- [ ] Light and dark screenshots captured for each changed surface (L-1).
- [ ] Paths middle-truncated; errors ≤3 lines with Show Details (T-3, T-4).

---

## 15. References

- CodexBar — https://github.com/steipete/CodexBar (`Sources/CodexBar/Settings/*`, `Sources/CodexBar/Menu/*`, `StatusItemController+Menu.swift`, `IconRenderer.swift`; tabbed Settings at tag `v0.37.2`).
- Trimmy, RepoBar, VibeMeter — https://github.com/steipete (Settings scene + toolbar tabs).
- Sill for Mac — https://github.com/Saffsanity/sill, https://getsill.app (`Sources/SillMenuBar/SettingsWindow.swift`, `SettingsPanes.swift`, `StatusCard.swift`, `StatusItemController.swift`).
- Apple HIG — The menu bar (menu bar extras), Settings, Buttons, Menus.
- SwiftUI — `Settings`, `SettingsLink`, `openSettings`, `MenuBarExtra`, `formStyle(.grouped)`, `LabeledContent`, `controlSize(_:)`, `KeyboardShortcut.defaultAction`.
