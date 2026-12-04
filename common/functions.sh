#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 澎湃OS 4 全能优化 · 公共函数库（网络协议栈部分）
# 兼容 busybox ash / mksh / dash，不使用 bash 专有语法

[ -n "${HYPERNET_FUNCTIONS_LOADED:-}" ] && return 0
HYPERNET_FUNCTIONS_LOADED=1

NETOPT_MODDIR=${NETOPT_MODDIR:-${MODDIR:-/data/adb/modules/hyperos4_opt}}
PROC_ROOT=${HYPERNET_PROC_ROOT:-/proc/sys}

# 运行数据目录：优先 Magisk/KSU 的 /data/adb/hyperos4_opt；在临时 root / 无模块框架、
# 该目录不可写时，依次回退到模块目录内 .data、/data/local/tmp/hyperos4_opt，保证可手动执行。
if [ -n "$HYPERNET_DATA_DIR" ]; then
  NETOPT_DATA="$HYPERNET_DATA_DIR"
else
  NETOPT_DATA=""
  for _hn_cand in /data/adb/hyperos4_opt "$NETOPT_MODDIR/.data" /data/local/tmp/hyperos4_opt; do
    if mkdir -p "$_hn_cand/backup" 2>/dev/null && [ -w "$_hn_cand" ]; then
      NETOPT_DATA="$_hn_cand"
      break
    fi
  done
  [ -z "$NETOPT_DATA" ] && NETOPT_DATA=/data/local/tmp/hyperos4_opt
fi
unset _hn_cand

LOG_FILE="$NETOPT_DATA/opt.log"
STATE_FILE="$NETOPT_DATA/state.conf"
CONFIG_FILE="$NETOPT_DATA/config.conf"
BACKUP_DIR="$NETOPT_DATA/backup"
SYSCTL_BAK="$BACKUP_DIR/sysctl.bak"
SETTINGS_BAK="$BACKUP_DIR/settings.bak"

NETOPT_PROFILE=balanced
NETOPT_PROFILE_WIFI=auto
NETOPT_JOYOSE_SYNC=1
NETOPT_GAMEENHANCE_TARGET=on
NETOPT_THERMAL_TARGET=off
NETOPT_DNS=dotpub
NETOPT_DATA_SAVER=off
NETOPT_SAVER_WHITELIST="com.tencent.mm,com.eg.android.AlipayGphone"
NETOPT_VIDEO_HZ=0
NETOPT_SMART_FPS=auto
NETOPT_VIDEO_LONG_SAVE=on
NETOPT_WIFI_MODE=auto
NETOPT_WATCHDOG=on
NETOPT_WATCHDOG_INTERVAL=600
NETOPT_UPDATE=on
NETOPT_JOYOSE=auto
NETOPT_AV=on
NETOPT_AV_INTERVAL=1800
NETOPT_APWATCH=on
NETOPT_APWATCH_INTERVAL=30
NETOPT_APWATCH_KILLBG=off
NETOPT_PK_FPS=on
NETOPT_CHARGE_LIMIT=off
NETOPT_CHARGE_FULLSPEED=off
NETOPT_UNLOCK=off
NETOPT_PUSH_KEEP=on
NETOPT_PUSH_PKGS="com.tencent.mm com.tencent.mobileqq com.eg.android.AlipayGphone com.google.android.gms"
NETOPT_TELEMETRY=off
NETOPT_UPERF=on
NETOPT_GAMEENHANCE=on
NETOPT_THERMAL_UNLOCK=off
# 温度墙（通用温控）：off 或 30~100 摄氏度（按 CPU 结温读），触发后把 CPU 上限压到档位上限的 TG_RATIO%
NETOPT_TG_LIMIT=85
NETOPT_TG_RATIO=75
NETOPT_LOG_LEVEL=info
NETOPT_AUTOSWITCH=off
NETOPT_AUTOSWITCH_TIME=off
NETOPT_AUTOSWITCH_BATTERY=off
NETOPT_AUTOSWITCH_BATTERY_THRESHOLD=20
NETOPT_AUTOSWITCH_APP=off
NETOPT_AUTOSWITCH_APP_PKGS=""
# 时段规则：HH:MM=档位,HH:MM=档位（按最后一次命中生效，空 = 不启用时段切档）
NETOPT_AUTOSWITCH_TIME_RULES=""
NETOPT_UPDATECHECK=on
# 自更新源（GitHub owner/repo），留空表示未配置，检查时直接跳过
NETOPT_UPDATE_REPO=""
# 游戏帧率全开（进游戏拉满刷新/解除降帧/抬频率下限，退出还原）
NETOPT_GAME_FPS=on
NETOPT_GAME_AUTO=on
NETOPT_GAME_LIST=""
NETOPT_GAME_CPU_MIN=50
NETOPT_GAME_GPU_MIN=0
NETOPT_GAME_FULL_POWER=on
NETOPT_GAME_MODEL_SPOOF=""
# 安全模式：连续重启保护触发后置 1，只保留网络参数与 DNS，不碰调度/云控/温控
NETOPT_SAFE_MODE=0
# 更新屏蔽使用的版本号（留空 = 由 update.sh 依当前版本自动生成同格式高位号）
NETOPT_OTA_SPOOF=off
NETOPT_UPDATE_STAMP=""

# ---------------------------------------------------------------- 基础工具

# ERR trap 错误捕获：在脚本入口调用，捕获未预期的命令失败
setup_error_trap() {
  trap 'log_error "异常退出: 行 $LINENO"' ERR
}

ensure_dirs() {
  [ -d "$NETOPT_DATA" ] || mkdir -p "$NETOPT_DATA" 2>/dev/null
  [ -d "$BACKUP_DIR" ] || mkdir -p "$BACKUP_DIR" 2>/dev/null
  chmod 0755 "$NETOPT_DATA" 2>/dev/null
}

rotate_log() {
  [ -f "$LOG_FILE" ] || return 0
  log_size=$(wc -c < "$LOG_FILE" 2>/dev/null | tr -d ' ')
  case "$log_size" in ''|*[!0-9]*) return 0 ;; esac
  [ "$log_size" -gt 262144 ] || return 0
  tail -n 300 "$LOG_FILE" > "$LOG_FILE.tmp" 2>/dev/null && mv "$LOG_FILE.tmp" "$LOG_FILE" 2>/dev/null
  return 0
}

# 日志级别数值映射（debug=0 info=1 warn=2 error=3）
_log_level_num() {
  case "$1" in
    debug) printf '0' ;;
    info)  printf '1' ;;
    warn)  printf '2' ;;
    error) printf '3' ;;
    *)     printf '1' ;;
  esac
}

# 内部日志写入：根据 NETOPT_LOG_LEVEL 门槛决定是否输出
# 日志文件不可写时静默跳过
_log_write() {
  _lw_level="$1"
  _lw_msg="$2"
  _lw_cur=$(_log_level_num "$NETOPT_LOG_LEVEL")
  _lw_target=$(_log_level_num "$_lw_level")
  [ "$_lw_target" -ge "$_lw_cur" ] || return 0
  ensure_dirs
  rotate_log
  printf '%s [%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${HYPERNET_TAG:-hypernet}" "$_lw_level" "$_lw_msg" >> "$LOG_FILE" 2>/dev/null
  [ -n "$HYPERNET_VERBOSE" ] && printf '[%s] %s\n' "$_lw_level" "$_lw_msg"
  return 0
}

# 四级日志：由 NETOPT_LOG_LEVEL 控制输出门槛
log_debug() { _log_write debug "$*"; }
log_info()  { _log_write info  "$*"; }
log_warn()  { _log_write warn  "$*"; }
log_error() { _log_write error "$*"; }

# log() 保留为 log_info 别名，现有调用零改动兼容
log()       { log_info "$*"; }

