# Code Review — Space Platform Blueprint Helper

Reviewed at working tree state: `1798ebf` + uncommitted changes to `changelog.txt`,
`scripts/package.py`, and untracked `tests/test_package.py`.

Baseline: `lua tests/geometry_test.lua` passes, `luac -p` is clean,
`./scripts/package.sh --check` verifies, `python3 -m unittest discover -s tests` passes 9/9.
Nothing here is a hard crash — these are correctness, robustness, and release-hygiene issues.

API claims below were checked against `https://lua-api.factorio.com/latest/runtime-api.json`
(application_version 2.1.12, api_version 6), not from memory.

---

## High

### H1. The 1024-chunk cap does not bound the work the mod actually does
`control.lua:265-309`, `geometry.lua:146-163`

`MAX_CHUNKS_PER_PLACEMENT` limits only the number of **missing** chunks collected. Two costs
scale with the *total* rectangle instead, and neither is capped:

1. `geometry.collect_missing_chunks` iterates `(max_x-min_x+1) * (max_y-min_y+1)` chunks,
   calling `surface.is_chunk_generated` on each. It bails only after finding `limit` missing
   chunks — so a range that is mostly *already generated* is scanned in full.
2. `force.chart(surface, {...})` on line 305 runs over the entire rectangle whenever overflow
   did **not** trigger, including the common `#missing_chunks == 0` case.

The rectangle comes from blueprint entity/tile coordinates, which are attacker/user-supplied
via blueprint strings and are only bounded by Factorio's ±2,000,000-tile map. A blueprint
spanning a few hundred thousand tiles yields ~10^8–10^9 loop iterations, or a `chart` call over
tens of millions of chunks. The `width < 1 or height < 1` guard on `control.lua:272` is the only
size check and it only rejects degenerate ranges.

Suggested fix: reject the placement (with the same warning path) when
`width * height` exceeds a sane ceiling, before calling `collect_missing_chunks` or `chart`.

### H2. Blocking chunk generation inside `on_pre_build`
`control.lua:294-303`

`LuaSurface.force_generate_chunk_requests` is documented as *"Blocks and generates all chunks
that have been requested using all available threads."* The mod can queue up to 1024 chunks and
then block on them, synchronously, inside an input event handler. Consequences:

- A multi-second stall on the paste, and in multiplayer that stall is on the **server**, hitting
  every player.
- The call drains *all* pending chunk requests on that surface, not just this mod's. Requests
  queued by the base game or another mod get forced to complete at a moment they did not choose.

1024 is very high for a synchronous call in an event handler. Worth lowering substantially, or
splitting generation across ticks (which conflicts with the mod's "no tick handlers" design
goal — that tension should be resolved deliberately, not left implicit).

### M0. The 1.0.0 changelog entry is a parse error, and the validator that caught it was removed
`changelog.txt:1-4`, `scripts/package.py:44-134` (uncommitted diff)

**STATUS: FIXED.** The 1.0.0 entry now uses `  Info:` / `    - First stable release…`, and
`scripts/package.py` has a real format parser (`parse_changelog`) with 24 tests covering it.
Details at the end of this finding. Original report retained below.

*(Originally filed as High; downgraded after confirming who actually parses this file — see
"Who defines the changelog format" below.)*

The new entry is:

```
Version: 1.0.0
Date: 24. 07. 2026
  Ready for release to mod portal
```

