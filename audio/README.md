# audio/ 占位音频说明

这些音频由 `tools/gen_audio_placeholders.py` 用正弦与滤波噪声合成，是**原创占位素材**（项目自有，按 CC0 方式使用），
用于在正式素材包（Cozy Farm UI Sounds LITE、Cozy Sound Sampler、Kenney 系列等）完成逐文件核验前，
让 AudioManager、五条总线、场景音景与设置界面可以真实运行与验收。

- 循环素材按整数周期合成，首尾相位连续，可直接循环。
- 正式素材接入时：把文件放进 `assets/audio/imported/<pack>/`，在 `data/audio_manifest.json` 中把同 ID 的 `path` 换成正式路径，
  并补齐 `source_pack / license_status / license_evidence / attribution`；不需要改动 GDScript。
- 未登记的音频 ID 不会被播放，只输出一次可定位警告。
