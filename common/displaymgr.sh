#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 显示与动画：刷新率上下限、系统动画速度、屏幕密度、字体缩放。
#
# 全部走系统公开的设置项与 wm 命令，不碰 vendor 节点，所以任意机型都能用；
# 改动前记录原值到 backup/settings.bak，optctl reset 时一并还原。
#
# 刷新率说明：HyperOS / MIUI 用 system 库的 peak_refresh_rate 与 min_refresh_rate
# 表达"上限/下限"，写成具体 Hz；删除这两项即回到系统自适应。

[ -n "${DISPLAYMGR_LOADED:-}" ] && return 0
DISPLAYMGR_LOADED=1

# 手动刷新率覆盖记录：用户在这页设过上限后，档位切换/看门狗复核不再改它，
# 否则均衡档每 5 分钟把 120Hz 改回 90Hz，看起来就是刷新率自己在跳
DM_MANUAL_FILE="$NETOPT_DATA/dm.manual"

dm_manual_set() {
  ensure_dirs
  dms_key="$1"
  dms_val="$2"
  { [ -f "$DM_MANUAL_FILE" ] && grep -v "^${dms_key}=" "$DM_MANUAL_FILE"; } > "$DM_MANUAL_FILE.tmp" 2>/dev/null
  : >> "$DM_MANUAL_FILE.tmp"
  if [ -n "$dms_val" ]; then
    printf '%s=%s\n' "$dms_key" "$dms_val" >> "$DM_MANUAL_FILE.tmp"
  fi
  if [ -s "$DM_MANUAL_FILE.tmp" ]; then
    mv "$DM_MANUAL_FILE.tmp" "$DM_MANUAL_FILE" 2>/dev/null
  else
    rm -f "$DM_MANUAL_FILE.tmp" "$DM_MANUAL_FILE" 2>/dev/null
  fi
  return 0
}

dm_get() {
  dmg=$(settings get "$1" "$2" 2>/dev/null)
  case "$dmg" in null|null\ *) printf '' ;; *) printf '%s' "$dmg" ;; esac
}

dm_dpi_get() {
  have_cmd wm || return 0
  wm density 2>/dev/null | awk '
    /Override density:/ {ov=$3}
    /Physical density:/ {ph=$3}
    END { if (ov!="" && ov!="null") print ov; else if (ph!="") print ph }
  '
}

dm_status() {
  dm_max=$(dm_get system peak_refresh_rate)
  dm_min=$(dm_get system min_refresh_rate)
  printf 'DM_RATE_MAX=%s\n' "${dm_max:-auto}"
  printf 'DM_RATE_MIN=%s\n' "${dm_min:-auto}"
  dm_a=$(dm_get global window_animation_scale)
  [ -n "$dm_a" ] || dm_a=$(dm_get global animator_duration_scale)
  printf 'DM_ANIM=%s\n' "${dm_a:-1}"
  dm_dpi=$(dm_dpi_get)
  printf 'DM_DPI=%s\n' "${dm_dpi:-—}"
  printf 'DM_DPI_OVERRIDE=%s\n' "$(wm density 2>/dev/null | awk '/Override density:/{print $3}')"
  dm_f=$(dm_get system font_scale)
  printf 'DM_FONT=%s\n' "${dm_f:-1.0}"
  dm_now=$(sf_current_hz 2>/dev/null)
  case "$dm_now" in ''|*[!0-9.]*) dm_now="" ;; *) dm_now=$(printf '%.0f' "$dm_now" 2>/dev/null) ;; esac
  printf 'DM_RATE_NOW=%s\n' "${dm_now:-—}"
  # 面板档位：dumpsys display 的 fps 表经常只给 60/90/120，
  # 高刷机型（144/165）要靠 SurfaceFlinger 模式表补齐，两边合并去重。
  dm_sup=$(refresh_modes 2>/dev/null)
  if command -v sf_modes >/dev/null 2>&1; then
    dm_sup="$dm_sup
$(sf_modes 2>/dev/null | awk -F'|' '{r=$3+0; if (r>=30 && r<=240) print r}')"
  fi
  dm_sup=$(printf '%s\n' "$dm_sup" | awk 'NF && $1+0==$1 {print $1+0}' | sort -n | uniq | tr '\n' ',' | sed 's/,$//')
  printf 'DM_RATE_SUPPORTED=%s\n' "${dm_sup:-60}"
  dm_sf=$(dm_get system is_smart_fps)
  printf 'DM_SMART_FPS=%s\n' "${dm_sf:-1}"
}

