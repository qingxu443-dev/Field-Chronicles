# ARTGEN — Procedural Art Pipeline

ARTGEN is the developer-side art generation and validation toolchain for Field Chronicles. It is not a player-facing editor and does not change gameplay systems.

## P0: Existing production asset pipeline

- `tools/gen_assets.gd`: deterministic procedural fallback art generation.
- `tools/pack_assets.gd`: combines locally installed licensed packs. Source packs are not committed.
- `tools/art_generation/artgen_baseline.tscn`: visual inspection board for the current production output.
- `tests/test_art_assets.tscn`: current production-art regression suite.
- World tile size: 32 px; large object atlas cell: 64 px.
- Runtime texture paths under `res://art/` remain the existing compatibility contract.

Run the existing generation/import pipeline:

- Windows: `pwsh -File tools/bootstrap.ps1`
- Linux/macOS: `bash tools/bootstrap.sh`

Run the production visual baseline:

```sh
godot --path . res://tools/art_generation/artgen_baseline.tscn
```

The baseline displays whichever output the local bootstrap selected: `tools/pack_assets.gd` when local `assets/packs/` exists, otherwise `tools/gen_assets.gd`. Licensed source packs are excluded from Git, so appearance depends on the local installation.

## P1.0: Strict Profile and Recipe configuration

P1.0 adds strict JSON loading and validation.

- Loader: `tools/art_generation/core/artgen_config_loader.gd`
- Initial profile: `tools/art_generation/profiles/cozy_farm.json`
- Example recipe: `tools/art_generation/recipes/terrain_preview_default.json`
- Configuration tests: `tests/test_artgen_config.gd`

Run configuration validation:

```sh
godot --headless --path . -s tests/test_artgen_config.gd
```

The loader rejects unknown/missing fields, invalid IDs and versions, invalid HEX colors, out-of-range visual values, unsupported schema versions, missing fixed seeds, duplicate output names, and output paths outside `res://artgen_preview/`.

## P1.1: Executable recipe runner (first vertical slice)

P1.1 connects the validated configuration to an actual allowlisted generator.

- Runner: `tools/art_generation/artgen_runner.gd`
- Generator registry allowlist: `terrain_atlas`, `building_sprite`.
- Generator: `tools/art_generation/generators/terrain_atlas_generator.gd`
- Recipe: `tools/art_generation/recipes/terrain_preview_default.json`
- Profile: `tools/art_generation/profiles/cozy_farm.json`
- Tests: `tests/test_artgen_runner.gd`

Generate the four seasonal terrain atlases into the isolated preview folder:

```sh
godot --headless --path . -s tools/art_generation/artgen_runner.gd
```

Or select another validated recipe:

```sh
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/terrain_preview_default.json
```

Run both P1 test suites:

```sh
godot --headless --path . -s tests/test_artgen_config.gd
godot --headless --path . -s tests/test_artgen_runner.gd
```

The first executable generator produces four 8×4 atlases (256×128 px each), applies the profile palette and seasonal grass overrides, uses a fixed recipe seed, and writes `artgen_manifest.json` with output dimensions and MD5 checksums. Repeating the same recipe/profile/seed must produce identical hashes.

Open the read-only seasonal preview board after generation:

```sh
godot --path . res://tools/art_generation/artgen_preview_board.tscn
```

The board displays the generated preview atlases at nearest-neighbor scaling. It never writes to or replaces production assets.

### Preview safety

- P1 output is restricted to `res://artgen_preview/`; the generator refuses other output roots.
- P1 does not write to `res://art/`, replace runtime textures, or modify gameplay data.
- The runner uses an explicit generator allowlist. A recipe cannot supply a script path or executable expression.
- The preview generator is a first functional vertical slice, not a claim that every terrain tile is final-quality artwork.
- Do not copy preview output into production assets until visual review and atlas compatibility checks are complete.

## P1.2: Building sprite previews (first building vertical slice)\n\nP1.2 adds a second allowlisted generator for transparent, single-object building concept sprites.\n\n- Generator: `tools/art_generation/generators/building_sprite_generator.gd`\n- Recipes: `greenhouse_preview.json`, `cellar_hatch_preview.json`, `porch_preview.json` under `tools/art_generation/recipes/`\n- Supported types: `greenhouse`, `cellar_hatch`, `porch`\n- Output: 128×96 RGBA PNGs under `res://artgen_preview/buildings/`, each with a manifest and checksum.\n\nRun each recipe explicitly:\n\n```sh\ngodot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/greenhouse_preview.json\ngodot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/cellar_hatch_preview.json\ngodot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/porch_preview.json\n```\n\nThese are intentionally isolated concept previews. They do not yet conform to a verified production building atlas, collision footprint, anchor, animation, or runtime scene contract, and must not replace `art/` assets.\n\n## P1.3: Typed Profile access and schema policy

P1.3 adds `tools/art_generation/core/artgen_profile.gd` as the shared typed access layer for validated Profile data.

