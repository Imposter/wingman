<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Wingman icon">

# Wingman

**Window zones for ultrawide Macs: keyboard-first, Spaces-aware, and native.**

A menu-bar window manager for macOS, built with AppKit, Accessibility and Core Animation.<br>
Snap windows into zones by key, by Shift-drag or in Mission Control, and draw your own layouts.

[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)
[![CI](https://github.com/Imposter/wingman/actions/workflows/ci.yml/badge.svg)](https://github.com/Imposter/wingman/actions/workflows/ci.yml)
![Status](https://img.shields.io/badge/status-early%20development-FF9F0A)
![Binary size](https://img.shields.io/badge/binary-~900%20KB-34C759)

[Features](#-features) · [Shortcuts](#%EF%B8%8F-shortcuts) · [Layouts](#-layouts) · [Spaces](#-spaces--mission-control) · [Build](#-build-from-source) · [Roadmap](#%EF%B8%8F-roadmap)

<br>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-drag-dark.png">
  <img src="docs/screenshot-drag-light.png" alt="Shift-dragging a window into the Docs zone of the Coding layout on a 32:9 display" width="880">
</picture>

<sub>Hold <kbd>⇧</kbd> while dragging a window and the desktop's zones appear. Let go to snap.</sub>

</div>

---

## ✨ Features

<table>
<tr>
<td width="50%" valign="top">

### ⌨️ Keyboard first
- **Move through zones** with <kbd>⌃</kbd><kbd>⌥</kbd> + arrows, on even, uneven (¼ ½ ¼) and stacked layouts
- **Grow and shrink** a window across zone edges
- **Zone picker** (<kbd>⌃</kbd><kbd>⌥</kbd><kbd>Space</kbd>): one letter snaps, two letters span
- **Snap onto a window and they swap places** instead of stacking. With no zone left for it, the other window is minimized (growing with the keyboard still overlaps)
- Fill the screen, **center stage**, and per-window undo
- Everything is also a `wingman://` link for scripts and Shortcuts

</td>
<td width="50%" valign="top">

### 🖱️ Drag to zone
- **Hold <kbd>⇧</kbd> while dragging** and the zones fade in. Or set zones to show on **every drag** in Settings, and hold <kbd>⇧</kbd> to move a window freely instead. Then zones wait until the pointer leaves the window's own zone for another one, so moving a window around inside its zone, or nudging it aside, doesn't bring them up
- <kbd>⇧</kbd><kbd>⌥</kbd> spans from one zone to another
- **Hold still over a zone** and it splits in half: drop into the top or bottom (or left or right) half. A window that filled that zone moves into the other half
- **Hold still on the line between two zones** and they merge into one
- Splits and merges stick: they change the desktop's layout. A built-in layout is copied into one of your own first ("Focus Custom 1"), which later splits and merges keep editing
- Ignores text selection and resizing: only real window moves count
- **Press <kbd>Esc</kbd>** (or release <kbd>⇧</kbd>) before you let go to cancel: the window stays where you drop it

</td>
</tr>
<tr>
<td width="50%" valign="top">

### 🪟 Spaces & Mission Control
- **Every desktop has its own layout**
- Zone grids drawn on Mission Control's desktop thumbnails, following the animation
- **Drop a window on a zone** of any desktop, or of the current one, and it lands there
- Windows you move to another desktop snap into a free zone when they arrive

</td>
<td width="50%" valign="top">

### 🎨 Your own layouts
- Full-screen **layout editor**: click to split, drag lines to resize, snap to ½ ⅓ ¼ ⅕ ⅙ ⅛
- Name zones, merge them, fill gaps, undo
- **Save your current window positions** as a layout in one click
- Ultrawide built-ins: Focus ¼ ½ ¼, Wide Focus ⅕ ⅗ ⅕, Coding, Dashboard, Sixths, Eighths…
- **Presets** put each app back in its zone with one key, opening apps that aren't running
- **App rules**: "Slack always goes in the Chat zone", for new windows and windows you bring over

</td>
</tr>
</table>

<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-picker-dark.png">
  <img src="docs/screenshot-picker-light.png" alt="The zone picker: a glass panel with the layout's zones labeled A, S, D and F" width="880">
</picture>

<sub><kbd>⌃</kbd><kbd>⌥</kbd><kbd>Space</kbd> opens the zone picker. Press a letter to snap the front window, or two to span.</sub>

</div>

### 🍎 Native
- Lives in the menu bar: one small binary, no Electron, no background helpers
- **Liquid Glass** on macOS 26 and later, and the classic look on older systems, picked automatically
- Follows light/dark mode, your accent color and your glass setting in System Settings (see [Appearance](#-appearance))
- Stays clear of macOS's own <kbd>⌃</kbd>-arrow Spaces shortcuts and the Globe tiling shortcuts
- A proper **Settings** window (<kbd>⌘</kbd><kbd>,</kbd> from the menu): every shortcut can be changed or turned off
- Nothing leaves your Mac: no accounts, no network access, no analytics

## ⌨️ Shortcuts

These are the defaults. To change one, open **Settings → Shortcuts**, click it and type a new one
(<kbd>⌫</kbd> turns it off, <kbd>Esc</kbd> cancels).

<details open>
<summary><b>Moving windows</b></summary>

| Action | Shortcut |
|---|---|
| Move to the next zone | <kbd>⌃</kbd><kbd>⌥</kbd> <kbd>←</kbd><kbd>→</kbd><kbd>↑</kbd><kbd>↓</kbd> |
| Grow into the next zone | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⇧</kbd> + arrow |
| Shrink from that side | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⇧</kbd><kbd>⌘</kbd> + arrow |
| Snap to zone 1–9 | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>1</kbd> … <kbd>9</kbd> |
| Fill the screen / restore | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>↩</kbd> |
| Center stage (40% wide on 32:9, 50% on 21:9) | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>C</kbd> |
| Undo the last move of that window | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>Z</kbd> |
| Take out of its zone, back to its original size | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⌫</kbd> · or just drag it away |
| Fill the rest of this desktop | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd> |
| Drop into a zone while dragging | hold <kbd>⇧</kbd> (<kbd>⌥</kbd> spans · pause in a zone to split it, on a line to merge) |

At a screen edge, a window spanning several zones collapses to the last one, and a single zone moves to the next display.

</details>

<details open>
<summary><b>Layouts</b></summary>

| Action | Shortcut |
|---|---|
| Zone picker | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>Space</kbd> |
| Next layout for this desktop | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd> |
| Show the layout | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>/</kbd> |
| Edit this desktop's layout | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>E</kbd> |
| Apply preset 1–9 | <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⇧</kbd><kbd>1</kbd> … <kbd>9</kbd> |

</details>

<details>
<summary><b>Inside the zone picker</b></summary>

| Key | Action |
|:---:|---|
| Letter | Snap to that zone · a second letter within 0.7 s spans both |
| <kbd>←</kbd><kbd>→</kbd><kbd>↑</kbd><kbd>↓</kbd> | Move · <kbd>⇧</kbd> grows |
| <kbd>⇥</kbd> / <kbd>⇧</kbd><kbd>⇥</kbd> | Change this desktop's layout |
| <kbd>1</kbd> … <kbd>9</kbd> | Apply that preset |
| <kbd>↩</kbd> | Fill the screen |
| <kbd>Esc</kbd> | Close |

</details>

### Dragging without ⇧

In **Settings → General → Show zones while dragging**, choose **Always** and the zones appear whenever you drag a
window; hold <kbd>⇧</kbd> to move one without snapping. macOS's own tiling reacts to the same drags, so turn off
**Drag windows to screen edges to tile** and **Drag windows to menu bar to fill screen** in **System Settings →
Desktop & Dock → Windows**. Wingman warns you while they're on and has a button that opens that page; it never
changes them itself.

## 🧲 Fill the rest

<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-fill-dark.png">
  <img src="docs/screenshot-fill-light.png" alt="The fill board over a Focus layout: the editor sits in the middle zone, and the left zone offers the desktop's other windows as cards" width="880">
</picture>

<sub>After the first snap on a desktop, the rest of its windows are one click away.</sub>

</div>

Snap the first window on a desktop and Wingman offers the others, like Windows' Snap Assist:

- **Click a window** to put it in the highlighted zone; the next empty zone lights up
- **Drag a window** into any zone, or **drag placed windows between zones** to move or swap them. Windows move as you go
- Click an empty zone (or press <kbd>⇥</kbd> or its number) to fill it next · <kbd>←</kbd><kbd>→</kbd> and <kbd>↩</kbd> pick from the keyboard
- It closes by itself once every zone is filled or there's nothing left to offer, like FancyZones and Snap Assist. **Click outside** (or on a window already in a zone, to bring it forward), switch away or press <kbd>Esc</kbd> to finish sooner
- **Save as Preset…** keeps the arrangement for next time
- Open it any time with <kbd>⌃</kbd><kbd>⌥</kbd><kbd>F</kbd>. In **Settings → General** choose whether it appears after the first snap on a desktop (the default), after every snap, or never
- Cards show the app's icon and the window's shape. Turn on window pictures in Settings if you like; they need Screen Recording permission, which macOS asks you to confirm every month

## 🎨 Layouts

<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshot-editor-dark.png">
  <img src="docs/screenshot-editor-light.png" alt="The layout editor splitting the Main zone at one third, with the glass toolbar at the top" width="880">
</picture>

<sub>The layout editor draws zones at their real size, over your real windows.</sub>

</div>

Open the editor with <kbd>⌃</kbd><kbd>⌥</kbd><kbd>E</kbd> or from the menu: **Layout → Customize…, New Layout…** or **New Layout from Window Positions…**

| In the editor | |
|---|---|
| Click inside a zone | Split it into columns · hold <kbd>⇧</kbd> for rows · hold <kbd>⌘</kbd> to place freely |
| Drag a line | Resize the zones on both sides |
| Double-click a line | Merge the two zones it separates |
| <kbd>R</kbd> · <kbd>⌫</kbd> | Rename · delete the zone under the pointer |
| Click an empty area | Fill it with a zone |
| Right-click | Split evenly into 2–4 columns or 2–3 rows, rename, delete |
| <kbd>⌘</kbd><kbd>Z</kbd> · <kbd>↩</kbd> · <kbd>Esc</kbd> | Undo · save · cancel |

Splits snap to familiar fractions of the screen, to halves, thirds and quarters of the zone, and to other zones' edges.
Layouts are saved in `~/Library/Application Support/Wingman/layouts.json`, which is easy to back up or edit by hand.

## 🧩 Presets & app rules

A **preset** is a whole desktop: its layout and which app sits in each zone. Arrange a desktop once, choose
**Presets → Save This Desktop as Preset…**, and from then on <kbd>⌃</kbd><kbd>⌥</kbd><kbd>⇧</kbd><kbd>1</kbd>…<kbd>9</kbd>
(or a digit in the zone picker) puts those apps' windows back on whichever desktop you're on. Each preset can:

- **Open apps that aren't running.** Their first window lands in its zone.
- **Minimize the desktop's other windows.**
- **Apply automatically when its displays connect.** Save one for your desk and one for the laptop on its own, and
  the right one applies when you plug in or unplug.

Several windows of one app fill that app's zones front to back. Hold <kbd>⌥</kbd> in the Presets menu to delete one.

An **app rule** remembers a zone for an app: put a window where you want it, then choose
**App Rules → Always Put *App* in Its Current Zone**. New windows of that app open there, and its windows you move to
another desktop go there instead of the first free zone. Under a different layout, the rule uses the zones covering the
same part of the screen.

**Name your desktops** (menu → **Name This Desktop…**) and the names show in the zone picker, the menu and on
Mission Control's thumbnails. Presets and rules are saved next to your layouts, in `presets.json` and `rules.json`.

## 🎨 Appearance

Settings → **Appearance** has a live preview and these options:

| Option | What it does |
| --- | --- |
| **Style** | **Automatic** uses Liquid Glass on macOS 26 and later and the classic look (flat zones, vibrancy panels) on older systems. You can choose **Classic** on any system. |
| **Zones** | In Liquid Glass, **Clear** zones refract what's behind them, like the Dock. **Frosted** zones blur it, following the Clear/Tinted setting in System Settings → Appearance. |
| **Highlight** | The colour of the zone under the pointer. **Accent colour** follows System Settings; with Multicolor, Wingman stays neutral. **Custom** lets you pick any colour. |
| **Darken behind the fill board and editor** | Off by default, so the glass shows the windows behind it. Turn it up if you'd rather the board stand out. |

The Liquid Glass design follows Apple's [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass) guidance:
- Labels never get glass of their own, so glass is never layered on glass. They sit on a dark dimming layer over the zone, which keeps them readable over any window.
- Only the zone under the pointer takes a colour.
- Buttons are capsules.
- With **Reduce Transparency** the labels turn nearly opaque, and with **Increase Contrast** zones and labels get edges (System Settings → Accessibility → Display). Both designs follow these settings.

The drawing code lives in `Sources/Wingman/Appearance/`. Each surface lists its panes (zones, labels, plates, bars), and a
theme (`LiquidGlassTheme` or `ClassicTheme`) turns them into views. Adding a look means writing one more theme.

## 🪟 Spaces & Mission Control

Wingman doesn't move windows between Spaces itself. On current macOS that needs SIP turned off. Instead, you
move windows the native way and Wingman lays them out:

- **Each desktop keeps its own layout.** <kbd>⌃</kbd><kbd>⌥</kbd><kbd>L</kbd> or the picker's <kbd>⇥</kbd> change only the desktop you're on.
- **In Mission Control** (<kbd>⌃</kbd><kbd>↑</kbd>), each desktop thumbnail shows its zones. Drag a window onto a
  zone of another desktop and it's already in place when you get there. Drop it on the current desktop's thumbnail, or
  on the big window area, to rearrange without leaving Mission Control.
- **Snap on arrival:** a window you drag to another desktop moves into the zone its app's rule names, or else the first
  free zone (you can turn this off in the menu).

## 🤖 Automation

Every action is a link, so it works from scripts, Shortcuts, Raycast or Alfred. `-g` keeps the front app in front:

```bash
open -g wingman://move/right        # also left, up, down; grow/<dir>, shrink/<dir>
open -g wingman://zone/2
open -g wingman://maximize          # center, undo, restore, fill, picker
open -g wingman://layout/focus      # next-layout, show-layout
open -g wingman://edit-layout       # new-layout, capture-layout
open -g wingman://preset/Coding     # or preset/1; save-preset/<name> saves this desktop without asking
open -g wingman://add-rule          # always put the front app in its current zone
open wingman://settings
```

In the Shortcuts app, use the **Open URLs** action with any of these links.

## 📥 Install

```bash
brew install --cask imposter/tap/wingman
```

Or download the `.dmg` from [Releases](https://github.com/Imposter/wingman/releases). On first launch, allow Wingman
under **System Settings → Privacy & Security → Accessibility**.

## 🛠 Build from source

Requires macOS 14+ and Swift 5.9+ (Xcode or the Command Line Tools).

```bash
./build.sh --install --run
```

On first launch, allow Wingman under **System Settings → Privacy & Security → Accessibility**. macOS only
lets apps move other apps' windows with that permission.

The first build creates a self-signed **Wingman Development** code-signing certificate and signs every local build
with it. macOS ties the Accessibility permission to that certificate, so you grant it **once** and it survives every rebuild.

<details>
<summary>About the development certificate</summary>

- Lives in its own keychain, `~/Library/Keychains/wingman-dev.keychain-db`, so your login keychain is untouched and builds never prompt.
- It's only for local builds. Set `WINGMAN_SIGN_IDENTITY` to sign with a Developer ID instead (`-` forces ad-hoc).
- `scripts/setup-dev-cert.sh --force` recreates it (you'll need to grant Accessibility again).

</details>

<details>
<summary>Project layout</summary>

```
Sources/Wingman/
├── AppDelegate.swift            menu bar, onboarding, URL scheme
├── Engine.swift                 zone navigation: move, grow, shrink, snap, center stage
├── Layout.swift                 zones, built-in layouts, unit ↔ pixel geometry
├── LayoutStore.swift            your layouts, saved as JSON
├── LayoutEditor.swift           the full-screen layout editor
├── EditorModel.swift            split / divider / merge / capture logic behind it
├── SettingsWindow.swift         Settings: general, shortcut recorder, layouts, presets, rules
├── Presets.swift · PresetUI.swift  presets, app rules and their menus and dialogs
├── ZonePicker.swift             ⌃⌥Space glass picker
├── DragSnap.swift               ⇧-drag into zones
├── FillAssist.swift · Thumbnails.swift  the fill board offered after a snap
├── MissionControlOverlay.swift  zone grids and drops in Mission Control
├── Arrivals.swift               snap windows that arrive on another desktop
├── Spaces.swift                 read-only Spaces info from the window server
├── AXWindow.swift · Mover.swift Accessibility window access, moves and undo
├── EventTap.swift               listen-only mouse tap
├── Shortcuts.swift · HotKey.swift  bindings and Carbon global hotkeys
├── ZoneFlash.swift · Toast.swift · Glass.swift · Controls.swift  overlays and UI pieces
└── DemoRenderer.swift           debug-only renderer for the README screenshots
```

The README screenshots are rendered offscreen from Wingman's real views over a made-up desktop, so they never
contain anything from your screen. To regenerate them:

```bash
swift build && WINGMAN_RENDER_DEMO=docs .build/debug/Wingman
```

</details>

## 🗺️ Roadmap

- [x] **M1:** engine, shortcuts, ultrawide layouts, per-desktop layouts, snap on arrival
- [x] **M2:** zone picker, ⇧-drag, zones and drops in Mission Control
- [x] **M3:** layout editor and window-position capture
- [x] **M4:** desktop names, presets (with launching missing apps and minimizing others), app → zone rules, presets that apply when their displays connect
- [x] **M5:** a Settings window, rebindable shortcuts, signed and notarized releases (with the secrets set), a Homebrew cask
- [ ] Native Shortcuts actions (App Intents). Until then, Shortcuts can run any `wingman://` URL with **Open URLs**

## 🚀 Releasing

CI runs on every push and pull request (`.github/workflows/ci.yml`): a universal build on the newest and previous
macOS SDKs, bundle and signature checks, a launch smoke test, and a downloadable `.dmg` artifact.

To publish a release, push a version tag:

```bash
git tag v0.1.0
git push origin v0.1.0
```

`.github/workflows/release.yml` builds a universal app, packages a `.dmg` and `.zip`, attests their build provenance
and creates a GitHub Release. Tags with a suffix such as `v0.2.0-beta.1` become pre-releases. With the optional
`MACOS_CERTIFICATE`, `MACOS_CERTIFICATE_PASSWORD`, `MACOS_SIGNING_IDENTITY` and `NOTARY_*` secrets, releases are
Developer ID signed and notarized; without them they're ad-hoc signed. Stable releases then update the cask in
[`Imposter/homebrew-tap`](https://github.com/Imposter/homebrew-tap) when the `HOMEBREW_TAP_TOKEN` secret is set
(see `.github/workflows/homebrew.yml`).

## 📄 License

Wingman is released under the [MIT License](LICENSE).

---

<div align="center">
<sub>Built with AppKit · Accessibility · Core Animation</sub>
</div>
