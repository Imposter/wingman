# Wingman: design proposal

A native macOS window manager built for ultrawide displays, with layouts you can draw yourself. It's a menu-bar app in the same style as SnapMark (AppKit, SwiftPM, Liquid Glass, a tiny binary, no Electron).

Target: macOS 14+, with the best experience on macOS 26/27 (`NSGlassEffectView`).

---

## 1. What I found

### The landscape

| Tool | Model | Good at | Gap for an ultrawide user |
|---|---|---|---|
| **macOS native tiling** (Sequoia → 27) | Drag to an edge, Globe+Ctrl+arrows | Built in, no permissions needed | Only halves and quarters. No thirds, no custom zones, no presets. |
| **Rectangle** (free) | Fixed actions, one shortcut each | Stable, simple | Thirds and sixths exist, but nothing custom-drawn. Layouts don't account for 21:9 or 32:9. |
| **Moom** ($) | Custom grids and saved layouts | Closest fit | The UI is dated. Layouts are tied to positions rather than roles. Weak shortcut ergonomics. |
| **Loop** (free) | Radial menu with a trigger key | Fun and fast | Radial directions get crowded beyond 8 zones. |
| **AeroSpace / yabai** | Automatic tiling | Power users | You configure them in text files. yabai needs SIP partly disabled and macOS 27 changed private Spaces data. Neither feels like a native Mac app. |

**The gap is that nothing combines** (a) zones you draw yourself, (b) presets that place specific apps into specific zones, (c) a fast keyboard grammar suited to 3, 4 or 5 columns, and (d) a native, polished UI.

### Platform facts that shape the design

- **Moving and resizing other apps' windows** is done through the **Accessibility API** (`AXUIElement`, `kAXPositionAttribute` / `kAXSizeAttribute`). This is public and stable, and it's what Rectangle and Moom use. It requires the Accessibility permission. macOS 27.3 changed how that permission prompt looks, so onboarding has to walk the user through it clearly.
- **Window identity:** the private but long-stable `_AXUIElementGetWindow` maps an AX element to a `CGWindowID`. `CGWindowListCopyWindowInfo` lists windows without needing Screen Recording, as long as we only read bounds, PID and layer (not titles).
- **Spaces:** a required feature, with SIP left on. You move windows between Spaces natively, and Wingman reads which Space each window is on and lays it out there. Mission Control (⌃↑) shows each Space's layout. See **§3a**.
- **Global shortcuts:** Carbon `RegisterEventHotKey` needs no extra permission, and we can reuse SnapMark's `HotKeyCenter` directly. Drag-to-snap, and hold-a-modifier-while-dragging, need a `CGEventTap`, which the Accessibility permission already covers.
- **Native tiling coexistence:** when ours is active, we detect the system setting "Drag windows to screen edges to tile" (Desktop & Dock) and offer to turn it off, so the two systems don't fight. The native Globe+Ctrl shortcuts are left alone.
- **The animation problem:** AX moves aren't animated, and some apps (Electron, Java) resize slowly or in several steps. Fix: set position, then size, then position again (Rectangle's approach). Temporarily disable `AXEnhancedUserInterface` for apps that animate their own frames. Optionally show a ghost overlay that animates while the real window jumps.

---

## 2. Core concepts

```
Layout  = a named grid of Zones, defined in fractions of a display (resolution-independent)
Zone    = a rect in unit coordinates (0…1), with an optional name ("Editor", "Chat")
Preset  = Layout + rules ("Xcode → Editor", "Slack → Chat") + target display
Profile = the set of Presets that applies to a display arrangement (Desk, Laptop only, …)
```

