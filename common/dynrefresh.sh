#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 动态刷新率：触摸时升到面板最高，静止 N 秒后降到下限。
#
# 只用通用接口：settings 的 peak/min（所有 Android 11+）+ SurfaceFlinger 1035
# （小米/部分高通机型可用，失败自动退回 settings），不绑定 SoC 或屏幕型号。
# 触摸事件从 /proc/bus/input/devices 自动找触摸节点，用 getevent 只读监听；
# 找不到触摸节点或没有 getevent 时页面会标"不支持"，不会把屏幕卡在最低档。

[ -n "${DYNREFRESH_LOADED:-}" ] && return 0
DYNREFRESH_LOADED=1

DR_CONF="$NETOPT_DATA/dr.conf"
DR_TOUCH="$NETOPT_DATA/dr.touch"
DR_STATE="$NETOPT_DATA/dr.state"
DR_WATCH_FLAG="$NETOPT_DATA/dr.watch"
DR_WATCH_PID="$NETOPT_DATA/dr.watch.pid"
DR_SCHED_PID="$NETOPT_DATA/dr.sched.pid"

dr_conf_load() {
  DR_ENABLED=off
  DR_MIN=60
  DR_MAX=auto
  DR_IDLE=3
  DR_HOLD=4
  [ -f "$DR_CONF" ] || return 0
  while IFS='=' read -r drk drv; do
    case "$drk" in
      enabled) case "$drv" in on|off) DR_ENABLED="$drv" ;; esac ;;
      min) case "$drv" in ''|*[!0-9]*) : ;; *) DR_MIN="$drv" ;; esac ;;
      max) DR_MAX="$drv" ;;
      idle) case "$drv" in ''|*[!0-9]*) : ;; *) DR_IDLE="$drv" ;; esac ;;
      hold) case "$drv" in ''|*[!0-9]*) : ;; *) DR_HOLD="$drv" ;; esac ;;
    esac
  done < "$DR_CONF"
  case "$DR_MIN" in ''|*[!0-9]*) DR_MIN=60 ;; esac
  case "$DR_IDLE" in ''|*[!0-9]*) DR_IDLE=3 ;; esac
  case "$DR_HOLD" in ''|*[!0-9]*) DR_HOLD=4 ;; esac
  return 0
}

dr_conf_save() {
  ensure_dirs
  {
    printf 'enabled=%s\n' "$DR_ENABLED"
    printf 'min=%s\n' "$DR_MIN"
    printf 'max=%s\n' "$DR_MAX"
    printf 'idle=%s\n' "$DR_IDLE"
    printf 'hold=%s\n' "$DR_HOLD"
  } > "$DR_CONF" 2>/dev/null
  return 0
}

# 触摸设备：按 input 设备名关键词匹配，覆盖高通/MTK/各家触控 IC
dr_touch_devices() {
  [ -r /proc/bus/input/devices ] || return 0
  awk '
    /^N: Name=/ {
      name=$0
      hit=0
      if (name ~ /[Tt]ouch|[Tt][Pp]|[Ss]ynaptics|[Gg]oodix|[Ff]ocal|[Nn]ovatek|[Aa]tmel|[Ee]lan|[Cc]ypress|[Mm]elfas|[Hh]ynitron|[Ss]ilead|[Ff]inger|[Ss]touch|[Tt]ouchpanel|[Tt]s|[Ii]litek|[Hh]imax|[Jj]adard|[Cc]hipone|[Ss]itronix|[Zz]initix|[Ii]magis|[Hh]ideep|[Nn][Vv][Tt]|[Ff][Tt][0-9]|[Gg][Tt][0-9]|[Ss]ec_touch|[Ss]amsung/) hit=1
    }
    /^H: Handlers=/ {
      if (hit) {
        n=split($0,a," ")
        for (i=1;i<=n;i++) if (a[i] ~ /^event[0-9]+$/) print "/dev/input/" a[i]
      }
      hit=0
    }' 2>/dev/null | sort -u
}

dr_supported() {
  command -v getevent >/dev/null 2>&1 || return 1
  dr_devs=$(dr_touch_devices)
  [ -n "$dr_devs" ]
}

dr_watch_start() {
  dr_conf_load
  [ "$DR_ENABLED" = "on" ] || return 1
  dr_supported || return 1
  ensure_dirs
  printf '1' > "$DR_WATCH_FLAG" 2>/dev/null
  if [ -f "$DR_WATCH_PID" ]; then
    dr_old=$(cat "$DR_WATCH_PID" 2>/dev/null)
    case "$dr_old" in ''|*[!0-9]*) : ;; *) kill -0 "$dr_old" 2>/dev/null && return 0 ;; esac
  fi
  (
    while [ -f "$DR_WATCH_FLAG" ]; do
      for dr_dev in $(dr_touch_devices); do
        [ -e "$dr_dev" ] || continue
        getevent -q -c 1 "$dr_dev" >/dev/null 2>&1
        date '+%s' > "$DR_TOUCH" 2>/dev/null
        sleep 0.15 2>/dev/null
      done
    done
  ) &
  printf '%s\n' "$!" > "$DR_WATCH_PID" 2>/dev/null
  log "动态刷新: 触摸监听已启动（$(dr_touch_devices | tr '\n' ' ')）"
  return 0
}

