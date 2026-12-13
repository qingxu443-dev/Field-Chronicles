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

P1.0 introduces strict JSON loading and validation only. It does **not** execute a generator yet.

- Loader: `tools/art_generation/core/artgen_config_loader.gd`
- Initial profile: `tools/art_generation/profiles/cozy_farm.json`
- Example recipe: `tools/art_generation/recipes/terrain_preview_default.json`
- Validation tests: `tests/test_artgen_config.gd`

Run configuration validation:

```sh
godot --headless --path . -s tests/test_artgen_config.gd
```

The loader rejects missing/unknown fields, invalid IDs and versions, invalid HEX colors, out-of-range visual values, unsupported schema versions, missing fixed seeds, duplicate output names, and output paths outside `res://artgen_preview/`.

The example recipe uses the planned `terrain_atlas` generator ID as a configuration contract. No terrain generator is registered or invoked by P1.0. Do not treat the recipe as an executable generation command.

## Safety and compatibility

- P1 preview recipes may target only `res://artgen_preview/`; they cannot target the production `res://art/` directory.
- Output entries are safe lowercase PNG filenames, not arbitrary paths.
- No recipe may provide an arbitrary script path or executable expression.
- P1 does not replace the P0 generator, alter gameplay systems, or modify runtime texture paths.
- Do not commit licensed source packs or derived files when their license forbids redistribution.
- A successful headless test is not visual acceptance, GUI acceptance, or Android device acceptance.

## P1.1–P1.4: executable preview pipeline

- `core/visual_profile.gd`: typed accessors for tile size, palette, season overrides and texture values.
- `core/generator_registry.gd`: explicit allowlist. Only `terrain_atlas` `1.0.0` is registered; recipe-provided script paths are never executed.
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

## Remaining stages

1. P1.5: broader generators, manifest promotion, and explicit human approval before replacing runtime textures.
2. Windows/Linux CI regression for generated preview hashes.
