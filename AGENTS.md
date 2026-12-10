# AGENTS.md

Instructions for AI coding agents (and humans) working on this repository.

## Project

**SimpleSR** is a World of Warcraft **3.3.5a** addon (`## Interface: 30300`) that manages Soft
Reserve loot for Icecrown Citadel and Ruby Sanctum: guild-rank SR limits, `!sr` reservations by
whisper / raid chat, an ICC/RS item picker, loot announcements and `/roll` tracking.
See [README.md](README.md) for features.

### Layout

The repository root **is** the addon folder. Locally it must be cloned to
`<WoW>\Interface\AddOns\SimpleSR\` (folder name must match the `.toc`), so the game loads the
working copy directly.

| File | Purpose |
|---|---|
| `SimpleSR.toc` | Addon manifest: interface version, **version number**, SavedVariables, **file list / load order** |
| `Core.lua` | Namespace `ns`, defaults + SavedVariables init/migration, helpers (names, items, timers, chat), reserve data API, events, slash commands |
| `ItemDB.lua` | **Generated** ICC + Ruby Sanctum loot tables (10/25 N/H) from AtlasLoot Enhanced v5.11.04, reverse index `byID` |
| `Raid.lua` | Guild ranks, SR allowances, per-raid adjustments/wins, roster, item-name matching, `!sr` whisper/raid-chat handler |
| `VersionCheck.lua` | Version exchange over addon messages (prefix `SimpleSR`), update notice + popup |
| `Import.lua` | CSV (`Player, Item Name`, `Player,ItemID`, softres.it) and JSON import |
| `LootTracker.lua` | `LOOT_OPENED` announcements, roll sessions, `CHAT_MSG_SYSTEM` roll parsing, `/sr test` |
| `UI.lua` | Main window and its tabs (Raid, Loot, All Reserves, Ranks & Options, Import, Loot History, Winners) |
| `RollUI.lua` | Roll Tracker window |
| `.github/workflows/release.yml` | Builds the installable zip and publishes a release on push to `main` |
| `.github/CODEOWNERS` | Auto-requests a review from `@KostasSot` on every PR |

The game only loads files listed in the `.toc`, in that order; `README.md`, `AGENTS.md` and
`.github/` are ignored by WoW. If you add a new `.lua` file, **add it to the `.toc`**, or neither
the game nor the release zip will include it.

### Architecture

- Every file starts with `local addonName, ns = ...` and shares the addon's private table `ns`.
- Game events: `ns.RegisterEvent("EVENT", fn)` (handler gets `event, ...`). Don't create extra event frames.
- `ns.db` (= `SimpleSR_DB`) only exists after `ADDON_LOADED`. New settings go into `DEFAULTS` in
  `Core.lua`; they are merged into existing saved data automatically.
- Per-raid state lives in `ns.db.raid` and is cleared by `ns.NewRaid()`.
- Redraw the UI with `ns.Refresh()` (throttled to once per frame).
- Timers: `ns.After(seconds, fn)` (there is no `C_Timer` on 3.3.5a).

## Git workflow

**Never commit or push directly to `main`.** `main` is the release branch: every push to it can
publish a release. GitHub enforces this: `main` only accepts merged pull requests.

1. **Start from up-to-date `main`:**
   ```sh
   git checkout main
   git pull origin main
   ```
2. **Work on your own branch.** The maintainer works on the `Kostas` branch; everyone else
   creates a branch named after themselves or the change, e.g. `feature/roll-timer`.
   ```sh
   git checkout -b <your-branch>        # or: git checkout Kostas && git merge main
   ```
3. **Commit** with clear messages describing *what* and *why*.
4. **Push your branch:** `git push -u origin <your-branch>`
5. **Open a pull request into `main`:**
   ```sh
   gh pr create --base main --head <your-branch> --title "<short summary>" \
     --body "<what changed, how it was tested in game>"
   ```
   `.github/CODEOWNERS` requests `KostasSot` automatically.
6. **Do not merge your own PR** unless you are the maintainer. `KostasSot` reviews and merges.

## Releases

Releases are fully automatic. **Do not create tags or releases by hand.**

- This source repo is **public** and `main` is **protected**: no direct or force pushes, changes
  only through pull requests. Players download from the **releases repo**
  `KostasSot/simplesr-releases`, which only contains release zips (no code).
  The in-game update link (`ns.RELEASES_URL` in `Core.lua`) points there.
- On every push to `main`, `.github/workflows/release.yml` reads `## Version:` from `SimpleSR.toc`.
- If release `v<version>` doesn't exist in the releases repo yet, it builds `SimpleSR.zip`
  (a `SimpleSR/` folder with the `.toc` and the files it lists), publishes release `v<version>`
  there with the commit titles since the previous tag as notes, and tags the source commit
  `v<version>`. Commit titles become public in those notes: keep them free of secrets.
- If that version is already released, nothing happens.
- Publishing uses the Actions secret `RELEASES_TOKEN` (fine-grained token, Contents read/write on
  the releases repo only). If it's missing or expired, the workflow fails with a clear error.

**So: if a PR should ship to players, bump `## Version:` in `SimpleSR.toc` in that PR.**
The in-game version (`ns.version`) is read from the same line.

| Change | Example |
|---|---|
| Bug fix | `1.3.0` -> `1.3.1` |
| New feature | `1.3.1` -> `1.4.0` |
| Breaking change (e.g. SavedVariables format without migration) | `1.4.0` -> `2.0.0` |

## Coding guidelines (WoW 3.3.5a)

- **Lua 5.1** and the **3.3.5 API** only. Not available: `C_Timer`, `C_*` namespaces,
  `BackdropTemplate`, `Ambiguate`, `GET_ITEM_INFO_RECEIVED`, `IsInGroup()`, `GetNumGroupMembers()`.
  Use `GetNumRaidMembers()` / `GetNumPartyMembers()`, OnUpdate timers, `SetBackdrop` directly.
- Templates that reference `$parent`-named children (`InputBoxTemplate`, `UICheckButtonTemplate`,
  `UIPanelScrollFrameTemplate`) need a **unique frame name**, or their textures render misplaced.
- `GetItemInfo` may return nil for uncached items; use `ns.GetItem` (queries + refreshes the UI).
- Never send a raw `|` in `SendChatMessage` text except inside valid item links.
- Keep everything `local` or on `ns`; globals are frame names, `SLASH_SIMPLESR*` and `SimpleSR_DB`.
- `ItemDB.lua` is generated from AtlasLoot; regenerate rather than hand-edit large parts.

## Testing

There is no automated test suite; the addon is tested **in game**:

1. Edit the files in `Interface\AddOns\SimpleSR\`, then `/reload`.
   (A `.toc` change or a **new file** needs a full client restart.)
2. `/sr test` simulates a boss drop and rolls (local output only).
3. Reservations: whisper yourself `/w <you> !sr bryntroll` (select ICC 25N/25H first).
4. Rolls without a boss: `/sr roll <itemID>` then `/roll`, `/sr end`.
5. Update notice: `/sr testupdate` simulates a newer version (this session only); `/sr version`
   opens the update popup.
6. Lua errors: `/console scriptErrors 1`, or an error catcher such as !Swatter / BugSack.

In the PR description, state what you tested in game.