say() { printf '%s\n' "$*"; }

# 判断系统命令是否存在（toybox / mksh / dash 均可）
have_cmd() { command -v "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------- 安全执行

# safe_cmd <超时秒> <命令...>：所有会碰系统服务的命令（dumpsys / pm / am / settings /
# cmd / iw / sqlite3）都必须走这里。系统繁忙时命令可能挂住十几秒，卡住的子进程会
# 一直占着 binder 线程与脚本执行流，是控制台"点一下卡半天"和守护进程假死的来源。
safe_cmd() {
  sc_timeout="${1:-8}"
  shift
  [ "$#" -gt 0 ] || return 1
  if have_cmd timeout; then
    timeout "$sc_timeout" "$@"
    return $?
  fi
  "$@"
  return $?
}

# run_bg <命令...>：后台执行并把 stdout/stderr 丢弃，避免阻塞前台脚本
run_bg() {
  [ "$#" -gt 0 ] || return 0
  ( "$@" ) >/dev/null 2>&1 &
  return 0
}

# ---------------------------------------------------------------- 进程/服务

# proc_uid <pid>：读取进程 uid（读不到输出空）
proc_uid() {
  pu_pid="$1"
  [ -r "/proc/$pu_pid/status" ] || return 1
  sed -n 's/^Uid:\s*\([0-9]*\).*/\1/p' "/proc/$pu_pid/status" 2>/dev/null | head -n 1
}

# svc_state <服务名>：输出 init 服务状态（running/stopped/不存在时空）
svc_state() {
  printf '%s' "$(getprop "init.svc.$1" 2>/dev/null)"
}

# 运行期临时 Root 会话判定：late-load/service.sh 会导出 NETOPT_SESSION_TEMP；
# optctl 等直接 source session.sh 的进程看 SESSION_MODE。两边任一命中即视为临时会话。
# 用途：临时会话里系统已完整启动，充电/温控 HAL 的客户端都在线，
# 此时 ctl.stop 这类服务会留下"半死"的 binder 链路，插充电器（init 重新拉起
# 充电 HAL 并向温控/BAA 服务发起协商）就是最典型的崩溃引爆点。
session_temp_runtime() {
  [ "${NETOPT_SESSION_TEMP:-0}" = "1" ] && return 0
  [ "${SESSION_MODE:-}" = "temp" ] && return 0
  return 1
}

# safe_start_service <服务名>：把被温控解锁停掉的服务拉回来
safe_start_service() {
  sst_name="$1"
  [ -n "$sst_name" ] || return 1
  case "$(svc_state "$sst_name")" in
    running) return 0 ;;
  esac
  have_cmd setprop || return 1
  setprop ctl.start "$sst_name" >/dev/null 2>&1
  log "已拉起服务 $sst_name"
  return 0
}

# safe_stop_service <服务名>：只停明确允许的服务，WiFi/蓝牙/通信/显示类一律拒绝
# 这些服务被停掉后，系统在对应功能重新初始化时会出现驱动/HAL 状态机错乱，
# 表现就是"打开 WiFi 设置就重启"。
stop_service_denylist="cnss wlan wifi bt bluetooth blue tooth qmi rmnet radio telephony rild dpmd sensors sensor audio media display surface composer hwcomposer camera nfc gps gnss loc_hal keymaster gatekeeper update_engine ota installd zygote system_server vold netd servicemanager apexd"
safe_stop_service() {
  sss_name="$1"
  [ -n "$sss_name" ] || return 1
  sss_low=$(printf '%s' "$sss_name" | tr 'A-Z' 'a-z')
  for sss_bad in $stop_service_denylist; do
    case "$sss_low" in
      *"$sss_bad"*)
        log_warn "拒绝停用服务 $sss_name：属于 WiFi/蓝牙/通信/显示关键链路"
        return 1
        ;;
    esac
  done
  # 只停 init 里真实存在且正在跑的服务
  case "$(svc_state "$sss_name")" in
    running|restarting) : ;;
    *) return 1 ;;
  esac
  if have_cmd setprop; then
    setprop ctl.stop "$sss_name" >/dev/null 2>&1
  else
    return 1
  fi
  log "已停用服务 $sss_name"
  return 0
}

# ---------------------------------------------------------------- 显示/刷新率缓存

# refresh_max 每次都要 dumpsys display（1~3 秒），守护与控制台反复调用会把主线程拖住。
# 这里把探测结果缓存一天，只有缓存缺失时才真的去问显示服务。
REFRESH_CACHE="$NETOPT_DATA/refresh.cache"

refresh_cache_valid() {
  [ -f "$REFRESH_CACHE" ] || return 1
  rc_ts=$(sed -n 's/^time=//p' "$REFRESH_CACHE" 2>/dev/null | head -n 1)
  case "$rc_ts" in ''|*[!0-9]*) return 1 ;; esac
  rc_now=$(date '+%s' 2>/dev/null)
  case "$rc_now" in ''|*[!0-9]*) return 1 ;; esac
  [ $((rc_now - rc_ts)) -lt 86400 ]
}

refresh_cache_put() {
  ensure_dirs
  {
    printf 'time=%s\n' "$(date '+%s' 2>/dev/null)"
    printf 'max=%s\n' "$1"
    printf 'modes=%s\n' "$2"
  } > "$REFRESH_CACHE" 2>/dev/null
}

refresh_cache_read() {
  sed -n "s/^$1=//p" "$REFRESH_CACHE" 2>/dev/null | head -n 1
}

# ---------------------------------------------------------------- sysctl 读写

sysctl_path() {
  printf '%s/%s' "$PROC_ROOT" "$(printf '%s' "$1" | tr '.' '/')"
}

sysctl_get() {
  sysctl_p=$(sysctl_path "$1")
  [ -f "$sysctl_p" ] || return 1
  cat "$sysctl_p" 2>/dev/null
}

sysctl_exists() {
  [ -f "$(sysctl_path "$1")" ]
}

# 仅在第一次写入前记录系统原始值，保证能完整回滚
sysctl_backup_once() {
  sysctl_bk_key="$1"
  sysctl_bk_path=$(sysctl_path "$sysctl_bk_key")
  [ -f "$sysctl_bk_path" ] || return 0
  ensure_dirs
  [ -f "$SYSCTL_BAK" ] && grep -qF "$sysctl_bk_key|" "$SYSCTL_BAK" 2>/dev/null && return 0
  sysctl_bk_val=$(cat "$sysctl_bk_path" 2>/dev/null)
  printf '%s|%s\n' "$sysctl_bk_key" "$sysctl_bk_val" >> "$SYSCTL_BAK" 2>/dev/null
  return 0
}

# 上限类参数：只在“抬升”时写入，避免把系统原本更大的缓冲区/队列调小
sysctl_ceiling_keys=" net.core.rmem_max net.core.wmem_max net.ipv4.tcp_rmem net.ipv4.tcp_wmem net.core.somaxconn net.core.netdev_max_backlog net.ipv4.tcp_max_syn_backlog "

sysctl_is_ceiling() {
  case "$sysctl_ceiling_keys" in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# 内核回读多值参数时用 tab 分隔，写入值用空格——比较前统一规范化，避免误报"未生效"
sysctl_norm() {
  printf '%s\n' "$1" 2>/dev/null | tr '\t' ' ' | tr -s ' ' | sed -e 's/^ //' -e 's/ $//'
}

# 取多值参数中的最大值（如 "4096 87380 6291456" → 6291456）
sysctl_maxfield() {
  printf '%s\n' "$1" | tr '\t' ' ' | awk '{m=0; for(i=1;i<=NF;i++) if($i+0>m) m=$i+0; print m}'
}

is_number() {
  case "$1" in
    ''|*[!0-9]*) return 1 ;;
  esac
  return 0
}

