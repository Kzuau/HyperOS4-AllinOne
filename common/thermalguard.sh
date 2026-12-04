#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 温度墙：在任意机型上按"内核实际暴露的 thermal zone"判断 SoC 温度，
# 超过用户设定的阈值就把各 CPU 簇上限压到当前档位上限的 70%，回落 4℃ 自动恢复。
#
# 为什么用相对百分比而不是绝对频率：
#   不同 SoC 的档位表差别很大，写死 1.4GHz 这种值会让小核被压得过狠、
#   大核又几乎没降。按"当前档位上限 × 比例"压，换机型不用改参数。
#
# 与温控解锁（thermal_unlock）的区别：
#   温控解锁是停掉厂商温控服务（激进、需要重启、适合短时游戏）；
#   温度墙只做频率上限管理，随时可关、不碰系统服务，适合长期开着。

[ -n "${THERMALGUARD_LOADED:-}" ] && return 0
THERMALGUARD_LOADED=1

TG_STATE_FILE="$NETOPT_DATA/thermalguard.state"
TG_RATIO="${NETOPT_TG_RATIO:-75}"

# 从档位配置里取 sys.<key> 的值
tg_profile_pct() {
  tgp_profile="$1"
  tgp_key="$2"
  tgp_file="$NETOPT_MODDIR/profiles/$tgp_profile.conf"
  [ -f "$tgp_file" ] || return 0
  sed -n "s/^sys\.${tgp_key}=//p" "$tgp_file" 2>/dev/null | head -n 1 | tr -d ' \t\r'
}

tg_state_get() {
  sed -n 's/^state=//p' "$TG_STATE_FILE" 2>/dev/null | head -n 1
}

tg_state_set() {
  ensure_dirs
  {
    printf 'state=%s\n' "$1"
    printf 'at=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    printf 'temp=%s\n' "$2"
    printf 'limit=%s\n' "${NETOPT_TG_LIMIT:-off}"
  } > "$TG_STATE_FILE" 2>/dev/null
}

tg_status() {
  ensure_dirs
  tg_limit="${NETOPT_TG_LIMIT:-off}"
  tg_st=$(tg_state_get)
  [ -n "$tg_st" ] || tg_st=normal
  case "$tg_limit" in
    off|'') printf 'TG_LIMIT=off\n'; tg_st=off ;;
    *) printf 'TG_LIMIT=%s\n' "$tg_limit" ;;
  esac
  printf 'TG_STATE=%s\n' "$tg_st"
  tg_read=$(hw_temp_max 2>/dev/null)
  if [ -n "$tg_read" ]; then
    printf 'TG_TEMP=%s\n' "${tg_read%%|*}"
    printf 'TG_ZONE=%s\n' "${tg_read#*|}"
  else
    printf 'TG_TEMP=—\nTG_ZONE=—\n'
  fi
  printf 'TG_RATIO=%s\n' "$TG_RATIO"
  printf 'TG_LAST=%s\n' "$(sed -n 's/^at=//p' "$TG_STATE_FILE" 2>/dev/null | head -n 1)"
  printf 'TG_ZONES=%s\n' "$(hw_thermal_count)"
  printf 'TG_PCT=%s\n' "$(sed -n 's/^pct=//p' "$TG_STATE_FILE" 2>/dev/null | head -n 1)"
}

# 设定阈值：off 或 30~100 的整数（CPU 结温）
tg_set_limit() {
  tg_limit_new="$1"
  case "$tg_limit_new" in
    off|'')
      NETOPT_TG_LIMIT=off
      ensure_dirs; mkdir -p "$BACKUP_DIR" 2>/dev/null
      save_config
      tg_release "关闭温度墙"
      tg_state_set off "—"
      log "温度墙已关闭"
      ;;
    *)
      case "$tg_limit_new" in *[!0-9]*) log_error "温度墙阈值非法: $tg_limit_new"; return 1 ;; esac
      if [ "$tg_limit_new" -lt 30 ] || [ "$tg_limit_new" -gt 100 ]; then
        log_error "温度墙阈值越界(30~100): $tg_limit_new"
        return 1
      fi
      NETOPT_TG_LIMIT="$tg_limit_new"
      ensure_dirs; mkdir -p "$BACKUP_DIR" 2>/dev/null
      save_config
      tg_state_set normal "—"
      log "温度墙阈值设为 ${NETOPT_TG_LIMIT}℃"
      ;;
  esac
  return 0
}

