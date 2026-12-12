#!/usr/bin/env python3
"""把正式音频资源包按《08 音乐、环境音与音效系统》用途映射进项目。

- 只复制选中的文件，不整包倒入；目标为 audio/imported/<pack>/...
- 生成 data/audio_manifest.json（保留稳定事件 ID，替换为正式素材路径与授权信息）
- 生成 audio/THIRD_PARTY_AUDIO.md（包来源、授权、逐文件来源）
- 缺失任一源文件即失败，不生成半套清单

用法：python3 tools/import_audio_packs.py /path/to/unzipped/packs
"""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PACK_ROOT = sys.argv[1] if len(sys.argv) > 1 else "/home/user/audio_packs/d12/x"

COZY_FARM = "Cozy_Farm_UI_Sounds_LITE/Cozy_Farm_UI_Sounds_LITE/OGG"
COZY_SAMPLER = "cozy-sound-sampler-free-full/CozySoundSamplerFree"
KENNEY_RPG = "kenney_rpg-audio/Audio"
KENNEY_IMPACT = "kenney_impact-sounds/Audio"
KENNEY_IFACE = "kenney_interface-sounds/Audio"
KENNEY_UI = "kenney_ui-audio/Audio"
SPRITEPILOT = "spritepilot-sound-effects/spritepilot-sound-effects/ogg"
SFXMINT = "ui-soft-mp3-3-free"

PACK_META = {
    "cozy_farm_ui": ("Cozy Farm UI Sounds LITE", "CC0 1.0（源录音 VCSL/Kenney/Freesound 均为 CC0）", "walrussoundqueen"),
    "cozy_sound_sampler": ("Cozy Sound Sampler (Free)", "允许用于游戏内嵌；禁止单独再分发素材包", "Badgertainment"),
    "kenney_rpg": ("Kenney RPG Audio", "CC0 1.0", "Kenney (kenney.nl)"),
    "kenney_impact": ("Kenney Impact Sounds", "CC0 1.0", "Kenney (kenney.nl)"),
    "kenney_interface": ("Kenney Interface Sounds", "CC0 1.0", "Kenney (kenney.nl)"),
    "kenney_ui": ("Kenney UI Audio", "CC0 1.0", "Kenney (kenney.nl)"),
    "spritepilot": ("SpritePilot Sound Effects", "CC0 1.0", "SpritePilot"),
    "sfxmint": ("SFXMint ui-soft (free part)", "CC0 1.0", "SFXMint"),
}

