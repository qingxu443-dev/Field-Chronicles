# ARTGEN-P0 Visual Baseline

This is a standalone inspection board. It does not alter gameplay, replace assets, or declare any artwork final.

## Run

1. Generate/import the current local art output first:
   - Windows: `pwsh -File tools/bootstrap.ps1`
   - Linux/macOS: `bash tools/bootstrap.sh`
2. Open the project with Godot 4.7.2.
3. Run this scene directly:
   `godot --path . res://tools/art_generation/artgen_baseline.tscn`

## What it displays

- Four-season terrain samples (grass, soil, path, water).
- Soil atlas rows across four moisture levels.
- Eight mature crop varieties and the available wheat growth-stage rows.
- The four explicitly temporary water-facility placeholders.
- Current farmhouse, warehouse and shop atlas outputs.

## Important limitations

- The scene shows whichever output the local bootstrap selected: `tools/pack_assets.gd` when local `assets/packs/` exists, otherwise `tools/gen_assets.gd`.
- The two pipelines do not currently guarantee identical completeness. In particular, the fallback generator's crop atlas is 8×5 while the art test expects 8×6; the fallback generator also does not emit every atlas required by the full art test. The visual board adapts to the crop atlas row count and reports missing assets instead of silently pretending they exist.
- The local licensed source packs are excluded from Git, so the board's appearance depends on which packs the developer has locally installed.
- No visual or Android acceptance is implied by successfully opening this scene.

## Review checklist

Record a screenshot at the normal game zoom and inspect: silhouette readability, material differentiation, palette cohesion, repeated patterns, tile seams, crop-stage progression, facility proportions, building scale and contrast against the world. Compare fallback-generated output and pack-generated output separately when both environments are available.
