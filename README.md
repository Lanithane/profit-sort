# Profit Sort (TSM/Auctionator)

## [⬇ Download profit-sort.zip](https://github.com/Lanithane/profit-sort/raw/main/profit-sort.zip)

**Install:**
1. Download the zip above and unzip it. You get one folder named `profit-sort`.
2. Move that folder into `World of Warcraft/_forever_/Interface/AddOns/`
   (keep the name `profit-sort`).
3. Restart the game (or `/reload`) and make sure **Profit Sort** is enabled in the AddOns list.

Updating from a version that used a `ProfessionSort` folder? See
[Upgrading](#upgrading-from-a-version-before-210) to keep your settings.

---

A World of Warcraft addon for the profession window. It adds sortable profit
columns to the recipe list, a price-source toggle between Auctionator and
TradeSkillMaster, and a crafting shopping list.

Built for **WoW Forever** (interface 16001, retail-style profession window).

## Features

- **Profit columns in the recipe list.** Profit, margin, reagent cost and sale
  price from Auctionator and/or TSM, plus TSM sale rate and sold per day, and
  the item's use level. Click a header to sort (highest first, lowest first,
  back to default). Right-click a header to add, remove or reorder columns.
- **Sort and filter on top of Blizzard's filters.** A Sort button next to
  Filter. Extra filters (use level range, rarity, minimum sold per day, hide
  negative profit) live in Blizzard's Filter menu. Keep the category tree or
  sort one flat list.
- **Saved per profession.** Sort and filters are remembered separately for each
  profession, per character.
- **Detail pane.** Cost, sale price and profit for the selected recipe from the
  chosen source, and when the price data was last scanned.
- **Average yield.** Recipes that make more than one item use the average you
  actually get, learned from your own crafts. Cooking columns follow the WoW
  Forever "Master Chef" legacy talent.
- **Shopping list.** Queue recipes (the "Add to list" button, or Alt-click a
  recipe). Each recipe shows its reagents, scaled to the number of crafts, with
  a buy or craft choice for reagents you can make yourself. Items in your bags
  and bank are counted. "Search AH" sends the buy list to Auctionator as a
  shopping list.
- **Window tools.** Resize the profession window (corner grip or right edge),
  a Scale button (type a size from 20% to 150%) for the profession window
  and the shopping list, and an optional "stay open at the auction house /
  vendor" mode.

No profit figure subtracts the 5% auction house cut, because the real cost
depends on how long you post for.

## Install

1. Download [profit-sort.zip](https://github.com/Lanithane/profit-sort/raw/main/profit-sort.zip) and unzip it. It contains one folder,
   **`profit-sort`**. (From a clone of the repository, copy the `src` folder
   and rename it to `profit-sort`.)
2. Put the `profit-sort` folder in `World of Warcraft/_forever_/Interface/AddOns/`.
   WoW only loads it under that name.
3. Optional but recommended: [Auctionator](https://www.curseforge.com/wow/addons/auctionator)
   and/or [TradeSkillMaster](https://tradeskillmaster.com/). Without either,
   only vendor prices are known.

### Upgrading from a version before 2.1.0

Older versions lived in a folder named `ProfessionSort`. To keep your
settings and shopping list, quit WoW, then in
`World of Warcraft/_forever_/WTF/Account/<account>/` copy
`SavedVariables/ProfessionSort.lua` to `SavedVariables/profit-sort.lua`, and
for each character copy `<realm>/<character>/SavedVariables/ProfessionSort.lua`
to `profit-sort.lua` in the same folder. Then delete the old
`AddOns/ProfessionSort` folder.

## Commands

| Command | What it does |
| --- | --- |
| `/psort` (or `/profitsort`) | Status: price source, last scan, sort |
| `/psort help` | List every command |
| `/psort source auctionator` or `tsm` | Price source for the detail pane |
| `/psort tsm value <price string>` | TSM price for crafted items (default `DBMarket`) |
| `/psort tsm mats <price string>` | TSM price for reagents (default `first(VendorBuy, MatPrice, DBMinBuyout, DBMarket)`) |
| `/psort level <min> <max>`, `endgame`, `off`, `hidden` | Use-level filter |
| `/psort chef [0-5 \| auto]` | Master Chef rank for Cooking profit |
| `/psort yield [set <crafts> <made> \| reset]` | Learned yield of the selected recipe |
| `/psort state reset` | Forget saved sort/filters for every profession |
| `/psort list` (or `/shop`, `/pslist`) | Show or hide the shopping list (`clear`, `scan`, `help`, `perf`) |
| `/psort window ...` (or `/pswindow`) | `width`, `height`, `reset`, `keepopen`, `scale reset`, `art`, `info` |
| `/psort errors [clear]` | Copyable list of caught errors, for bug reports |
| `/psort probe` | Which game, Auctionator and TSM functions this client has |
| `/psort perf`, `/psort rows`, `/psort tabs` | Diagnostics |

## Saved data

- `ProfessionSortDB` (account): settings, columns, learned yields, vendor
  prices seen at merchants, the shopping list's recipe cache.
- `ProfessionSortCharDB` (per character): per-profession sort/filters, the
  shopping list and its window.

Saved data carries a schema number and is migrated forward automatically.
Values with the wrong type are reset to defaults instead of causing errors.

## Reporting a bug

Run `/psort errors` and `/psort probe`, copy the text from the windows that
open, and include it in the issue. The error report lists the addon, game,
Auctionator and TSM versions.

## For developers

The code is organised in layers, loaded in this order by `src/profit-sort.toc` (the source lives in [`src/`](src)):

| Layer | Folder | Role |
| --- | --- | --- |
| Kernel | `Kernel/` | Errors, events and messages, timers, formatting, game constants. No game logic. |
| Adapters | `Adapters/` | The only code that calls WoW, Auctionator or TSM directly. |
| Domain | `Domain/` | Pricing and profit, recipes and yields, Master Chef, the recipe catalog (columns, filters, sorting, per-profession state), the shopping list. |
| Application | `Application/` | Saved data and migrations, settings and the refresh pipeline, slash commands, startup. |
| UI | `UI/` | Recipe list, column header, detail pane, menus, window tools, shopping list window. |

Domain code never calls the UI. It sends messages (`VIEW_CHANGED`,
`PRICES_CHANGED`, `YIELD_CHANGED`, ...) and `Application/Settings.lua` decides
what to redraw.

Rules the code follows:

- Auctionator is used only through its public `Auctionator.API.v1`. No
  Auctionator code is copied (its license is All Rights Reserved).
- No Blizzard globals are assigned, and nothing is stored on Blizzard frames
  (weak tables instead), to avoid taint. No `StaticPopup` dialogs. Check with
  `luac5.1 -p -l file.lua | grep SETGLOBAL`: the only globals are the saved
  variables and the `SLASH_*` names.
- Every event handler, hook and timer runs through `ns.Safe` / `ns.Wrap`, so an
  error is logged in `/psort errors` instead of breaking the window.

To check for taint after a change: `/console taintLog 1`, `/reload`, use the
profession window (also at the auction house with "keep open" on), log out,
then look for `profit-sort` in `Logs/taint.log`.

## License

MIT, see [LICENSE](LICENSE).