# 独立的 2 秒调度循环：守护主循环 15 秒一轮，做不了"松手 3 秒降档"这种粒度
dr_sched_start() {
  [ "$DR_ENABLED" = "on" ] || return 0
  if [ -f "$DR_SCHED_PID" ]; then
    dr_sp=$(cat "$DR_SCHED_PID" 2>/dev/null)
    case "$dr_sp" in ''|*[!0-9]*) : ;; *) kill -0 "$dr_sp" 2>/dev/null && return 0 ;; esac
  fi
  (
    while [ -f "$DR_WATCH_FLAG" ]; do
      dr_tick
      # 息屏后触摸节点不会有事件、刷新率也没人看：把 2 秒轮询放到 15 秒，
      # 否则这块"每秒半次"的循环会成为待机耗电的主要来源之一
      if command -v appwatch_screen_on >/dev/null 2>&1 && ! appwatch_screen_on; then
        sleep 15 2>/dev/null
      else
        sleep 2 2>/dev/null
      fi
    done
  ) &
  printf '%s\n' "$!" > "$DR_SCHED_PID" 2>/dev/null
  return 0
}

dr_watch_stop() {
  rm -f "$DR_WATCH_FLAG" 2>/dev/null
  if [ -f "$DR_SCHED_PID" ]; then
    dr_sp=$(cat "$DR_SCHED_PID" 2>/dev/null)
    case "$dr_sp" in ''|*[!0-9]*) : ;; *) kill "$dr_sp" 2>/dev/null ;; esac
    rm -f "$DR_SCHED_PID" 2>/dev/null
  fi
  if [ -f "$DR_WATCH_PID" ]; then
    dr_pid=$(cat "$DR_WATCH_PID" 2>/dev/null)
    case "$dr_pid" in ''|*[!0-9]*) : ;; *) kill "$dr_pid" 2>/dev/null ;; esac
    rm -f "$DR_WATCH_PID" 2>/dev/null
  fi
  return 0
}

dr_max_rate() {
  drm_panel=$(refresh_max 2>/dev/null)
  case "$drm_panel" in ''|*[!0-9]*) drm_panel=120 ;; esac
  case "$DR_MAX" in
    auto|''|*[!0-9]*) printf '%s' "$drm_panel" ;;
    *)
      # 面板没有的档位按面板最高执行，避免写一个不存在的 185
      if [ "$DR_MAX" -gt "$drm_panel" ] 2>/dev/null; then
        printf '%s' "$drm_panel"
      else
        printf '%s' "$DR_MAX"
      fi
      ;;
  esac
}

# 切到目标刷新率：先写 settings，再用 1035 钉死（只有目标=面板最高时才锁）
dr_apply_rate() {
  dra_t="$1"
  case "$dra_t" in ''|*[!0-9]*) return 1 ;; esac
  have_cmd settings || return 1
  refresh_put system peak_refresh_rate "$dra_t"
  refresh_put system min_refresh_rate "$dra_t"
  refresh_put secure user_refresh_rate "$dra_t"
  refresh_put secure miui_refresh_rate "$dra_t"
  refresh_put system is_smart_fps 0
  dra_max=$(dr_max_rate)
  if [ "$dra_t" -ge "$dra_max" ] 2>/dev/null; then
    command -v sf_lock_rate >/dev/null 2>&1 && sf_lock_rate "$dra_t" || true
  else
    command -v refresh_sf_unlock >/dev/null 2>&1 && refresh_sf_unlock
  fi
  printf '%s' "$dra_t" > "$DR_STATE" 2>/dev/null
  log "动态刷新: 已切到 ${dra_t}Hz"
  return 0
}

dr_status() {
  dr_conf_load
  dr_max=$(dr_max_rate)
  dr_now=$(command -v sf_current_hz >/dev/null 2>&1 && sf_current_hz 2>/dev/null)
  case "$dr_now" in ''|*[!0-9.]*) dr_now="—" ;; *) dr_now=$(printf '%.0f' "$dr_now" 2>/dev/null) ;; esac
  dr_age="—"
  if [ -f "$DR_TOUCH" ]; then
    dr_ts=$(cat "$DR_TOUCH" 2>/dev/null)
    dr_n=$(date '+%s' 2>/dev/null)
    case "$dr_ts$dr_n" in *[!0-9]*) : ;; *) dr_age=$((dr_n - dr_ts)); [ "$dr_age" -lt 0 ] && dr_age=0 ;; esac
  fi
  dr_state=$(cat "$DR_STATE" 2>/dev/null)
  case "$dr_state" in ''|*[!0-9]*) dr_state="—" ;; esac
  printf 'DR_ENABLED=%s\n' "$DR_ENABLED"
  printf 'DR_MIN=%s\n' "$DR_MIN"
  printf 'DR_MAX=%s\n' "$dr_max"
  printf 'DR_MAX_CFG=%s\n' "$DR_MAX"
  printf 'DR_IDLE=%s\n' "$DR_IDLE"
  printf 'DR_HOLD=%s\n' "$DR_HOLD"
  printf 'DR_TOUCH_AGE=%s\n' "$dr_age"
  printf 'DR_CURRENT=%s\n' "$dr_state"
  printf 'DR_NOW_HZ=%s\n' "$dr_now"
  if dr_supported; then printf 'DR_SUPPORTED=1\n'; else printf 'DR_SUPPORTED=0\n'; fi
  printf 'DR_DEVS=%s\n' "$(dr_touch_devices | tr '\n' ' ' | sed 's/ $//')"
  return 0
}

