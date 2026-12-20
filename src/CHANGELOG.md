# Changelog

## 2.1.2 (2026-12-20)
- The Scale button opens a small box instead of a slider: type a size from
  20 to 150 (percent) and press OK or Enter. The slider jumped around because
  scaling the window moved it under the mouse.
- The shopping list tab is anchored directly under the last profession tab,
  so it lines up with them at any window scale.

## 2.1.1 (2026-12-20)
- Fixed: the Scale button was invisible. It was drawn underneath the window's
  border art, which sits at a very high frame level. The same thing most
  likely hid the old Compact button. The resize grip and the shopping list's
  buttons are raised above the border art too.
- Fixed: closing the shopping list with its own X (or Esc) left the shopping
  list tab on the profession window highlighted.

## 2.1.0 (2026-12-19)
- The addon folder is now `profit-sort` (was `ProfessionSort`), the name of the
  download. Saved settings live in `WTF/.../SavedVariables/profit-sort.lua`.
  Upgrading by hand: see "Upgrading from a version before 2.1.0" in the README.

## 2.0.1 (2026-12-19)
- The shopping list's options menu (gear button) has a checkbox for "Keep
  profession window open at AH/vendor". `/psort window keepopen` still works.

## 2.0.0 (2026-12-19)

A rewrite of the code's structure for a public release. Saved settings, the
shopping list and every slash command carry over.

### New
- **Scale button** in the profession window's title bar (left, by the
  portrait) and in the shopping list's title bar. It opens a slider from 20% to
  150% in 5% steps; right-click it for normal size. Saved separately for each
  window.
- `/psort errors` also shows errors from the previous session and the addon,
  game, Auctionator and TSM versions, ready to paste into a bug report. Errors
  are forwarded to BugSack/BugGrabber when installed.
- A one-time chat note after a WoW update, so problems can be tied to a build.

### Changed
- The code is organised in layers (Kernel, Adapters, Domain, Application, UI).
  See the README.
- **Keep the profession window open at the auction house / vendor** is now off
  by default for new installs (it changes Blizzard's panel manager, which can
  cause taint). Existing installs keep their setting. `/psort window keepopen`.
- The shopping list uses the same price rules as the recipe list: vendor-sold
  reagents always cost the vendor price, including prices seen at merchants.
- The shopping list no longer attaches to the profession window. It stays
  where you drag it.
- Clearing the shopping list asks for a second click instead of a popup
  (Shift-click clears at once). The minimum-sold-per-day prompt is the addon's
  own window. No Blizzard StaticPopups are used any more.
- `/psort probe` no longer saves its output in SavedVariables and only calls
  documented TSM functions.
- The extra-yield note under the details pane reads
  "Extra craft multiplier: 1.43x learned over 380 crafts".

### Removed
- The **Compact view** button. The Scale slider replaces it. If the window was
  left in Blizzard's minimized mode by an old version, it opens full size.
- The one-time import of the old standalone shopping list's data.
- The `PROFESSION_SORT_PROBE` saved variable.

### Fixed
- One error during setup could leave the profession window without its resize
  grip and title-bar button for the whole session. Each setup step is now
  retried the next time the window opens. This is the most likely reason the
  Compact button disappeared in 1.1.x.
- Nothing is recalculated while the profession window is closed (an Auctionator
  database update used to re-price every recipe in the background).
- Dragging the window size no longer rescans the screen for the profession tabs
  and redraws every row on every frame.
- Master Chef detection reads the talent tree once per session instead of
  re-checking on every spell or bag event.
- A craft only re-prices the recipes that make that item, instead of all of them.
- Recipe lookups that fail while the profession data is still loading are
  retried instead of being remembered as "no recipe".
- Saved data is checked and repaired on load (wrong types, out-of-range
  numbers, duplicate shopping list entries) and versioned for future
  migrations.
- No addon data is stored on Blizzard frames or list entries any more (weak
  tables instead), to avoid taint.

## 1.1.3
- Profit no longer subtracts the 5% auction house cut.
