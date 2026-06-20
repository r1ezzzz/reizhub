# REIZ HUB

A Roblox executor GUI that automates **harvesting** and **selling** in a farming
game by interacting with the game's `SharedModules.Packet.RemoteEvent`. Packets
were captured with Cobalt (a remote spy) and reverse-engineered.

This README is the handoff/context doc — read it first.

## Files

| File | Purpose |
|------|---------|
| `reiz_hub.lua` | Main GUI. Red/black theme, animated intro, Harvest All + Sell + auto toggles. Execute this. |
| `reiz_diagnostic.lua` | Dumps the `Packet` module API and finds the in-game Sell button. Run to unblock the open task below. |
| `fruit_inspector.lua` | Locates where fruit UUIDs are stored on live instances (only needed if the packet-fallback harvest path is used). |

## How sending works in this game

All client→server actions go through one RemoteEvent:
`game.ReplicatedStorage.SharedModules.Packet.RemoteEvent`, called as
`Event:FireServer(buffer.fromstring(<bytes>))`. The `Packet` library serializes
arguments into a `buffer`.

### Packet shapes observed

1. **Tool/fruit selection** (cosmetic, sets what's "selected"):
   `<routeByte> 00 1C` then per element `05 <index> 0B <len> <string>`, then `00`.
   Strings look like `Shovel:Shovel`, `Build:Build`, `Fruit:Strawberry:<numericId>`.
   The encoder for this is validated byte-for-byte in earlier versions.

2. **Sell** (parameterless): two tiny 3-byte packets, `<routeByte> 00 <byte>`,
   fired together.

3. **Harvest commit**: `B4 00 <len=0x24> <uuid> 00`, keyed by a **UUID**
   (different ID space from the numeric fruit IDs). `B4` can take multiple
   length-prefixed UUIDs in one call. Harvest is triggered in-game by the **E key**,
   which means it's a **ProximityPrompt**.

### ⚠️ The core problem: route IDs are not stable

The leading route byte (and some payload bytes) are **reassigned every session/
rejoin** by the Packet library. Examples seen across two sessions:

- Sell packet A: `9D 00 19`  →  `AA 00 14`
- Sell packet B: `9C 00 1A`  →  `A9 00 15`
- Selection packet route: `c` (0x63)  →  `p` (0x70)

So **replaying raw captured bytes only works until the next rejoin.** This is why
auto-sell "stops working." Any robust solution must avoid hardcoded route bytes.

## Current state

- **Harvest = session-proof.** `reiz_hub.lua` harvests by calling
  `fireproximityprompt` on every harvest ProximityPrompt it finds in `workspace`
  (filtered by `FRUIT_NAMES` ancestry or `HARVEST_KEYWORDS` in the prompt text).
  The game then builds the correct `B4` packet itself with the right UUID. A raw
  `B4`-by-UUID packet method exists only as a fallback.
- **Sell = NOT session-proof yet.** Still replays raw bytes
  (`SELL_PACKETS` near the top of `reiz_hub.lua`), currently set to this session's
  `AA 00 14` / `A9 00 15`. Breaks on rejoin.

## Open task (next step)

Make sell session-proof, the same way harvest is. Run `reiz_diagnostic.lua` and use
its output to pick ONE of:

1. **Fire the in-game Sell button** (preferred if it exists in PlayerGui): locate
   the button, then trigger it via `getconnections(button.Activated)` /
   `firesignal`. Fully session-proof.
2. **Use the Packet module's own send API**: if the module exposes a serializer/
   sender keyed by **event name** (or a name→id map), resolve "Sell" (and ideally
   every action) by name at runtime instead of hardcoding bytes. This would
   future-proof the entire hub — sell, harvest fallback, and selection — in one go.

After choosing, refactor `sell()` in `reiz_hub.lua` accordingly and drop the
hardcoded `SELL_PACKETS`.

## Config knobs (top of `reiz_hub.lua`)

- `FRUIT_NAMES` — crops to target for harvest (add as you unlock them).
- `HARVEST_KEYWORDS` — words to match in a ProximityPrompt's text.
- `HARVEST_DELAY` — seconds between individual harvest actions.
- `SELL_PACKETS` — current-session sell bytes (temporary; to be removed).
- `C` table — theme colors (red/black).

## Notes

- Requires an executor providing `buffer`, `fireproximityprompt`, and ideally
  `getconnections`/`firesignal` for the button-based sell.
- GUI parents to `gethui()` when available, else `CoreGui`.