dr_set() {
  dr_conf_load
  case "$1" in
    on)
      if ! dr_supported; then
        log_error "动态刷新: 本机找不到触摸节点或缺少 getevent，无法启用"
        return 1
      fi
      DR_ENABLED=on
      dr_conf_save
      dr_watch_start
      dr_sched_start
      rm -f "$DR_STATE" 2>/dev/null
      log "动态刷新: 已开启（${DR_MIN}Hz ~ $(dr_max_rate)Hz，静止 ${DR_IDLE}s 降档）"
      ;;
    off)
      DR_ENABLED=off
      dr_conf_save
      dr_watch_stop
      rm -f "$DR_STATE" 2>/dev/null
      # 交回档位策略：清掉动态写下的上限/下限，再按当前档位重算
      command -v refresh_apply >/dev/null 2>&1 && refresh_apply "$NETOPT_PROFILE" >/dev/null 2>&1
      log "动态刷新: 已关闭，刷新率交回档位策略"
      ;;
    min)
      case "$2" in ''|*[!0-9]*) log_error "下限非法: $2"; return 1 ;; esac
      [ "$2" -ge 30 ] && [ "$2" -le 120 ] || { log_error "下限范围 30-120"; return 1; }
      DR_MIN="$2"; dr_conf_save; log "动态刷新: 下限 ${DR_MIN}Hz"
      ;;
    max)
      case "$2" in auto|'') DR_MAX=auto ;; *[!0-9]*) log_error "上限非法: $2"; return 1 ;; *) DR_MAX="$2" ;; esac
      dr_conf_save; log "动态刷新: 上限 $(dr_max_rate)Hz"
      ;;
    idle)
      case "$2" in ''|*[!0-9]*) log_error "静止时长非法: $2"; return 1 ;; esac
      [ "$2" -ge 1 ] && [ "$2" -le 30 ] || { log_error "静止时长 1-30 秒"; return 1; }
      DR_IDLE="$2"; dr_conf_save; log "动态刷新: 静止 ${DR_IDLE}s 降档"
      ;;
    hold)
      case "$2" in ''|*[!0-9]*) log_error "触控保持非法: $2"; return 1 ;; esac
      [ "$2" -ge 1 ] && [ "$2" -le 15 ] || { log_error "触控保持 1-15 秒"; return 1; }
      DR_HOLD="$2"; dr_conf_save; log "动态刷新: 触控后保持 ${DR_HOLD}s"
      ;;
    *) log_error "用法: optctl dynrefresh on|off|min <30-120>|max <auto|Hz>|idle <1-30>|hold <1-15>"; return 1 ;;
  esac
  return 0
}

# 守护每 15 秒调用：根据"最近触摸时间"在最高与下限之间切换
dr_tick() {
  dr_conf_load
  [ "$DR_ENABLED" = "on" ] || return 0
  dr_supported || return 0
  [ -f "$DR_WATCH_FLAG" ] || return 0
  if command -v appwatch_screen_on >/dev/null 2>&1 && ! appwatch_screen_on; then
    return 0
  fi
  # 游戏/视频模式有自己的刷新策略，动态刷新让位，避免两套策略互相覆盖
  [ -f "$NETOPT_DATA/game.mode" ] && return 0
  [ -f "$NETOPT_DATA/video.mode" ] && return 0
  dr_watch_start >/dev/null 2>&1

  dr_now=$(date '+%s' 2>/dev/null)
  case "$dr_now" in ''|*[!0-9]*) return 0 ;; esac
  dr_ts=$(cat "$DR_TOUCH" 2>/dev/null)
  case "$dr_ts" in ''|*[!0-9]*) dr_ts=0 ;; esac
  dr_age=$((dr_now - dr_ts))

  if [ "$dr_age" -le "$DR_HOLD" ]; then
    dr_target=$(dr_max_rate)
  elif [ "$dr_age" -ge "$DR_IDLE" ]; then
    dr_target="$DR_MIN"
  else
    return 0
  fi
  case "$dr_target" in ''|*[!0-9]*) return 0 ;; esac
  dr_last=$(cat "$DR_STATE" 2>/dev/null)
  [ "$dr_last" = "$dr_target" ] && return 0
  dr_apply_rate "$dr_target"
  return 0
}