dm_set_rate() {
  dmr_which="$1"   # max | min
  dmr_val="$2"
  case "$dmr_which" in max) dmr_key=peak_refresh_rate ;; min) dmr_key=min_refresh_rate ;; *) return 1 ;; esac
  case "$dmr_val" in
    auto|'')
      settings delete system "$dmr_key" >/dev/null 2>&1
      dm_manual_set "$dmr_which" ""
      log "刷新率 ${dmr_which} 已恢复系统自适应"
      ;;
    *)
      case "$dmr_val" in *[!0-9]*) log_error "刷新率非法: $dmr_val"; return 1 ;; esac
      if [ "$dmr_val" -lt 30 ] || [ "$dmr_val" -gt 240 ]; then
        log_error "刷新率越界: $dmr_val"; return 1
      fi
      settings_put_same system "$dmr_key" "$dmr_val"
      # MIUI / HyperOS 还会看 secure 里的这两个键，只写 system 时部分机型不生效；
      # 非小米 ROM 上写入未知键无副作用。
      if command -v refresh_put >/dev/null 2>&1; then
        case "$dmr_which" in
          max) refresh_put secure user_refresh_rate "$dmr_val"
               refresh_put secure miui_refresh_rate "$dmr_val"
               # 只在锁到面板峰值时才关智能刷新；低于峰值保留回落，避免常亮高刷耗电
               dmr_panel=$(refresh_max 2>/dev/null)
               if [ -n "$dmr_panel" ] && [ "$dmr_val" = "$dmr_panel" ]; then
                 refresh_put system is_smart_fps 0
               else
                 refresh_put system is_smart_fps 1
               fi ;;
        esac
      fi
      dm_manual_set "$dmr_which" "$dmr_val"
      log "刷新率 ${dmr_which} = ${dmr_val}Hz"
      ;;
  esac
  return 0
}

dm_set_anim() {
  dma_val="$1"
  case "$dma_val" in
    0.5|1|1.5|2) : ;;
    *) log_error "动画速度非法: $dma_val"; return 1 ;;
  esac
  settings_put_same global window_animation_scale "$dma_val"
  settings_put_same global transition_animation_scale "$dma_val"
  settings_put_same global animator_duration_scale "$dma_val"
  log "系统动画速度 = ${dma_val}x"
  return 0
}

dm_set_dpi() {
  dmd_val="$1"
  have_cmd wm || { log_error "wm 不可用，无法改屏幕密度"; return 1; }
  case "$dmd_val" in
    default|auto|'')
      wm density reset >/dev/null 2>&1
      log "屏幕密度已恢复默认"
      ;;
    *)
      case "$dmd_val" in *[!0-9]*) log_error "密度非法: $dmd_val"; return 1 ;; esac
      if [ "$dmd_val" -lt 280 ] || [ "$dmd_val" -gt 720 ]; then
        log_error "密度越界(280~720): $dmd_val"; return 1
      fi
      wm density "$dmd_val" >/dev/null 2>&1
      log "屏幕密度 = ${dmd_val}dpi"
      ;;
  esac
  return 0
}

dm_set_font() {
  dmf_val="$1"
  case "$dmf_val" in
    small) dmf_v=0.85 ;;
    standard|default) dmf_v=1.0 ;;
    large) dmf_v=1.15 ;;
    0.85|1.0|1.15) dmf_v="$dmf_val" ;;
    *) log_error "字体缩放非法: $dmf_val"; return 1 ;;
  esac
  settings_put_same system font_scale "$dmf_v"
  log "字体缩放 = ${dmf_v}"
  return 0
}

dm_reset_all() {
  rm -f "$DM_MANUAL_FILE" 2>/dev/null
  settings delete system peak_refresh_rate >/dev/null 2>&1
  settings delete system min_refresh_rate >/dev/null 2>&1
  settings_put_same global window_animation_scale 1
  settings_put_same global transition_animation_scale 1
  settings_put_same global animator_duration_scale 1
  have_cmd wm && wm density reset >/dev/null 2>&1
  settings_put_same system font_scale 1.0
  log "显示与动画已恢复默认"
  return 0
}