Per the [official format rules](https://lua-api.factorio.com/latest/auxiliary/changelog-format.html),
a line starting with exactly two spaces is parsed as a **category**, and *"the line must end with
a colon."* `  Ready for release to mod portal` does not, so this is a parse error, not merely
unconventional formatting. The remaining structure is fine — the separator is exactly 99 dashes
and `Version: ` / `Date: ` are correct.

The uncommitted `scripts/package.py` rewrite replaced the strict Factorio-format parser with a
loose scan for any `Version: X.Y.Z`-looking line. Confirmed by running the previous validator
against the current file:

```
PackageError: invalid changelog formatting at line 4: '  Ready for release to mod portal'
```

So the guardrail that would have blocked this exact entry was deleted in the same working tree
that introduced the entry. The new `tests/test_package.py` goes further and *codifies* accepting
markdown headings (`## Version : 2.0.0`) and fenced code blocks — formats the game's changelog
parser does not support. The packager will now ship a changelog the in-game viewer cannot parse.

**Who defines the changelog format.** Not the mod portal. The format is enforced by the *game's*
in-game changelog parser, documented at
`https://lua-api.factorio.com/latest/auxiliary/changelog-format.html` (the old
`wiki.factorio.com/Tutorial:Mod_changelog_format` tutorial now redirects there). The portal
"does *not* require this changelog format, as it will display the `changelog.txt` content as
plain text."

That bounds the blast radius:

- Upload is **not** blocked, and the portal page **will** still show the text.
- What breaks is the in-game changelog viewer for this mod.
- The failure is silent to the publisher: parse errors are written to `factorio-current.log`,
  not surfaced at upload time.

Hence Medium, not High. The reason to still fix it before release is the second half of the
finding — release tooling quietly lost its only format enforcement — rather than the changelog
entry on its own. Testing method: view the changelog in the in-game mod browser and grep
`factorio-current.log`; the portal is not a valid check.

**Resolution.** `newest_changelog_version` is now a thin wrapper over `parse_changelog`, which
implements the documented in-game format: 99-dash separator before every section (including the
first), `Version: X.Y.Z` with components 0..65535 and not all zero, optional `Date: ` that must
precede any category, categories at exactly two spaces ending in a colon, entries at exactly
four spaces then `- `, continuations at exactly six spaces, blank lines skipped except directly
after a separator, and no tabs or trailing whitespace. Errors carry line numbers.

Two rules go beyond the format, deliberately, and are easy to relax:

- Every version section must have at least one entry (a section with only prose is what caused
  this finding).
- Versions must be in strictly descending order, which is what makes `versions[0]` genuinely the
  newest and closes M3 rather than just renaming around it.

One rule was deliberately **not** added: category names are unrestricted. The format states
*"There are no restrictions for the format of the category itself,"* so validating against the
list of categories the GUI knows about would reject changelogs the game accepts.
`test_accepts_custom_category_names` pins this.

---

## Medium

### M1. `RELEASING.md` is stale at 0.1.1 across the whole document
`RELEASING.md` (14 occurrences of `0.1.1`)

`info.json` and `changelog.txt` say `1.0.0`. The release checklist still says version `0.1.1`,
and its copy-paste preflight commands reference files that do not exist:

```sh
python3 -m zipfile -l dist/space-platform-blueprint-helper_0.1.1.zip
(cd dist && shasum -a 256 -c space-platform-blueprint-helper_0.1.1.zip.sha256)
```

The expected-ZIP-contents block and the final `v0.1.1` tag instruction are wrong too. Following
the documented release procedure as written fails on a "ready for release" commit.

### M2. `sample-blueprint` is referenced by the docs but was deleted from the repo
`README.md:38`, `README.md:62`, `RELEASING.md:98`

`git log` shows `sample-blueprint` was added in `766a353` and **deleted in `a8bbc6b`**
("Build release infrastructure"). Both documents still describe it as present:

- README: "Use the supplied `sample-blueprint` Drydock as the primary first-paste regression test"
- README: "The supplied `sample-blueprint` is repository-only QA data"
- RELEASING: "Import the repository's `sample-blueprint` Drydock solely as QA input"

Step 1 of the manual test matrix — the primary regression case for the mod's whole reason to
exist — cannot be executed. Either restore the file or rewrite the matrix around a described
blueprint.

### M3. `newest_changelog_version` returns the *first* version, not the newest
`scripts/package.py:90-134`

**STATUS: FIXED** as part of M0 — `parse_changelog` now rejects any changelog whose versions are
not in strictly descending order, so first and newest are the same by construction.

The function returned `versions[0]` — first in file order. The name, the error message
("newest changelog version does not match info.json"), and the caller all assume newest. For a
conventional newest-first Factorio changelog these coincide; for any file ordered oldest-first,
or with an unreleased section on top, the packager validated against the wrong version.

### M4. The full rectangle is re-charted on every paste, even when nothing is missing
`control.lua:301-308`

`surface.force_generate_chunk_requests()` is correctly guarded by `#missing_chunks > 0`, but
`force.chart` is not guarded at all. Pasting the same large blueprint repeatedly (a normal
workflow) re-charts the entire range each time, after the first paste has already made
`missing_chunks` empty. Charting an already-charted area is not free.

### M5. The anchor model assumes the blueprint pivot is its bounding-box center
`geometry.lua:73-107`

`estimate_world_bounds` computes `center_x/center_y` from the local bounds and rotates the
corners about that point, then places that center at `placement.position`. The engine's actual
pivot is the blueprint's own origin (`(0,0)` in blueprint coordinates), which is *not* the
bounding-box center for grid-snapped blueprints or blueprints using
`blueprint_position_relative_to_grid` — precisely the blueprints most likely on a space platform.

In practice the one-chunk-plus-one-grid padding absorbs the error, which is presumably the
intent, but the assumption is undocumented and the coverage it buys shrinks as blueprints get
more asymmetric. Rotating about `(0,0)` instead of the bbox center would model the engine
directly and make the padding pure margin rather than load-bearing.

### M6. The padding branch used in production is the one the tests never exercise
`geometry.lua:109-118`, `tests/geometry_test.lua`

`control.lua:351` always passes a **table** (`get_padding` returns `{x=…, y=…}`). Every call in
`geometry_test.lua` passes a **number** (`32` or `0`). The `type(padding) == "number"` branch is
fully covered; the table branch that actually runs in the game is not tested at all. The branch
is correct as written, but the asymmetric padding behaviour (the whole point of `get_padding`
handling snap grids per-axis) has no test.

### M7. `PackageError` is swallowed and re-wrapped by its own error handler
`scripts/package.py:301-302`

```python
except (OSError, zipfile.BadZipFile, RuntimeError) as error:
    raise PackageError(f"invalid ZIP: {error}") from error
```

`PackageError(RuntimeError)` — so every policy violation raised *inside* the `try` block
(duplicate members, unexpected root, directory entry, symlink member, encrypted member, member
comment, CRC failure) is caught by this handler and re-emitted as `invalid ZIP: <original
message>`. Behaviour is still safe (it fails either way), but diagnostics are misleading: a
policy violation is reported as archive corruption. Re-raise `PackageError` before the generic
handler.

---

## Low

### L1. `pcall`-wrapped attribute reads in the per-build hot path
`control.lua:22-28, 48-51, 109-121, 130-140`

Six `pcall(function() … end)` sites, each allocating a closure, on a handler that runs for every
build event. Five of them wrap plain attribute reads (`record.is_preview`,
`blueprint.blueprint_snap_to_grid`) or methods that are safe once `record.valid` and
`record.type` have been checked. They also swallow genuine API errors, which matters given L2.

### L2. Every failure path is silent
`control.lua` throughout

Every unexpected condition returns `nil` with no log line. The only user-visible output is the
chunk-limit warning. Given that `README.md:32` openly states the mod's core premise (that
generating chunks in `on_pre_build` actually prevents clipping) is unverified against engine
behaviour, having zero diagnostic output makes field triage of "it didn't help" reports
impossible. A `log()` behind a debug flag on the early-return paths would pay for itself.

