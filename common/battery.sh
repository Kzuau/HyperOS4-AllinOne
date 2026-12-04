#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 电池养护：真实容量/健康度读取 + 充电上限停充（减缓老化）
#
# 说明：电池不存在可"解锁"的隐藏容量。改 charge_full 只是骗电量计，
#       会造成充不满、电量跳变甚至突然关机，本模块不做。
#       这里提供的是真实可逆的两件事：
#       1) 读取设计容量 / 当前满容量 / 健康度 / 循环次数 / 温度；
#       2) 充电上限（如 80%）：到阈值停充，低于阈值 5% 再恢复充电，
#          减少满电高压停留时间，这是真正能延缓老化的做法。

[ -n "${BATTERY_LOADED:-}" ] && return 0
BATTERY_LOADED=1

BAT_SYS="${BAT_SYS_ROOT:-/sys/class/power_supply}"
BAT_CLASS="${BAT_CLASS_ROOT:-/sys/class}"
BAT_BAK="$BACKUP_DIR/battery.bak"
BAT_STATE_FILE="$NETOPT_DATA/battery.state"

# 找到电池节点目录（battery / bms / BAT0 都见过）
battery_dir() {
  for bd in "$BAT_SYS/battery" "$BAT_SYS/bms" "$BAT_SYS/BAT0" "$BAT_SYS/BAT1"; do
    [ -d "$bd" ] || continue
    # 目录存在不代表是主电池：有些机型 battery/ 是空壳，真正数据在 bms/
    { [ -f "$bd/capacity" ] || [ -f "$bd/charge_full" ] || [ -f "$bd/charge_full_design" ]; } || continue
    printf '%s' "$bd"; return 0
  done
  for bd in "$BAT_SYS"/*; do
    [ -d "$bd" ] || continue
    case "$(basename "$bd")" in
      ac*|usb*|wireless*|dc*|main*|pcb*) continue ;;
    esac
    if [ -f "$bd/capacity" ] || [ -f "$bd/charge_full" ]; then
      printf '%s' "$bd"; return 0
    fi
  done
  return 1
}

battery_read() {
  # 参数：节点名；返回数值或空
  br_dir=$(battery_dir 2>/dev/null)
  [ -n "$br_dir" ] || return 1
  [ -f "$br_dir/$1" ] || return 1
  cat "$br_dir/$1" 2>/dev/null | tr -d ' \r\n'
}

# 设计容量与当前满容量（µAh → mAh，取整）
battery_design_mah() {
  bdm=$(battery_read charge_full_design)
  case "$bdm" in ''|*[!0-9]*) bdm=$(battery_read energy_full_design) ;; esac
  case "$bdm" in ''|*[!0-9]*) return 1 ;; esac
  battery_mah_of "$bdm"
}

# 内核上报单位不统一：多数是 µAh（5000000），个别直接 mAh（5000）。
# 以 20000 为界判断，避免把 5000mAh 算成 5mAh。
battery_mah_of() {
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  if [ "$1" -lt 20000 ]; then
    printf '%s' "$1"
  else
    printf '%s' $(( $1 / 1000 ))
  fi
}

battery_full_mah() {
  bfm=$(battery_read charge_full)
  case "$bfm" in ''|*[!0-9]*) bfm=$(battery_read energy_full) ;; esac
  case "$bfm" in ''|*[!0-9]*) return 1 ;; esac
  battery_mah_of "$bfm"
}

# 健康度 = 当前满容量 / 设计容量（%），读不到返回空
battery_health_pct() {
  bhp_d=$(battery_design_mah) || return 1
  bhp_f=$(battery_full_mah) || return 1
  [ "$bhp_d" -gt 0 ] 2>/dev/null || return 1
  printf '%s' $((bhp_f * 100 / bhp_d))
}

battery_capacity() { battery_read capacity; }

battery_temp_c() {
  bt_t=$(battery_read temp)
  case "$bt_t" in ''|*[!0-9-]*) return 1 ;; esac
  # 多数内核 0.1℃，个别直接摄氏度
  if [ "$bt_t" -gt 200 ] 2>/dev/null; then
    printf '%s' $((bt_t / 10))
  else
    printf '%s' "$bt_t"
  fi
}

battery_status() { battery_read status; }

# 是否在充电（电源适配器/无线/USB 任一 online=1）
battery_plugged() {
  # 先认常见名，再扫全部 power_supply：部分机型用 dc / main / pcb 命名
  for bpv in ac usb wireless dc main pcb; do
    [ -f "$BAT_SYS/$bpv/online" ] || continue
    [ "$(cat "$BAT_SYS/$bpv/online" 2>/dev/null | tr -d ' \r\n')" = "1" ] && return 0
  done
  for bpv in "$BAT_SYS"/*; do
    [ -d "$bpv" ] || continue
    case "$(basename "$bpv")" in battery|bms|BAT0|BAT1) continue ;; esac
    [ -f "$bpv/online" ] || continue
    [ "$(cat "$bpv/online" 2>/dev/null | tr -d ' \r\n')" = "1" ] && return 0
  done
  return 1
}

# 充电控制节点：优先 battery_charging_enabled（0/1），其次 charge_control_limit（0-100）
battery_ctl_path() {
  bcp_dir=$(battery_dir 2>/dev/null)
  bcp_list=""
  [ -n "$bcp_dir" ] && bcp_list="$bcp_dir/battery_charging_enabled $bcp_dir/charging_enabled $bcp_dir/charge_control_limit"
  # 天玑/骁龙节点都放进候选，存在即用（平台识别不准时也能工作）
  bcp_list="$bcp_list $BAT_CLASS/mtk_charger/charging_enable $BAT_CLASS/mtk_charger/charging_enabled $BAT_CLASS/mtk_charger/charge_control_limit $BAT_CLASS/mtk_battery/charging_enabled $BAT_CLASS/qcom-battery/charging_enabled $BAT_CLASS/qcom-battery/charge_control_limit"
  # 再扫一遍所有 power_supply：不同厂商把开关放在 bms / charger / battery 子目录
  for bcp_dir2 in "$BAT_SYS"/*; do
    [ -d "$bcp_dir2" ] || continue
    for bcp_f in input_suspend charge_disable battery_charging_enabled charging_enabled; do
      [ -f "$bcp_dir2/$bcp_f" ] && bcp_list="$bcp_list $bcp_dir2/$bcp_f"
    done
  done
  for bcp in $bcp_list; do
    [ -f "$bcp" ] && { printf '%s' "$bcp"; return 0; }
  done
  return 1
}

# 循环次数：天玑/骁龙/小米私有节点依次回退
battery_cycle_count() {
  for bcn in "$BAT_SYS/battery/cycle_count" \
             "$BAT_CLASS/xm_power/fg_master/cyclecount" \
             "$BAT_CLASS/qcom-battery/fake_cycle" \
             "$BAT_CLASS/mtk_battery/cycle_count" \
             "$BAT_SYS/bms/cycle_count" \
             "$BAT_SYS/BAT0/cycle_count"; do
    bcn_v=$(cat "$bcn" 2>/dev/null | tr -d ' \r\n')
    case "$bcn_v" in ''|*[!0-9]*) continue ;; esac
    printf '%s' "$bcn_v"; return 0
  done
  for bcn_d in "$BAT_SYS"/*; do
    [ -d "$bcn_d" ] || continue
    [ -f "$bcn_d/cycle_count" ] || continue
    bcn_v=$(cat "$bcn_d/cycle_count" 2>/dev/null | tr -d ' \r\n')
    case "$bcn_v" in ''|*[!0-9]*) continue ;; esac
    printf '%s' "$bcn_v"; return 0
  done
  return 1
}

battery_bak_once() {
  bb_path="$1"
  ensure_dirs
  [ -f "$BAT_BAK" ] && grep -qF "$bb_path|" "$BAT_BAK" 2>/dev/null && return 0
  bb_val=$(cat "$bb_path" 2>/dev/null | tr -d ' \r\n')
  [ -n "$bb_val" ] || return 0
  printf '%s|%s\n' "$bb_path" "$bb_val" >> "$BAT_BAK" 2>/dev/null
  return 0
}

battery_charge_stop() {
  bcs_limit="${1:-80}"
  bcs_path=$(battery_ctl_path 2>/dev/null)
  [ -n "$bcs_path" ] || return 1
  battery_bak_once "$bcs_path"
  case "$bcs_path" in
    *charge_control_limit)
      # 该节点单位因厂商而异：µA（3000000）或百分比（100）。
      # 大数值按 µA 处理，写 0 停充；小数值按百分比处理。
      bcs_old=$(cat "$bcs_path" 2>/dev/null | tr -d ' \r\n')
      case "$bcs_old" in ''|*[!0-9]*) bcs_old=0 ;; esac
      if [ "$bcs_old" -gt 1000 ] 2>/dev/null; then
        { printf '0\n' > "$bcs_path"; } 2>/dev/null || true
      else
        { printf '%s\n' "$bcs_limit" > "$bcs_path"; } 2>/dev/null || true
      fi
      ;;
    *input_suspend|*charge_disable)
      { printf '1\n' > "$bcs_path"; } 2>/dev/null || true
      ;;
    *)
      { printf '0\n' > "$bcs_path"; } 2>/dev/null || true
      ;;
  esac
  return 0
}

battery_charge_resume() {
  bcr_path=$(battery_ctl_path 2>/dev/null)
  [ -n "$bcr_path" ] || return 1
  case "$bcr_path" in
    *charge_control_limit)
      bcr_old=$(grep -F "$bcr_path|" "$BAT_BAK" 2>/dev/null | head -n 1)
      bcr_old=${bcr_old#*|}
      case "$bcr_old" in ''|*[!0-9]*) bcr_old=100 ;; esac
      { printf '%s\n' "$bcr_old" > "$bcr_path"; } 2>/dev/null || true
      ;;
    *input_suspend|*charge_disable)
      { printf '0\n' > "$bcr_path"; } 2>/dev/null || true
      ;;
    *)
      { printf '1\n' > "$bcr_path"; } 2>/dev/null || true
      ;;
  esac
  return 0
}

# 还原充电控制节点到模块改动前
battery_restore() {
  [ -f "$BAT_BAK" ] || return 0
  while IFS='|' read -r brr_path brr_val || [ -n "$brr_path" ]; do
    [ -n "$brr_path" ] || continue
    [ -e "$brr_path" ] || continue
    [ -n "$brr_val" ] || continue
    { printf '%s\n' "$brr_val" > "$brr_path"; } 2>/dev/null || true
  done < "$BAT_BAK"
  : > "$BAT_BAK" 2>/dev/null
  rm -f "$BAT_STATE_FILE" 2>/dev/null
  log "电池充电控制已还原"
  return 0
}

battery_state_get() {
  [ -f "$BAT_STATE_FILE" ] && cat "$BAT_STATE_FILE" 2>/dev/null | tr -d '\r\n' || true
}

battery_state_set() {
  ensure_dirs
  printf '%s' "$1" > "$BAT_STATE_FILE" 2>/dev/null
}

# 单次检查：到上限停充，低 5% 恢复；只在状态变化时写日志
battery_guard_tick() {
  bgt_limit="$1"
  case "$bgt_limit" in ''|off|*[!0-9]*) return 0 ;; esac
  # 充电旁路开启时由 bypass 接管充停，电池上限再写一次会把旁路顶掉
  if [ -f "$NETOPT_DATA/bypass.state" ] && [ "$(cat "$NETOPT_DATA/bypass.state" 2>/dev/null)" = "on" ]; then
    return 0
  fi
  # 没插电时不改充电开关；若之前停在 stopped，拔电后恢复，保证下次插电正常
  if ! battery_plugged; then
    if [ "$(battery_state_get)" = "stopped" ]; then
      battery_charge_resume && battery_state_set charging
      log "电池养护: 已拔电，恢复充电开关"
    fi
    return 0
  fi
  bgt_cap=$(battery_capacity)
  case "$bgt_cap" in ''|*[!0-9]*) return 0 ;; esac
  bgt_resume=$((bgt_limit - 5))
  [ "$bgt_resume" -lt 20 ] && bgt_resume=20
  bgt_cur=$(battery_state_get)
  if [ "$bgt_cap" -ge "$bgt_limit" ]; then
    # 不再只信状态文件：重启后内核节点会复位成"允许充电"，
    # 状态文件却还写着 stopped，旧逻辑会一直不再停充
    if battery_charge_stop "$bgt_limit"; then
      battery_state_set stopped
      [ "$bgt_cur" = "stopped" ] || log "电池养护: 电量 ${bgt_cap}% 已达上限 ${bgt_limit}%，暂停充电"
    fi
  elif [ "$bgt_cap" -le "$bgt_resume" ] && [ "$bgt_cur" = "stopped" ]; then
    if battery_charge_resume; then
      battery_state_set charging
      log "电池养护: 电量 ${bgt_cap}% 低于 ${bgt_resume}%，恢复充电"
    fi
  fi
  return 0
}

battery_guard_word() {
  case "$NETOPT_CHARGE_LIMIT" in
    ''|off) printf '%s' 'off' ;;
    *) printf '%s' "$NETOPT_CHARGE_LIMIT" ;;
  esac
}

# ---------------------------------------------------------------- 充电诊断
# 7W 左右的"慢充"在真机上大多不是模块限的电流，而是快充协议没谈成：
# 厂商充电器（67W/90W/120W）靠 userspace 的 mi_thermald / 充电 HAL 协商高压直充，
# 这些进程被强杀或温控被摘掉后，充电 IC 会退回 5V/2A 的保守档（实测 7~10W）。
# 这里把"谁在限制"逐项摊开，而不是让用户猜。

charge_node_show() {
  cns_label="$1"; cns_path="$2"; cns_unit="$3"
  [ -e "$cns_path" ] || return 0
  cns_v=$(cat "$cns_path" 2>/dev/null | tr -d ' \r\n')
  [ -n "$cns_v" ] || return 0
  case "$cns_unit" in
    ua)
      case "$cns_v" in
        ''|*[!0-9-]*) : ;;
        *) cns_v="$cns_v µA（约 $((cns_v / 1000)) mA）" ;;
      esac
      ;;
  esac
  printf '  %-26s %s\n' "$cns_label" "$cns_v"
}

# 一句话说出"为什么没到充电器最高功率"：把模块侧与系统侧的限流项逐条排掉，
# 剩下的就是厂商温控/充电器协议/线材这类模块管不了的部分。
charge_limit_reason() {
  clr_hit=""
  # 1) 模块自己显式限的
  [ "$(charge_fullspeed_get)" = "on" ] && [ -f "$CF_APPLIED" ] && \
    clr_hit="$clr_hit\n  · 息屏满速正在生效（省电档 + 温度墙 75℃）：这是主动降温换功率，属预期"
  [ -f "$NETOPT_DATA/bypass.state" ] && [ "$(cat "$NETOPT_DATA/bypass.state" 2>/dev/null)" = "on" ] && \
    clr_hit="$clr_hit\n  · 充电旁路开着：电池不充放，功率只够整机运行，属预期"
  case "${NETOPT_CHARGE_LIMIT:-off}" in
    ''|off) : ;;
    *) clr_hit="$clr_hit\n  · 充电上限 ${NETOPT_CHARGE_LIMIT}%：到点就停充，想充满请 optctl charge off" ;;
  esac
  # 2) 充电协商链路
  if command -v svc_state >/dev/null 2>&1; then
    case "$(svc_state mi_thermald)" in
      running|'') : ;;
      *) clr_hit="$clr_hit\n  · mi_thermald 没在跑：快充协商失效，功率退回 5V/2A（optctl charge repair）" ;;
    esac
  fi
  # 3) 电池温度：厂商策略按温度分档，这是最常见的"非模块原因"
  clr_tmp=$(battery_read temp 2>/dev/null)
  case "$clr_tmp" in
    ''|*[!0-9]*) : ;;
    *)
      [ "$clr_tmp" -gt 200 ] && clr_tmp=$(awk -v v="$clr_tmp" 'BEGIN{printf "%d", v/10}')
      if [ "$clr_tmp" -ge 41 ]; then
        clr_hit="$clr_hit\n  · 电池 ${clr_tmp}℃：厂商策略会主动降到 10~15W，降温比任何参数都有效"
      fi
      ;;
  esac
  # 4) 系统"智能充电/电池保护"：HyperOS 夜间会把充电停在 80% 或降速，
  #    这是系统设置不是模块行为，只做探测与提示，不擅自改用户设置
  clr_smart=""
  for clr_k in smart_charge smart_charging charge_protection battery_protection night_charge; do
    for clr_ns in system secure global; do
      clr_v=$(settings get "$clr_ns" "$clr_k" 2>/dev/null | tr -d ' \r\n')
      case "$clr_v" in
        ''|null|'*') continue ;;
      esac
      case "$clr_v" in 0|false|off) clr_st="关闭" ;; *) clr_st="开启（$clr_v）" ;; esac
      clr_smart="$clr_smart\n  · 系统 ${clr_ns}/$clr_k = $clr_st"
    done
  done
  [ -n "$clr_smart" ] && clr_hit="$clr_hit$clr_smart\n    ↳ 智能充电/电池保护会主动降速或停在 80%，要满速请在系统电池设置里关掉"

  if [ -n "$clr_hit" ]; then
    printf '%b\n' "$clr_hit"
  else
    echo "  · 未发现模块侧或系统侧的限流项，功率由充电器协议、线材与厂商温控决定"
  fi
  return 0
}

charge_diag() {
  cd_dir=$(battery_dir 2>/dev/null)
  echo "== 充电状态 =="
  if [ -n "$cd_dir" ]; then
    charge_node_show "status" "$cd_dir/status" ""
    cd_cap=$(cat "$cd_dir/capacity" 2>/dev/null | tr -d ' \r\n')
    case "$cd_cap" in
      ''|*[!0-9]*) charge_node_show "capacity" "$cd_dir/capacity" "" ;;
      *) if [ "$cd_cap" -gt 100 ]; then
           printf '  %-26s %s\n' "capacity" "$(awk -v v="$cd_cap" 'BEGIN{printf "%.2f%%", v/100}')"
         else
           printf '  %-26s %s\n' "capacity" "${cd_cap}%"
         fi ;;
    esac
    charge_node_show "voltage_now" "$cd_dir/voltage_now" ""
    charge_node_show "current_now" "$cd_dir/current_now" ""
    cd_temp=$(cat "$cd_dir/temp" 2>/dev/null | tr -d ' \r\n')
    case "$cd_temp" in
      ''|*[!0-9]*) charge_node_show "temp" "$cd_dir/temp" "" ;;
      *) if [ "$cd_temp" -gt 200 ]; then
           printf '  %-26s %s\n' "temp(电池)" "$(awk -v v="$cd_temp" 'BEGIN{printf "%.1f℃", v/10}')"
         else
           printf '  %-26s %s\n' "temp(电池)" "${cd_temp}℃"
         fi ;;
    esac
    charge_node_show "constant_charge_current" "$cd_dir/constant_charge_current" ua
    charge_node_show "constant_charge_current_max" "$cd_dir/constant_charge_current_max" ua
    charge_node_show "input_current_limit" "$cd_dir/input_current_limit" ua
    charge_node_show "charge_control_limit" "$cd_dir/charge_control_limit" ""
    charge_node_show "battery_charging_enabled" "$cd_dir/battery_charging_enabled" ""
    cd_w=$(cat "$cd_dir/voltage_now" 2>/dev/null); cd_i=$(cat "$cd_dir/current_now" 2>/dev/null)
    case "$cd_w$cd_i" in
      ''|*[!0-9]*) : ;;
      *) echo "  实时功率(电池侧)          $(awk -v v="$cd_w" -v i="$cd_i" 'BEGIN{printf "%.2fV × %.0fmA ≈ %.2fW", v/1000000, i/1000, v*i/1e12}')" ;;
    esac
  else
    echo "  未找到电池节点"
  fi
  # 充电器侧：功率上限一般挂在这里
  for cd_ps in "$BAT_SYS"/*; do
    [ -d "$cd_ps" ] || continue
    cd_on=$(cat "$cd_ps/online" 2>/dev/null | tr -d ' \r\n')
    [ "$cd_on" = "1" ] || continue
    echo "== 充电器 $(basename "$cd_ps") =="
    charge_node_show "voltage_max" "$cd_ps/voltage_max" ua
    charge_node_show "current_max" "$cd_ps/current_max" ua
    charge_node_show "input_current_limit" "$cd_ps/input_current_limit" ua
    charge_node_show "constant_charge_current_max" "$cd_ps/constant_charge_current_max" ua
  done

  echo "== 快充协商链路 =="
  cd_tm="未知"
  if command -v svc_state >/dev/null 2>&1; then
    case "$(svc_state mi_thermald)" in
      running) cd_tm="running" ;;
      "") cd_tm="不存在（该机型无此服务）" ;;
      *) cd_tm="$(svc_state mi_thermald) ← 被停掉了，快充常退回 5V/2A" ;;
    esac
  fi
  echo "  mi_thermald               $cd_tm"
  echo "  thermal_unlock            ${NETOPT_THERMAL_UNLOCK:-off}"
  if [ -f "$NETOPT_DATA/bypass.state" ]; then
    echo "  充电旁路                  $(cat "$NETOPT_DATA/bypass.state" 2>/dev/null)（on = 电池不充放，属预期）"
  else
    echo "  充电旁路                  未开启"
  fi
  echo "  充电上限                  ${NETOPT_CHARGE_LIMIT:-off}"
  if [ -f "$BAT_BAK" ]; then
    echo "  模块改过的充电节点:"
    sed -n 's/|/ = /p' "$BAT_BAK" 2>/dev/null | sed 's/^/    /'
  else
    echo "  模块改过的充电节点        无（模块没有写过充电节点）"
  fi
  echo "== 限流源判定 =="
  charge_limit_reason
  echo "== 建议 =="
  echo "  · mi_thermald 不是 running 时先执行：optctl charge repair"
  echo "  · 电池 41℃ 以上、亮屏 5G 场景，厂商本身会把功率压到 10~15W，属温控行为"
  echo "  · 若 repair 后仍是 7W 左右，换原装充电器+原装线，看是否回到 30W 以上"
  return 0
}

# 修复：把模块可能造成的"快充降级"逐项撤回
charge_repair() {
  cr_done=""
  # 0) 旧版 uperf 往充电链路里写过的残留节点，删代码不会自动回滚，这里写回安全值
  cr_oc="/proc/mtk_batoc_throttling/battery_oc_protect_stop"
  if [ -e "$cr_oc" ]; then
    cr_ocv=$(cat "$cr_oc" 2>/dev/null | tr -d ' \r\n')
    case "$cr_ocv" in
      *stop*) { printf '0\n' > "$cr_oc"; } 2>/dev/null && cr_done="$cr_done 过流保护节点" ;;
    esac
  fi
  # 充电上限关闭时，charge_control_limit 不应该停在某个百分比
  if [ "${NETOPT_CHARGE_LIMIT:-off}" = "off" ]; then
    cr_bd=$(battery_dir 2>/dev/null)
    cr_ccl="$cr_bd/charge_control_limit"
    if [ -e "$cr_ccl" ]; then
      cr_cclv=$(cat "$cr_ccl" 2>/dev/null | tr -d ' \r\n')
      case "$cr_cclv" in
        ''|*[!0-9]*) : ;;
        *) [ "$cr_cclv" -lt 100 ] && { printf '100\n' > "$cr_ccl"; } 2>/dev/null && cr_done="$cr_done charge_control_limit" ;;
      esac
    fi
  fi
  # 1) 温控/充电协商守护被停 → 拉回
  if command -v svc_state >/dev/null 2>&1; then
    case "$(svc_state mi_thermald)" in
      running) : ;;
      "")
        : ;;
      *)
        if command -v safe_start_service >/dev/null 2>&1; then
          safe_start_service mi_thermald && cr_done="$cr_done mi_thermald"
        else
          setprop ctl.start mi_thermald >/dev/null 2>&1 && cr_done="$cr_done mi_thermald"
        fi
        ;;
    esac
  fi
  # 2) 模块写过的充电节点还原（充电上限 / 停充开关）
  if [ -f "$BAT_BAK" ]; then
    battery_restore && cr_done="$cr_done 充电节点"
  fi
  # 3) 旁路若处于 on，按用户本意保留；但节点值与状态文件不一致时以文件为准
  if [ -f "$NETOPT_DATA/bypass.state" ] && [ "$(cat "$NETOPT_DATA/bypass.state" 2>/dev/null)" = "on" ]; then
    log "充电旁路处于开启状态，保持不动（如需充电执行 optctl bypass off）"
  fi
  # 4) 清掉上一次停充留下的状态，避免守护误判"已停充"而不再恢复
  battery_state_set ""
  if [ -n "$cr_done" ]; then
    echo "已修复:$cr_done"
  else
    if command -v svc_state >/dev/null 2>&1; then
      case "$(svc_state mi_thermald)" in
        running|'') echo "充电链路正常（mi_thermald 在跑，模块没有改动充电节点）" ;;
        *) echo "mi_thermald 仍不在运行，但当前环境没有 setprop/ctl 可用，请手动重启手机一次" ;;
      esac
    else
      echo "没有发现需要修复的项（模块未改动充电链路）"
    fi
  fi
  echo "重新插拔一次充电器后再看功率，快充协议需要重新握手"
  return 0
}

# 插电救援：临时 Root 会话里，插着电的时候 mi_thermald 必须活着。
# 充电 HAL 在插电/拔电瞬间会向它查询热档位决定充电电流；若它停着（旧版本停的、
# 或会话中途系统重启过），vendor 充电 HAL 拿到死 binder 会崩溃循环，
# init 对连续崩溃的 critical 服务最终会重启整机。插电窗口优先保充电链路，
# 温控解锁的 props/节点不受影响，拔电后维持原状。
charge_thermal_rescue() {
  command -v session_temp_runtime >/dev/null 2>&1 || return 0
  session_temp_runtime || return 0
  command -v battery_plugged >/dev/null 2>&1 || return 0
  battery_plugged || return 0
  command -v svc_state >/dev/null 2>&1 || return 0
  case "$(svc_state mi_thermald)" in
    ''|running) return 0 ;;
  esac
  if command -v safe_start_service >/dev/null 2>&1; then
    safe_start_service mi_thermald >/dev/null 2>&1
  else
    setprop ctl.start mi_thermald >/dev/null 2>&1
  fi
  log "快充链路: 临时会话插电且 mi_thermald 未运行，已拉回（保充电协商，防插电重启）"
  return 0
}

# 快充链路自愈：模块任何路径都不该让 mi_thermald 长期停着。
# 温控解锁（thermal_unlock=on）是用户显式选择，保留；其余情况发现它没在跑就拉回。
battery_ensure_thermal_running() {
  # 这里以前在"温控解锁开启"时直接 return：理由是用户显式选择了不停 mi_thermald。
  # 但 mi_thermald 在 HyperOS 上同时承担快充协商（插电时由它给出热档位，充电 IC
  # 据此决定电流）。停着它换来的是几乎为零的降温收益（温控阈值已经由 props 关掉），
  # 代价是充电只剩 5V/2A —— 也就是"息屏充电只有 7W"的直接原因。
  # 现在改成：除非用户显式 NETOPT_KILL_THERMALD=1，任何配置下都保证它活着。
  [ "${NETOPT_KILL_THERMALD:-0}" = "1" ] && return 0
  command -v svc_state >/dev/null 2>&1 || return 0
  case "$(svc_state mi_thermald)" in
    ''|running) return 0 ;;
  esac
  if command -v safe_start_service >/dev/null 2>&1; then
    safe_start_service mi_thermald >/dev/null 2>&1
  else
    setprop ctl.start mi_thermald >/dev/null 2>&1
  fi
  log "快充链路: mi_thermald 未运行，已请求重新拉起"
  return 0
}

# ---------------------------------------------------------------- 息屏满速充电
# 目标：息屏（用户不用机）时把充电功率顶到充电器/充电 IC 允许的上限。
#
# 先排除一个常见误解：充电功率不是模块"写大电流"写出来的。HyperOS 上走的是
# 充电 IC + 充电器握手（PD/PPS/小米私有协议），模块能做且真正有效的只有三件事：
#   1) 保证协商链路活着（mi_thermald / 充电 HAL 客户端都在线）；
#   2) 不留下任何限流节点（模块自己没写过，旧版本写过的由 charge repair 回滚）；
#   3) 把 SoC 的热预算让给电池 —— 息屏时没人用机，把 CPU 上限压到省电档、
#      温度墙收到 75℃，主板温度低下来，充电 IC 才会放行更高档的电流。
# 第 3 条是"息屏"这个场景独有的红利：亮屏时压档用户能感觉到卡，息屏完全无感。
CF_FILE="$NETOPT_DATA/fullspeed.state"
CF_APPLIED="$NETOPT_DATA/fullspeed.applied"

charge_fullspeed_get() {
  cfv=$(cat "$CF_FILE" 2>/dev/null | tr -d ' \r\n')
  case "$cfv" in on|off) printf '%s' "$cfv" ;; *) printf '%s' "${NETOPT_CHARGE_FULLSPEED:-off}" ;; esac
}

# 息屏判定与守护同一口径（背光亮度），另兼容 dumpsys 不可用的极简系统
charge_screen_off() {
  if command -v appwatch_screen_on >/dev/null 2>&1; then
    appwatch_screen_on && return 1
    return 0
  fi
  return 1
}

charge_fullspeed_apply() {
  [ "$(charge_fullspeed_get)" = "on" ] || return 0
  [ -f "$CF_APPLIED" ] && return 0
  battery_plugged || return 0
  # 旁路模式（电池不充放）与充电上限到点停充时，"满速"没有意义，不要互相打架
  if [ -f "$NETOPT_DATA/bypass.state" ] && [ "$(cat "$NETOPT_DATA/bypass.state" 2>/dev/null)" = "on" ]; then
    return 0
  fi
  case "${NETOPT_CHARGE_LIMIT:-off}" in
    ''|off) : ;;
    *)
      cf_cap=$(battery_capacity 2>/dev/null)
      case "$cf_cap" in
        ''|*[!0-9]*) : ;;
        *) [ "$cf_cap" -ge "$NETOPT_CHARGE_LIMIT" ] && return 0 ;;
      esac
      ;;
  esac

  # 记录进入前的档位；若"充电提速"已经在生效（它把性能/竞技降到了均衡），
  # 退出时要把档位交还给提速逻辑，而不是直接恢复成进满速之前的均衡
  cf_boost=0
  [ -f "$CB_APPLIED" ] && cf_boost=1
  {
    printf 'profile=%s\n' "${NETOPT_PROFILE:-balanced}"
    printf 'tg=%s\n' "${NETOPT_TG_LIMIT:-off}"
    printf 'boost=%s\n' "$cf_boost"
    printf 'at=%s\n' "$(date '+%H:%M:%S' 2>/dev/null)"
  } > "$CF_APPLIED" 2>/dev/null

  # ① 协商链路：息屏充电最怕 mi_thermald 停着（温控解锁会停它），
  #    这时充电 IC 拿不到热档位，功率直接退回 5V/2A
  battery_ensure_thermal_running >/dev/null 2>&1

  # ② 热预算：临时降到省电档（CPU 上限 72%），息屏无感，主板温度却实打实降下来
  case "${NETOPT_PROFILE:-}" in
    powersave) : ;;
    *)
      command -v cpu_apply_profile >/dev/null 2>&1 && cpu_apply_profile powersave >/dev/null 2>&1
      ;;
  esac

  # ③ 温度墙收到 75℃：主板一热，厂商充电策略就先降功率
  case "${NETOPT_TG_LIMIT:-off}" in
    off) : ;;
    *) [ "${NETOPT_TG_LIMIT:-0}" -gt 75 ] 2>/dev/null && NETOPT_TG_LIMIT=75 ;;
  esac

  # ④ 息屏前如果还在游戏满血/视频高刷，先退干净（这些会钉住频率下限与刷新率）
  [ -f "$NETOPT_DATA/game.mode" ] && command -v gf_exit >/dev/null 2>&1 && gf_exit >/dev/null 2>&1
  [ -f "$NETOPT_DATA/video.mode" ] && command -v appwatch_video_off >/dev/null 2>&1 && appwatch_video_off >/dev/null 2>&1

  log "息屏满速: 已进入低发热充电状态（省电档 + 温度墙 75℃，把热预算让给充电 IC）"
  return 0
}

charge_fullspeed_release() {
  [ -f "$CF_APPLIED" ] || return 0
  cf_prof=$(sed -n 's/^profile=//p' "$CF_APPLIED" 2>/dev/null | head -n 1)
  cf_tg=$(sed -n 's/^tg=//p' "$CF_APPLIED" 2>/dev/null | head -n 1)
  cf_boost=$(sed -n 's/^boost=//p' "$CF_APPLIED" 2>/dev/null | head -n 1)
  [ -n "$cf_tg" ] && NETOPT_TG_LIMIT="$cf_tg"
  rm -f "$CF_APPLIED" 2>/dev/null
  # 交还档位：提速在生效时回到它要求的均衡档，否则回进满速前的原档位。
  # （提速的 apply/release 顺序在守护里是固定的，这里显式写一次才不会出现
  #   "拔电后停在省电档" 或 "亮屏后停在均衡档而原档是竞技" 这类残留）
  if [ "$cf_boost" = "1" ]; then
    command -v cpu_apply_profile >/dev/null 2>&1 && cpu_apply_profile balanced >/dev/null 2>&1
  else
    case "$cf_prof" in
      ''|powersave) : ;;
      *) command -v cpu_apply_profile >/dev/null 2>&1 && cpu_apply_profile "$cf_prof" >/dev/null 2>&1 ;;
    esac
  fi
  log "息屏满速: 已退出低发热充电状态，档位与温度墙已恢复"
  return 0
}

# 守护每轮调用（60 秒量级）：只在"息屏 + 插电 + 开关开"三者同时成立时生效
charge_fullspeed_tick() {
  if [ "$(charge_fullspeed_get)" = "on" ] && charge_screen_off && battery_plugged; then
    charge_fullspeed_apply
  else
    charge_fullspeed_release
  fi
  return 0
}

charge_fullspeed_set() {
  ensure_dirs
  case "$1" in
    on)
      printf 'on' > "$CF_FILE" 2>/dev/null
      NETOPT_CHARGE_FULLSPEED=on
      echo "息屏满速充电: 已开启（息屏且插电时自动降档降温，亮屏/拔电立即恢复）"
      charge_fullspeed_tick
      ;;
    off)
      printf 'off' > "$CF_FILE" 2>/dev/null
      NETOPT_CHARGE_FULLSPEED=off
      charge_fullspeed_release
      echo "息屏满速充电: 已关闭"
      ;;
    *) echo "用法: optctl charge fullspeed <on|off>" >&2; return 1 ;;
  esac
  return 0
}

# ---------------------------------------------------------------- 充电提速
# 机理：厂商充电策略按"电池温度"分档（一般 <38℃ 满速、38~42℃ 半速、>42℃ 更低）。
# 电池温度 ≈ 环境 + 充电发热 + 整机功耗发热。模块能做的是第三项：插电期间把
# 整机往凉里带（降档、收紧温度墙、关掉游戏/视频满血），电池温度降下来，
# 充电 IC 自己就会放行更高功率。模块不碰电流节点，不做"硬写大电流"。
CB_FILE="$NETOPT_DATA/chargeboost.state"
CB_APPLIED="$NETOPT_DATA/chargeboost.applied"

charge_boost_get() {
  cat "$CB_FILE" 2>/dev/null | tr -d ' \r\n' | sed 's/^$//'
}

charge_boost_apply() {
  [ "$(charge_boost_get)" = "on" ] || return 0
  battery_plugged || return 0
  [ -f "$CB_APPLIED" ] && return 0
  # 息屏满速已经把档位压到省电档了，提速不要再把它拉回均衡
  [ -f "$CF_APPLIED" ] && return 0
  cb_pct=$(battery_capacity 2>/dev/null)
  cb_tmp=$(battery_read temp 2>/dev/null)
  case "$cb_pct" in ''|*[!0-9]*) cb_pct="?" ;; *) [ "$cb_pct" -gt 100 ] && cb_pct="$(awk -v v="$cb_pct" 'BEGIN{printf "%.1f", v/100}')" ;; esac
  case "$cb_tmp" in
    ''|*[!0-9]*) cb_tmp="?" ;;
    *) [ "$cb_tmp" -gt 200 ] && cb_tmp="$(awk -v v="$cb_tmp" 'BEGIN{printf "%.1f", v/10}')" ;;
  esac
  {
    printf 'profile=%s\n' "${NETOPT_PROFILE:-balanced}"
    printf 'tg=%s\n' "${NETOPT_TG_LIMIT:-off}"
    printf 'at=%s\n' "$(date '+%H:%M:%S' 2>/dev/null)"
  } > "$CB_APPLIED" 2>/dev/null
  # 1) 高档位在充电时没必要：性能/竞技档常态高频，白发热
  case "${NETOPT_PROFILE:-}" in
    performance|gaming)
      command -v cpu_apply_profile >/dev/null 2>&1 && cpu_apply_profile balanced >/dev/null 2>&1
      ;;
  esac
  # 2) 温度墙收紧到 75℃：CPU 一旦热就压频，少给电池添热
  if [ "${NETOPT_TG_LIMIT:-off}" != "off" ]; then
    NETOPT_TG_LIMIT=75
  fi
  # 3) 游戏满血/视频高刷如果在跑，先退出来
  [ -f "$NETOPT_DATA/game.mode" ] && command -v gf_exit >/dev/null 2>&1 && gf_exit >/dev/null 2>&1
  log "充电提速: 已进入低发热状态（电量 ${cb_pct}% · 电池 ${cb_tmp}℃），拔电自动恢复"
  return 0
}

charge_boost_release() {
  [ -f "$CB_APPLIED" ] || return 0
  cb_prof=$(sed -n 's/^profile=//p' "$CB_APPLIED" 2>/dev/null | head -n 1)
  cb_tg=$(sed -n 's/^tg=//p' "$CB_APPLIED" 2>/dev/null | head -n 1)
  [ -n "$cb_tg" ] && NETOPT_TG_LIMIT="$cb_tg"
  rm -f "$CB_APPLIED" 2>/dev/null
  case "$cb_prof" in
    performance|gaming)
      command -v cpu_apply_profile >/dev/null 2>&1 && cpu_apply_profile "$cb_prof" >/dev/null 2>&1
      ;;
  esac
  log "充电提速: 已退出低发热状态"
  return 0
}

charge_boost_set() {
  ensure_dirs
  case "$1" in
    on)
      printf 'on' > "$CB_FILE" 2>/dev/null
      charge_boost_apply
      echo "充电提速: 已开启（插电时自动降温，拔电恢复）"
      ;;
    off)
      printf 'off' > "$CB_FILE" 2>/dev/null
      charge_boost_release
      echo "充电提速: 已关闭"
      ;;
    *)
      echo "用法: optctl charge boost <on|off>" >&2; return 1 ;;
  esac
  return 0
}

# 守护每 60 秒调一次：插电进入、拔电退出，幂等
charge_boost_tick() {
  [ -f "$CB_FILE" ] || return 0
  if battery_plugged; then
    charge_boost_apply
  else
    charge_boost_release
  fi
  return 0
}

# 采样当前充电功率，给"改前/改后"一个可比对的数字
charge_watch() {
  cw_n="${1:-10}"
  case "$cw_n" in ''|*[!0-9]*) cw_n=10 ;; esac
  echo "采样 ${cw_n} 次（约 $((cw_n * 2)) 秒）…"
  cw_sum=0; cw_cnt=0; cw_tmax=0
  cw_i=0
  while [ "$cw_i" -lt "$cw_n" ]; do
    cw_i=$((cw_i + 1))
    cw_dir=$(battery_dir 2>/dev/null)
    cw_v=$(cat "$cw_dir/voltage_now" 2>/dev/null)
    cw_a=$(cat "$cw_dir/current_now" 2>/dev/null)
    cw_t=$(cat "$cw_dir/temp" 2>/dev/null)
    case "$cw_v$cw_a" in
      ''|*[!0-9]*) : ;;
      *)
        cw_w=$(awk -v v="$cw_v" -v i="$cw_a" 'BEGIN{printf "%.2f", v*i/1e12}')
        cw_sum=$(awk -v a="$cw_sum" -v b="$cw_w" 'BEGIN{printf "%.2f", a+b}')
        cw_cnt=$((cw_cnt + 1))
        ;;
    esac
    case "$cw_t" in
      ''|*[!0-9]*) : ;;
      *) [ "$cw_t" -gt "$cw_tmax" ] 2>/dev/null && cw_tmax="$cw_t" ;;
    esac
    sleep 2
  done
  if [ "$cw_cnt" -gt 0 ]; then
    echo "有效采样: $cw_cnt 次"
    echo "平均功率: $(awk -v s="$cw_sum" -v c="$cw_cnt" 'BEGIN{printf "%.2fW", s/c}')"
    [ "$cw_tmax" -gt 0 ] && echo "电池温度峰值: $(awk -v v="$cw_tmax" 'BEGIN{printf "%.1f℃", v/10}')"
  else
    echo "未读到电压/电流节点"
  fi
  return 0
}