sysctl_write() {
  sysctl_w_key="$1"
  sysctl_w_val="$2"
  sysctl_w_path=$(sysctl_path "$sysctl_w_key")
  if [ ! -f "$sysctl_w_path" ]; then
    log "跳过 $sysctl_w_key：内核节点不存在"
    return 1
  fi
  sysctl_w_old=$(cat "$sysctl_w_path" 2>/dev/null)
  [ "$(sysctl_norm "$sysctl_w_old")" = "$(sysctl_norm "$sysctl_w_val")" ] && return 0

  if sysctl_is_ceiling "$sysctl_w_key" && [ -z "$NETOPT_ALLOW_LOWER" ]; then
    sysctl_w_newmax=$(sysctl_maxfield "$sysctl_w_val")
    sysctl_w_oldmax=$(sysctl_maxfield "$sysctl_w_old")
    if is_number "$sysctl_w_newmax" && is_number "$sysctl_w_oldmax"; then
      if [ "$sysctl_w_newmax" -lt "$sysctl_w_oldmax" ]; then
        log "跳过 $sysctl_w_key：系统当前上限更大（$sysctl_w_oldmax），不做下调"
        return 0
      fi
    fi
  fi
  printf '%s\n' "$sysctl_w_val" > "$sysctl_w_path" 2>/dev/null
  sysctl_w_new=$(cat "$sysctl_w_path" 2>/dev/null)
  if [ "$(sysctl_norm "$sysctl_w_new")" = "$(sysctl_norm "$sysctl_w_val")" ]; then
    log "OK   $sysctl_w_key = $sysctl_w_new (原值: $sysctl_w_old)"
    return 0
  fi
  log "FAIL $sysctl_w_key 写入 $sysctl_w_val 未生效（当前: $sysctl_w_new）"
  return 1
}

# 还原"新档位配置里没有"的 sysctl 键，避免 powersave 写过的
# tcp_keepalive_intvl / vm.page-cluster 这类键在切回均衡后继续生效。
# 备份文件保留（供 __restore__ 与最终 reset 使用）。
sysctl_restore_except() {
  sre_keep=" $1 "
  [ -f "$SYSCTL_BAK" ] || return 0
  while IFS='|' read -r sre_key sre_val || [ -n "$sre_key" ]; do
    [ -n "$sre_key" ] || continue
    case "$sre_keep" in *" $sre_key "*) continue ;; esac
    sre_path=$(sysctl_path "$sre_key")
    [ -f "$sre_path" ] || continue
    printf '%s\n' "$sre_val" > "$sre_path" 2>/dev/null
    log "还原 $sre_key = $sre_val（新档位未包含该键）"
  done < "$SYSCTL_BAK"
  return 0
}

sysctl_restore_all() {
  [ -f "$SYSCTL_BAK" ] || { say "没有 sysctl 备份，跳过"; return 0; }
  while IFS='|' read -r rs_key rs_val || [ -n "$rs_key" ]; do
    [ -n "$rs_key" ] || continue
    rs_path=$(sysctl_path "$rs_key")
    [ -f "$rs_path" ] || continue
    printf '%s\n' "$rs_val" > "$rs_path" 2>/dev/null
    log "还原 $rs_key = $rs_val"
  done < "$SYSCTL_BAK"
}

# ---------------------------------------------------------------- 拥塞控制

apply_congestion_control() {
  cc_want="$1"
  cc_avail=$(sysctl_get net.ipv4.tcp_available_congestion_control 2>/dev/null)
  if [ -n "$cc_avail" ]; then
    case " $cc_avail " in
      *" $cc_want "*) : ;;
      *)
        log "内核未启用 $cc_want，可用: $cc_avail，回退 cubic"
        cc_want=cubic
        ;;
    esac
  fi
  sysctl_backup_once net.ipv4.tcp_congestion_control
  sysctl_write net.ipv4.tcp_congestion_control "$cc_want"
  NETOPT_CC="$cc_want"
}

# 只有确认调度器可用时才改 default_qdisc，避免设备拿不到队列
# 值写 __restore__ 表示回退到系统原始值（从备份中读取）
apply_default_qdisc() {
  qd_want="$1"
  if [ "$qd_want" = "__restore__" ]; then
    if [ -f "$SYSCTL_BAK" ]; then
      qd_orig=$(grep -F "net.core.default_qdisc|" "$SYSCTL_BAK" 2>/dev/null | head -n 1 | cut -d'|' -f2)
    fi
    [ -n "$qd_orig" ] || { log "default_qdisc 无备份可还原，保持现状"; return 0; }
    sysctl_write net.core.default_qdisc "$qd_orig"
    return 0
  fi
  qd_mod_root=${HYPERNET_SYS_MODULE_ROOT:-/sys/module}
  [ -d "$qd_mod_root/sch_$qd_want" ] || [ -d "$qd_mod_root/$qd_want" ] || {
    log "跳过 net.core.default_qdisc=$qd_want：内核未包含该调度器，保持系统默认"
    return 0
  }
  sysctl_backup_once net.core.default_qdisc
  sysctl_write net.core.default_qdisc "$qd_want"
}

# ---------------------------------------------------------------- 配置档

