#!/usr/bin/env python3
"""生成《沃野纪事》内部占位音频（原创合成，CC0 归项目所有）。
用途：在正式素材包（Cozy Farm / Kenney 等）核验前，让音频系统、总线、场景音景与设置可用。
所有循环素材按整数周期合成，首尾相接无明显接缝；正式素材接入后按 manifest 替换即可。
"""
import json, math, os, random, wave, struct

SR = 22050
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "audio")

def write_wav(rel, samples):
    path = os.path.join(OUT, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        frames = bytearray()
        for s in samples:
            v = max(-1.0, min(1.0, s))
            frames += struct.pack("<h", int(v * 32000))
        w.writeframes(bytes(frames))
    return path

def env(i, n, attack=0.01, release=0.08):
    a = int(SR * attack); r = int(SR * release)
    if i < a: return i / max(1, a)
    if i > n - r: return max(0.0, (n - i) / max(1, r))
    return 1.0

def tone(dur, freqs, amp=0.28, detune=0.0, vibrato=0.0):
    n = int(SR * dur); out = []
    for i in range(n):
        t = i / SR
        v = 0.0
        for f in freqs:
            ff = f + detune * math.sin(2 * math.pi * 0.3 * t)
            v += math.sin(2 * math.pi * ff * t + (i % 97) * 0.0001)
        v /= len(freqs)
        v *= amp * env(i, n)
        if vibrato: v *= (1.0 + vibrato * math.sin(2 * math.pi * 4.5 * t))
        out.append(v)
    return out

def seq(parts):
    out = []
    for p in parts: out.extend(p)
    return out

def loop_music(dur, chords, beat=2.0, amp=0.16):
    """按整数周期选频，循环点无相位跳变。"""
    n = int(SR * dur); out = [0.0] * n
    per = len(chords)
    seg = dur / per
    for ci, chord in enumerate(chords):
        start = int(ci * seg * SR); ln = int(seg * SR)
        for f in chord:
            # 频率量化到整段内的整数周期，保证接缝连续
            q = max(1.0, round(f * seg) / seg)
            for i in range(ln):
                ph = 2 * math.pi * q * (i / SR)
                out[start + i] += math.sin(ph) * amp
    # 极轻的呼吸感
    for i in range(n):
        out[i] *= 1.0 + 0.05 * math.sin(2 * math.pi * i / n)
    return out

def loop_ambience(dur, freqs, amp=0.05):
    n = int(SR * dur); out = [0.0] * n
    for f in freqs:
        q = max(1.0, round(f * dur) / dur)
        for i in range(n):
            out[i] += math.sin(2 * math.pi * q * i / SR) * amp
    for i in range(n):
        out[i] *= 0.6 + 0.4 * math.sin(2 * math.pi * 3 * i / n) ** 2
    return out

def noise_hit(dur, amp=0.5, lowpass=0.25):
    n = int(SR * dur); out = []; last = 0.0
    random.seed(7)
    for i in range(n):
        last = last * (1 - lowpass) + random.uniform(-1, 1) * lowpass
        out.append(last * amp * env(i, n, 0.004, 0.12))
    return out

def main():
    files = {}
    files["music/menu.wav"] = loop_music(12.0, [[196.0, 246.94, 293.66], [174.61, 220.0, 261.63], [196.0, 246.94, 293.66], [220.0, 261.63, 329.63]])
    files["music/farm.wav"] = loop_music(16.0, [[261.63, 329.63, 392.0], [293.66, 349.23, 440.0], [246.94, 293.66, 369.99], [261.63, 329.63, 392.0]])
    files["music/interior.wav"] = loop_music(12.0, [[174.61, 220.0, 261.63], [196.0, 246.94, 293.66], [164.81, 196.0, 246.94], [174.61, 220.0, 261.63]], amp=0.12)
    files["ambience/farm_day.wav"] = loop_ambience(12.0, [220.0, 330.0, 440.0, 660.0], 0.035)
    files["ambience/farm_night.wav"] = loop_ambience(12.0, [110.0, 165.0, 220.0], 0.03)
    files["ambience/interior.wav"] = loop_ambience(10.0, [130.81, 196.0, 261.63], 0.025)
    files["ambience/rain.wav"] = noise_hit(10.0, 0.22, 0.08)

    files["ui/open.wav"] = tone(0.16, [523.25, 659.25], 0.3)
    files["ui/close.wav"] = tone(0.14, [392.0, 329.63], 0.26)
    files["ui/click.wav"] = tone(0.05, [880.0], 0.22)
    files["ui/confirm.wav"] = seq([tone(0.08, [659.25], 0.26), tone(0.12, [987.77], 0.24)])
    files["ui/error.wav"] = seq([tone(0.10, [220.0], 0.24), tone(0.14, [185.0], 0.22)])
    files["ui/reward.wav"] = seq([tone(0.08, [659.25], 0.24), tone(0.08, [783.99], 0.24), tone(0.16, [1046.5], 0.22)])
    files["ui/page.wav"] = tone(0.07, [740.0], 0.18)

    files["sfx/farming/hoe.wav"] = noise_hit(0.16, 0.6, 0.35)
    files["sfx/farming/plant.wav"] = noise_hit(0.12, 0.35, 0.6)
    files["sfx/farming/water.wav"] = noise_hit(0.45, 0.30, 0.12)
    files["sfx/farming/harvest.wav"] = seq([noise_hit(0.08, 0.35, 0.5), tone(0.10, [784.0], 0.18)])
    files["sfx/world/door_open.wav"] = seq([tone(0.12, [196.0], 0.22), noise_hit(0.12, 0.2, 0.2)])
    files["sfx/world/door_close.wav"] = seq([tone(0.10, [164.81], 0.22), noise_hit(0.08, 0.25, 0.3)])
    files["sfx/world/footstep_grass.wav"] = noise_hit(0.09, 0.3, 0.45)
    files["sfx/items/pickup.wav"] = seq([tone(0.06, [1046.5], 0.2), noise_hit(0.05, 0.15, 0.5)])
    files["sfx/interior/storage_open.wav"] = noise_hit(0.22, 0.35, 0.18)
    files["sfx/interior/storage_close.wav"] = noise_hit(0.16, 0.3, 0.28)
    files["sfx/interior/book_open.wav"] = noise_hit(0.18, 0.25, 0.2)
    files["sfx/interior/page.wav"] = noise_hit(0.07, 0.22, 0.4)
    files["sfx/interior/book_close.wav"] = seq([noise_hit(0.12, 0.3, 0.25), tone(0.08, [196.0], 0.18)])
    files["sfx/kitchen/cook.wav"] = noise_hit(0.35, 0.3, 0.1)
    files["sfx/animal/pet.wav"] = seq([tone(0.08, [523.25], 0.18), tone(0.10, [659.25], 0.16)])

    written = []
    for rel, samples in files.items():
        written.append((rel, write_wav(rel, samples)))

    entries = [
        {"id": "music.menu", "path": "res://audio/music/menu.wav", "type": "music", "bus": "Music", "loop": True, "base_volume_db": -10.0, "category": "music", "notes": "主菜单循环（占位合成）"},
        {"id": "music.farm", "path": "res://audio/music/farm.wav", "type": "music", "bus": "Music", "loop": True, "base_volume_db": -10.0, "category": "music", "notes": "农场主场景循环（占位合成）"},
        {"id": "music.interior", "path": "res://audio/music/interior.wav", "type": "music", "bus": "Music", "loop": True, "base_volume_db": -12.0, "category": "music", "notes": "室内循环（占位合成）"},
        {"id": "amb.farm_day", "path": "res://audio/ambience/farm_day.wav", "type": "ambience", "bus": "Ambience", "loop": True, "base_volume_db": -16.0, "category": "ambience", "notes": "白天农场底噪（占位合成）"},
        {"id": "amb.farm_night", "path": "res://audio/ambience/farm_night.wav", "type": "ambience", "bus": "Ambience", "loop": True, "base_volume_db": -18.0, "category": "ambience", "notes": "夜间农场底噪（占位合成）"},
        {"id": "amb.interior", "path": "res://audio/ambience/interior.wav", "type": "ambience", "bus": "Ambience", "loop": True, "base_volume_db": -20.0, "category": "ambience", "notes": "室内底噪（占位合成）"},
        {"id": "amb.rain", "path": "res://audio/ambience/rain.wav", "type": "ambience", "bus": "Ambience", "loop": True, "base_volume_db": -14.0, "category": "ambience", "notes": "雨声叠加层（占位合成）"},
        {"id": "ui.open", "path": "res://audio/ui/open.wav", "type": "ui", "bus": "UI", "base_volume_db": -8.0, "cooldown_seconds": 0.05, "max_instances": 1, "category": "ui"},
        {"id": "ui.close", "path": "res://audio/ui/close.wav", "type": "ui", "bus": "UI", "base_volume_db": -9.0, "cooldown_seconds": 0.05, "max_instances": 1, "category": "ui"},
        {"id": "ui.click", "path": "res://audio/ui/click.wav", "type": "ui", "bus": "UI", "base_volume_db": -10.0, "cooldown_seconds": 0.04, "max_instances": 1, "category": "ui"},
        {"id": "ui.confirm", "path": "res://audio/ui/confirm.wav", "type": "ui", "bus": "UI", "base_volume_db": -7.0, "cooldown_seconds": 0.08, "max_instances": 1, "category": "ui"},
        {"id": "ui.error", "path": "res://audio/ui/error.wav", "type": "ui", "bus": "UI", "base_volume_db": -7.0, "cooldown_seconds": 0.12, "max_instances": 1, "category": "ui"},
        {"id": "ui.reward", "path": "res://audio/ui/reward.wav", "type": "ui", "bus": "UI", "base_volume_db": -6.0, "cooldown_seconds": 0.1, "max_instances": 1, "category": "ui"},
        {"id": "ui.page", "path": "res://audio/ui/page.wav", "type": "ui", "bus": "UI", "base_volume_db": -12.0, "cooldown_seconds": 0.04, "max_instances": 1, "category": "ui"},
        {"id": "sfx.farming.hoe", "path": "res://audio/sfx/farming/hoe.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -5.0, "cooldown_seconds": 0.08, "max_instances": 2, "pitch_min": 0.96, "pitch_max": 1.04, "category": "farming"},
        {"id": "sfx.farming.plant", "path": "res://audio/sfx/farming/plant.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -6.0, "cooldown_seconds": 0.08, "max_instances": 2, "pitch_min": 0.97, "pitch_max": 1.03, "category": "farming"},
        {"id": "sfx.farming.water", "path": "res://audio/sfx/farming/water.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -8.0, "cooldown_seconds": 0.2, "max_instances": 1, "category": "farming"},
        {"id": "sfx.farming.harvest", "path": "res://audio/sfx/farming/harvest.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -5.0, "cooldown_seconds": 0.06, "max_instances": 3, "pitch_min": 0.98, "pitch_max": 1.02, "category": "farming"},
        {"id": "sfx.world.door_open", "path": "res://audio/sfx/world/door_open.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -6.0, "cooldown_seconds": 0.15, "max_instances": 1, "category": "world"},
        {"id": "sfx.world.door_close", "path": "res://audio/sfx/world/door_close.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -6.0, "cooldown_seconds": 0.15, "max_instances": 1, "category": "world"},
        {"id": "sfx.items.pickup", "path": "res://audio/sfx/items/pickup.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -9.0, "cooldown_seconds": 0.05, "max_instances": 3, "category": "items"},
        {"id": "sfx.interior.storage_open", "path": "res://audio/sfx/interior/storage_open.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -7.0, "cooldown_seconds": 0.15, "max_instances": 1, "category": "interior"},
        {"id": "sfx.interior.storage_close", "path": "res://audio/sfx/interior/storage_close.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -7.0, "cooldown_seconds": 0.15, "max_instances": 1, "category": "interior"},
        {"id": "sfx.interior.book_open", "path": "res://audio/sfx/interior/book_open.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -8.0, "cooldown_seconds": 0.15, "max_instances": 1, "category": "interior"},
        {"id": "sfx.interior.page", "path": "res://audio/sfx/interior/page.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -12.0, "cooldown_seconds": 0.04, "max_instances": 1, "category": "interior"},
        {"id": "sfx.interior.book_close", "path": "res://audio/sfx/interior/book_close.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -8.0, "cooldown_seconds": 0.15, "max_instances": 1, "category": "interior"},
        {"id": "sfx.kitchen.cook", "path": "res://audio/sfx/kitchen/cook.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -7.0, "cooldown_seconds": 0.2, "max_instances": 1, "category": "kitchen"},
        {"id": "sfx.animal.pet", "path": "res://audio/sfx/animal/pet.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -9.0, "cooldown_seconds": 0.4, "max_instances": 1, "category": "animal"},
        {"id": "sfx.world.footstep_grass", "path": "res://audio/sfx/world/footstep_grass.wav", "type": "sfx", "bus": "SFX", "base_volume_db": -14.0, "cooldown_seconds": 0.22, "max_instances": 2, "pitch_min": 0.94, "pitch_max": 1.06, "category": "world"},
    ]
    for e in entries:
        e.setdefault("loop", False)
        e.setdefault("source_pack", "generated_placeholder")
        e.setdefault("source_filename", os.path.basename(e["path"]))
        e.setdefault("license_status", "verified")
        e.setdefault("license_name", "Project-owned generated placeholder (CC0)")
        e.setdefault("license_evidence", "res://audio/README.md")
        e.setdefault("attribution", "")
        e.setdefault("loop_start", None)
        e.setdefault("loop_end", None)
        e.setdefault("pitch_min", 1.0)
        e.setdefault("pitch_max", 1.0)
        e.setdefault("max_instances", 4)
        e.setdefault("cooldown_seconds", 0.0)
        e.setdefault("priority", 50)
        e.setdefault("tags", [])
        e.setdefault("review_status", "approved")
    manifest = {
        "version": 1,
        "note": "占位合成音频由 tools/gen_audio_placeholders.py 生成，正式素材核验后按同 ID 替换 path。",
        "entries": entries,
    }
    with open(os.path.join(ROOT, "data", "audio_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")
    profiles = {
        "version": 1,
        "menu": {"music_track_id": "music.menu", "ambience_layers": [], "fade_in_seconds": 1.5, "fade_out_seconds": 1.2},
        "farm_day": {"music_track_id": "music.farm", "ambience_layers": ["amb.farm_day"], "weather_overlay": {"rain": "amb.rain"}, "fade_in_seconds": 1.5, "fade_out_seconds": 1.5},
        "farm_night": {"music_track_id": "music.farm", "ambience_layers": ["amb.farm_night"], "weather_overlay": {"rain": "amb.rain"}, "fade_in_seconds": 2.0, "fade_out_seconds": 1.5},
        "interior": {"music_track_id": "music.interior", "ambience_layers": ["amb.interior"], "fade_in_seconds": 1.2, "fade_out_seconds": 1.2},
    }
    with open(os.path.join(ROOT, "data", "audio_scene_profiles.json"), "w", encoding="utf-8") as f:
        json.dump(profiles, f, ensure_ascii=False, indent=2)
        f.write("\n")

    readme = """# audio/ 占位音频说明

这些音频由 `tools/gen_audio_placeholders.py` 用正弦与滤波噪声合成，是**原创占位素材**（项目自有，按 CC0 方式使用），
用于在正式素材包（Cozy Farm UI Sounds LITE、Cozy Sound Sampler、Kenney 系列等）完成逐文件核验前，
让 AudioManager、五条总线、场景音景与设置界面可以真实运行与验收。

- 循环素材按整数周期合成，首尾相位连续，可直接循环。
- 正式素材接入时：把文件放进 `assets/audio/imported/<pack>/`，在 `data/audio_manifest.json` 中把同 ID 的 `path` 换成正式路径，
  并补齐 `source_pack / license_status / license_evidence / attribution`；不需要改动 GDScript。
- 未登记的音频 ID 不会被播放，只输出一次可定位警告。
"""
    with open(os.path.join(OUT, "README.md"), "w", encoding="utf-8") as f:
        f.write(readme)
    print("files", len(written), "entries", len(entries))

if __name__ == "__main__":
    main()
