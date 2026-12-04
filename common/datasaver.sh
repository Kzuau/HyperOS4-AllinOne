#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 流量节省白名单 + 蜂窝流量统计
#
# 白名单走系统 netpolicy：cmd netpolicy add/remove restrict-background-whitelist <UID>。
# 这样"限制后台数据"打开后，名单内的应用仍可在后台联网（微信、支付、办公），
# 而不是一刀切把消息推送也掐掉。
#
# 只增删本模块登记过的 UID（见 ds_whitelist.state），不会动用户在系统设置里
# 自己加的例外，避免两个入口互相清洗。

[ -n "${DS_LOADED:-}" ] && return 0
DS_LOADED=1

DS_STATE="$NETOPT_DATA/ds_whitelist.state"
DS_TRAFFIC="$NETOPT_DATA/traffic.today"
DS_NET_SYS="${DS_NET_SYS:-/sys}"

# ---------------------------------------------------------------- 名单读写

ds_whitelist() {
  printf '%s' "${NETOPT_SAVER_WHITELIST:-}" | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | sed '/^$/d'
}

ds_whitelist_count() {
  ds_whitelist | awk 'END { print NR }'
}

ds_valid_pkg() {
  case "$1" in
    ''|*[!a-zA-Z0-9._]*) return 1 ;;
    *.*) return 0 ;;
    *) return 1 ;;
  esac
}

ds_whitelist_set() {
  NETOPT_SAVER_WHITELIST="$1"
  save_config
}

ds_add() {
  dsd_pkg="$1"
  ds_valid_pkg "$dsd_pkg" || { echo "包名不合法: $dsd_pkg" >&2; return 1; }
  ds_whitelist | grep -qxF "$dsd_pkg" && { echo "已在白名单: $dsd_pkg"; return 0; }
  ds_new=$(ds_whitelist | tr '\n' ',' )
  NETOPT_SAVER_WHITELIST="${ds_new}${dsd_pkg}"
  save_config
  ds_apply_whitelist
  echo "已加入白名单: $dsd_pkg"
}

ds_del() {
  dsd_pkg="$1"
  ds_valid_pkg "$dsd_pkg" || { echo "包名不合法: $dsd_pkg" >&2; return 1; }
  ds_rest=$(ds_whitelist | grep -vxF "$dsd_pkg" | tr '\n' ',')
  NETOPT_SAVER_WHITELIST=$(printf '%s' "$ds_rest" | sed 's/,$//')
  save_config
  ds_apply_whitelist
  echo "已移出白名单: $dsd_pkg"
}

# ---------------------------------------------------------------- UID 解析

ds_uid_of() {
  dsu_pkg="$1"
  have_cmd cmd || return 1
  dsu_uid=$(cmd package list packages -U 2>/dev/null | awk -v p="package:$dsu_pkg" '
    $1==p { for(i=1;i<=NF;i++) if ($i ~ /^uid:/) { sub("uid:","",$i); print $i; exit } }')
  [ -n "$dsu_uid" ] && { printf '%s' "$dsu_uid"; return 0; }
  dsu_uid=$(safe_cmd 6 dumpsys package "$dsu_pkg" 2>/dev/null | sed -n 's/.*userId=\([0-9][0-9]*\).*/\1/p' | head -n 1)
  [ -n "$dsu_uid" ] || return 1
  printf '%s' "$dsu_uid"
}

# ---------------------------------------------------------------- 下发白名单

ds_apply_whitelist() {
  have_cmd cmd || return 1
  dsaw_new=""
  dsaw_ok=""
  dsaw_fail=""
  for dsaw_pkg in $(ds_whitelist); do
    dsaw_uid=$(ds_uid_of "$dsaw_pkg" 2>/dev/null)
    if [ -z "$dsaw_uid" ]; then
      dsaw_fail="$dsaw_fail $dsaw_pkg"
      continue
    fi
    dsaw_new="$dsaw_new $dsaw_uid"
  done

  dsaw_old=$(cat "$DS_STATE" 2>/dev/null | tr '\n' ' ')
  # 新增：当前名单有、状态文件没有
  for dsaw_uid in $dsaw_new; do
    case " $dsaw_old " in
      *" $dsaw_uid "*) : ;;
      *) if cmd netpolicy add restrict-background-whitelist "$dsaw_uid" >/dev/null 2>&1; then
           dsaw_ok="$dsaw_ok $dsaw_uid"
           log "流量白名单: + $dsaw_uid"
         else
           # 登记失败就不进状态文件，下次开机/下一次应用会重试
           log_warn "流量白名单: $dsaw_uid 下发失败，稍后重试"
         fi ;;
    esac
  done
  # 移除：上次下发过、这次已不在名单（只清本模块自己加的）
  for dsaw_uid in $dsaw_old; do
    case " $dsaw_new " in
      *" $dsaw_uid "*) : ;;
      *) cmd netpolicy remove restrict-background-whitelist "$dsaw_uid" >/dev/null 2>&1 \
           && log "流量白名单: - $dsaw_uid" ;;
    esac
  done

  # 已下发的保持原样，新下发的成功后才记账
  for dsaw_uid in $dsaw_old; do
    case " $dsaw_new " in
      *" $dsaw_uid "*) dsaw_ok="$dsaw_ok $dsaw_uid" ;;
    esac
  done
  ensure_dirs
  : > "$DS_STATE"
  for dsaw_uid in $dsaw_ok; do echo "$dsaw_uid" >> "$DS_STATE"; done
  [ -n "$dsaw_fail" ] && log "流量白名单: 未安装，跳过 $dsaw_fail"
  [ "$NETOPT_DATA_SAVER" = "on" ] || log "流量白名单: 已登记（流量节省当前关闭，开启后立即生效）"
  return 0
}

