# Releasing

This checklist prepares a Mod Portal release without giving automation publishing authority. Uploading to the Portal, pushing commits or tags, and creating a GitHub release are human-only steps. They are not performed by the package scripts.

Never put a Mod Portal token in this repository or its scripts. Use the Portal's authenticated web interface for the human upload step.

## Copy-ready Mod Portal metadata

- Name: `space-platform-blueprint-helper`
- Title: `Space Platform Blueprint Helper`
- Version: `0.1.1`
- Factorio version: `2.1`
- Required base version: `base >= 2.1.12`
- Required dependency: `space-age`
- Author: `Weldawadyathink`
- License: `MIT`
- Source: `https://github.com/Weldawadyathink/space-platform-blueprint-helper`
- Category: `Utilities`
- Summary: `Generates and charts missing space platform chunks before large blueprint placement so first-paste ghosts are less likely to be clipped.`

Long description:

> Space Platform Blueprint Helper prepares missing space-platform chunks immediately before a cursor blueprint is placed. It estimates conservative bounds for blueprint entities and tiles, accounts for rotations, flips, snapping, nested books, and platform-hub alignment, then generates missing chunks and charts the affected range for the player's force.
>
> The helper leaves Factorio's original placement flow unchanged: it does not edit blueprints, create or replay ghosts, change the cursor, add persistent state, or run tick handlers. A safety limit skips helper generation when more than 1024 chunks are missing, while normal placement continues.
>
> Requires Factorio 2.1.12 or later and Space Age.

## Human-produced assets and screenshots

Already prepared:

- `thumbnail.png`: original 144×144 portal/in-game-browser artwork
- `changelog.txt`, MIT license, summary, and long description

No additional image is required to build or upload the mod package. Before publication, capture these recommended Portal/gallery and release-record screenshots from the packaged ZIP after the manual tests pass:

1. A clean overview of the Drydock immediately after its first paste on a fresh platform, showing the complete blueprint extent.
2. A Remote View/map view of the same placement showing the full charted chunk range, including the expected north/unflipped Y range `-8..19`.
3. Optional but useful: the localized over-1024-missing-chunks warning in chat, with enough of the platform visible to establish context.

Use uncluttered screenshots at the game's native resolution, hide unrelated UI where practical, and do not use screenshots captured from the unpacked development folder. Review the supplied thumbnail and replace it before the final package build only if different branding is desired; changing it will change the ZIP checksum.

## Preflight

1. Confirm `info.json` has the intended name, version, author, Factorio version, dependencies, summary, and homepage.
2. Confirm the newest `changelog.txt` entry matches the manifest version and describes every user-visible change.
3. Commit the intended release candidate, confirm the working tree is clean, and record `git rev-parse HEAD` with the release test results.
4. Run every automated local command below from that exact clean commit and retain the output ZIP and checksum.
5. Confirm the manual matrix below is assigned to a tester with Factorio 2.1.12 and Space Age.
6. Do not continue if a Portal token, session cookie, or other credential appears anywhere in the repository or package tooling.

Run these commands from the repository root:

```sh
python3 -m json.tool info.json >/dev/null
lua tests/geometry_test.lua
luac -p control.lua geometry.lua tests/geometry_test.lua
./scripts/package.sh
./scripts/package.sh --check
python3 -m zipfile -l dist/space-platform-blueprint-helper_0.1.1.zip
(cd dist && shasum -a 256 -c space-platform-blueprint-helper_0.1.1.zip.sha256)
git diff --check
git status --short
```

Prefer Lua 5.2 for the standalone commands. If it is not installed, run the available `lua` and `luac`, record their version, and treat the isolated Factorio 2.1.12 packaged-ZIP smoke test as the authoritative Lua compatibility check.

The package must contain exactly:

```text
space-platform-blueprint-helper_0.1.1/info.json
space-platform-blueprint-helper_0.1.1/control.lua
space-platform-blueprint-helper_0.1.1/geometry.lua
space-platform-blueprint-helper_0.1.1/LICENSE
space-platform-blueprint-helper_0.1.1/changelog.txt
space-platform-blueprint-helper_0.1.1/thumbnail.png
space-platform-blueprint-helper_0.1.1/locale/en/space-platform-blueprint-helper.cfg
```