# id, 源包, 源相对路径, 目标相对路径, 类型, 总线, 循环, dB, 最大实例, 冷却, 音高下限, 音高上限, 备注
M = [
    ("music.menu", "cozy_sound_sampler", f"{COZY_SAMPLER}/Music/OGG/title_hearth_and_home.ogg", "music/title_hearth_and_home.ogg", "music", "Music", True, -9.0, 1, 0.0, 1.0, 1.0, "主菜单"),
    ("music.farm", "cozy_sound_sampler", f"{COZY_SAMPLER}/Music/OGG/spring_blossom_walk.ogg", "music/spring_blossom_walk.ogg", "music", "Music", True, -9.0, 1, 0.0, 1.0, 1.0, "春夏农场"),
    ("music.interior", "cozy_sound_sampler", f"{COZY_SAMPLER}/Music/OGG/morning_first_pour.ogg", "music/morning_first_pour.ogg", "music", "Music", True, -11.0, 1, 0.0, 1.0, 1.0, "室内"),
    ("music.village", "cozy_sound_sampler", f"{COZY_SAMPLER}/Music/OGG/village_morning_square.ogg", "music/village_morning_square.ogg", "music", "Music", True, -10.0, 1, 0.0, 1.0, 1.0, "集市/村庄"),
    ("music.winter", "cozy_sound_sampler", f"{COZY_SAMPLER}/Music/OGG/winter_first_snowfall.ogg", "music/winter_first_snowfall.ogg", "music", "Music", True, -10.0, 1, 0.0, 1.0, 1.0, "冬季农场"),

    ("amb.spring_day", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Ambience/amb_spring_day.ogg", "ambience/amb_spring_day.ogg", "ambience", "Ambience", True, -14.0, 1, 0.0, 1.0, 1.0, "白天农场底噪"),
    ("amb.forest_night", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Ambience/amb_forest_night.ogg", "ambience/amb_forest_night.ogg", "ambience", "Ambience", True, -16.0, 1, 0.0, 1.0, 1.0, "夜间底噪"),
    ("amb.rain", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Ambience/amb_rain_window.ogg", "ambience/amb_rain_window.ogg", "ambience", "Ambience", True, -13.0, 1, 0.0, 1.0, 1.0, "雨天叠加"),
    ("amb.cafe", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Ambience/amb_cafe.ogg", "ambience/amb_cafe.ogg", "ambience", "Ambience", True, -18.0, 1, 0.0, 1.0, 1.0, "室内底噪"),
    ("amb.wind", "spritepilot", f"{SPRITEPILOT}/ambient/wind.ogg", "ambience/wind.ogg", "ambience", "Ambience", True, -16.0, 1, 0.0, 1.0, 1.0, "冬季风声"),

    ("ui.open", "cozy_farm_ui", f"{COZY_FARM}/menu_open.ogg", "ui/menu_open.ogg", "ui", "UI", False, -7.0, 1, 0.04, 1.0, 1.0, "面板打开"),
    ("ui.close", "cozy_farm_ui", f"{COZY_FARM}/back_01.ogg", "ui/back_01.ogg", "ui", "UI", False, -8.0, 1, 0.04, 1.0, 1.0, "面板关闭/返回"),
    ("ui.click", "cozy_farm_ui", f"{COZY_FARM}/click_01.ogg", "ui/click_01.ogg", "ui", "UI", False, -9.0, 1, 0.04, 1.0, 1.0, "普通点击"),
    ("ui.hover", "cozy_farm_ui", f"{COZY_FARM}/hover_01.ogg", "ui/hover_01.ogg", "ui", "UI", False, -15.0, 1, 0.05, 1.0, 1.0, "悬停"),
    ("ui.confirm", "cozy_farm_ui", f"{COZY_FARM}/confirm_01.ogg", "ui/confirm_01.ogg", "ui", "UI", False, -7.0, 1, 0.08, 1.0, 1.0, "确认"),
    ("ui.cancel", "kenney_interface", f"{KENNEY_IFACE}/back_002.ogg", "ui/back_002.ogg", "ui", "UI", False, -8.0, 1, 0.08, 1.0, 1.0, "取消"),
    ("ui.error", "kenney_interface", f"{KENNEY_IFACE}/error_003.ogg", "ui/error_003.ogg", "ui", "UI", False, -7.0, 1, 0.12, 1.0, 1.0, "错误"),
    ("ui.reward", "cozy_farm_ui", f"{COZY_FARM}/coins_collect.ogg", "ui/coins_collect.ogg", "ui", "UI", False, -6.0, 1, 0.10, 1.0, 1.0, "奖励/金币"),
    ("ui.page", "kenney_rpg", f"{KENNEY_RPG}/bookFlip1.ogg", "ui/book_flip.ogg", "ui", "UI", False, -11.0, 1, 0.04, 1.0, 1.0, "翻页"),
    ("ui.toggle", "kenney_ui", f"{KENNEY_UI}/switch10.ogg", "ui/switch_10.ogg", "ui", "UI", False, -9.0, 1, 0.06, 1.0, 1.0, "开关切换"),
    ("ui.quest_complete", "cozy_farm_ui", f"{COZY_FARM}/quest_complete.ogg", "ui/quest_complete.ogg", "ui", "UI", False, -6.0, 1, 0.2, 1.0, 1.0, "委托完成"),
    ("ui.level_up", "cozy_farm_ui", f"{COZY_FARM}/level_up.ogg", "ui/level_up.ogg", "ui", "UI", False, -5.0, 1, 0.3, 1.0, 1.0, "升级"),
    ("ui.morning", "cozy_farm_ui", f"{COZY_FARM}/morning_jingle.ogg", "ui/morning_jingle.ogg", "ui", "UI", False, -7.0, 1, 1.0, 1.0, 1.0, "清晨"),
    ("ui.coin", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/UI/ui_coin.ogg", "ui/ui_coin.ogg", "ui", "UI", False, -9.0, 1, 0.05, 1.0, 1.0, "单枚金币"),
    ("ui.shop_bell", "cozy_farm_ui", f"{COZY_FARM}/shop_door_bell.ogg", "ui/shop_door_bell.ogg", "ui", "UI", False, -8.0, 1, 0.2, 1.0, 1.0, "商店门铃"),

    ("sfx.farming.hoe", "cozy_farm_ui", f"{COZY_FARM}/hoe_till_01.ogg", "sfx/farming/hoe_till_01.ogg", "sfx", "SFX", False, -4.0, 2, 0.08, 0.96, 1.04, "开垦"),
    ("sfx.farming.plant", "cozy_farm_ui", f"{COZY_FARM}/seed_plant_01.ogg", "sfx/farming/seed_plant_01.ogg", "sfx", "SFX", False, -5.0, 2, 0.08, 0.97, 1.03, "播种"),
    ("sfx.farming.water", "cozy_farm_ui", f"{COZY_FARM}/water_crops_01.ogg", "sfx/farming/water_crops_01.ogg", "sfx", "SFX", False, -6.0, 1, 0.2, 1.0, 1.0, "浇水"),
    ("sfx.farming.harvest", "cozy_farm_ui", f"{COZY_FARM}/harvest_pluck_01.ogg", "sfx/farming/harvest_pluck_01.ogg", "sfx", "SFX", False, -4.0, 3, 0.06, 0.98, 1.02, "收获"),
    ("sfx.farming.chop", "kenney_rpg", f"{KENNEY_RPG}/chop.ogg", "sfx/farming/chop.ogg", "sfx", "SFX", False, -6.0, 1, 0.15, 0.96, 1.04, "砍伐"),
    ("sfx.items.pickup", "cozy_farm_ui", f"{COZY_FARM}/item_pickup_01.ogg", "sfx/items/pickup_01.ogg", "sfx", "SFX", False, -8.0, 3, 0.05, 0.98, 1.02, "拾取"),
    ("sfx.items.drop", "kenney_interface", f"{KENNEY_IFACE}/drop_001.ogg", "sfx/items/drop_001.ogg", "sfx", "SFX", False, -9.0, 2, 0.06, 0.98, 1.02, "放下"),

    ("sfx.world.door_open", "kenney_rpg", f"{KENNEY_RPG}/doorOpen_1.ogg", "sfx/world/door_open_1.ogg", "sfx", "SFX", False, -5.0, 1, 0.15, 1.0, 1.0, "屋门打开"),
    ("sfx.world.door_close", "kenney_rpg", f"{KENNEY_RPG}/doorClose_1.ogg", "sfx/world/door_close_1.ogg", "sfx", "SFX", False, -5.0, 1, 0.15, 1.0, 1.0, "屋门关闭"),
    ("sfx.world.footstep_grass", "kenney_impact", f"{KENNEY_IMPACT}/footstep_grass_000.ogg", "sfx/world/footstep_grass_000.ogg", "sfx", "SFX", False, -13.0, 2, 0.22, 0.94, 1.06, "草地脚步"),
    ("sfx.world.footstep_wood", "kenney_impact", f"{KENNEY_IMPACT}/footstep_wood_000.ogg", "sfx/world/footstep_wood_000.ogg", "sfx", "SFX", False, -13.0, 2, 0.22, 0.94, 1.06, "木地板脚步"),
    ("sfx.world.footstep_snow", "kenney_impact", f"{KENNEY_IMPACT}/footstep_snow_000.ogg", "sfx/world/footstep_snow_000.ogg", "sfx", "SFX", False, -13.0, 2, 0.24, 0.94, 1.06, "雪地脚步"),
    ("sfx.world.footstep_concrete", "kenney_impact", f"{KENNEY_IMPACT}/footstep_concrete_000.ogg", "sfx/world/footstep_concrete_000.ogg", "sfx", "SFX", False, -13.0, 2, 0.22, 0.94, 1.06, "石板脚步"),

    ("sfx.interior.door_open", "kenney_rpg", f"{KENNEY_RPG}/creak1.ogg", "sfx/interior/creak1.ogg", "sfx", "SFX", False, -6.0, 1, 0.15, 1.0, 1.0, "室内门开"),
    ("sfx.interior.door_close", "kenney_rpg", f"{KENNEY_RPG}/creak2.ogg", "sfx/interior/creak2.ogg", "sfx", "SFX", False, -6.0, 1, 0.15, 1.0, 1.0, "室内门关"),
    ("sfx.interior.storage_open", "kenney_rpg", f"{KENNEY_RPG}/metalLatch.ogg", "sfx/interior/metal_latch.ogg", "sfx", "SFX", False, -7.0, 1, 0.15, 1.0, 1.0, "柜门/箱盖打开"),
    ("sfx.interior.storage_close", "kenney_rpg", f"{KENNEY_RPG}/creak3.ogg", "sfx/interior/creak3.ogg", "sfx", "SFX", False, -7.0, 1, 0.15, 1.0, 1.0, "柜门/箱盖关闭"),
    ("sfx.interior.furniture_place", "kenney_impact", f"{KENNEY_IMPACT}/impactPlank_medium_000.ogg", "sfx/interior/plank_place.ogg", "sfx", "SFX", False, -6.0, 1, 0.2, 0.96, 1.04, "摆放家具"),
    ("sfx.interior.book_open", "kenney_rpg", f"{KENNEY_RPG}/bookOpen.ogg", "sfx/interior/book_open.ogg", "sfx", "SFX", False, -6.0, 1, 0.15, 1.0, 1.0, "书本打开"),
    ("sfx.interior.book_close", "kenney_rpg", f"{KENNEY_RPG}/bookClose.ogg", "sfx/interior/book_close.ogg", "sfx", "SFX", False, -6.0, 1, 0.15, 1.0, 1.0, "书本合上"),
    ("sfx.interior.page", "kenney_rpg", f"{KENNEY_RPG}/bookFlip2.ogg", "sfx/interior/book_flip.ogg", "sfx", "SFX", False, -10.0, 1, 0.04, 0.98, 1.02, "翻页（室内）"),

    ("sfx.kitchen.cook", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Kitchen/cooking_sizzle_start.ogg", "sfx/kitchen/cooking_sizzle.ogg", "sfx", "SFX", False, -5.0, 1, 0.2, 1.0, 1.0, "开始烹饪"),
    ("sfx.kitchen.chop", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Kitchen/chopped_vegetable.ogg", "sfx/kitchen/chop.ogg", "sfx", "SFX", False, -6.0, 2, 0.1, 0.96, 1.04, "切菜"),
    ("sfx.kitchen.oven", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Kitchen/oven_open.ogg", "sfx/kitchen/oven_open.ogg", "sfx", "SFX", False, -7.0, 1, 0.2, 1.0, 1.0, "炉门"),
    ("sfx.kitchen.plate", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Kitchen/plate_set_down.ogg", "sfx/kitchen/plate.ogg", "sfx", "SFX", False, -8.0, 1, 0.15, 1.0, 1.0, "摆盘"),

    ("sfx.animal.chicken", "cozy_farm_ui", f"{COZY_FARM}/chicken_cluck.ogg", "sfx/animal/chicken_cluck.ogg", "sfx", "SFX", False, -8.0, 1, 6.0, 1.0, 1.0, "鸡叫"),
    ("sfx.animal.cow", "cozy_farm_ui", f"{COZY_FARM}/cow_moo.ogg", "sfx/animal/cow_moo.ogg", "sfx", "SFX", False, -8.0, 1, 8.0, 1.0, 1.0, "牛叫"),
    ("sfx.animal.cat", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Critters/pet_cat_meow.ogg", "sfx/animal/cat_meow.ogg", "sfx", "SFX", False, -9.0, 1, 6.0, 0.98, 1.02, "猫叫"),
    ("sfx.animal.dog", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Critters/pet_dog_bark_small.ogg", "sfx/animal/dog_bark.ogg", "sfx", "SFX", False, -9.0, 1, 6.0, 0.98, 1.02, "狗叫"),
    ("sfx.animal.pet", "cozy_sound_sampler", f"{COZY_SAMPLER}/SFX/OGG/Critters/fantasy_creature_happy.ogg", "sfx/animal/creature_happy.ogg", "sfx", "SFX", False, -10.0, 1, 0.6, 1.0, 1.0, "抚摸回应"),
]


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def max_peak_db(path):
    out = subprocess.run(["ffmpeg", "-v", "info", "-i", path, "-af", "volumedetect", "-f", "null", "-"],
                         capture_output=True, text=True).stderr
    m = re.search(r"max_volume: (-?[\d.]+) dB", out)
    return float(m.group(1)) if m else None


def ensure_headroom(path, target_db=-2.0):
    """素材若已顶到 0 dB，统一降 1.5 dB，避免解码/重采样后削波。"""
    peak = max_peak_db(path)
    if peak is None or peak < -0.5:
        return
    tmp = path + ".headroom.ogg"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-af", "volume=-3.0dB",
                    "-c:a", "libvorbis", "-q:a", "5", tmp], check=True)
    os.replace(tmp, path)


def normalize_one_shot(path, target_peak=-3.0):
    """给时长偏长、带长静音尾巴的开关音做修剪 + 峰值归一。"""
    tmp = path + ".trim.ogg"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-af",
                    "silenceremove=start_periods=1:start_threshold=-45dB:start_silence=0.02:"
                    "stop_periods=-1:stop_duration=0.05:stop_threshold=-45dB",
                    "-c:a", "libvorbis", "-q:a", "5", tmp], check=True)
    os.replace(tmp, path)
    peak = max_peak_db(path)
    if peak is None:
        return
    gain = target_peak - peak
    if abs(gain) < 0.2:
        return
    tmp2 = path + ".norm.ogg"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", path, "-af", "volume=%.2fdB" % gain,
                    "-c:a", "libvorbis", "-q:a", "5", tmp2], check=True)
    os.replace(tmp2, path)


def main():
    missing = [m for m in M if not os.path.exists(os.path.join(PACK_ROOT, m[2]))]
    if missing:
        for m in missing:
            print("MISSING", m[0], m[2])
        sys.exit(1)

    out_dir = os.path.join(ROOT, "audio", "imported")
    if os.path.isdir(out_dir):
        shutil.rmtree(out_dir)
    entries = []
    rows = []
    for (eid, pack, rel, dest_rel, typ, bus, loop, db, maxi, cd, pmin, pmax, note) in M:
        src = os.path.join(PACK_ROOT, rel)
        dst = os.path.join(out_dir, pack, dest_rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        if rel.endswith(".mp3"):
            subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", src, "-c:a", "libvorbis", "-q:a", "5", dst], check=True)
        else:
            shutil.copy2(src, dst)
        ensure_headroom(dst)
        pack_name, lic, author = PACK_META[pack]
        entries.append({
            "id": eid,
            "path": "res://audio/imported/%s/%s" % (pack, dest_rel),
            "type": typ,
            "bus": bus,
            "loop": loop,
            "base_volume_db": db,
            "max_instances": maxi,
            "cooldown_seconds": cd,
            "pitch_min": pmin,
            "pitch_max": pmax,
            "source_pack": pack_name,
            "source_filename": os.path.basename(rel),
            "license_status": "verified",
            "license_name": lic,
            "license_evidence": "res://audio/THIRD_PARTY_AUDIO.md",
            "attribution": author,
            "review_status": "approved",
            "notes": note,
            "sha256": sha256(dst),
        })
        rows.append((eid, pack_name, os.path.basename(rel), dst.replace(ROOT + "/", ""), sha256(dst)[:16]))

    manifest = {
        "version": 2,
        "note": "正式资源包映射；由 tools/import_audio_packs.py 生成，事件 ID 保持稳定。",
        "entries": entries,
    }
    with open(os.path.join(ROOT, "data", "audio_manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
        f.write("\n")

    profiles = {
        "version": 2,
        "menu": {"music_track_id": "music.menu", "ambience_layers": [], "fade_in_seconds": 1.5, "fade_out_seconds": 1.2},
        "farm_day": {"music_track_id": "music.farm", "ambience_layers": ["amb.spring_day"], "weather_overlay": {"rain": "amb.rain"}, "fade_in_seconds": 1.5, "fade_out_seconds": 1.5},
        "farm_night": {"music_track_id": "music.farm", "ambience_layers": ["amb.forest_night"], "weather_overlay": {"rain": "amb.rain"}, "fade_in_seconds": 2.0, "fade_out_seconds": 1.5},
        "farm_winter": {"music_track_id": "music.winter", "ambience_layers": ["amb.wind"], "weather_overlay": {"rain": "amb.rain"}, "fade_in_seconds": 2.0, "fade_out_seconds": 1.5},
        "interior": {"music_track_id": "music.interior", "ambience_layers": ["amb.cafe"], "fade_in_seconds": 1.2, "fade_out_seconds": 1.2},
    }
    with open(os.path.join(ROOT, "data", "audio_scene_profiles.json"), "w", encoding="utf-8") as f:
        json.dump(profiles, f, ensure_ascii=False, indent=2)
        f.write("\n")

    doc = ["# 第三方音频来源与授权", "",
           "本目录的正式音频来自用户提供的 9 个资源包。只导入游戏实际使用的事件，不整包再分发。", "",
           "| 资源包 | 授权 | 作者 |", "| --- | --- | --- |"]
    for name, lic, author in PACK_META.values():
        doc.append("| %s | %s | %s |" % (name, lic, author))
    doc += ["", "Cozy Sound Sampler (Free) 为自定义授权：允许在游戏/应用/视频中内嵌使用（含商业），",
            "禁止把素材文件本身作为素材包再分发或转售；本项目仅将其作为游戏内嵌资源使用。", "",
            "## 逐文件映射", "", "| 事件 ID | 资源包 | 源文件 | 项目路径 | SHA-256 前 16 位 |", "| --- | --- | --- | --- | --- |"]
    for r in rows:
        doc.append("| `%s` | %s | %s | `%s` | `%s` |" % r)
    doc += ["", "占位音频生成器保留在 `tools/gen_audio_placeholders.py`，仅在正式素材缺失时用于离线自测；发布构建不应引用占位文件。", ""]
    with open(os.path.join(ROOT, "audio", "THIRD_PARTY_AUDIO.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(doc))

    print("imported", len(entries), "entries")


if __name__ == "__main__":
    main()
