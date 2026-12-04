#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 定制优化能力封装（原“定制优化”模块并入）：
#   gameenhance    游戏/显示/音频/触感增强 props，resetprop 运行时写入，可还原
#   thermal_unlock 温控解锁：props + MTK/骁龙节点（易失写入）+ 温控相关服务停用
# props 键名记录在 backup/custom_props.bak（每行一键），custom_restore 逐键删除；
# 节点写入易失不备份，被停服务不主动恢复（重启自然恢复）。
# 自带内联 lock_val/mask_val（chmod+bind mount 方案），不依赖 uperf 的脚本。

[ -n "${CUSTOM_LOADED:-}" ] && return 0
CUSTOM_LOADED=1

CUSTOM_PROPS_BAK="$BACKUP_DIR/custom_props.bak"

# ---------------------------------------------------------------- 内联节点工具

# node_write_once <val> <path>：一次性写入，不动权限、不做 bind mount。
# 旧版 lock_val/mask_val 会对 /proc、/sys 内核节点 chmod 0444 甚至 bind mount，
# 相当于让内核自己都改不回来；一旦驱动按旧值假设继续工作就会踩到常量/越界，
# 是"什么都没动也重启"的高危来源，这里整体去掉。
node_write_once() {
  nwo_val="$1"
  shift
  for nwo_f in "$@"; do
    [ -e "$nwo_f" ] || continue
    nwo_cur=$(cat "$nwo_f" 2>/dev/null)
    [ "$nwo_cur" = "$nwo_val" ] && continue
    { printf '%s\n' "$nwo_val" > "$nwo_f"; } 2>/dev/null || true
  done
  return 0
}

# ---------------------------------------------------------------- props 工具

# 复用 tune.sh 已检测的 RESETPROP，未定义时自行定位
custom_find_resetprop() {
  if [ -n "${RESETPROP:-}" ]; then
    return 0
  fi
  for crp in resetprop /data/adb/magisk/resetprop /data/adb/ksu/bin/resetprop \
             /data/adb/ap/bin/resetprop /data/adb/apatch/resetprop /debug_ramdisk/resetprop; do
    if command -v "$crp" >/dev/null 2>&1; then
      RESETPROP="$crp"
      return 0
    fi
  done
  RESETPROP=""
  return 1
}

# custom_set_prop <key=value>：键名幂等记录到备份文件后 resetprop 写入
# ro.* 只在 post-fs-data（NETOPT_ALLOW_RO_PROPS=1）阶段写；运行期写只读属性会让
# 已经读过它的 SurfaceFlinger / HWC / 音频与温控 HAL 状态前后不一致。
custom_set_prop() {
  cs_key="${1%%=*}"
  cs_val="${1#*=}"
  case "$cs_key" in
    ro.*)
      if [ "${NETOPT_ALLOW_RO_PROPS:-0}" != "1" ]; then
        log_debug "跳过只读属性 $cs_key（运行期不允许改写 ro.*）"
        return 0
      fi
      ;;
  esac
  ensure_dirs
  if [ ! -f "$CUSTOM_PROPS_BAK" ] || ! grep -qxF "$cs_key" "$CUSTOM_PROPS_BAK" 2>/dev/null; then
    printf '%s\n' "$cs_key" >> "$CUSTOM_PROPS_BAK" 2>/dev/null
  fi
  if [ "$(getprop "$cs_key" 2>/dev/null)" = "$cs_val" ]; then
    return 0
  fi
  "$RESETPROP" "$cs_key" "$cs_val" >/dev/null 2>&1
}

# ---------------------------------------------------------------- 对外接口

