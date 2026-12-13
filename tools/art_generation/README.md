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

## Planned next stages

1. P1.1: VisualProfile model and shared typed accessors.
2. P1.2: GeneratorRegistry with an explicit allowlist of generator IDs.
3. P1.3: AssetManifest, GenerationReport, and output validator.
4. P1.4: migrate only terrain generation as a sample, keeping the old bootstrap contract.
5. P1.5: deterministic regeneration and Windows/Linux CI regression.
