# Space Platform Blueprint Helper

Runtime-only Factorio 2.1 mod for Space Age platforms, targeting the 2.1.12 runtime family. When a player places a cursor blueprint on a space platform, the mod estimates the blueprint's conservative world bounds, synchronously generates any missing chunks in that bounded area, charts the full range for the player's force, then lets Factorio continue the original placement unchanged.

It does not add settings, data-stage changes, persistent `storage`, migrations, tick handlers, blueprint edits, ghost creation, cursor changes, or placement replay.

## Requirements

- Factorio 2.1.12 or later in the 2.1 runtime family
- Space Age

## Installation

Install from the Factorio Mod Portal in-game, or place the official versioned release ZIP in Factorio's `mods` directory without extracting or renaming it. The ZIP filename's name and version must match `info.json`, and the archive must contain a single mod directory.

## Behavior

- Runs only from `defines.events.on_pre_build`.
- Ignores ordinary builds immediately by returning when both blueprint flip fields are `nil`.
- Uses `player.surface`, so Remote View platform placement targets the platform surface.
- Resolves direct blueprints, physical blueprint books, nested books, Blueprint Library records, and nested library books.
- Counts both blueprint tiles and entities. Tiles contribute their full 1x1 footprint; entities use cached prototype tile dimensions with direction-aware conservative bounds.
- Uses `on_pre_build.position` exactly as the anchor for ordinary blueprints, including fractional positions.
- For blueprints containing a space platform hub, aligns the transformed blueprint-local hub with the actual `surface.platform.hub.position`, preserving asymmetric extents through rotations and flips. If either hub position is unavailable, it falls back to the ordinary event position.
- Adds one full chunk of padding on every side. If blueprint grid snapping is enabled, it adds one transformed grid size on the matching axes as conservative padding; the grid does not redefine the anchor.
- Requests only missing chunks with `request_to_generate_chunks(position, 0)`, forces queued requests once, then charts the generated chunk-aligned range.

## Limits

The helper will request at most 1024 missing chunks for one placement. Already-generated chunks in the rectangular range do not count against this limit. If a placement needs more than 1024 missing chunks, the helper prints one warning and queues no partial requests, leaving Factorio's normal placement behavior untouched.

Factorio does not document whether the per-entity blueprint clipping decision happens before or after `on_pre_build`. This version uses the least invasive event-only approach. If a first paste at a fresh platform edge still clips outlying ghosts but an immediate second paste fills them in, chunk generation worked but the engine cached clipping too early; placement replay should be designed separately rather than added speculatively.

## Manual Test Matrix

Test in Factorio 2.1.12+ with Space Age enabled:

1. Use the supplied `sample-blueprint` Drydock as the primary first-paste regression test on a fresh platform hub.
2. Verify the complete bottom section appears on the first paste and all intersecting chunks become charted. With a hub at `(0,0)` in the north/unflipped orientation, the charted Y range should include chunks `-8..19`.
3. Repeat the Drydock and other large blueprints with all rotations, horizontal flip, vertical flip, both flips, tile-only blueprints, entity-only blueprints, custom snapping, and the platform hub area.
4. Repeat from physical nested blueprint books and Blueprint Library nested books.
5. Confirm normal entity placement on platforms and all blueprint placement on planets are unaffected.
6. Paste an intentionally excessive blueprint area and confirm the warning appears while normal placement still proceeds.
7. Compare first and immediate second pastes at a fresh edge. If only the second adds outlying ghosts, stop and design a guarded replay fallback as a follow-up.

## Development

Run the geometry tests and Lua syntax checks with Lua 5.2 when available. Other current Lua versions can check the pure geometry module, but the packaged-ZIP Factorio smoke test remains the authoritative runtime check:

```sh
lua tests/geometry_test.lua
luac -p control.lua geometry.lua tests/geometry_test.lua
```

Build and verify the deterministic release archive with Python 3:

```sh
./scripts/package.sh
./scripts/package.sh --check
```

The supplied `sample-blueprint` is repository-only QA data used by the manual matrix. It is intentionally excluded from the release package, along with tests, documentation, and development scripts.

## Project

- Source: https://github.com/Weldawadyathink/space-platform-blueprint-helper
- Issues: https://github.com/Weldawadyathink/space-platform-blueprint-helper/issues
- License: [MIT](LICENSE)