### L3. The chunk-limit warning passes the same constant twice
`control.lua:286-290`, `locale/en/space-platform-blueprint-helper.cfg:8`

```
chunk-limit-warning=… skipped helper generation for more than __1__ missing chunks; limit is __2__.
```

Both parameters are `MAX_CHUNKS_PER_PLACEMENT`, so the message reads "more than 1024 missing
chunks; limit is 1024" — redundant, and it never tells the player the real count (the collector
bails early and does not know it). Either report the actual count or drop the second parameter.

### L4. `pairs` used where iteration order is semantically significant
`control.lua:202, 212, 294`

`compute_local_bounds` takes the **first** entity named `space-platform-hub` it encounters while
iterating with `pairs`. `get_blueprint_entities` returns a sequential array, so `ipairs` states
the intent and guarantees the order that the "first match" logic depends on.

### L5. `CHUNK_SIZE = 32` is defined twice
`control.lua:3`, `geometry.lua:3`

The two modules must agree for `chunk_range` output to be interpreted correctly by
`generate_and_chart_chunks`. Export it from `geometry` and consume it in `control`.

### L6. `is_synchronized_record` does not check synchronization
`control.lua:22-28`

It checks `record.is_preview`. Name it `is_readable_record` or `is_not_preview` to match.

### L7. Dead / unreachable code
- `control.lua:270-274`: `width`/`height` are computed only for a `< 1` guard that
  `geometry.chunk_range` already makes unreachable (`max >= min` always holds after
  `floor`/`ceil-1` on finite input). Harmless, but see H1 — this is where a real area cap belongs.
