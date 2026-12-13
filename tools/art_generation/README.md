# ARTGEN — Procedural Art Pipeline

ARTGEN is the game's developer-side art generation and validation toolchain. It is not a player-facing editor and does not change gameplay systems.

## P0: Current baseline

- `tools/gen_assets.gd`: deterministic procedural fallback art generation.
- `tools/pack_assets.gd`: combines locally installed licensed packs. Source packs are not committed.
- `tools/art_generation/artgen_baseline.tscn`: visual inspection board.
- `tests/test_art_assets.gd`: current art output regression suite.
- World tile size: 32 px; large object atlas cell: 64 px.
- Runtime texture paths under `res://art/` remain the existing compatibility contract.

Run the current generation/import pipeline:

- Windows: `pwsh -File tools/bootstrap.ps1`
- Linux/macOS: `bash tools/bootstrap.sh`

Run the visual baseline scene:

```sh
godot --path . res://tools/art_generation/artgen_baseline.tscn
```

The baseline scene displays whichever output the local bootstrap selected: `tools/pack_assets.gd` when local `assets/packs/` exists, otherwise `tools/gen_assets.gd`. Licensed source packs are excluded from Git, so appearance depends on the local installation.

## P1.0: Profile and Recipe configuration

P1.0 introduced strict JSON loading and validation only; execution arrived in P1.1–P1.4 below.

- Loader: `tools/art_generation/core/artgen_config_loader.gd`
- Initial profile: `tools/art_generation/profiles/cozy_farm.json`
- Example recipe: `tools/art_generation/recipes/terrain_preview_default.json`
- Validation tests: `tests/test_artgen_config.gd`

Run configuration validation:

```sh
godot --headless --path . -s tests/test_artgen_config.gd
```

The loader rejects missing/unknown fields, invalid IDs and versions, invalid HEX colors, out-of-range visual values, unsupported schema versions, missing fixed seeds, duplicate output names, and output paths outside `res://artgen_preview/`.

The example recipe uses the `terrain_atlas` generator ID; it became executable in P1.1–P1.4.

## Safety and compatibility

- P1 preview recipes may target only `res://artgen_preview/`; they cannot target the production `res://art/` directory.
- Output entries are safe lowercase PNG filenames, not arbitrary paths.
- No recipe may provide an arbitrary script path or executable expression.
- P1 does not replace the P0 generator, alter gameplay systems, or modify runtime texture paths.
- Do not commit licensed source packs or derived files when their license forbids redistribution.
- A successful headless test is not visual acceptance, GUI acceptance, or Android device acceptance.

## P1.1–P1.4: executable preview pipeline

- `core/visual_profile.gd`: typed accessors for tile size, palette, season overrides and texture values.
- `core/generator_registry.gd`: explicit allowlist. `terrain_atlas` `1.0.0` and `crop_atlas` `1.0.0` are registered; recipe-provided script paths are never executed.
- `generators/terrain_atlas_generator.gd`: deterministic 8×4 seasonal terrain atlas preview at 32 px tiles.
- `core/artgen_executor.gd`: validates recipe/profile cross-reference, resolves the generator, generates with the fixed seed, writes atomically under `res://artgen_preview/`, validates PNG signature/dimensions/size, and writes `generation_report.json`.
- `tools/artgen_run.gd`: CLI entry point.

Run a preview generation:

```sh
godot --headless --path . -s tools/artgen_run.gd -- res://tools/art_generation/recipes/terrain_preview_default.json
```

Run pipeline tests:

```sh
godot --headless --path . -s tests/test_artgen_pipeline.gd
```

`artgen_preview/` is git-ignored. The executor never writes `res://art/`; a successful preview is not a production art replacement or visual acceptance.

## P1.5: atlas manifest, crop preview and review board

Implemented in this stage, still preview-only:

- `core/atlas_manifest.gd`: validates an atlas manifest (cell size, rows/columns, one frame per cell, unique frame ids, no near-empty frames, input hashes).
- `generators/crop_atlas_generator.gd`: reads `data/crops.json` and generates all 12 crops × 5 stages at 32 px (`crop_<id>:<stage>` frame ids). The input file SHA-256 is recorded in the manifest.
- `recipes/crops_preview_default.json`: fixed seed `20261214`, output `res://artgen_preview/crops/crops_preview.png`.
- `artgen_baseline.tscn`: restored P0 visual baseline board (command above now works).
- `artgen_review.tscn`: side-by-side review board — current `art/crops.png` left, ARTGEN preview right, with grid and frame count. Read-only.

Run crop preview and review:

```sh
godot --headless --path . -s tools/artgen_run.gd -- res://tools/art_generation/recipes/crops_preview_default.json
godot --path . res://tools/art_generation/artgen_review.tscn
```

The executor also writes `atlas_manifest.json` beside the preview and embeds its path, SHA-256 and frame count in `generation_report.json`. Crop tests:

```sh
godot --headless --path . -s tests/test_artgen_crops.gd
```

## Remaining stages

1. Promotion: explicit human approval, atomic replacement of `art/`, backup/rollback, and `data/art_manifest.json` provenance. Not implemented.
2. More generators (buildings and missing item icons) after the crop pipeline is visually accepted.
3. Windows/Linux CI regression for generated preview hashes and a guard that `art/` is unchanged.