- Zones are **fractional**, so one layout works on a 34" 3440×1440, a 49" 5120×1440 and a laptop screen.
- Each layout has a **gap** (outer and inner padding) and **aspect hints**. Built-in layouts adapt to the display: 3 columns at 21:9, 4 or 5 at 32:9.
- **Profiles switch automatically** when a display is connected or disconnected (`didChangeScreenParametersNotification`, keyed by the display's `CGDisplayCreateUUIDFromDisplayID`), which fixes the common complaint that layouts don't come back after reconnecting a monitor.

### Built-in layouts for ultrawides
- **Thirds** (⅓ ⅓ ⅓), **Focus center** (¼ ½ ¼), **Wide left** (⅔ ⅓), **Wide right**
- **Fourths**, **Sixths** (3×2), **Center stage** (a centered 60% window, for when one window is too wide to be readable)
- **Coding**: editor 50% center, terminal and docs stacked on the right, browser on the left
- **Meeting**: video call on the left third, notes in the center, chat on the right

---

## 3a. Spaces support

### Principle: you move windows between Spaces; Wingman lays them out
Wingman doesn't move windows across Spaces itself. You do that with the system's own tools, and Wingman notices where each window ends up and places it in that Space's layout. That removes the biggest risk: the private APIs for moving another app's window to a Space have been reported broken on macOS 26 and 27 with SIP on, and the newer one is missing on this Mac.

Native ways to move a window, all of which keep working:
- Drag it onto a Space thumbnail in **Mission Control** (⌃↑).
- Drag it against the screen edge until the Space changes.
- Hold the title bar and press ⌃← / ⌃→.
- Right-click the app's Dock icon, then Options → Assign to Desktop.

### What Wingman needs from macOS, and what's known on 27.2.1

| Capability | Status | How |
|---|---|---|
| List Spaces, the current Space, and each window's Spaces | **Works** (tested on this Mac) | `SLSCopyManagedDisplaySpaces`, `SLSManagedDisplayGetCurrentSpace`, `SLSCopySpacesForWindows`. Read-only, no permission needed. |
| Notice that a window changed Space | **Works** (tested) | After a window was dropped on Desktop 2 in Mission Control, `SLSCopySpacesForWindows` reported the app's windows on the new Space about 0.5 s later, while Mission Control was still open. Child windows move with their parent, so Wingman lays out only the top-level window. |
| Know when Mission Control is open | **Works** (tested) | WindowManager puts up a full-screen window at layer 19, and the Spaces bar is a layer-14 window: 96 px tall when collapsed, 202 px when expanded. Both show up in `CGWindowListCopyWindowInfo`, no permission needed. The Dock keeps a full-screen layer-20 window open all the time, so detection compares against what was on screen at launch. |
| Where each Space thumbnail is in Mission Control | **Works** (tested) | **Live frames:** each thumbnail is its own WindowManager window at layer 15 (350×129 on 5120×1440) in `CGWindowListCopyWindowInfo`, and the positions follow the expand animation. **Identity:** the accessibility tree of `com.apple.WindowManager` has `mc.spaces.list` with one button per Space ("Desktop 1", "Desktop 2", in order, with `AXPress` and `AXRemoveDesktop`), plus `mc.spaces.add`. Its frames lag behind the animation, so Wingman takes names and order from accessibility and positions from the window list. Window thumbnails are buttons with the identifier `<bundle id>.space.<n>`. |
| Draw over Mission Control | **Works** (tested) | A click-through `NSPanel` with `.canJoinAllSpaces` + `.stationary` at any level above Mission Control's 19 (tried 25, 1000, 1500 and near the maximum) **stays visible**. Without `.stationary` (tried a pop-up-menu level, 101), Mission Control hides it. |
| See the cursor while you drag in Mission Control | **Works** (tested) | A listen-only `CGEventTap` receives mouse-down, every drag event and mouse-up, with coordinates, while Mission Control is open. The test drop landed inside Desktop 2's thumbnail, so Wingman can work out the drop zone from where you let go. |
| Resize a window on a Space that isn't showing | **To test** | Accessibility only lists windows on the current Space, but it may still accept a window reference obtained earlier. If not, Wingman applies the layout the moment you switch to that Space. |
| Switch Space (for presets) | **Works** (tested) | Mission Control's Space buttons have `AXPress`. Synthesizing the "Switch to Desktop N" shortcut works too. |
| Add or remove Spaces | **Available** (tested) | `mc.spaces.add` (`AXPress`) and `AXRemoveDesktop` on each Space button, so a preset can make sure its Space exists. |

### Every Space gets its own layout
- You assign a layout to each Space, for example Space 1 "Code" uses Coding (¼ ½ ¼) and Space 2 "Comms" uses Thirds. The assignment is stored by the Space's `uuid`, which survives reboots, and per display.
- **When a window arrives on a Space**, Wingman snaps it into (1) the zone you dropped it on in Mission Control, (2) the zone that app's rule names for that layout, or (3) the first empty zone. You can turn this off per layout.
- Wingman names Spaces (macOS doesn't). Names appear in Mission Control, the HUD and, optionally, the menu bar.
- Presets can switch to their Space and lay out its windows. Apps that aren't running are launched while that Space is showing, so their windows open there.

### Layouts inside Mission Control (⌃↑)
Wingman draws over Mission Control and lines its drawings up with the thumbnails it reads through accessibility:

```
   ┌ Code ─────────────┐   ┌ Comms ────────────┐   ┌ Desktop 3 ──┐
   │ ░░░ │ ▓▓▓▓▓ │ ░░░ │   │ ░░░░ │ ░░░░ │ ░░░ │   │             │   ← zone grid drawn on each Space thumbnail
   └───────────────────┘   └───────────────────┘   └─────────────┘
          Coding ▾                Thirds ▾              None ▾       ← layout chip under each thumbnail

               (big window thumbnails of the current Space below)
```

**As built in M2:**
- **Grids on thumbnails:** each desktop thumbnail shows its layout's zones, with the layout's name in a pill underneath. The overlay is a click-through panel set to `.stationary` at status-bar level. It reads the thumbnail frames on every display refresh (`CADisplayLink`) and moves Core Animation layers, with no redrawing, so it follows the expand and collapse animations.
- **Dropping on another desktop:** while you drag a window, the zone under the pointer lights up. Mission Control does the native move. Wingman records the zone and the window, checks 20 times a second for its arrival, and snaps it straight away, even while Mission Control is still open. By the time you enter that desktop, the window is in place.
- **Dropping on the current desktop's thumbnail:** Mission Control doesn't move the window, so Wingman snaps it directly.
- **Arranging in the window area:** while you drag a window over Mission Control's large window area, the current desktop's zones appear at full size, below the Spaces bar. Dropping on one snaps the window there.
- **Hiding:** the grid hides as soon as the thumbnails start sliding up, or after a click that closes Mission Control. If Mission Control is still open 0.6 s later (the click removed a desktop, for example), it comes back.
- **Not built:** clickable layout chips. The chip is display-only, and you change the layout from the picker (⇥) or the menu.

**Measured facts the overlay relies on (macOS 27.2.1, 5120×1440):**
- Thumbnail windows are 350×129 at layer 15, and are raised to layer **16** while hovered or while a window is dragged near them. Wingman accepts both layers and filters by thumbnail size, because the dragged window's ghost is a different size.
- The desktop picture spans the thumbnail's full width at the display's aspect ratio, centred vertically. Calibration overrides: `defaults write app.wingman.Wingman mcThumbInsetX / mcThumbInsetTop / mcThumbLabel`.
- The Spaces bar is a layer-14 WindowManager window, 96 pt tall when collapsed and 202 pt when expanded.
- **Which window is being dragged:** asking for the element under the pointer often returns nothing in Mission Control. Instead, Wingman reads `com.apple.WindowManager`'s `mc.display` group, where each window thumbnail is a button with the identifier `<bundle id>.space.<n>`, the window's title (shortened with "…" in the middle when long) and its frame. It takes the thumbnail under the pointer and matches it to the app's windows by title, then by aspect ratio.
- Geometry logging for future macOS versions: `defaults write app.wingman.Wingman debugMissionControl -bool true`, which writes to `~/Library/Logs/Wingman.log`.

### Optional extra: shortcuts that move a window to another Space
Off by default and marked experimental. If a method that works on the running macOS is detected at launch (the SkyLight call, or the carry technique: hold the title bar programmatically and switch Space), ⌃⌥⇧1…9 sends the front window to Space N. If none works, the option is hidden. Nothing else depends on it.

### Not planned
- **Virtual workspaces** (AeroSpace-style). These were only needed as a fallback for programmatic moves, which are no longer required.
- **SIP-off Dock injection** (yabai's scripting addition).

---

## 3. Interaction design (the main reason to build this)

### A. Keyboard grammar: a "leader" key instead of 40 separate shortcuts
Press **⌃⌥Space** (configurable). A glass HUD shows the current layout's zones, each labeled with a key:

```
┌─────────┬───────────────────┬─────────┐
│    A    │         S         │    D    │   tap a key         → snap the front window there
│         │                   │         │   tap two keys (A D) → span zones A through D
└─────────┴───────────────────┴─────────┘   Tab               → cycle to the next layout
                                            1–9               → apply preset N to ALL windows
```
The HUD stays out of the way: it appears only after a 150 ms hold, so the fast "⌃⌥Space, A" works blind.

**As built in M2:** the first letter snaps at once, and a second letter within 0.7 s spans both zones. Inside the picker, ⇥ / ⇧⇥ changes the desktop's layout, the arrows move the window (⇧ grows it), ↩ fills the screen, Esc closes, and you can click a zone. The panel takes keys without activating Wingman, so the front app keeps focus. It has no window shadow, because the glass draws its own edge. Digits for presets come with M4.

### B. Direct shortcuts for muscle memory (built in M1)
- **⌃⌥ ← → ↑ ↓**: move to the next zone **in the current layout**. Each zone boundary is an edge, and a move shifts the window's span by one edge, so it works for even columns, uneven ones (¼ ½ ¼) and stacked ones (Coding). A window spanning several cells collapses to the last cell at the screen edge, and a single cell at the edge moves to the neighbouring display.
- **⌃⌥⇧ + arrow**: grow into the next zone in that direction. **⌃⌥⇧⌘ + arrow**: pull in the side facing that direction.
- **⌃⌥1…9**: zone N. **⌃⌥↩**: fill the screen (press again to restore). **⌃⌥C**: center stage (40% wide on 32:9, 50% on 21:9). **⌃⌥Z**: undo (each window keeps its own history).
- **⌃⌥L**: next layout for this desktop. **⌃⌥/**: show the layout.
- Registering a shortcut that another app already owns fails, and Wingman lists those at launch. Shortcuts you can rebind are planned for the Settings window (M5).
- Every action is also a link: `open -g wingman://move/right`, `grow/left`, `zone/2`, `maximize`, `center`, `undo`, `layout/<id>`.

### C. Drag-to-zone
Hold **⇧** while dragging any window and the layout's zones fade in over the display. The zone under the pointer lights up, and letting go snaps the window into it. **⇧⌥** spans from the zone you were in when you pressed ⌥ to the one under the pointer. Releasing ⇧ before you let go cancels. (Built in M2. A listen-only event tap confirms through Accessibility that the window under the mouse-down point is actually moving, so text selections and resizes are ignored.)

### D. Interactive layout editor (making your own presets)
A full-screen overlay on the chosen display, reusing SnapMark's capture-overlay approach (a borderless panel per screen, frozen backdrop, glass toolbar):
- Start from a template or a blank screen. **Click to split** a zone horizontally (or vertically with ⌥). **Drag dividers** to resize them, with snapping to ⅓, ¼, ½ and the pixel badge from SnapMark's size readout.
- Merge zones with ⌫ on a divider. Name a zone by double-clicking it.
- **"Capture current arrangement"**: arrange windows by hand, click once, and Wingman turns their frames into a layout plus a preset (each app is bound to its zone). This is the quickest way to build a custom preset.
- The toolbar has gap, rows/columns presets, Save, Assign shortcut, Assign apps.

### E. Applying a preset
- Its shortcut, the leader key plus a number, the menu bar, or `wingman://preset/Coding`.
- Rules match on bundle ID, optionally a window-title regex, and the Nth window. Apps that aren't running can be **launched** (optional), and windows that don't match a rule are **left alone** or **minimized** (a setting on each preset).
- Shortcuts integration: App Intents `ApplyPreset` and `SnapWindow`, so presets show up in Shortcuts, Spotlight actions and Focus filters ("Work Focus → Coding preset"). This is how it "integrates natively" beyond the menu bar.

---

## 4. Architecture

```
Sources/Wingman/
  App/            AppDelegate, menu bar, onboarding, permissions
  Core/
    AXWindow.swift          AXUIElement wrapper: frame get/set, focus, minimize, app, CGWindowID
    WindowRegistry.swift    AXObserver per app; tracks windows, focus, creation/destruction
    ScreenModel.swift       displays → visibleFrame, UUID, coordinate flip (AX is top-left, AppKit is bottom-left)
    Mover.swift             position→size→position, retries, Enhanced UI workaround, undo history
  Layout/
    Layout.swift, Zone.swift, Preset.swift, Profile.swift   Codable models
    Store.swift             JSON in ~/Library/Application Support/Wingman (easy to edit, back up and sync)
    Engine.swift            zone resolution, spanning, neighbor search, rule matching
  Input/
    HotKeyCenter.swift      (from SnapMark) Carbon hotkeys
    Leader.swift            leader-key state machine
    DragTap.swift           CGEventTap for modifier+drag zones
  UI/
    Glass.swift, Controls.swift   (taken from SnapMark's Toolbar.swift: makeGlassContainer, HoverControl, IconButton)
    ZoneHUD.swift           the leader overlay
    ZoneOverlay.swift       drag-to-zone overlay
    LayoutEditor/           the interactive editor
    Settings/               SwiftUI settings window (Shortcuts · Layouts · Presets · Profiles · General)
    Toast.swift             (from SnapMark)
  Intents/        App Intents
```

**From SnapMark we reuse:** `HotKeyCenter`, `makeGlassContainer`, `HoverControl` / `IconButton`, `Toast`, the overlay-panel setup, `build.sh` with its self-signed dev certificate (important here too, so **the Accessibility permission survives rebuilds**), the release, CI and Homebrew-cask workflows, and the `make-icon.swift` approach.

**What's different:** SnapMark is all AppKit. For Wingman I'd use **AppKit for the overlays and HUD** (they need panel-level control) and **SwiftUI for the Settings window** (a lot of forms and lists, far less code). Settings is the one place a normal window is worth it.

---

## 5. Risks

| Risk | Mitigation |
|---|---|
| Some apps refuse sizes (minimum sizes, Terminal's character grid) | Read the frame back after each move, then center the window in its zone if the size was clamped. |
| Electron apps resize slowly | Retry the move up to 3× over 100 ms, and turn off Enhanced UI for that app. |
| Fullscreen, Stage Manager, sheets | Skip fullscreen windows and non-standard subroles (`AXDialog`, `AXSheet`). Warn when Stage Manager is on. |
| The Accessibility permission is revoked after a rebuild | A stable signing identity (as in SnapMark's dev cert), plus an onboarding screen that detects the missing permission and deep-links to the setting. |
| Private APIs break | Only read-only SkyLight calls are needed. They're looked up at runtime (`dlsym`) and checked at launch. If one disappears, Wingman falls back to the Space you're currently on and keeps working. |
| The Mission Control overlay can't be drawn, or the accessibility tree changes again | The overlay is extra: layouts per Space and snap-on-arrival still work without it. The tree is read by thumbnail identifier, not position, and checked by the M0 spike on each macOS release. |

---

## 6. Milestones

0. **M0: Mission Control spike (done, in `spikes/mission-control`).** Which overlay settings draw over Mission Control, finding the thumbnails through accessibility, seeing drags, and noticing native Space moves.
1. **M1: Engine and shortcuts (done).** AX mover, displays, built-in ultrawide layouts, direct shortcuts (←/→ through zones, grow/shrink, center stage, undo), menu bar.
2. **M2: Leader HUD and drag-to-zone (done).** The ⌃⌥Space glass picker with letter keys and spanning, ⇧-drag into zones, and zone grids in Mission Control with drop-to-zone on any desktop and in the window area.
3. **M3: Layout editor and capture-arrangement.** Draw custom layouts, and turn the current windows into a preset.
4. **M4: Presets, rules and profiles (done).** Desktop names; presets (layout + app → zones) applied by ⌃⌥⇧1–9, picker digits, the menu or `wingman://preset/<name>`, optionally launching missing apps and minimizing others; app rules for new and arriving windows; presets that apply when their display arrangement connects. Not built: a preset switching to its own desktop first (it applies to the desktop you're on).
5. **M5: Native integration and release.** App Intents and Shortcuts, Focus filters, URL scheme, Settings window, signed and notarized build, Homebrew cask.

M1 alone would already be better than Rectangle on an ultrawide.
