#!/usr/bin/env bash
# 沃野纪事 · 资源初始化脚本（macOS / Linux）
# 本仓库不提交 art/*.png，也不提交 assets/ 下的素材原件（授权禁止再分发）。
#   - assets/packs 就位时：调 tools/pack_assets.gd，把正式像素素材合成为 art/ 图集
#   - 没有素材时：回退到 tools/gen_assets.gd 生成程序化占位美术
# 用法： bash tools/bootstrap.sh [--test] [--skip-art]
#   --skip-art 只跳过 test_art_assets（该套件需要本地授权素材包，CI 无包时使用）
set -euo pipefail

RUN_TESTS=0
SKIP_ART=0
for arg in "$@"; do
  case "$arg" in
    --test) RUN_TESTS=1 ;;
    --skip-art) SKIP_ART=1 ;;
    *) echo "未知参数：$arg（支持 --test / --skip-art）" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

GODOT_BIN="${GODOT:-}"
if [ -z "$GODOT_BIN" ]; then
  if command -v godot >/dev/null 2>&1; then
    GODOT_BIN="$(command -v godot)"
  elif [ -x "/Applications/Godot.app/Contents/MacOS/Godot" ]; then
    GODOT_BIN="/Applications/Godot.app/Contents/MacOS/Godot"
  else
    echo "未找到 Godot，请安装后用 GODOT=/path/to/godot 指定" >&2
    exit 1
  fi
fi

echo "[bootstrap] Godot: $GODOT_BIN"
mkdir -p art

# 新鲜检出没有 .godot/global_script_class_cache.cfg：先导入一次把脚本类缓存建起来。
# 否则下面的 gen_assets / pack_assets 以 -s 独立运行时，一引用 class_name 就会整片
# "Identifier FacilityInstance not declared / Could not find type ProfileProgress"。
echo "[bootstrap] 0/2 预导入（建立脚本类缓存）..."
"$GODOT_BIN" --headless --path "$ROOT" --import

if [ -d assets/packs ]; then
  echo "[bootstrap] 1/2 打包正式素材（assets/packs 已就位）..."
  "$GODOT_BIN" --headless --path "$ROOT" -s tools/pack_assets.gd
else
  echo "[bootstrap] 1/2 生成程序化占位资源（未找到 assets/packs）..."
  "$GODOT_BIN" --headless --path "$ROOT" -s tools/gen_assets.gd
fi

echo "[bootstrap] 2/2 导入资源 ..."
"$GODOT_BIN" --headless --path "$ROOT" --import

echo "[bootstrap] 完成，art/ 下共 $(ls -1 art/*.png | wc -l | tr -d ' ') 张图集。"