load_config() {
  if [ ! -f "$CONFIG_FILE" ]; then
    write_default_config
    return 0
  fi
  while IFS='=' read -r cfg_k cfg_v || [ -n "$cfg_k" ]; do
    cfg_k=$(printf '%s' "$cfg_k" | tr -d ' \t\r')
    # 配置行允许带行尾注释（"appwatch=on    # bool default=on"），
    # 旧实现只去回车不去注释，结果每个带注释的键都被判成非法值回落到默认，
    # 用户在文件里改的配置等于没生效。
    cfg_v=$(printf '%s' "$cfg_v" | sed 's/#.*$//' | tr -d '\r' | sed 's/[[:space:]]*$//')
    case "$cfg_k" in
      profile) [ -n "$cfg_v" ] && NETOPT_PROFILE="$cfg_v" ;;
      dns_mode) [ -n "$cfg_v" ] && NETOPT_DNS="$cfg_v" ;;
      data_saver) [ -n "$cfg_v" ] && NETOPT_DATA_SAVER="$cfg_v" ;;
      saver_whitelist) NETOPT_SAVER_WHITELIST="$cfg_v" ;;
      video_hz) case "$cfg_v" in
        60|90|120) NETOPT_VIDEO_HZ="$cfg_v" ;;
        0|auto|peak|'') NETOPT_VIDEO_HZ=0 ;;
      esac ;;
      video_long_save) case "$cfg_v" in on|off) NETOPT_VIDEO_LONG_SAVE="$cfg_v" ;; esac ;;
      smart_fps) case "$cfg_v" in auto|on|off) NETOPT_SMART_FPS="$cfg_v" ;; esac ;;
      watchdog) case "$cfg_v" in on|off) NETOPT_WATCHDOG="$cfg_v" ;; esac ;;
      update_block) case "$cfg_v" in on|off) NETOPT_UPDATE="$cfg_v" ;; esac ;;
      ota_spoof) case "$cfg_v" in on|off) NETOPT_OTA_SPOOF="$cfg_v" ;; esac ;;
      joyose) case "$cfg_v" in on|off|auto) NETOPT_JOYOSE="$cfg_v" ;; esac ;;
      avscan) case "$cfg_v" in on|off) NETOPT_AV="$cfg_v" ;; esac ;;
      avscan_interval)
        if is_number "$cfg_v" && [ "$cfg_v" -ge 300 ]; then
          NETOPT_AV_INTERVAL="$cfg_v"
        fi
        ;;
      appwatch) case "$cfg_v" in on|off) NETOPT_APWATCH="$cfg_v" ;; esac ;;
      appwatch_interval)
        if is_number "$cfg_v" && [ "$cfg_v" -ge 10 ]; then
          NETOPT_APWATCH_INTERVAL="$cfg_v"
        fi
        ;;
      appwatch_killbg) case "$cfg_v" in on|off) NETOPT_APWATCH_KILLBG="$cfg_v" ;; esac ;;
      pk_fps) case "$cfg_v" in on|off) NETOPT_PK_FPS="$cfg_v" ;; esac ;;
      push_keep) case "$cfg_v" in on|off) NETOPT_PUSH_KEEP="$cfg_v" ;; esac ;;
      push_pkgs) [ -n "$cfg_v" ] && NETOPT_PUSH_PKGS="$cfg_v" ;;
      telemetry) case "$cfg_v" in on|off) NETOPT_TELEMETRY="$cfg_v" ;; esac ;;
      unlock) case "$cfg_v" in on|off) NETOPT_UNLOCK="$cfg_v" ;; esac ;;
      uperf) case "$cfg_v" in on|off) NETOPT_UPERF="$cfg_v" ;; esac ;;
      gameenhance) case "$cfg_v" in on|off) NETOPT_GAMEENHANCE="$cfg_v" ;; esac ;;
      thermal_unlock) case "$cfg_v" in on|off) NETOPT_THERMAL_UNLOCK="$cfg_v" ;; esac ;;
      thermal_guard)
        case "$cfg_v" in
          off|'') NETOPT_TG_LIMIT=off ;;
          *)
            if is_number "$cfg_v" && [ "$cfg_v" -ge 30 ] && [ "$cfg_v" -le 100 ]; then
              NETOPT_TG_LIMIT="$cfg_v"
            else
              log_warn "thermal_guard 越界值 '$cfg_v'，保留默认 off"
            fi
            ;;
        esac
        ;;
      charge_limit)
        case "$cfg_v" in
          off|'') NETOPT_CHARGE_LIMIT=off ;;
          *)
            if is_number "$cfg_v" && [ "$cfg_v" -ge 60 ] && [ "$cfg_v" -le 95 ]; then
              NETOPT_CHARGE_LIMIT="$cfg_v"
            fi
            ;;
        esac
        ;;
      charge_fullspeed) case "$cfg_v" in on|off) NETOPT_CHARGE_FULLSPEED="$cfg_v" ;; esac ;;
      wifi_power) case "$cfg_v" in on|off|auto) NETOPT_WIFI_MODE="$cfg_v" ;; esac ;;
      watchdog_interval)
        if is_number "$cfg_v" && [ "$cfg_v" -ge 60 ]; then
          NETOPT_WATCHDOG_INTERVAL="$cfg_v"
        fi
        ;;
      log_level)
        case "$cfg_v" in
          debug|info|warn|error) NETOPT_LOG_LEVEL="$cfg_v" ;;
          *) log_warn "log_level 非法值 '$cfg_v'，保留默认 info" ;;
        esac
        ;;
      autoswitch)
        case "$cfg_v" in
          on|off) NETOPT_AUTOSWITCH="$cfg_v" ;;
          *) log_warn "autoswitch 非法值 '$cfg_v'，保留默认 off" ;;
        esac
        ;;
      autoswitch_time)
        case "$cfg_v" in
          on|off) NETOPT_AUTOSWITCH_TIME="$cfg_v" ;;
          *) log_warn "autoswitch_time 非法值 '$cfg_v'，保留默认 off" ;;
        esac
        ;;
      autoswitch_battery)
        case "$cfg_v" in
          on|off) NETOPT_AUTOSWITCH_BATTERY="$cfg_v" ;;
          *) log_warn "autoswitch_battery 非法值 '$cfg_v'，保留默认 off" ;;
        esac
        ;;
      autoswitch_battery_threshold)
        if is_number "$cfg_v" && [ "$cfg_v" -ge 5 ] && [ "$cfg_v" -le 50 ]; then
          NETOPT_AUTOSWITCH_BATTERY_THRESHOLD="$cfg_v"
        else
          log_warn "autoswitch_battery_threshold 越界值 '$cfg_v'，保留默认 20"
        fi
        ;;
      autoswitch_app)
        case "$cfg_v" in
          on|off) NETOPT_AUTOSWITCH_APP="$cfg_v" ;;
          *) log_warn "autoswitch_app 非法值 '$cfg_v'，保留默认 off" ;;
        esac
        ;;
      autoswitch_app_pkgs)
        NETOPT_AUTOSWITCH_APP_PKGS="$cfg_v"
        ;;
      autoswitch_time_rules)
        NETOPT_AUTOSWITCH_TIME_RULES="$cfg_v"
        ;;
      updatecheck)
        case "$cfg_v" in
          on|off) NETOPT_UPDATECHECK="$cfg_v" ;;
          *) log_warn "updatecheck 非法值 '$cfg_v'，保留默认 on" ;;
        esac
        ;;
      update_repo)
        NETOPT_UPDATE_REPO="$cfg_v"
        ;;
      safe_mode)
        case "$cfg_v" in
          0|1) NETOPT_SAFE_MODE="$cfg_v" ;;
        esac
        ;;
      update_stamp)
        [ -n "$cfg_v" ] && NETOPT_UPDATE_STAMP="$cfg_v"
        ;;
      game_fps) case "$cfg_v" in on|off) NETOPT_GAME_FPS="$cfg_v" ;; esac ;;
      game_auto) case "$cfg_v" in on|off) NETOPT_GAME_AUTO="$cfg_v" ;; esac ;;
      game_full_power) case "$cfg_v" in on|off) NETOPT_GAME_FULL_POWER="$cfg_v" ;; esac ;;
      game_list) NETOPT_GAME_LIST="$cfg_v" ;;
      game_cpu_min)
        if is_number "$cfg_v" && [ "$cfg_v" -ge 0 ] && [ "$cfg_v" -le 100 ]; then
          NETOPT_GAME_CPU_MIN="$cfg_v"
        fi
        ;;
      game_gpu_min)
        if is_number "$cfg_v" && [ "$cfg_v" -ge 0 ] && [ "$cfg_v" -le 100 ]; then
          NETOPT_GAME_GPU_MIN="$cfg_v"
        fi
        ;;
      game_model_spoof) NETOPT_GAME_MODEL_SPOOF="$cfg_v" ;;
    esac
  done < "$CONFIG_FILE"
  return 0
}