- Central getters for profile identity, tile sizes, palette colors, seasonal palette overrides, and style settings.
- Both `terrain_atlas` and `building_sprite` now read shared profile values through this model.
- Generator manifests record the Profile schema version and normalized style data.
- Recipe execution verifies that the recipe's `profile_id` matches the Profile actually loaded by the runner.
- Schema policy: v1 is supported; unknown future versions are rejected. There is no silent automatic migration. A future schema requires an explicit migration function and fixture tests.

Run the configuration and generator suites:

```sh
godot --headless --path . -s tests/test_artgen_config.gd
godot --headless --path . -s tests/test_artgen_runner.gd
```

## P1.4: Registry, output validation and run reports

P1.4 formalizes the generator execution contract.

- Registry: `tools/art_generation/core/artgen_generator_registry.gd` is the only generator allowlist and dispatch point. Each entry declares its ID, version, script and description.
- Shared validator: `tools/art_generation/core/artgen_output_validator.gd` verifies output paths, recipe-declared filenames, file existence, PNG readability, dimensions and MD5 checksums before the runner returns success.
- Machine report: `tools/art_generation/core/artgen_run_report.gd` writes `res://artgen_preview/reports/<recipe_id>_report.json`, including status, recipe/generator/profile versions, seed, duration, errors and output metadata.
- Runner: `artgen_runner.gd` delegates to the registry, validates outputs and writes the report. Unknown generator IDs and mismatched generator versions are rejected.

Every successful run now requires all declared outputs to pass the shared validator. Failed generation attempts also write a report when the recipe and profile were loaded successfully.

## P1.5: Interactive visual comparison and review

P1.5 upgrades `artgen_preview_board.tscn` from a static preview into a read-only comparison and human-review tool.

- Displays the selected season's generated atlas beside the matching current production atlas:
  - Generated: `res://artgen_preview/terrain/terrain_<season>.png`
  - Production: `res://art/terrain_<season>.png`
- Season switching covers spring, summer, autumn and winter.
- Pixel inspector selects one 32×32 atlas cell by column (0–7) and row (0–3), then magnifies the same cell from both sources using nearest-neighbor filtering.
- Per-season review state can be set to `未审查`, `通过` or `需要返工`.
- Review state is stored locally in `user://artgen_review.json`; it is not committed to the repository and does not alter game assets.
- Building concept previews remain visible below the terrain comparison.
- Layout uses vertically stacked comparison panels so the board remains usable on narrow Android screens.

Run the generator first, then open the board:

```sh
godot --headless --path . -s tools/art_generation/artgen_runner.gd
godot --path . res://tools/art_generation/artgen_preview_board.tscn
```

The board does not certify art quality. Reviewers should inspect the whole atlas for palette, repetition and seams, then inspect individual tiles at native pixel scale. The production atlas is loaded read-only. Generated outputs remain under `res://artgen_preview/`.

## P1.6: Crop growth atlas preview (first crop vertical slice)

P1.6 adds an isolated crop-atlas generator that follows the current runtime atlas geometry:

- Generator: `tools/art_generation/generators/crop_atlas_generator.gd`
- Recipe: `tools/art_generation/recipes/crop_preview_default.json`
- Output: `res://artgen_preview/crops/crops_preview.png`
- Geometry: 8 columns × 6 rows, each cell 32×32 px (256×192 total).
- Column order is explicit and stable: wheat, corn, potato, carrot, tomato, strawberry, pumpkin, lettuce.
- Row 0 represents sowing/empty soil; later rows progressively depict crop growth.
- Seed, profile and recipe are recorded in the manifest; identical inputs must produce identical MD5.
- Output is dispatched through the central generator registry and checked by the shared output validator.
- CI executes the crop recipe and the runner test suite checks dimensions, readability, deterministic output and production-path isolation.

Run the crop preview:

```sh
godot --headless --path . -s tools/art_generation/artgen_runner.gd -- --recipe res://tools/art_generation/recipes/crop_preview_default.json
```

Important: this is a procedural shape-and-color prototype, not a finished art replacement. It has not been approved for production use and does not write to `res://art/crops.png`. The crop atlas is compatible in geometry and column order, but visual stage semantics still require human review against the current crop renderer and crop data.

## Existing limitations and next stages

1. P1.7: water-facility sprite generator, based on `docs/art/ARTGEN_WATER_FACILITY_CONTRACT.md`; furniture and UI generators remain gated on their own runtime asset-contract inspections.
2. P1.7: Windows/Linux CI plus a documented manual visual acceptance process.
3. P2: optional external AI image generation adapter. External model output must be treated as an untrusted source image, validated and normalized before entering the game's asset pipeline.


## Acceptance boundaries

- Headless generation success proves that the recipe ran and files were written; it does not prove visual quality.
- Automated tests can verify dimensions, file readability, deterministic output, and safe paths.
- Visual acceptance requires inspecting the generated atlas at native pixel scale and in the game's normal camera zoom.
- Android acceptance requires running the integrated game on an Android device.
- Licensed source packs must not be committed or redistributed when their license forbids it.
