#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 电池解锁：拦截小米 BAA 老化服务（锁压锁容），恢复出厂充电电压/容量窗口
#
# 参考了 XiaomiBatteryUnlock / 解除米系电池锁压锁容 两个模块的实现思路：
#   - 小米的 vendor.xiaomi.hardware.batteryantiaging-service（BAA）会随循环次数
#     逐步压低充电截止电压（锁压）与可用容量（锁容），这是"电池老化"锁的来源；
#   - 屏蔽该 HAL（bind mount 空文件）、停 init 服务、清缓存、删 persist 标记；
#   - 把内核 xm_power 驱动里的老化/容量锁参数归零；
#   - 把 charge_full（fcc）与最大充电电压（fv）恢复到出厂设计值（硬性不超过设计值）；
#   - 关闭 double85 充电锁。
#
# 安全约束：默认关闭；所有写入先备份；fcc/fv 永远不超过设计值；
#           不伪造循环次数（那是纯显示欺骗，不改变硬件状态）。

[ -n "${BU_LOADED:-}" ] && return 0
BU_LOADED=1

BU_DATA="$NETOPT_DATA"
BU_BAK="$BACKUP_DIR/unlock.bak"
BU_TARGETS="$NETOPT_DATA/unlock_targets"
BU_SERVICES="$NETOPT_DATA/unlock_services"
BU_SYS="${UNLOCK_SYS_ROOT:-/sys}"
BU_VROOT="${UNLOCK_VROOT:-}"
BU_NULL="${UNLOCK_NULL:-/dev/.hyperos4_unlock_null}"
BU_XML="$BU_NULL.xml"
BU_JSON="$BU_NULL.json"
BU_RC="$BU_NULL.rc"

bu_is_aging_name() {
  bia_n=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
  case "$bia_n" in
    *antiaging*|*anti_aging*|*batteryaging*|*battaging*|*baa-service*|*baa_service*|*baa-charger*|*baa_charger*) return 0 ;;
  esac
  return 1
}