write_default_config() {
  ensure_dirs
  {
    echo "# 网络与系统调优配置"
    echo "# profile: balanced | powersave | performance | gaming"
    echo "profile=balanced"
    echo "# dns_mode: dotpub | alidns | cloudflare | google | system | <自定义DoT域名>"
    echo "dns_mode=dotpub"
    echo "# data_saver: on | off"
    echo "data_saver=off"
    echo "# saver_whitelist: 流量节省白名单（包名，逗号分隔；开启流量节省时后台数据仍放行）"
    echo "saver_whitelist=com.tencent.mm,com.eg.android.AlipayGphone"
    echo "# video_hz: 0 | 60 | 90 | 120，视频前台时的刷新率上限；0=跟随屏幕峰值（推荐）"
    echo "video_hz=0"
    echo "# video_long_save: on | off，影视剧平台（爱奇艺/腾讯/优酷/Netflix 等）降至 60Hz 省电"
    echo "# smart_fps: auto | on | off，智能刷新率。auto=日常档交给系统按画面回落省电，性能/竞技/峰值锁定时关闭"
    echo "smart_fps=auto"
    echo "video_long_save=on"
    echo "# wifi_power: on | off | auto（auto 跟随当前配置档）"
    echo "wifi_power=auto"
    echo "# watchdog: on | off，开机后低频复核内核参数是否被系统改回"
    echo "watchdog=on"
    echo "# watchdog_interval: 复核间隔秒数，最小 60"
    echo "watchdog_interval=600"
    echo "# update_block: on | off，屏蔽澎湃OS 系统更新检查"
    echo "update_block=on"
    echo "# joyose: on | off | auto，Joyose 云控定制（auto 开机自动匹配机型）"
    echo "joyose=auto"
    echo "# avscan: on | off，安全查杀（开机扫描 + 后台定时复扫，高危进程直接强制停止）"
    echo "avscan=on"
    echo "# avscan_interval: 复扫间隔秒数，最小 300"
    echo "avscan_interval=1800"
    echo "# appwatch: on | off，视频应用适配（前台短视频/视频 App 时锁 90Hz 并压制后台）"
    echo "appwatch=on"
    echo "# appwatch_interval: 前台检测间隔秒数，最小 10，默认 30（间隔太短会反复读系统服务）"
    echo "appwatch_interval=30"
    echo "# appwatch_killbg: on | off，进入视频模式时清理一次后台进程（默认 off，避免误杀后台任务）"
    echo "appwatch_killbg=off"
    echo "# pk_fps: on | off，性能/竞技档解除 PowerKeeper（电量与性能）的帧率与温控降帧限制"
    echo "pk_fps=on"
    echo "# push_keep: on | off，推送/后台保活（Millet 无限制名单 + Greezer + 自启动，防推送延迟与后台冻结）"
    echo "push_keep=on"
    echo "# push_pkgs: 保活包列表（空格分隔），默认 微信/QQ/支付宝/GMS"
    echo "push_pkgs=com.tencent.mm com.tencent.mobileqq com.eg.android.AlipayGphone com.google.android.gms"
    echo "# telemetry: on | off，精简广告与统计组件（MSA 广告 + 统计守护，可随时恢复）"
    echo "telemetry=off"
    echo "# charge_limit: off | 60-95，充电上限（到点停充，减缓电池老化）"
    echo "charge_limit=off"
    echo "# charge_fullspeed: on | off，息屏满速充电（息屏+插电时临时降档降温，把热预算让给充电 IC，亮屏/拔电自动恢复）"
    echo "charge_fullspeed=off"
    echo "# unlock: on | off，电池解锁（屏蔽 BAA 老化 HAL，恢复出厂电压/容量窗口，需重启）"
    echo "unlock=off"
    echo "# uperf: on | off，Uperf 动态调度（per-app 性能调度引擎，运行时接管 CPU/GPU 调频）"
    echo "uperf=on"
    echo "# gameenhance: on | off，游戏增强（视频/音频/触感优化属性）"
    echo "gameenhance=on"
    echo "# thermal_unlock: on | off，温控解锁（解除温控限制，注意发热风险）"
    echo "thermal_unlock=off"
    echo "# log_level: debug | info | warn | error，日志输出级别（默认 info）"
    echo "log_level=info"
    echo "# autoswitch: on | off，自动切档总开关（默认 off）"
    echo "autoswitch=off"
    echo "# autoswitch_time: on | off，按时段自动切档（默认 off）"
    echo "autoswitch_time=off"
    echo "# autoswitch_battery: on | off，按电量自动切档（默认 off）"
    echo "autoswitch_battery=off"
    echo "# autoswitch_battery_threshold: 5-50，电量切档阈值百分比（默认 20）"
    echo "autoswitch_battery_threshold=20"
    echo "# autoswitch_app: on | off，按前台应用自动切档（默认 off）"
    echo "autoswitch_app=off"
    echo "# autoswitch_app_pkgs: 空格分隔包名列表，触发竞技档的应用"
    echo "autoswitch_app_pkgs="
    echo "# autoswitch_time_rules: 时段规则 HH:MM=档位，逗号分隔（按最近一次命中的规则生效）"
    echo "autoswitch_time_rules="
    echo "# updatecheck: on | off，模块自更新检查（默认 on，仅检查不下载）"
    echo "updatecheck=on"
    echo "# update_repo: GitHub 源，格式 owner/repo；留空则跳过检查"
    echo "update_repo="
    echo "# safe_mode: 0 | 1，连续重启保护（自动写入，置 1 时只应用网络参数与 DNS）"
    echo "safe_mode=0"
    echo "# update_stamp: 更新屏蔽使用的版本增量号（留空自动生成同格式高位号）"
    echo "update_stamp="
    echo "# game_fps: on | off，进游戏时把刷新率/调度拉到设备上限，退出还原"
    echo "game_fps=on"
    echo "# game_auto: on | off，未列入游戏清单的应用按引擎库（UE4/Unity/il2cpp 等）自动识别"
    echo "game_auto=on"
    echo "# game_list: 额外游戏包名，空格分隔"
    echo "game_list="
    echo "# game_full_power: on | off，游戏中放开 CPU/GPU 频率上限（Uperf 运行时由它接管）"
    echo "game_full_power=on"
    echo "# game_cpu_min: 0-100，游戏中 CPU 频率下限百分比（默认 50，0=不抬）"
    echo "game_cpu_min=50"
    echo "# game_gpu_min: 0-100，游戏中 GPU 频率下限百分比（默认 0=不动，发热敏感）"
    echo "game_gpu_min=0"
    echo "# game_model_spoof: 机型伪装（默认留空；部分游戏按机型白名单限帧，如 王者锁 90）"
    echo "game_model_spoof="
  } > "$CONFIG_FILE"
  return 0
}

# 当前配置的合法键（唯一真源：save_config 里写出的键）。
# 用户机上可能残留着历史版本写下的键，它们读不进来、也不起作用，
# 留着只会让人以为"还有这个功能"。
config_schema_keys() {
  printf '%s\n' profile dns_mode data_saver saver_whitelist video_hz smart_fps \
    video_long_save wifi_power watchdog watchdog_interval update_block ota_spoof \
    joyose avscan avscan_interval appwatch appwatch_interval appwatch_killbg \
    pk_fps push_keep push_pkgs telemetry charge_limit charge_fullspeed unlock uperf gameenhance \
    thermal_unlock thermal_guard log_level autoswitch autoswitch_time \
    autoswitch_battery autoswitch_battery_threshold autoswitch_app \
    autoswitch_app_pkgs autoswitch_time_rules updatecheck update_repo safe_mode \
    update_stamp game_fps game_auto game_list game_full_power game_cpu_min \
    game_gpu_min game_model_spoof
}

# 清理配置里不属于当前 schema 的键，并去掉重复键。
# 做法不是逐行删——那样会留下"注释指向已删键"的残骸——而是先统计旧键，
# 再用当前内存里的值整份重写（save_config），配置变成干净的规范形态。
# 调用前必须先 load_config，否则会用默认值覆盖用户设置。
config_prune() {
  [ -f "$CONFIG_FILE" ] || { CFGPRUNE_REMOVED=0; CFGPRUNE_DROPPED=""; return 0; }
  cp_keys=$(config_schema_keys)
  cp_removed=0
  cp_dropped=""
  while IFS= read -r cp_line || [ -n "$cp_line" ]; do
    case "$cp_line" in ''|'#'*) continue ;; esac
    case "$cp_line" in *'='*) : ;; *) continue ;; esac
    cp_k=$(printf '%s' "${cp_line%%=*}" | tr -d ' \t\r')
    [ -n "$cp_k" ] || continue
    if ! printf '%s\n' "$cp_keys" | grep -qx "$cp_k"; then
      cp_removed=$((cp_removed + 1))
      case " $cp_dropped " in *" $cp_k "*) : ;; *) cp_dropped="$cp_dropped $cp_k" ;; esac
    fi
  done < "$CONFIG_FILE"
  save_config
  CFGPRUNE_REMOVED=$cp_removed
  CFGPRUNE_DROPPED=$cp_dropped
  [ "$cp_removed" -gt 0 ] && log "配置清理: 删除 $cp_removed 个旧残留键（$cp_dropped ）"
  return 0
}

