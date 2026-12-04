#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 开机晚期（late_start service）：
# 1) 连续重启保护（3 次内反复重启自动进安全模式）
# 2) 复核并补写内核参数
# 3) 应用系统层调优（IO / 触感 / 刷新率 / 温控策略）
# 4) 应用 DNS、WiFi 省电、流量节省
# 5) Joyose 云控定制（仅适配机型）
# 6) 拉起统一守护（视频适配 / 电池养护 / 参数复核 / 查杀 / 更新检查）

MODDIR=${0%/*}
HYPERNET_TAG=service
export HYPERNET_TAG

. "$MODDIR/common/functions.sh" 2>/dev/null || exit 0
. "$MODDIR/common/session.sh" 2>/dev/null
. "$MODDIR/common/tune.sh" 2>/dev/null
. "$MODDIR/common/joyose.sh" 2>/dev/null
. "$MODDIR/common/update.sh" 2>/dev/null
. "$MODDIR/common/av.sh" 2>/dev/null
. "$MODDIR/common/appwatch.sh" 2>/dev/null
. "$MODDIR/common/datasaver.sh" 2>/dev/null
. "$MODDIR/common/battery.sh" 2>/dev/null
. "$MODDIR/common/battery_unlock.sh" 2>/dev/null
. "$MODDIR/common/hyperos.sh" 2>/dev/null
. "$MODDIR/common/uperf.sh" 2>/dev/null
. "$MODDIR/common/custom.sh" 2>/dev/null
. "$MODDIR/common/autoswitch.sh" 2>/dev/null
. "$MODDIR/common/updatecheck.sh" 2>/dev/null
. "$MODDIR/common/gamefps.sh" 2>/dev/null
. "$MODDIR/common/thermalguard.sh" 2>/dev/null
. "$MODDIR/common/daemon.sh" 2>/dev/null
. "$MODDIR/common/dynrefresh.sh" 2>/dev/null
. "$MODDIR/common/bypass.sh" 2>/dev/null
. "$MODDIR/common/mem.sh" 2>/dev/null

ensure_dirs
load_config
session_init service

# 作者签名校验：开机静默比对清单，结果落 sig.state（控制台与 optctl verify 读取）
if command -v sig_verify >/dev/null 2>&1; then
  _sig_r=$(sig_verify 2>/dev/null)
  case "$_sig_r" in
    ok) log "作者签名校验通过：文件与原版一致" ;;
    changed:*) log "作者签名校验：$_sig_r 个文件与原版不一致（optctl verify 查看清单）" ;;
    no-manifest) log "作者签名清单缺失（老版本覆盖安装），跳过校验" ;;
  esac
  unset _sig_r
fi
find_resetprop >/dev/null 2>&1

log "平台: $(soc_vendor) / $(gpu_vendor)，GED=$(cap_flag "${SOC_SYS:-/sys}/kernel/ged/hal/gpu_boost_level") KGSL=$(cap_flag "${SOC_SYS:-/sys}/class/kgsl/kgsl-3d0") MTK充电=$(cap_flag "${SOC_SYS:-/sys}/class/mtk_charger") 骁龙电池=$(cap_flag "${SOC_SYS:-/sys}/class/qcom-battery")"

# ---------------------------------------------------------------- 连续重启保护
# 开机 2 分钟内又走到这里，说明上一次开机很可能在很早的阶段就把系统带崩了。
# 连续 3 次就自动进安全模式：只保留网络参数与 DNS，不再碰调度/云控/温控/查杀。
boot_guard() {
  bg_file="$NETOPT_DATA/boot.guard"
  bg_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
  bg_up=$(cut -d. -f1 /proc/uptime 2>/dev/null)
  case "$bg_up" in ''|*[!0-9]*) bg_up=9999 ;; esac
  bg_prev=$(sed -n 's/^boot_id=//p' "$bg_file" 2>/dev/null | head -n 1)
  bg_count=$(sed -n 's/^count=//p' "$bg_file" 2>/dev/null | head -n 1)
  case "$bg_count" in ''|*[!0-9]*) bg_count=0 ;; esac

  # 上一次开机如果由守护写下了 boot.ok（跑满 5 分钟），说明是正常开机，计数清零
  bg_ok=$(cat "$NETOPT_DATA/boot.ok" 2>/dev/null)
  if [ -n "$bg_prev" ] && [ "$bg_ok" = "$bg_prev" ]; then
    bg_count=0
  fi
  if [ "$bg_up" -lt 120 ]; then
    bg_count=$((bg_count + 1))
  else
    bg_count=0
  fi
  {
    printf 'boot_id=%s\n' "$bg_id"
    printf 'count=%s\n' "$bg_count"
    printf 'updated=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
  } > "$bg_file" 2>/dev/null

  if [ "$bg_count" -ge 3 ] && [ "${NETOPT_SAFE_MODE:-0}" != "1" ]; then
    NETOPT_SAFE_MODE=1
    save_config
    log_warn "连续 $bg_count 次早重启，已自动进入安全模式（仅网络参数 + DNS）"
  fi
  # 正常跑满 5 分钟以上时清零计数，避免偶尔两次巧合被累计成安全模式
  return 0
}
# 临时会话标记：battery_unlock / thermal_apply / 守护子进程都要用它判断
# "现在能不能 stop 充电/温控链路服务"（临时会话里停了，插充电器就是整机重启）
if [ "$SESSION_MODE" = "temp" ]; then
  NETOPT_SESSION_TEMP=1
  export NETOPT_SESSION_TEMP
fi
SERVICE_FAST=0
if [ "${HYPERNET_FAST_APPLY:-0}" = "1" ] || [ "${HYPERNET_SESSION_APPLY:-0}" = "1" ] \
   || [ "$SESSION_MODE" = "temp" ]; then
  SERVICE_FAST=1
  [ "${HYPERNET_SESSION_APPLY:-0}" = "1" ] && session_state_set running "$$"
fi

if [ "$SERVICE_FAST" = "0" ]; then
  boot_guard

  i=0
  while [ "$(getprop sys.boot_completed)" != "1" ]; do
    i=$((i + 1))
    [ "$i" -ge 180 ] && break
    sleep 1
  done
  # 等用户解锁，便于 pm / settings 操作到已解密数据
  i=0
  while [ ! -d "/data/data/android" ]; do
    i=$((i + 1))
    [ "$i" -ge 120 ] && break
    sleep 1
  done
  # 开机后再缓 20 秒：系统服务（含 PowerKeeper / Joyose / 显示服务）稳定下来
  # 之前就大量写节点与调用 pm，很容易和开机流程抢锁
  sleep 20
else
  log "临时 Root 会话: 跳过开机等待与 20 秒缓冲，直接做运行期应用"
fi

apply_profile "$NETOPT_PROFILE"

if [ "${NETOPT_SAFE_MODE:-0}" = "1" ]; then
  log "安全模式: 跳过系统层调优、云控、动态调度、温控与查杀"
  apply_dns "$NETOPT_DNS"
  apply_wifi_powersave "$(wifi_effective_mode)"
  save_state
  save_config
  session_mark_applied service
  [ "${HYPERNET_SESSION_APPLY:-0}" = "1" ] && session_state_set done "$$"
  log "安全模式: 开机流程结束（请在控制台排查后关闭安全模式）"
  exit 0
fi

# Uperf 动态调度：先拉起守护，cpu.sh 检测到运行时跳过静态 CPU/GPU 频率锁写
if [ "$NETOPT_UPERF" = "on" ]; then
  # 竞技档要求独占调频（sys.lock_freq=1），此时不能拉起 uperf，
  # 否则锁频会在几秒后被动态调度覆盖，用户看到的是"竞技档没效果"
  if command -v cpu_profile_locks_freq >/dev/null 2>&1 && cpu_profile_locks_freq "$NETOPT_PROFILE"; then
    log "竞技档: 锁频独占，跳过 uperf 启动"
  elif command -v uperf_start >/dev/null 2>&1; then
    uperf_start
  else
    log "Uperf: 封装层缺失，跳过动态调度"
  fi
else
  log "Uperf 动态调度已按配置关闭"
fi

# A-SOUL 线程优化：幂等补装并拉起（旧版升级上来时这里补齐；已停用的不启）
if command -v asoul_install >/dev/null 2>&1; then
  asoul_install >/dev/null 2>&1
  asoul_start >/dev/null 2>&1
fi

# 配置清理：只在配置 schema 版本变化时跑一次，避免每次开机都重写配置
SCHEMA_FILE="$NETOPT_DATA/config.schema"
SCHEMA_NOW=$(sed -n 's/^versionCode=//p' "$MODDIR/module.prop" 2>/dev/null | head -n 1)
[ -n "$SCHEMA_NOW" ] || SCHEMA_NOW=unknown
if [ "$(cat "$SCHEMA_FILE" 2>/dev/null)" != "$SCHEMA_NOW" ]; then
  command -v config_prune >/dev/null 2>&1 && config_prune
  printf '%s' "$SCHEMA_NOW" > "$SCHEMA_FILE" 2>/dev/null
fi

apply_system_tune "$NETOPT_PROFILE"

# 档位联动：把当前档位同步给 uperf（未运行时由封装层静默跳过）
command -v uperf_sync_profile >/dev/null 2>&1 && uperf_sync_profile "$NETOPT_PROFILE"
# 快充链路自愈：旧版 uperf 会 killall -9 mi_thermald，充电 IC 拿不到协商就退回 5V/2A
command -v battery_ensure_thermal_running >/dev/null 2>&1 && battery_ensure_thermal_running
command -v charge_fullspeed_tick >/dev/null 2>&1 && charge_fullspeed_tick
apply_dns "$NETOPT_DNS"
apply_wifi_powersave "$(wifi_effective_mode)"
apply_data_saver "$NETOPT_DATA_SAVER"
# 白名单：即使流量节省关闭也先登记，开启后立即生效；顺带对齐今日流量基准
command -v ds_apply_whitelist >/dev/null 2>&1 && ds_apply_whitelist
command -v ds_traffic_sample >/dev/null 2>&1 && ds_traffic_sample

if [ "$NETOPT_UPDATE" = "on" ]; then
  update_apply
fi

case "$NETOPT_JOYOSE" in
  on|auto)
    if [ "$NETOPT_JOYOSE" = "auto" ] && ! joyose_supported; then
      :
    elif [ "$NETOPT_JOYOSE_SYNC" = "1" ]; then
      joyose_apply force
    else
      joyose_apply
    fi
    ;;
  *) : ;;
esac

# 推送/后台保活：Millet 名单 + Greezer GMS 限制器关闭 + 自启动（开机后一次性写入）
push_keep_apply

# 广告/统计组件精简（默认关闭，配置开启时才动）
telemetry_apply

# 游戏增强与温控解锁：按档位目标状态联动设置
if [ "$NETOPT_GAMEENHANCE_TARGET" != "$NETOPT_GAMEENHANCE" ]; then
  NETOPT_GAMEENHANCE="$NETOPT_GAMEENHANCE_TARGET"
  if [ "$NETOPT_GAMEENHANCE" = "on" ]; then
    command -v gameenhance_apply >/dev/null 2>&1 && gameenhance_apply
    log "游戏增强: 开机档位联动开启"
  else
    command -v custom_restore >/dev/null 2>&1 && custom_restore
    if [ "$NETOPT_THERMAL_UNLOCK" = "on" ]; then
      command -v thermal_apply >/dev/null 2>&1 && thermal_apply
    fi
    log "游戏增强: 开机档位联动关闭"
  fi
fi
if [ "$NETOPT_THERMAL_TARGET" != "$NETOPT_THERMAL_UNLOCK" ]; then
  NETOPT_THERMAL_UNLOCK="$NETOPT_THERMAL_TARGET"
  if [ "$NETOPT_THERMAL_UNLOCK" = "on" ]; then
    command -v thermal_apply >/dev/null 2>&1 && thermal_apply
    log "温控解锁: 开机档位联动开启"
  else
    command -v custom_restore >/dev/null 2>&1 && custom_restore
    if [ "$NETOPT_GAMEENHANCE" = "on" ]; then
      command -v gameenhance_apply >/dev/null 2>&1 && gameenhance_apply
    fi
    log "温控解锁: 开机档位联动关闭"
  fi
fi

save_state
save_config

# 电池解锁：运行期归零老化参数、恢复容量/电压窗口
if [ "$NETOPT_UNLOCK" = "on" ]; then
  bu_apply_runtime
fi

# 充电旁路是"临时供电模式"：重启后一律恢复电池充电，避免长期亏电
command -v bp_apply_off >/dev/null 2>&1 && bp_apply_off >/dev/null 2>&1
# 动态刷新：配置开启时拉起触摸监听，守护接管升降档
if command -v dr_conf_load >/dev/null 2>&1; then
  dr_conf_load
  if [ "$DR_ENABLED" = "on" ]; then
    dr_watch_start >/dev/null 2>&1
    dr_sched_start >/dev/null 2>&1
  fi
fi

# 统一守护：视频适配 / 电池养护 / 参数复核 / 查杀 / 自更新检查 / 温度兜底
daemon_start

session_mark_applied service
[ "${HYPERNET_SESSION_APPLY:-0}" = "1" ] && session_state_set done "$$"
if [ "$SESSION_MODE" = "temp" ]; then log "临时 Root 会话应用流程结束"; else log "开机优化流程结束"; fi