# 发现设备上的老化组件（二元/rc/manifest/策略目录），输出绝对路径
bu_find_files() {
  for bud in "$BU_VROOT/vendor/bin/hw" "$BU_VROOT/odm/bin/hw" "$BU_VROOT/vendor/bin" "$BU_VROOT/odm/bin" \
             "$BU_VROOT/vendor/etc/init" "$BU_VROOT/odm/etc/init" "$BU_VROOT/product/etc/init" "$BU_VROOT/system_ext/etc/init" \
             "$BU_VROOT/vendor/etc" "$BU_VROOT/odm/etc" "$BU_VROOT/vendor/etc/charger" "$BU_VROOT/odm/etc/charger"; do
    [ -d "$bud" ] || continue
    for buf in "$bud"/*; do
      [ -f "$buf" ] || continue
      bu_is_aging_name "$(basename "$buf")" && echo "$buf"
    done
  done
  for bud in "$BU_VROOT"/vendor/etc/*antiaging* "$BU_VROOT"/odm/etc/*antiaging* "$BU_VROOT"/vendor/etc/*batteryaging* "$BU_VROOT"/odm/etc/*batteryaging*; do
    [ -d "$bud" ] || continue
    for buf in "$bud"/*; do
      [ -f "$buf" ] && echo "$buf"
    done
  done
  for bud in "$BU_VROOT/vendor/etc/vintf/manifest" "$BU_VROOT/odm/etc/vintf/manifest"; do
    [ -d "$bud" ] || continue
    for buf in "$bud"/*; do
      [ -f "$buf" ] || continue
      bu_is_aging_name "$(basename "$buf")" && echo "$buf"
    done
  done
}

bu_prepare_stubs() {
  ensure_dirs
  : > "$BU_NULL" 2>/dev/null || BU_NULL="$BU_DATA/unlock_null"
  : > "$BU_NULL" 2>/dev/null
  {
    echo '<?xml version="1.0" encoding="utf-8"?>'
    echo '<manifest version="1.0" type="device"/>'
  } > "$BU_XML" 2>/dev/null
  echo '{}' > "$BU_JSON" 2>/dev/null
  echo '# masked by hyperos4_opt unlock' > "$BU_RC" 2>/dev/null
  chmod 644 "$BU_NULL" "$BU_XML" "$BU_JSON" "$BU_RC" 2>/dev/null
}

# 用空/合法空内容 bind mount 覆盖目标；对 init(PID 1) 命名空间优先
bu_mask_file() {
  bmf_f="$1"
  [ -f "$bmf_f" ] || return 1
  bu_prepare_stubs
  bmf_src="$BU_NULL"
  case "$bmf_f" in
    *.xml) bmf_src="$BU_XML" ;;
    *.json) bmf_src="$BU_JSON" ;;
    *.rc) bmf_src="$BU_RC" ;;
  esac
  if have_cmd nsenter; then
    nsenter -t 1 -m -- mount --bind "$bmf_src" "$bmf_f" 2>/dev/null && return 0
  fi
  mount --bind "$bmf_src" "$bmf_f" 2>/dev/null && return 0
  return 1
}

# 记录 init 服务名（必须在屏蔽 rc 前解析）
bu_collect_services() {
  : > "$BU_SERVICES" 2>/dev/null
  for burc in "$BU_VROOT"/vendor/etc/init/*antiaging*.rc "$BU_VROOT"/odm/etc/init/*antiaging*.rc \
              "$BU_VROOT"/vendor/etc/init/*batteryaging*.rc "$BU_VROOT"/odm/etc/init/*batteryaging*.rc; do
    [ -f "$burc" ] || continue
    awk '/^service[ \t]+/{print $2}' "$burc" 2>/dev/null >> "$BU_SERVICES"
  done
  grep -qx 'batteryantiaging' "$BU_SERVICES" 2>/dev/null || echo batteryantiaging >> "$BU_SERVICES"
  grep -qx 'BAA-charger' "$BU_SERVICES" 2>/dev/null || echo BAA-charger >> "$BU_SERVICES"
}

# 这里以前用 kill -9 把所有老化 HAL 进程强杀，这是「模块一开就自动重启」的
# 主要来源：HAL 被 SIGKILL 后，注册在上面的 charger / BatteryService 会拿到
# 一个死掉的 binder，下一次查询电量就触发服务崩溃，system_server 连带被 watchdog
# 拉起，表现为软重启。现在只做优雅停机（ctl.stop 走 SIGTERM，init 会正常回收），
# 早期阶段 HAL 还没起来时什么都不做。
bu_kill_hal() {
  bu_stop_services
}

bu_stop_services() {
  [ -f "$BU_SERVICES" ] || return 0
  # 临时 Root 会话：系统已完整启动，充电链路客户端全部在线。
  # 此时 stop 老化/BAA 服务，插充电器后充电 HAL 向它发起 binder 协商拿到死链路，
  # vendor HAL 崩溃循环，init 对 critical 服务连续崩溃 4 次会直接重启设备——
  # 这就是"一插充电器就重启"的触发链。临时会话只保留节点写入，服务一律不停。
  if command -v session_temp_runtime >/dev/null 2>&1 && session_temp_runtime; then
    log "电池解锁: 临时会话跳过 stop 服务（插充电器时充电 HAL 会向这些服务协商，停了就是重启）"
    return 0
  fi
  for bus in $(cat "$BU_SERVICES" 2>/dev/null); do
    [ -n "$bus" ] || continue
    # 只允许停止名字里带老化语义的服务；充电/电量/热管理主服务一律不碰
    bus_low=$(printf '%s' "$bus" | tr 'A-Z' 'a-z')
    case "$bus_low" in
      # 只认真正的"老化"语义：BAA-charger 这类带 charger 的充电协商服务必须放过，
      # 停掉它充电 IC 就谈不成高压直充，真机表现为插原装充电器只有 7W。
      *charger*)
        case "$bus_low" in
          *charger_aging*|*aging*charger*) : ;;
          *) log_warn "电池解锁: 拒绝停止充电链路服务 $bus"; continue ;;
        esac
        ;;
      *antiaging*|*anti_aging*|*batteryaging*|*battaging*|*baa*) : ;;
      *) log_warn "电池解锁: 拒绝停止非老化服务 $bus"; continue ;;
    esac
    if command -v safe_stop_service >/dev/null 2>&1; then
      safe_stop_service "$bus" && log "电池解锁: 已 stop 服务 $bus"
    else
      setprop ctl.stop "$bus" >/dev/null 2>&1 && log "电池解锁: 已 stop 服务 $bus"
    fi
  done
}

bu_clear_cache() {
  for bcd in "$BU_VROOT/data/vendor/batteryantiaging" "$BU_VROOT/data/misc/batteryantiaging" "$BU_VROOT/data/system/batteryantiaging"; do
    [ -d "$bcd" ] || continue
    rm -rf "$bcd"/* 2>/dev/null && log "电池解锁: 已清理缓存 $bcd"
  done
  resetprop --delete persist.vendor.batteryantiaging 2>/dev/null
}

bu_bak_once() {
  bbo_path="$1"
  ensure_dirs
  [ -f "$BU_BAK" ] && grep -qF "$bbo_path|" "$BU_BAK" 2>/dev/null && return 0
  bbo_val=$(cat "$bbo_path" 2>/dev/null | tr -d ' \r\n')
  [ -n "$bbo_val" ] || return 0
  printf '%s|%s\n' "$bbo_path" "$bbo_val" >> "$BU_BAK" 2>/dev/null
}

bu_write_node() {
  bwn_path="$1"
  bwn_val="$2"
  [ -e "$bwn_path" ] || return 1
  bwn_cur=$(cat "$bwn_path" 2>/dev/null | tr -d ' \r\n')
  [ "$bwn_cur" = "$bwn_val" ] && return 0
  bu_bak_once "$bwn_path"
  [ -w "$bwn_path" ] || chmod 644 "$bwn_path" 2>/dev/null
  if printf '%s\n' "$bwn_val" > "$bwn_path" 2>/dev/null; then
    log "电池解锁: $bwn_path $bwn_cur -> $bwn_val"
    return 0
  fi
  log "电池解锁: 节点不可写 $bwn_path"
  return 1
}

# 内核老化参数归零（xm_power / qcom-battery 等）
bu_zero_aging() {
  for bzd in "$BU_SYS/class/xm_power/fg_master" "$BU_SYS/class/xm_power/fuelgauge/strategy_fg" \
             "$BU_SYS/class/xm_power/charger" "$BU_SYS/class/qcom-battery" "$BU_SYS/module/xm_power/parameters" \
             "$BU_SYS/class/mtk_charger" "$BU_SYS/class/mtk_battery" "$BU_SYS/module/mtk_charger/parameters" \
             "$BU_SYS/class/power_supply/battery"; do
    [ -d "$bzd" ] || continue
    for bzf in "$bzd"/*; do
      [ -f "$bzf" ] || continue
      case "$(basename "$bzf")" in
        *aged*|*aging*|*dec_by_cc*|*count_level*|*adapt_power*|*delta_fv*|*cap_lock*|*lock_cap*|*capacity_lock*|*dynamic_fv*) ;;
        *) continue ;;
      esac
      bzv=$(cat "$bzf" 2>/dev/null | tr -d ' \r\n')
      case "$bzv" in ''|*[!0-9]*) continue ;; esac
      [ "$bzv" = "0" ] && continue
      bu_write_node "$bzf" 0
    done
  done
}

# 容量 fcc 恢复到设计值（硬性不超过设计值，且只在当前明显低于设计值时动）
bu_restore_fcc() {
  brf_d=$(cat "$BU_SYS/class/power_supply/bms/charge_full_design" 2>/dev/null)
  [ -n "$brf_d" ] || brf_d=$(cat "$BU_SYS/class/power_supply/battery/charge_full_design" 2>/dev/null)
  case "$brf_d" in ''|*[!0-9]*) return 0 ;; esac
  # 合理范围 1000~20000mAh（uAh），防单位不符写坏
  [ "$brf_d" -ge 1000000 ] && [ "$brf_d" -le 30000000 ] || return 0
  for brf_n in "$BU_SYS/class/xm_power/fg_master/fcc" "$BU_SYS/class/xm_power/fg_master/charge_full" \
               "$BU_SYS/class/power_supply/bms/charge_full" "$BU_SYS/class/power_supply/battery/charge_full" \
               "$BU_SYS/class/mtk_battery/charge_full" "$BU_SYS/class/mtk_charger/charge_full"; do
    [ -e "$brf_n" ] || continue
    brf_c=$(cat "$brf_n" 2>/dev/null | tr -d ' \r\n')
    case "$brf_c" in ''|*[!0-9]*) continue ;; esac
    if [ "$brf_c" -ge 1000000 ]; then
      brf_want=$brf_d; brf_lim=$((brf_d * 95 / 100))
    elif [ "$brf_c" -ge 1000 ]; then
      brf_want=$((brf_d / 1000)); brf_lim=$((brf_d / 1000 * 95 / 100))
    else
      continue
    fi
    [ "$brf_want" -gt "$brf_d" ] && brf_want=$brf_d
    [ "$brf_c" -lt "$brf_lim" ] && bu_write_node "$brf_n" "$brf_want"
  done
}

# 充电截止电压恢复到设计值（硬性不超过设计值）
bu_restore_fv() {
  bvf_d=$(cat "$BU_SYS/class/power_supply/battery/voltage_max_design" 2>/dev/null)
  [ -n "$bvf_d" ] || bvf_d=$(cat "$BU_SYS/class/power_supply/bms/voltage_max_design" 2>/dev/null)
  case "$bvf_d" in ''|*[!0-9]*) return 0 ;; esac
  [ "$bvf_d" -ge 3500000 ] && [ "$bvf_d" -le 4600000 ] || return 0
  for bvf_n in "$BU_SYS/class/xm_power/fuelgauge/strategy_fg/max_life_vol" \
               "$BU_SYS/class/xm_power/fg_master/dynamic_fv" "$BU_SYS/class/xm_power/fg_master/fv" \
               "$BU_SYS/class/xm_power/charger/fv" \
               "$BU_SYS/class/power_supply/battery/constant_charge_voltage_max" \
               "$BU_SYS/class/power_supply/battery/voltage_max" "$BU_SYS/class/mtk_charger/cv"; do
    [ -e "$bvf_n" ] || continue
    bvf_c=$(cat "$bvf_n" 2>/dev/null | tr -d ' \r\n')
    case "$bvf_c" in ''|*[!0-9]*) continue ;; esac
    if [ "$bvf_c" -ge 2500000 ] && [ "$bvf_c" -le 5000000 ]; then
      bvf_want=$bvf_d
    elif [ "$bvf_c" -ge 2500 ] && [ "$bvf_c" -le 5000 ]; then
      bvf_want=$((bvf_d / 1000))
    else
      continue
    fi
    [ "$bvf_want" -gt "$bvf_d" ] && bvf_want=$bvf_d
    [ "$bvf_c" -lt "$bvf_want" ] && bu_write_node "$bvf_n" "$bvf_want"
  done
}

# 关闭 double85 充电锁（小米 85% 限制）
bu_double85_off() {
  # 节点存在就处理（骁龙专有，天玑没有就自然跳过）
  for bdn in "$BU_SYS/class/qcom-battery/double85" "$BU_SYS/class/xm_power/charger/double85"; do
    [ -e "$bdn" ] && bu_write_node "$bdn" 0
  done
  if [ -e "$BU_SYS/class/qcom-battery" ] || [ "$(soc_vendor)" = "骁龙" ]; then
    resetprop persist.sys.charger.double85 0 2>/dev/null
  fi
}

# 运行期应用（service 阶段）：HAL 屏蔽已在 post-fs-data 完成
bu_apply_runtime() {
  ensure_dirs
  # 没有任何可操作的老化节点时给出明确提示，避免"开了但没反应"
  if [ ! -d "$BU_SYS/class/xm_power" ] && [ ! -d "$BU_SYS/class/mtk_charger" ] \
     && [ ! -d "$BU_SYS/class/qcom-battery" ] && [ ! -e "$BU_SYS/class/power_supply/battery/cycle_count" ]; then
    log "电池解锁: 未发现老化相关节点（内核未开放或非小米机型），已跳过"
  fi
  bu_stop_services   # bu_kill_hal 已是它的别名，不再重复调用
  bu_clear_cache
  bu_zero_aging
  bu_restore_fcc
  bu_restore_fv
  bu_double85_off
  log "电池解锁: 运行期处理完成（老化参数归零/FCC/FV/double85）"
}

# post-fs-data 早期：屏蔽 HAL 文件、停服务、杀进程（须在 class_start hal 前）
bu_apply_early() {
  ensure_dirs
  bu_collect_services
  bu_n=0
  # 临时 Root 会话里 HAL 已经起来了，这时把它的配置文件 bind 成桩，
  # init 下次重启该 HAL 就会读到空策略、binder 反复重连，是"一开模块就重启"的来源。
  # 所以临时会话只做节点写入 + 优雅停服务，不做挂载屏蔽。
  if [ "${NETOPT_SESSION_TEMP:-0}" = "1" ]; then
    log "电池解锁: 临时会话跳过 HAL bind 屏蔽（避免 init 重启 HAL 时读空策略）"
  else
    bu_prepare_stubs
    : > "$BU_TARGETS" 2>/dev/null
    for buf in $(bu_find_files | sort -u); do
      case "$buf" in *.xml|*.json) ;; *) bu_mask_file "$buf" && bu_n=$((bu_n + 1)) ;; esac
      echo "$buf" >> "$BU_TARGETS"
    done
    # 策略目录里的 json/xml 也屏蔽
    for buf in $(bu_find_files | sort -u); do
      case "$buf" in *.xml|*.json) bu_mask_file "$buf" && bu_n=$((bu_n + 1)) ;; esac
    done
  fi
  bu_stop_services   # bu_kill_hal 已是它的别名，不再重复调用
  bu_clear_cache
  log "电池解锁: 早期屏蔽完成，目标 $bu_n 个"
}

# 还原：解除 bind、恢复节点与属性
bu_restore() {
  if [ -f "$BU_TARGETS" ]; then
    while IFS= read -r brt_f; do
      [ -n "$brt_f" ] || continue
      umount "$brt_f" 2>/dev/null || \
        { have_cmd nsenter && nsenter -t 1 -m -- umount "$brt_f" 2>/dev/null; } || true
    done < "$BU_TARGETS"
    : > "$BU_TARGETS" 2>/dev/null
  fi
  if [ -f "$BU_BAK" ]; then
    while IFS='|' read -r btr_path btr_val || [ -n "$btr_path" ]; do
      [ -n "$btr_path" ] || continue
      [ -e "$btr_path" ] || continue
      [ -n "$btr_val" ] || continue
      { printf '%s\n' "$btr_val" > "$btr_path"; } 2>/dev/null || true
    done < "$BU_BAK"
    : > "$BU_BAK" 2>/dev/null
  fi
  resetprop --delete persist.sys.charger.double85 2>/dev/null
  log "电池解锁: 已还原"
}

bu_state_word() {
  case "$NETOPT_UNLOCK" in
    on) printf '%s' 'on' ;;
    *) printf '%s' 'off' ;;
  esac
}

# 状态摘要：HAL 是否还在、fcc 比例
bu_status_summary() {
  bss_pid=""
  for bsp in $(pgrep -f 'batteryantiaging|battantiaging' 2>/dev/null); do
    bsc=$(tr '\0' '\n' < "/proc/$bsp/cmdline" 2>/dev/null | head -n 1)
    case "$(basename "${bsc:-}")" in
      *batteryantiaging*|*battantiaging*) bss_pid="$bsp"; break ;;
    esac
  done
  bss_fcc=$(cat "$BU_SYS/class/xm_power/fg_master/fcc" 2>/dev/null)
  [ -n "$bss_fcc" ] || bss_fcc=$(cat "$BU_SYS/class/power_supply/bms/charge_full" 2>/dev/null)
  [ -n "$bss_fcc" ] || bss_fcc=$(cat "$BU_SYS/class/power_supply/battery/charge_full" 2>/dev/null)
  [ -n "$bss_fcc" ] || bss_fcc=$(cat "$BU_SYS/class/mtk_battery/charge_full" 2>/dev/null)
  bss_d=$(cat "$BU_SYS/class/power_supply/bms/charge_full_design" 2>/dev/null)
  [ -n "$bss_d" ] || bss_d=$(cat "$BU_SYS/class/power_supply/battery/charge_full_design" 2>/dev/null)
  bss_ratio=""
  if [ -n "$bss_fcc" ] && [ -n "$bss_d" ]; then
    case "$bss_fcc$bss_d" in
      *[!0-9]*) ;;
      *) [ "$bss_d" -gt 0 ] 2>/dev/null && bss_ratio=$((bss_fcc * 100 / bss_d)) ;;
    esac
  fi
  printf '%s|%s|%s|%s' "${bss_pid:-none}" "${bss_ratio:-?}" "${bss_d:-?}" "$(soc_vendor)"
}