save_config() {
  ensure_dirs
  {
    echo "# 网络与系统调优配置"
    echo "profile=$NETOPT_PROFILE"
    echo "dns_mode=$NETOPT_DNS"
    echo "data_saver=$NETOPT_DATA_SAVER"
    echo "saver_whitelist=$NETOPT_SAVER_WHITELIST"
    echo "video_hz=$NETOPT_VIDEO_HZ"
    echo "smart_fps=$NETOPT_SMART_FPS"
    echo "video_long_save=$NETOPT_VIDEO_LONG_SAVE"
    echo "wifi_power=$NETOPT_WIFI_MODE"
    echo "watchdog=$NETOPT_WATCHDOG"
    echo "watchdog_interval=$NETOPT_WATCHDOG_INTERVAL"
    echo "update_block=$NETOPT_UPDATE"
    echo "joyose=$NETOPT_JOYOSE"
    echo "avscan=$NETOPT_AV"
    echo "avscan_interval=$NETOPT_AV_INTERVAL"
    echo "appwatch=$NETOPT_APWATCH"
    echo "appwatch_interval=$NETOPT_APWATCH_INTERVAL"
    echo "appwatch_killbg=$NETOPT_APWATCH_KILLBG"
    echo "pk_fps=$NETOPT_PK_FPS"
    echo "push_keep=$NETOPT_PUSH_KEEP"
    echo "push_pkgs=$NETOPT_PUSH_PKGS"
    echo "telemetry=$NETOPT_TELEMETRY"
    echo "charge_limit=$NETOPT_CHARGE_LIMIT"
    echo "charge_fullspeed=$NETOPT_CHARGE_FULLSPEED"
    echo "unlock=$NETOPT_UNLOCK"
    echo "uperf=$NETOPT_UPERF"
    echo "gameenhance=$NETOPT_GAMEENHANCE"
    echo "thermal_unlock=$NETOPT_THERMAL_UNLOCK"
    echo "thermal_guard=$NETOPT_TG_LIMIT    # off|30-100 default=85 温度墙阈值（℃）"
    echo "log_level=$NETOPT_LOG_LEVEL    # enum(debug|info|warn|error) default=info 日志级别"
    echo "autoswitch=$NETOPT_AUTOSWITCH    # bool default=off 自动切档总开关"
    echo "autoswitch_time=$NETOPT_AUTOSWITCH_TIME    # bool default=off 按时段自动切档"
    echo "autoswitch_battery=$NETOPT_AUTOSWITCH_BATTERY    # bool default=off 按电量自动切档"
    echo "autoswitch_battery_threshold=$NETOPT_AUTOSWITCH_BATTERY_THRESHOLD    # int(5-50) default=20 电量切档阈值"
    echo "autoswitch_app=$NETOPT_AUTOSWITCH_APP    # bool default=off 按前台应用自动切档"
    echo "autoswitch_app_pkgs=$NETOPT_AUTOSWITCH_APP_PKGS    # string default= 应用包名列表"
    echo "autoswitch_time_rules=$NETOPT_AUTOSWITCH_TIME_RULES    # string 时段规则 HH:MM=档位,逗号分隔"
    echo "updatecheck=$NETOPT_UPDATECHECK    # bool default=on 自更新检查"
    echo "update_repo=$NETOPT_UPDATE_REPO    # string default= GitHub owner/repo"
    echo "safe_mode=${NETOPT_SAFE_MODE:-0}    # 0|1 连续重启保护"
    echo "update_stamp=${NETOPT_UPDATE_STAMP:-}    # string 更新屏蔽版本号"
    echo "ota_spoof=$NETOPT_OTA_SPOOF    # bool default=off 版本号伪装（仅开机早期生效）"
    echo "game_fps=$NETOPT_GAME_FPS    # bool default=on 游戏帧率全开"
    echo "game_auto=$NETOPT_GAME_AUTO    # bool default=on 引擎库自动识别"
    echo "game_list=$NETOPT_GAME_LIST    # string 额外游戏包名"
    echo "game_full_power=$NETOPT_GAME_FULL_POWER    # bool default=on 游戏中满血上限"
    echo "game_cpu_min=$NETOPT_GAME_CPU_MIN    # int(0-100) default=50 游戏中 CPU 下限"
    echo "game_gpu_min=$NETOPT_GAME_GPU_MIN    # int(0-100) default=0 游戏中 GPU 下限"
    echo "game_model_spoof=$NETOPT_GAME_MODEL_SPOOF    # string 机型伪装"
  } > "$CONFIG_FILE"
}

apply_profile() {
  pf_name="${1:-$NETOPT_PROFILE}"
  pf_silent="${2:-0}"
  pf_file="$NETOPT_MODDIR/profiles/$pf_name.conf"
  if [ ! -f "$pf_file" ]; then
    log "配置档不存在: $pf_file，回退 balanced"
    pf_name=balanced
    pf_file="$NETOPT_MODDIR/profiles/balanced.conf"
    [ -f "$pf_file" ] || { log "缺少所有配置档，终止"; return 1; }
  fi
  [ "$pf_silent" = "1" ] || log "===== 应用配置档: $pf_name ====="
  # 先收集本档定义的全部键，把上一档写过、本档没有的键还原成系统原值
  pf_keys=" "
  while IFS= read -r pf_kline || [ -n "$pf_kline" ]; do
    case "$pf_kline" in ''|'#'*) continue ;; esac
    case "$pf_kline" in *'='*) : ;; *) continue ;; esac
    pf_keys="$pf_keys$(printf '%s' "${pf_kline%%=*}" | tr -d ' \t') "
  done < "$pf_file"
  sysctl_restore_except "$pf_keys"
  pf_user_wifi="$NETOPT_WIFI_MODE"
  NETOPT_ALLOW_LOWER=""
  while IFS= read -r pf_line || [ -n "$pf_line" ]; do
    pf_line=$(printf '%s' "$pf_line" | tr -d '\r')
    case "$pf_line" in ''|'#'*) continue ;; esac
    case "$pf_line" in *'='*) : ;; *) continue ;; esac
    pf_key=$(printf '%s' "${pf_line%%=*}" | tr -d ' \t')
    pf_val=$(printf '%s' "${pf_line#*=}" | sed 's/^[ \t]*//; s/[ \t]*$//')
    case "$pf_key" in
      wifi_powersave)
        if [ "$pf_user_wifi" = "auto" ]; then NETOPT_PROFILE_WIFI="$pf_val"; fi
        continue ;;
      profile_allow_lower) [ "$pf_val" = "1" ] && NETOPT_ALLOW_LOWER=1 ; continue ;;
      joyose_sync) NETOPT_JOYOSE_SYNC="$pf_val" ; continue ;;
      gameenhance_target) NETOPT_GAMEENHANCE_TARGET="$pf_val" ; continue ;;
      thermal_target) NETOPT_THERMAL_TARGET="$pf_val" ; continue ;;
      sys.*) continue ;;   # 调度/频率类参数由 cpu.sh 按档位统一处理
      net.ipv4.tcp_congestion_control) apply_congestion_control "$pf_val" ; continue ;;
      net.core.default_qdisc) apply_default_qdisc "$pf_val" ; continue ;;
    esac
    sysctl_backup_once "$pf_key"
    sysctl_write "$pf_key" "$pf_val"
  done < "$pf_file"
  NETOPT_PROFILE="$pf_name"
  [ "$pf_silent" = "1" ] || log "===== 配置档 $pf_name 应用完成，拥塞控制=${NETOPT_CC:-未知} ====="
  return 0
}

# ---------------------------------------------------------------- 系统设置项