if [ "$RUN_TESTS" = 1 ]; then
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_runner.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_migration.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_containers.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_batches.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_production.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_interaction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_room_state.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_save_safety.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_npc.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_journal.tscn
  "$GODOT_BIN" --headless --path "$ROOT" --script res://tests/test_daily_report_runtime.gd
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_pet.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_economy_currency.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market_multi_shop.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_household.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_contract.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market_patch.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market_batch.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market_service.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_contract_dispute.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_workshop_station.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_durability.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_production_chain.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_economy_simulation.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_environment.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_settings.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_audio.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_save_transfer.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_animal_groups.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_animal_care.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_livestock_care.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_p3c_systems.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_livestock_market.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_slaughter.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_aquaculture.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_profile.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_d6_integration.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/ui_smoke.tscn
  if [ "$SKIP_ART" = 1 ]; then
    echo "[bootstrap] 跳过 test_art_assets（--skip-art；该套件需要本地授权素材包）"
  else
    "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_art_assets.tscn
  fi
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_workshop_upgrade.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_house_l2_utility.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_kitchen_extension.tscn
"$GODOT_BIN" --headless --path "$ROOT" res://tests/test_cellar.tscn
"$GODOT_BIN" --headless --path "$ROOT" res://tests/test_greenhouse.tscn
"$GODOT_BIN" --headless --path "$ROOT" res://tests/test_claim_terminal.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_construction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_npc_identity.tscn
  "$GODOT_BIN" --headless --path "$ROOT" --script res://tests/test_artgen_config.gd
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tools.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tool_upgrade.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_audio_events.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_simulation_batch_time.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_soil_nutrients.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_soil_ph.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_fertilizer.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_registry.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_placement.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_network.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_transaction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_scheduler_facility.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/bench_facility_scale.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_water_network.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_water_save.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_water_valve.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_water_diagnostics.tscn
  "$GODOT_BIN" --headless --path "$ROOT" --script res://tests/test_artgen_pipeline.gd
  "$GODOT_BIN" --headless --path "$ROOT" --script res://tests/test_artgen_crops.gd
  "$GODOT_BIN" --headless --path "$ROOT" --script res://tests/test_artgen_generators.gd
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_facility_interaction.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/bench_water_scale.tscn
  # --- 1.25.0 起并入：以下套件此前只在本地全量回归里跑，CI 清单漏了 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_alderbrook.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_animals.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_animal_scene.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_balance.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_breeding.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_build_quality.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_craft_quality.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_crops_extension.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_cross_map_quality.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_datacontract.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_data_foundation.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_decorate_mode.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_equipment.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_exploration.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_farmland_parcels.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_festival.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_harvester.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_industry.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_irrigation_auto.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_kitchen_facilities.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_kitchen_fuel.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_kitchen_quality.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_kitchen_stew.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_meat_unlock.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_kitchen_wave2.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_land_livestock.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market_bennett.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_market_m3_chain.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_orchard.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_orchard_sign.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_pickling.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_power_sources.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_quest_chain.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_quest_quality.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_room_comfort.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_save_v29.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_seed_drill.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_shear.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_soy_cabbage.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_wardrobe.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_weather_visual.tscn
  # --- 1.26.0 新增：采铁场铁链端到端 + 村镇日常事件与公告栏 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_iron_chain.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_events.tscn
  # --- 1.27.0 新增：周期居民委托 / 村镇 NPC 专属立绘 / 演示档满声望快照 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_commission.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_npc_art.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_demo_profile.tscn
  # --- 1.28.0 新增：三名村镇 NPC 周常委托扩展 + 公告栏/委托面板展示 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_commission_wave2.tscn
  # --- 1.61.0 新增：周常模板池 200 周期模拟（轮换/过滤/奖励公式/确定性） ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_commission_pool.tscn
  # --- 1.29.0 新增：套装可组合图层（5 部位混搭 / 单独穿脱 / 存档与玩家叠层） ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_outfit_layers.tscn
  # --- 1.30.0 新增：P6 B5 水肥与加工设施正式美术（10 个设施替换占位图） ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_p6_facilities.tscn
  # --- 1.31.0 新增：P6 B6 畜牧/加工/动力建筑 12 座正式美术 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_p6_buildings_b6.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_community_kitchen.tscn
  # --- 1.62.0 新增：社区餐食扩容 200 周时令单模拟 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_community_kitchen_pool.tscn
  # --- 1.33.0 新增：P6 B7 场景细节美术 + Android 触屏收尾 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_scene_decor_b7.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_android_touch.tscn
  # --- 1.34.0 新增：512×512 世界与 64×64 区块流式加载 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_chunk_streaming.tscn
  # --- 1.35.0 新增：村镇可购买房屋「炉边小馆」橱窗寄售 + 次日收银台结算 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_shop.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_shop_upgrades.tscn
  # --- 1.37.0 新增：看店学徒（自动代收/自动补货）---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_shop_staff.tscn
  # --- 1.38.0 新增：小馆今日促销与套餐牌 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_shop_promo.tscn
  # --- 1.39.0 新增：小馆客流表现（顾客进店动画）+ 货币统一为金 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_town_shop_crowd.tscn
  # --- 1.40.0 新增：蜂业地基（蜂箱/花源/蜂蜜/蜂蜡/蜂王浆/store32） ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_beekeeping_core.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_boot_resume.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_shop_hours.tscn
  # --- 1.41.0 / 1.42.0 新增：蜂产品加工与销路、授粉与图鉴 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_bee_products.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_bee_pollination.tscn
  # --- 1.43.0 / 1.44.0 新增：全局物流地基、车辆与补货联动 ---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_logistics_core.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_logistics_supply.tscn
  # --- 1.47.0 新增：葡萄园地基（独立 vineyard 地块 / 立架 / 三品种 / KX-10 成色）---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_vineyard.tscn
  # --- 1.48.0 新增：园务管理（修剪/疏果/除叶/熏烟/埋土 + 成色评分表 + 天气耦合）---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_vineyard_care.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_winery_core.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_winery_aging.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tavern_core.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tavern_pricing.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_recipe_books.tscn
  # --- 1.52.0 新增：酒馆室内（真室内场景 / 四处独立交互物 / 四件可解锁陈设）---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tavern_interior.tscn
  # --- 1.53.0 新增：商人客群整瓶卖 + 屋里陈设（农舍 / 仓库 / 作坊各两件）---
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tavern_merchant.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_room_furniture.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_inn_pitch.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_merchant_npc.tscn
  "$GODOT_BIN" --headless --path "$ROOT" res://tests/test_tavern_bargain.tscn

fi

echo "[bootstrap] 现在可以 F5 运行，或： \"$GODOT_BIN\" --path \"$ROOT\""