# 只读属性提前落地：ro.* 必须在系统服务启动前写（post-fs-data 阶段），
# 运行期写会让已经初始化过的 SurfaceFlinger / HWC / 音频 HAL 状态不一致。
custom_early_ro_props() {
  custom_find_resetprop || return 0
  if [ "${NETOPT_GAMEENHANCE_TARGET:-on}" = "on" ]; then
    for eer in \
      "ro.vendor.gpp.frc.support=true" \
      "ro.vendor.xiaomi.sr.support=true" \
      "ro.vendor.media.video.frc.support=true" \
      "ro.vendor.media.video.vpp.support=true" \
      "ro.audio.ullunique=true" \
      "vendor.audio.ull.playback.support=true" \
      "ro.vendor.perf.scroll_opt=1" \
      "ro.odm.mm.vibrator.lowPowerMode=false"
    do
      custom_set_prop "$eer"
    done
  fi
  if [ "${NETOPT_THERMAL_TARGET:-off}" = "on" ]; then
    for eer in \
      "ro.vendor.display.hwc_thermal_dimming=false" \
      "ro.vendor.fps.switch.thermal=false" \
      "ro.vendor.thermal.dimming.enable=false" \
      "ro.thermal.iec.enable=false" \
      "ro.vendor.mi_sf.pq_thermal=false" \
      "ro.vendor.gpu.thermal.throttle=false"
    do
      custom_set_prop "$eer"
    done
  fi
  log "启动属性: 只读增强属性已在系统服务启动前写入"
  return 0
}

gameenhance_apply() {
  [ "${NETOPT_GAMEENHANCE:-on}" = "on" ] || return 0
  if ! custom_find_resetprop; then
    log "游戏增强: resetprop 不可用，跳过 props 写入"
    return 0
  fi
  for ge_prop in \
    "debug.game.video.support=true" \
    "ro.vendor.gpp.frc.support=true" \
    "ro.vendor.xiaomi.sr.support=true" \
    "ro.vendor.media.video.frc.support=true" \
    "ro.vendor.media.video.vpp.support=true" \
    "sys.haptic.lowPowerMode=false" \
    "sys.haptic.BCLMode=false" \
    "sys.haptic.slide_version=1.0" \
    "sys.haptic.onetrack=false" \
    "ro.odm.mm.vibrator.lowPowerMode=false" \
    "ro.audio.ullunique=true" \
    "vendor.audio.ull.playback.support=true" \
    "persist.sys.precache.enable=false" \
    "persist.sys.preload.enable=false" \
    "persist.sys.prestart.feedback.enable=false" \
    "persist.sys.prestart.proc=false" \
    "persist.sys.smartpower.display_camera_for_mid_to_low_end_devices_enable=false" \
    "persist.sys.smartpower.limit.max.refresh.rate=-1" \
    "persist.sys.smartpower.limit.normal.max.refresh.rate.enable=false" \
    "persist.sys.flingpromotion.enable=0" \
    "ro.vendor.perf.scroll_opt=1" \
    "persist.sys.mi.prerender=false"
  do
    custom_set_prop "$ge_prop"
  done
  log "游戏增强: 增强属性已写入"
  return 0
}