settings_backup_once() {
  st_ns="$1"
  st_name="$2"
  ensure_dirs
  [ -f "$SETTINGS_BAK" ] && grep -qF "$st_ns|$st_name|" "$SETTINGS_BAK" 2>/dev/null && return 0
  st_val=$(settings get "$st_ns" "$st_name" 2>/dev/null)
  [ "$st_val" = "null" ] && st_val=""
  printf '%s|%s|%s\n' "$st_ns" "$st_name" "$st_val" >> "$SETTINGS_BAK" 2>/dev/null
  return 0
}

# 写系统设置项：先读后写，值一致就跳过（每次 settings 调用都是一次 app_process
# 冷启动，切档路径上重复写同样的值会白白多花 1~2 秒）
settings_put_same() {
  sps_ns="$1"
  sps_k="$2"
  sps_v="$3"
  sps_cur=$(settings get "$sps_ns" "$sps_k" 2>/dev/null)
  [ "$sps_cur" = "null" ] && sps_cur=""
  [ "$sps_cur" = "$sps_v" ] && return 0
  settings_backup_once "$sps_ns" "$sps_k"
  settings put "$sps_ns" "$sps_k" "$sps_v" >/dev/null 2>&1
  return 0
}

restore_settings() {
  [ -f "$SETTINGS_BAK" ] || { say "没有系统设置备份，跳过"; return 0; }
  command -v settings >/dev/null 2>&1 || { say "settings 命令不可用，跳过"; return 1; }
  while IFS='|' read -r rt_ns rt_name rt_val || [ -n "$rt_ns" ]; do
    [ -n "$rt_ns" ] || continue
    if [ -z "$rt_val" ]; then
      settings delete "$rt_ns" "$rt_name" >/dev/null 2>&1
    else
      settings put "$rt_ns" "$rt_name" "$rt_val" >/dev/null 2>&1
    fi
    log "还原设置 $rt_ns/$rt_name=${rt_val:-<空>}"
  done < "$SETTINGS_BAK"
  return 0
}

# 把 DNS 模式解析为 DoT 主机名；system/off 不产生主机名
dns_resolve_host() {
  case "$1" in
    dotpub|dnspod) printf 'dot.pub' ;;
    alidns)        printf 'dns.alidns.com' ;;
    cloudflare)   printf 'one.one.one.one' ;;
    google)       printf 'dns.google' ;;
    *)             printf '%s' "$1" ;;
  esac
}

# DoT 加密 DNS，走系统私有 DNS 通道，不改 /etc/hosts、不劫持流量
apply_dns() {
  dns_mode="${1:-$NETOPT_DNS}"
  if ! have_cmd settings; then
    log "settings 命令不可用，跳过 DNS 设置"
    return 1
  fi
  case "$dns_mode" in
    system|off)
      settings_backup_once global private_dns_mode
      settings_backup_once global private_dns_specifier
      settings put global private_dns_mode off >/dev/null 2>&1
      settings delete global private_dns_specifier >/dev/null 2>&1
      log "DNS: 恢复系统默认解析（关闭私有 DNS）"
      ;;
    *)
      dns_host=$(dns_resolve_host "$dns_mode")
      settings_backup_once global private_dns_mode
      settings_backup_once global private_dns_specifier
      settings put global private_dns_specifier "$dns_host" >/dev/null 2>&1
      settings put global private_dns_mode opportunistic >/dev/null 2>&1
      log "DNS: DoT $dns_host (opportunistic，链路不通时系统自动回退普通解析)"
      ;;
  esac
  NETOPT_DNS="$dns_mode"
  return 0
}

# 复核当前私有 DNS 是否与配置一致；被系统重置则按配置重应用
dns_recheck() {
  have_cmd settings || return 0
  cur_mode=$(settings get global private_dns_mode 2>/dev/null)
  cur_spec=$(settings get global private_dns_specifier 2>/dev/null)
  [ "$cur_spec" = "null" ] && cur_spec=""
  case "$NETOPT_DNS" in
    system|off)
      [ "$cur_mode" = "off" ] && return 0
      ;;
    *)
      want_host=$(dns_resolve_host "$NETOPT_DNS")
      if [ "$cur_mode" = "opportunistic" ] && [ "$cur_spec" = "$want_host" ]; then
        return 0
      fi
      ;;
  esac
  log "DNS 被系统改动，按配置重应用: $NETOPT_DNS"
  apply_dns "$NETOPT_DNS"
}

wifi_effective_mode() {
  if [ "$NETOPT_WIFI_MODE" = "auto" ]; then
    printf '%s' "$NETOPT_PROFILE_WIFI"
  else
    printf '%s' "$NETOPT_WIFI_MODE"
  fi
}

apply_wifi_powersave() {
  ws_mode="${1:-$NETOPT_WIFI_MODE}"
  case "$ws_mode" in
    off|on) ws_lock="$ws_mode" ;;
    auto) ws_lock="" ;;
    *) log "WiFi 省电: 保持系统默认(auto)"; return 0 ;;
  esac
  if ! have_cmd iw; then
    log "WiFi 省电: 系统未提供 iw，跳过（不影响其它优化）"
    return 0
  fi
  ensure_dirs
  ws_bak="$BACKUP_DIR/wifi.bak"
  ws_state_file="$NETOPT_DATA/wifi.state"
  ws_ifaces=$(ls /sys/class/net 2>/dev/null | grep '^wlan')
  [ -n "$ws_ifaces" ] || { log "WiFi 省电: 当前无 wlan 接口，跳过"; return 0; }
  for ws_if in $ws_ifaces; do
    # 只在接口已 UP 且 carrier=1（真正连上）时才下发 nl80211 命令。
    # WiFi 关闭、扫描、切换 AP 的窗口期里写 power_save，会让驱动状态机与
    # 上层（wificond/cnss）对不上，是这个模块最容易触发"开 WiFi 就重启"的位置。
    ws_op=$(cat "/sys/class/net/$ws_if/operstate" 2>/dev/null)
    if [ "$ws_op" != "up" ]; then
      log "WiFi 省电: $ws_if 未连接（operstate=${ws_op:-未知}），本次跳过"
      continue
    fi
    ws_carrier=$(cat "/sys/class/net/$ws_if/carrier" 2>/dev/null)
    [ "$ws_carrier" = "1" ] || { log "WiFi 省电: $ws_if 无载波，本次跳过"; continue; }

    # 首次改动前记录系统原始状态，auto 时按记录还原
    if [ ! -f "$ws_bak" ] || ! grep -qF "$ws_if|" "$ws_bak" 2>/dev/null; then
      ws_orig=$(safe_cmd 3 iw dev "$ws_if" get power_save 2>/dev/null | sed -n 's/.*: \(on\|off\).*/\1/p')
      [ -n "$ws_orig" ] && printf '%s|%s\n' "$ws_if" "$ws_orig" >> "$ws_bak" 2>/dev/null
    fi
    if [ -n "$ws_lock" ]; then
      ws_target="$ws_lock"
    else
      ws_target=$(grep -F "$ws_if|" "$ws_bak" 2>/dev/null | head -n 1 | cut -d'|' -f2)
      [ -n "$ws_target" ] || continue
    fi
    # 当前值已经是目标值就不再下发，避免每次切档/开机都重复写驱动
    ws_cur=$(safe_cmd 3 iw dev "$ws_if" get power_save 2>/dev/null | sed -n 's/.*: \(on\|off\).*/\1/p')
    if [ "$ws_cur" = "$ws_target" ]; then
      printf '%s|%s\n' "$ws_if" "$ws_target" > "$ws_state_file" 2>/dev/null
      continue
    fi
    if safe_cmd 3 iw dev "$ws_if" set power_save "$ws_target" >/dev/null 2>&1; then
      log "WiFi 省电: $ws_if power_save=$ws_target"
      printf '%s|%s\n' "$ws_if" "$ws_target" > "$ws_state_file" 2>/dev/null
      # 驱动状态机切换需要时间，留一拍再处理下一个接口
      sleep 1 2>/dev/null || true
    else
      log "WiFi 省电: $ws_if 设置失败（内核/驱动不支持或状态不允许）"
    fi
  done
  return 0
}