## Isolated packaged-ZIP smoke test

This test must use the packaged ZIP, never the development mod directory.

1. Create a temporary directory outside the repository with `mods`, `saves`, and `config` subdirectories.
2. Copy `dist/space-platform-blueprint-helper_0.1.1.zip` into the temporary `mods` directory.
3. Write an isolated Factorio configuration whose write-data and mod paths point only inside the temporary directory while read-data points to the Factorio 2.1.12 installation.
4. Launch Factorio 2.1.12 with that configuration and mod directory, create a throwaway save, and quit.
5. Re-launch the throwaway save noninteractively with `--disable-audio --benchmark <save> --benchmark-ticks 1 --benchmark-runs 1` and the same isolated paths. Confirm the log reports Factorio 2.1.12 with Space Age, a checksum for `__space-platform-blueprint-helper__/control.lua`, one completed update, and no dependency, locale, ZIP, or Lua load errors.
6. Delete the temporary directory after retaining the log with the release records.

Do not copy, rename, remove, or replace the development mod directory during this test.

## Interactive manual test matrix

Use the packaged ZIP in an otherwise isolated Factorio 2.1.12 environment with Space Age enabled.

1. Import the repository's `sample-blueprint` Drydock solely as QA input; confirm it is not present inside the package.
2. On a fresh platform hub at `(0,0)`, paste the Drydock north and unflipped. Confirm the full bottom section appears on the first paste and the charted Y chunk range includes `-8..19`.
3. Repeat the Drydock at 0°, 90°, 180°, and 270° with no flip, horizontal flip, vertical flip, and both flips.
4. Repeat at fresh platform edges with representative tile-only and entity-only blueprints.
5. Repeat with absolute snapping, relative snapping, custom snap grids, and blueprints with no snapping.
6. Repeat with a blueprint containing the platform hub and one without it; verify hub alignment and ordinary event-position anchoring respectively.
7. Repeat from a direct cursor blueprint, a physical blueprint book, a nested physical book, a Blueprint Library record, and a nested library book.
8. Place ordinary entities on a platform and all representative blueprints on planetary surfaces; confirm the mod has no effect.
9. Paste a blueprint whose bounded range includes exactly 1024 missing chunks; confirm helper generation is allowed.
10. Paste one whose bounded range includes more than 1024 missing chunks; confirm one localized warning appears, no partial helper requests are made, and normal placement continues.
11. Repeat the excessive case after pre-generating enough chunks to leave at most 1024 missing; confirm only missing chunks count.
12. At a genuinely fresh edge, compare the first paste with an immediate second paste. If only the second adds outlying ghosts, stop the release and record the clipping behavior for a separately designed replay fallback.

Record:

- Tester and date
- OS and architecture
- Exact Factorio version and build
- Mod version and package SHA-256
- Space Age version and enabled mod list
- Save/map seed or reproducible setup
- Results for every matrix row
- Relevant `factorio-current.log` excerpts
- Screenshots of first-paste extent and charted chunks
- Any deviations, issue links, and release decision

## Human-only publication

After every automated and manual gate passes:

1. Sign in to the Factorio Mod Portal in a browser.
2. Confirm the Portal name `space-platform-blueprint-helper` is correct and available. Name reservation and creation are human-only and have not been performed.
3. Enter the metadata above and upload only `dist/space-platform-blueprint-helper_0.1.1.zip`.
4. Verify the Portal displays version `0.1.1`, Factorio `2.1`, both dependencies, the thumbnail, changelog, license, source link, and long description correctly.
5. Install the published artifact through Factorio and repeat a short first-paste smoke test.
6. Record the Portal URL, publication timestamp, uploaded SHA-256, and verifier.

Only after the Portal artifact is verified, a human may create and push an annotated `v0.1.1` tag at the exact tested release commit and create a GitHub release for that tag with the ZIP, checksum, and matching release notes. None of those actions are automated or performed by this checklist.
