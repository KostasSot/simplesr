# SimpleSR

Soft Reserve (SR) loot manager for **World of Warcraft 3.3.5a** (WotLK), built for
**Icecrown Citadel** and **Ruby Sanctum**.

- **Guild-rank SR limits** - every guild rank gets its own number of SRs (e.g. Thor 4, Kindred 3,
  Wiping 2, Ascender 1); the raid leader can give or take SRs per player for one raid only.
- **Reserve by whisper or raid chat** - raiders type `!sr bryntroll` (item name or shift-clicked
  link), `!sr 3 [item]` to put several SRs on one item, `!sr left`, `!sr remove [item]`.
  The addon checks the rank limit and the raid difficulty and whispers the result back.
- **ICC / RS item picker** - every boss's loot for 10/25 Normal/Heroic (from AtlasLoot data);
  click an item to reserve it for the selected player.
- **Import** - paste `Player, Item Name` lines (or softres.it CSV/JSON).
- **Loot + roll tracking** - on boss loot it announces hard reserves, single reservers and
  reserver-only rolls; tracks `/roll` (stacked SRs = extra rolls, ties, MS > OS) and records
  winners per raid.
- **Minimap button** - left-click opens SimpleSR, right-click the Roll Tracker; drag to move; hide it in Ranks & Options or with `/sr minimap`.
- **Update notice** - an *Update* button appears when a guildmate or raid member runs a newer version.

## Install

Download the addon from the releases page:
**https://github.com/KostasSot/simplesr/releases/latest**

1. Download **SimpleSR.zip**
2. Close WoW
3. Extract it into `World of Warcraft 3.3.5a\Interface\AddOns` (replace existing files)
4. Start WoW and type `/sr`

## Usage (raid leader)

1. `/sr` -> **Ranks & Options**: set the SRs per guild rank.
2. **Raid** tab: Shift-click **New Raid**, pick the raid + difficulty (e.g. ICC 25H), click
   **Announce SR Rules**.
3. Raiders whisper or type in raid chat: `!sr [item]`. Adjust players with **- / +**, then
   **Lock Reserves**.
4. Be master looter. Opening a boss corpse announces SR drops; use the **Roll Tracker** for rolls.

The **Commands** tab (or `/sr help`) lists all commands. `/sr test` simulates a boss drop and rolls solo.

## Development

See [AGENTS.md](AGENTS.md) for the layout, git workflow and release process.