apply_data_saver() {
  ds_mode="${1:-$NETOPT_DATA_SAVER}"
  if ! have_cmd cmd; then
    log "流量节省: cmd 命令不可用，跳过（不影响其它优化）"
    return 1
  fi
  case "$ds_mode" in
    on)
      if cmd netpolicy set restrict-background true >/dev/null 2>&1; then
        log "流量节省: 已限制后台数据"
        command -v ds_apply_whitelist >/dev/null 2>&1 && ds_apply_whitelist
      else
        log "流量节省: 限制后台数据失败（系统不支持或需要更高权限）"
      fi
      ;;
    off)
      cmd netpolicy set restrict-background false >/dev/null 2>&1
      log "流量节省: 已允许后台数据"
      ;;
    *) : ;;
  esac
  NETOPT_DATA_SAVER="$ds_mode"
  return 0
}

# ---------------------------------------------------------------- 平台识别

# SoC 平台：骁龙 / 天玑 / 其它（先读 getprop，读不到看 GPU 节点）
soc_vendor() {
  sv_sys="${SOC_SYS:-/sys}"
  sv_hw="$(getprop ro.board.platform 2>/dev/null)"
  sv_soc="$(getprop ro.soc.model 2>/dev/null)"
  sv_mfr="$(getprop ro.soc.manufacturer 2>/dev/null)"
  case "$sv_mfr $sv_soc $sv_hw" in
    *[Qq][Uu][Aa][Ll][Cc][Oo][Mm]*|*qcom*|*sm[0-9]*|*msm[0-9]*|*pineapple*|*kalama*|*sun*|*taro*)
      printf '%s' '骁龙' ;;
    *[Mm]edia[Tt]ek*|*[Mm][Tt][0-9]*|*mt[0-9]*|*dimensity*)
      printf '%s' '天玑' ;;
    *)
      if [ -d "$sv_sys/class/kgsl/kgsl-3d0" ] || [ -d "$sv_sys/class/qcom-battery" ]; then
        printf '%s' '骁龙'
      elif ls "$sv_sys"/class/devfreq/*.mali >/dev/null 2>&1 || [ -d "$sv_sys/class/misc/mali0" ] || [ -d "$sv_sys/class/mtk_charger" ]; then
        printf '%s' '天玑'
      else
        printf '%s' '其它'
      fi
      ;;
  esac
}

# GPU 类型：Adreno(骁龙) / Mali(天玑) / devfreq / 未知
gpu_vendor() {
  sv_sys="${SOC_SYS:-/sys}"
  if [ -d "$sv_sys/class/kgsl/kgsl-3d0" ]; then
    printf '%s' 'Adreno'
  elif ls "$sv_sys"/class/devfreq/*.mali >/dev/null 2>&1 || [ -d "$sv_sys/class/misc/mali0" ]; then
    printf '%s' 'Mali'
  else
    for gv_d in "$sv_sys"/class/devfreq/*; do
      [ -d "$gv_d" ] || continue
      case "$gv_d" in *[Gg][Pp][Uu]*) printf '%s' 'devfreq'; return 0 ;; esac
    done
    printf '%s' '未知'
  fi
}

# 能力标记：节点存在输出 1，否则 0（界面/日志用）
cap_flag() { [ -e "$1" ] && printf '1' || printf '0'; }

# ---------------------------------------------------------------- 状态

# 低频复核守护：周期重应用当前档的内核参数（幂等，无偏离时不写日志），
# 并复核私有 DNS 是否被系统改回；不覆盖用户手动切换的 WiFi / 流量节省。
#
# 旧版这里每次都全量重放档位（含 dumpsys display、pm enable、settings/appops 写入），
# 在游戏前台跑起来会周期性抢占 system_server，表现为"偶尔卡一下"。改成：
#   每轮只做内核参数比对（读节点，值没变不写），显示刷新率、PowerKeeper、
#   推送保活这类重活交给 common/daemon.sh 按更低频率分层执行。
watchdog_tick() {
  load_config
  [ "$NETOPT_WATCHDOG" = "off" ] && return 1
  # 游戏模式进行中不做全量重放：重放会先 cpu_restore_all 再按档位写上限，
  # 等于把游戏满血频率周期性打回日常档，表现为每隔几分钟掉一次帧
  [ -f "$NETOPT_DATA/game.mode" ] && return 0
  apply_profile "$NETOPT_PROFILE" 1
  dns_recheck
  return 0
}

# 兼容旧调用：独立循环已并入统一守护，这里保留入口但只做轻量复核
save_state() {
  ensure_dirs
  {
    echo "profile=$NETOPT_PROFILE"
    echo "dns=$NETOPT_DNS"
    echo "data_saver=$NETOPT_DATA_SAVER"
    echo "saver_whitelist=$NETOPT_SAVER_WHITELIST"
    echo "video_hz=$NETOPT_VIDEO_HZ"
    echo "smart_fps=$NETOPT_SMART_FPS"
    echo "video_long_save=$NETOPT_VIDEO_LONG_SAVE"
    echo "updated=$(date '+%Y-%m-%d %H:%M:%S')"
  } > "$STATE_FILE" 2>/dev/null
  return 0
}

print_status() {
  say "================ 网络状态 ================"
  say "设备      : $(getprop ro.product.model 2>/dev/null) / $(getprop ro.product.device 2>/dev/null)"
  say "系统      : $(getprop ro.mi.os.version.name 2>/dev/null) $(getprop ro.build.version.release 2>/dev/null)"
  say "配置档    : ${NETOPT_PROFILE}"
  say "拥塞控制  : $(sysctl_get net.ipv4.tcp_congestion_control 2>/dev/null)（可用: $(sysctl_get net.ipv4.tcp_available_congestion_control 2>/dev/null)）"
  say "队列调度  : $(sysctl_get net.core.default_qdisc 2>/dev/null)"
  say "收发缓冲  : rmem_max=$(sysctl_get net.core.rmem_max 2>/dev/null) wmem_max=$(sysctl_get net.core.wmem_max 2>/dev/null)"
  say "TCP 缓冲  : rmem=[$(sysctl_get net.ipv4.tcp_rmem 2>/dev/null)] wmem=[$(sysctl_get net.ipv4.tcp_wmem 2>/dev/null)]"
  say "TFO       : $(sysctl_get net.ipv4.tcp_fastopen 2>/dev/null)"
  say "延迟优化  : slow_start_after_idle=$(sysctl_get net.ipv4.tcp_slow_start_after_idle 2>/dev/null) notsent_lowat=$(sysctl_get net.ipv4.tcp_notsent_lowat 2>/dev/null)"
  say "连接队列  : somaxconn=$(sysctl_get net.core.somaxconn 2>/dev/null) backlog=$(sysctl_get net.core.netdev_max_backlog 2>/dev/null)"
  if command -v settings >/dev/null 2>&1; then
    say "私有 DNS  : $(settings get global private_dns_mode 2>/dev/null) / $(settings get global private_dns_specifier 2>/dev/null)"
  fi
  say "WiFi 省电 : ${NETOPT_WIFI_MODE}"
  say "流量节省  : ${NETOPT_DATA_SAVER}"
  say "数据目录  : $NETOPT_DATA"
  say "最近更新  : $(date '+%Y-%m-%d %H:%M:%S')"
  say "=========================================="
}
