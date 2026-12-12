# audio/ 音频资源说明

## 目录

- `imported/<pack>/`：正式素材，按事件用途从用户提供的 9 个资源包中挑选导入，逐文件映射见 `THIRD_PARTY_AUDIO.md`。
- `../data/audio_manifest.json`：唯一事件清单（ID、路径、总线、音量、循环、并发、冷却、授权）。
- `../data/audio_scene_profiles.json`：场景音景（菜单 / 白天 / 夜晚 / 冬季 / 室内）。

## 授权

- Kenney（RPG / Impact / Interface / UI）：CC0 1.0。
- Cozy Farm UI Sounds LITE：CC0 1.0（源录音 VCSL / Kenney / Freesound 均为 CC0）。
- SpritePilot Sound Effects、SFXMint ui-soft 免费部分：CC0 1.0。
- Cozy Sound Sampler (Free)：自定义授权，允许游戏内嵌（含商业），禁止把素材本身作为素材包再分发；本项目仅作游戏内嵌使用。

## 替换与回退

- 替换素材：把文件放入 `imported/<pack>/`，在同 ID 的 manifest 条目里改 `path`、`source_pack`、`license_status`、`license_evidence`。
- 离线自测无正式素材时，可运行 `python3 tools/gen_audio_placeholders.py` 生成占位音频；占位文件不进入发布构建，也不应写回 manifest。