thermal_apply() {
  [ "${NETOPT_THERMAL_UNLOCK:-off}" = "on" ] || return 0

  # ① 温控相关 props（记录备份，可还原）
  if custom_find_resetprop; then
    for th_prop in \
      "persist.sys.enable_templimit=false" \
      "persist.sys.smartpower.display_thermal_temp_threshold=99" \
      "ro.vendor.display.hwc_thermal_dimming=false" \
      "ro.vendor.fps.switch.thermal=false" \
      "ro.vendor.thermal.dimming.enable=false" \
      "ro.thermal.iec.enable=false" \
      "ro.vendor.mi_sf.pq_thermal=false" \
      "ro.vendor.mi_sf.disable_temp=99" \
      "ro.vendor.mi_sf.enable_temp=97"
    do
      custom_set_prop "$th_prop"
    done
  else
    log "温控解锁: resetprop 不可用，跳过 props 写入"
  fi

  # ② 平台节点（一次性写入，不锁权限、不 bind mount，重启自然恢复）
  case "$(getprop ro.hardware 2>/dev/null)" in
    mt*)
      node_write_once "TTJ 105000 105000 105000" /sys/kernel/thermal/ttj
      node_write_once "MAX_TTJ 105000 105000 105000" /sys/kernel/thermal/max_ttj
      node_write_once "MIN_TTJ 105000" /sys/kernel/thermal/min_ttj
      ;;
    qcom)
      find /sys/devices/system/cpu/qcom_lpm -type f -name '*disable*' 2>/dev/null | while read -r th_node; do
        node_write_once "0" "$th_node"
      done
      ;;
  esac

  # ③ 温控相关服务：只停真正的温控/诊断服务
  # 注意：cnss-daemon / vendor.cnss_diag 是高通 WLAN 与连接诊断服务，停掉后
  # 打开 WiFi 设置或切换网络时，wificond 与驱动守护对不上，会直接把系统带崩。
  # 临时 Root 会话例外：插充电器的瞬间，充电 HAL 要向 mi_thermald 要热档位
  # 来决定充电电流，此时它被停掉 = 充电 HAL 拿死 binder 崩溃循环，
  # init 对连续崩溃的 critical 服务处理就是重启整机。临时会话只保留 props + 节点。
  if command -v session_temp_runtime >/dev/null 2>&1 && session_temp_runtime; then
    log "温控解锁: 临时会话跳过温控服务停止（mi_thermald 参与插电瞬间的快充协商，停了会重启）"
  else
    for th_svc in thermal-engine vendor.tcpdump mimd-service mimd-service2_0; do
      safe_stop_service "$th_svc" 2>/dev/null
    done
  fi
  # mi_thermald 默认不停：它同时是快充协商的一端，停掉之后插电只剩 5V/2A
  # （息屏充电特别明显，表现为"一晚上充不满/只有 7W"）。温控的实际效果由上面那批
  # props 与平台节点完成，不需要靠杀进程。真要停请显式配置 kill_thermald=1。
  if [ "${NETOPT_KILL_THERMALD:-0}" = "1" ]; then
    if command -v safe_stop_service >/dev/null 2>&1 && safe_stop_service mi_thermald; then
      log "温控解锁: 已优雅停止 mi_thermald（用户显式开启 kill_thermald，快充协商将失效）"
    elif have_cmd killall; then
      killall mi_thermald 2>/dev/null && log "温控解锁: 已停止 mi_thermald（用户显式开启 kill_thermald）"
    fi
  else
    log "温控解锁: mi_thermald 保留运行（它是快充协商的一端，停掉会让充电退回 5V/2A）"
  fi

  log "温控解锁: 已应用（props + 节点 + 温控服务，注意发热风险）"
  log "提示: mi_thermald 停用会影响快充协商，插电若只有 7W 左右，执行 optctl charge repair 拉回"
  return 0
}

# 关闭温控解锁：除了删属性，还要把被停掉的温控服务拉回来。
# 否则用户以为"关掉了"，实际上温控引擎仍然是停的，机器会继续无保护地发热。
thermal_off() {
  [ "${NETOPT_THERMAL_UNLOCK:-off}" = "on" ] && return 0
  for ths in thermal-engine mimd-service mimd-service2_0; do
    safe_start_service "$ths" 2>/dev/null
  done
  if have_cmd setprop; then
    setprop ctl.start mi_thermald >/dev/null 2>&1
  fi
  log "温控解禁已关闭：温控服务已请求重新拉起"
  return 0
}

custom_restore() {
  if [ ! -f "$CUSTOM_PROPS_BAK" ]; then
    return 0
  fi
  if ! custom_find_resetprop; then
    log "定制还原: resetprop 不可用，保留备份待下次还原"
    return 0
  fi
  while IFS= read -r cr_key || [ -n "$cr_key" ]; do
    [ -n "${cr_key:-}" ] || continue
    case "$cr_key" in
      persist.*) "$RESETPROP" -p --delete "$cr_key" >/dev/null 2>&1 ;;
      *)         "$RESETPROP" --delete "$cr_key" >/dev/null 2>&1 ;;
    esac
  done < "$CUSTOM_PROPS_BAK"
  rm -f "$CUSTOM_PROPS_BAK" 2>/dev/null
  log "定制还原: 增强属性已逐键删除（节点易失不还原，被停服务重启恢复）"
  return 0
}

custom_status() {
  printf 'gameenhance=%s\n' "${NETOPT_GAMEENHANCE:-on}"
  printf 'thermal_unlock=%s\n' "${NETOPT_THERMAL_UNLOCK:-off}"
  cs_count=0
  if [ -f "$CUSTOM_PROPS_BAK" ]; then
    cs_count="$(grep -c '' "$CUSTOM_PROPS_BAK" 2>/dev/null)"
  fi
  printf 'props_applied=%s\n' "${cs_count:-0}"
  return 0
}