ds_whitelist_lines() {
  for dswl_pkg in $(ds_whitelist); do
    dswl_uid=$(ds_uid_of "$dswl_pkg" 2>/dev/null)
    printf '%s|%s\n' "$dswl_pkg" "${dswl_uid:-未安装}"
  done
}

# ---------------------------------------------------------------- 蜂窝流量统计

ds_iface() {
  for dsi in rmnet_data0 rmnet_data1 rmnet0 ccmni0 ppp0; do
    [ -d "$DS_NET_SYS/class/net/$dsi/statistics" ] && { printf '%s' "$dsi"; return 0; }
  done
  return 1
}

ds_counters() {
  dsc_if=$(ds_iface) || return 1
  dsc_rx=$(cat "$DS_NET_SYS/class/net/$dsc_if/statistics/rx_bytes" 2>/dev/null)
  dsc_tx=$(cat "$DS_NET_SYS/class/net/$dsc_if/statistics/tx_bytes" 2>/dev/null)
  case "$dsc_rx" in ''|*[!0-9]*) return 1 ;; esac
  case "$dsc_tx" in ''|*[!0-9]*) dsc_tx=0 ;; esac
  printf '%s %s\n' "$dsc_rx" "$dsc_tx"
}

# 读取统计文件里的单个字段
ds_traffic_get() {
  tr ' ' '\n' < "$1" 2>/dev/null | sed -n "s/^$2=//p" | head -n 1
}

# 采样：每 5 分钟由统一守护调用一次，按天累加；重启或换日自动重新对齐基准
ds_traffic_sample() {
  dst_now=$(ds_counters) || return 1
  dst_rx=${dst_now% *}; dst_tx=${dst_now#* }
  dst_day=$(date +%Y-%m-%d 2>/dev/null)
  ensure_dirs

  dst_base_day=""; dst_base_rx=0; dst_base_tx=0; dst_today_rx=0; dst_today_tx=0
  if [ -f "$DS_TRAFFIC" ]; then
    dst_base_day=$(ds_traffic_get "$DS_TRAFFIC" day)
    dst_base_rx=$(ds_traffic_get "$DS_TRAFFIC" base_rx)
    dst_base_tx=$(ds_traffic_get "$DS_TRAFFIC" base_tx)
    dst_today_rx=$(ds_traffic_get "$DS_TRAFFIC" today_rx)
    dst_today_tx=$(ds_traffic_get "$DS_TRAFFIC" today_tx)
  fi
  case "$dst_base_rx" in ''|*[!0-9]*) dst_base_rx=0 ;; esac
  case "$dst_base_tx" in ''|*[!0-9]*) dst_base_tx=0 ;; esac
  case "$dst_today_rx" in ''|*[!0-9]*) dst_today_rx=0 ;; esac
  case "$dst_today_tx" in ''|*[!0-9]*) dst_today_tx=0 ;; esac

  if [ "$dst_base_day" != "$dst_day" ]; then
    dst_base_rx=$dst_rx; dst_base_tx=$dst_tx
    dst_today_rx=0; dst_today_tx=0
  else
    dst_drx=$((dst_rx - dst_base_rx)); dst_dtx=$((dst_tx - dst_base_tx))
    [ "$dst_drx" -lt 0 ] && dst_drx=0
    [ "$dst_dtx" -lt 0 ] && dst_dtx=0
    dst_today_rx=$((dst_today_rx + dst_drx))
    dst_today_tx=$((dst_today_tx + dst_dtx))
    dst_base_rx=$dst_rx; dst_base_tx=$dst_tx
  fi

  printf 'day=%s base_rx=%s base_tx=%s today_rx=%s today_tx=%s\n' \
    "$dst_day" "$dst_base_rx" "$dst_base_tx" "$dst_today_rx" "$dst_today_tx" > "$DS_TRAFFIC" 2>/dev/null
  return 0
}

ds_today_mb() {
  [ -f "$DS_TRAFFIC" ] || { printf '0.0'; return 0; }
  dsm_rx=$(ds_traffic_get "$DS_TRAFFIC" today_rx)
  dsm_tx=$(ds_traffic_get "$DS_TRAFFIC" today_tx)
  dsm_day=$(ds_traffic_get "$DS_TRAFFIC" day)
  dsm_day_now=$(date +%Y-%m-%d 2>/dev/null)
  if [ "$dsm_day" != "$dsm_day_now" ]; then printf '0.0'; return 0; fi
  case "$dsm_rx" in ''|*[!0-9]*) dsm_rx=0 ;; esac
  case "$dsm_tx" in ''|*[!0-9]*) dsm_tx=0 ;; esac
  awk -v r="$dsm_rx" -v t="$dsm_tx" 'BEGIN{printf "%.1f", (r+t)/1048576}'
}