# 触发后要压到的百分比：档位上限与 TG_RATIO 取小，避免本身就严格的档位反而被放宽
tg_calc_pct() {
  tg_prof_max=$(tg_profile_pct "$NETOPT_PROFILE" cpu_max_pct)
  case "$tg_prof_max" in ''|*[!0-9]*) tg_prof_max=100 ;; esac
  tg_target="$TG_RATIO"
  [ "$tg_prof_max" -lt "$tg_target" ] && tg_target="$tg_prof_max"
  printf '%s' "$tg_target"
}

tg_throttle() {
  tg_temp_now="$1"
  tg_quiet="$2"
  tg_target=$(tg_calc_pct)
  cpu_apply_freqs "" "$tg_target" "" "$tg_quiet"
  # 20 秒一轮持续压频时，只有百分比变化才重写状态文件，减少闪存写入
  tg_prev=$(sed -n 's/^pct=//p' "$TG_STATE_FILE" 2>/dev/null | head -n 1)
  if [ "$tg_quiet" = "quiet" ] && [ "$tg_prev" = "$tg_target" ]; then
    return 0
  fi
  tg_state_set throttled "$tg_temp_now"
  printf 'pct=%s\n' "$tg_target" >> "$TG_STATE_FILE" 2>/dev/null
  [ "$tg_quiet" = "quiet" ] || log "温度墙触发：${tg_temp_now}℃ ≥ ${NETOPT_TG_LIMIT}℃，CPU 上限压到 ${tg_target}%"
  return 0
}

tg_release() {
  tg_why="${1:-回落}"
  tg_max=$(tg_profile_pct "$NETOPT_PROFILE" cpu_max_pct)
  tg_min=$(tg_profile_pct "$NETOPT_PROFILE" cpu_min_pct)
  [ -n "$tg_max$tg_min" ] && cpu_apply_freqs "" "$tg_max" "$tg_min"
  tg_state_set normal "—"
  log "温度墙恢复：${tg_why}，CPU 上限回到 ${tg_max:-100}%"
  return 0
}

# 守护每 20 秒调一次：只做比较与一次写入，不常驻轮询
tg_tick() {
  case "${NETOPT_TG_LIMIT:-off}" in
    off|'') return 0 ;;
    *[!0-9]*) return 0 ;;
  esac
  # 游戏模式有自己的分级温控（44/47/50/53℃），两边同时压频率会互相打架：
  # 温度墙 44℃ 就压到 70%，比游戏的 90% 更狠，帧率会直接被拖下去。
  if [ -f "$NETOPT_DATA/game.mode" ]; then
    return 0
  fi
  command -v hw_temp_max >/dev/null 2>&1 || return 0
  tg_read=$(hw_temp_max 2>/dev/null) || return 0
  [ -n "$tg_read" ] || return 0
  tg_temp=${tg_read%%|*}
  tg_st=$(tg_state_get)
  [ -n "$tg_st" ] || tg_st=normal
  if [ "$tg_temp" -ge "$NETOPT_TG_LIMIT" ]; then
    # 超阈值期间每轮都重新压一次：用户切档会把频率抬回去，这里要跟得住。
    # 状态没变时不重复写日志，避免日志被 20 秒一条刷满。
    if [ "$tg_st" = "throttled" ]; then
      tg_throttle "$tg_temp" quiet
    else
      tg_throttle "$tg_temp"
    fi
  elif [ "$tg_temp" -le $((NETOPT_TG_LIMIT - 4)) ] && [ "$tg_st" = "throttled" ]; then
    tg_release "温度回落到 ${tg_temp}℃"
  fi
  return 0
}