- `geometry.lua:66-69`: the generic sin/cos branch of `transform_point` is unreachable for
  blueprint placement, which is 4-way only. (The corresponding branch in
  `control.lua:190-194` **is** reachable — 16-way entity directions such as rails — and is
  correctly conservative.)

### L8. Release artifact was built from an uncommitted working tree
`dist/space-platform-blueprint-helper_1.0.0.zip`

`RELEASING.md` preflight steps 3–4 require a clean tree at a recorded commit before building.
The current `dist/` ZIP and checksum exist while `changelog.txt` and `scripts/package.py` are
modified and `tests/test_package.py` is untracked. The shipped artifact does not correspond to
any commit.

### L9. Miscellaneous
- No CI. `tests/geometry_test.lua`, `tests/test_package.py`, and `package.sh --check` are all
  manual. `tests/test_package.py` is not even tracked yet.
- `info.json` duplicates `title` and `description`, which the locale file also defines. They
  agree today; nothing prevents drift.
- README/RELEASING ask for Lua 5.2 (Factorio's runtime is 5.2.1). The toolchain here is Lua
  5.5.0, so the local `luac -p` pass is weaker evidence than the docs imply. The docs do
  acknowledge this, but the packaged-ZIP smoke test they defer to has not been run.
- All three changelog entries carry the same date, `24. 07. 2026`.

---

## Verified correct (do not "fix" these)

Listing these explicitly because several look wrong at a glance:

- **Flip-then-rotate order is right.** `geometry.transform_point` applies flips in
  blueprint-local space *before* rotation. This matches the engine: with the blueprint at
  `direction == 4`, pressing H produces a world-horizontal flip but sets `flip_vertical`, which
  is exactly what local-flip-then-rotate yields (`(x,y) → (y,x)` vs unflipped `(x,y) → (-y,x)`,
  i.e. world X negated).
- **The `flip_* == nil` early return is real, not dead code.** `runtime-api.json` marks both
  fields `optional: false`, but their descriptions read *"`nil` if not built by a blueprint"* —
  the description is authoritative here, so `control.lua:312` does filter ordinary builds.
  (Worth a code comment, since the JSON contradicts it.)
- **Hub anchoring matches engine behaviour.** Factorio does snap a blueprint containing a
  `space-platform-hub` onto the platform's existing hub, so overriding `event.position` with the
  hub-derived anchor is the correct model, not an over-reach. A cheap belt-and-braces
  improvement would be to union the hub-anchored and cursor-anchored rectangles.
- **Every API call exists with the signature used**, checked against 2.1.12:
  `LuaRecord.get_selected_record(player)`, `LuaRecord.is_preview/type/blueprint_snap_to_grid/
  get_blueprint_entities/get_blueprint_tiles`, `LuaItemCommon.active_index/is_blueprint/
  is_blueprint_book/get_inventory`, `LuaSurface.request_to_generate_chunks(position, radius)` /
  `force_generate_chunk_requests()` / `is_chunk_generated(chunk_position)` / `platform`,
  `LuaSpacePlatform.hub`, `LuaForce.chart(surface, area)` (surface first — correct),
  `LuaControl.is_cursor_blueprint/cursor_record/cursor_stack/surface/force`,
  `LuaEntityPrototype.tile_width/tile_height`.
- **`defines.direction` has 16 values in 2.x**, so the `/16 * 2π` conversion in
  `control.lua:178` and `geometry.lua:66` is correct.
- **`player.surface` is right for Remote View**, as `README.md:20` claims —
  `physical_surface` would be the wrong one.
- **`rotated_dimensions` is a conservative AABB** of the rotated rectangle (`|cos|`/`|sin|`),
  which is the correct direction to err in.
- **The half-open `chunk_range` convention** (`floor(min)`, `ceil(max)-1`) is right and is
  well covered by the boundary tests.
- **`prototype_dimensions` as unsaved module state is desync-safe** — it is derived purely from
  static prototype data, so it is identical on every peer.

---

## Suggested order of work

1. H1 — add a total-area cap; it is a few lines and closes a genuine hang vector.
2. H2 — decide deliberately whether 1024 synchronous chunks is acceptable.
3. M0 + M3 — restore Factorio-format enforcement in `package.py` and fix the 1.0.0 entry.
   Cheap, and the tooling regression matters more than the entry itself.
4. M1 + M2 — the release checklist and the regression input are both unusable as written.
5. M4–M7, then the Low items.
