#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 充电旁路：充电器直接给主板供电，电池不再充放电。
#
# 不同内核暴露的节点名不一样，这里按"能力探测"逐个尝试：
#   input_suspend=1 / charge_disable=1 / battery_charging_enabled=0 / charging_enabled=0
# 没有任何可用节点就标记不支持，绝不硬写未知路径。开机自动恢复充电，避免
# 旁路状态在重启后继续让电池亏电。

[ -n "${BYPASS_LOADED:-}" ] && return 0
BYPASS_LOADED=1

BP_STATE_FILE="$NETOPT_DATA/bypass.state"
BP_BAK="$BACKUP_DIR/bypass.bak"
BP_SYS="${BP_SYS_ROOT:-/sys/class/power_supply}"

# 扫描全部 power_supply 目录，不同厂商把停充开关放在 battery / bms / charger 下
bp_find_nodes() {
  for bp_dir in "$BP_SYS"/*; do
    [ -d "$bp_dir" ] || continue
    for bp_f in input_suspend charge_disable battery_charging_enabled charging_enabled; do
      [ -w "$bp_dir/$bp_f" ] || continue
      # 写回原值是安全的 no-op，用它确认节点真的可写（只读 sysfs 会在这里被排除）
      bp_probe=$(cat "$bp_dir/$bp_f" 2>/dev/null)
      [ -n "$bp_probe" ] || continue
      if printf '%s\n' "$bp_probe" > "$bp_dir/$bp_f" 2>/dev/null; then
        printf '%s\n' "$bp_dir/$bp_f"
      fi
    done
  done
}

# 每个节点的"停止充电"取值（写 1 表示停的，和写 0 表示停的分开处理）
bp_off_value() {
  case "$1" in
    *battery_charging_enabled|*charging_enabled) printf '0' ;;
    *) printf '1' ;;
  esac
}

bp_restore_values() {
  [ -f "$BP_BAK" ] || return 0
  while IFS='|' read -r bp_p bp_v; do
    [ -n "$bp_p" ] || continue
    [ -w "$bp_p" ] || continue
    printf '%s\n' "$bp_v" > "$bp_p" 2>/dev/null
  done < "$BP_BAK"
  return 0
}

bp_apply_on() {
  ensure_dirs
  bp_nodes=$(bp_find_nodes)
  [ -n "$bp_nodes" ] || return 1
  # 第一次开启时记录原值，关闭按原值还原
  if [ ! -f "$BP_BAK" ]; then
    : > "$BP_BAK"
    for bp_n in $bp_nodes; do
      bp_old=$(cat "$bp_n" 2>/dev/null)
      printf '%s|%s\n' "$bp_n" "$bp_old" >> "$BP_BAK"
    done
  fi
  for bp_n in $bp_nodes; do
    bp_v=$(bp_off_value "$bp_n")
    printf '%s\n' "$bp_v" > "$bp_n" 2>/dev/null
  done
  printf 'on' > "$BP_STATE_FILE" 2>/dev/null
  log "充电旁路: 已开启（$(printf '%s' "$bp_nodes" | wc -w | tr -d ' ') 个节点接管供电）"
  return 0
}

bp_apply_off() {
  bp_restore_values
  rm -f "$BP_STATE_FILE" 2>/dev/null
  log "充电旁路: 已关闭，恢复电池正常充放电"
  return 0
}

bp_on() { [ "$(cat "$BP_STATE_FILE" 2>/dev/null)" = "on" ]; }

bp_tick() {
  bp_on || return 0
  for bp_n in $(bp_find_nodes); do
    bp_v=$(bp_off_value "$bp_n")
    printf '%s\n' "$bp_v" > "$bp_n" 2>/dev/null
  done
  return 0
}

bp_status() {
  bp_nodes=$(bp_find_nodes)
  if [ -n "$bp_nodes" ]; then printf 'BP_SUPPORTED=1\n'; else printf 'BP_SUPPORTED=0\n'; fi
  if bp_on; then printf 'BP_STATE=on\n'; else printf 'BP_STATE=off\n'; fi
  printf 'BP_NODES=%s\n' "$(printf '%s' "$bp_nodes" | tr '\n' ' ' | sed 's/ $//')"
  bp_st=$(cat /sys/class/power_supply/battery/status 2>/dev/null)
  printf 'BP_BAT_STATUS=%s\n' "${bp_st:-—}"
  bp_cur=$(cat /sys/class/power_supply/battery/current_now 2>/dev/null)
  case "$bp_cur" in ''|*[!0-9-]*) bp_cur="—" ;; *) bp_cur=$((bp_cur / 1000)) ;; esac
  printf 'BP_BAT_CURRENT=%s\n' "$bp_cur"
  bp_pct=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)
  printf 'BP_BAT_LEVEL=%s\n' "${bp_pct:-—}"
  return 0
}

bp_set() {
  case "$1" in
    on)
      if bp_apply_on; then
        echo "充电旁路: 已开启（电池停止充放电，整机由充电器供电）"
      else
        echo "充电旁路: 本机没有可用的充电控制节点，无法开启" >&2
        return 1
      fi
      ;;
    off) bp_apply_off; echo "充电旁路: 已关闭，电池恢复充电" ;;
    status|'') bp_status ;;
    *) echo "用法: optctl bypass on|off|status" >&2; return 1 ;;
  esac
  return 0
}
