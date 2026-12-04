#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 内存管理：swappiness、页缓存回收、内存压缩、ZRAM 状态。
# 全部走 /proc/sys/vm 与 /proc/meminfo，所有处理器/机型通用；只做可逆调参。
# ZRAM 不固定 zram0：部分机型/内核把 swap 放在 zram1 或多设备，按 disksize 自动选主设备。

[ -n "${MEM_LOADED:-}" ] && return 0
MEM_LOADED=1

MEM_SWAP_BAK="$BACKUP_DIR/swappiness.bak"

mem_num() {
  awk -v k="$1" '$1 == k ":" { print $2; exit }' /proc/meminfo 2>/dev/null
}

# 选 disksize 最大的 zram 设备（没有则回退 zram0 路径，状态显示 0）
mem_zram_dir() {
  mzd_root="${MEM_SYS_ROOT:-/sys}"
  mzd_best=""
  mzd_size=0
  for mzd_d in "$mzd_root"/block/zram*; do
    [ -d "$mzd_d" ] || continue
    mzd_v=$(cat "$mzd_d/disksize" 2>/dev/null)
    case "$mzd_v" in ''|*[!0-9]*) continue ;; esac
    if [ "$mzd_v" -gt "$mzd_size" ]; then
      mzd_size=$mzd_v
      mzd_best=$mzd_d
    fi
  done
  [ -n "$mzd_best" ] && printf '%s' "$mzd_best" || printf '%s/block/zram0' "$mzd_root"
}

mem_status() {
  mem_total=$(mem_num MemTotal)
  mem_avail=$(mem_num MemAvailable)
  mem_cached=$(mem_num Cached)
  mem_swap_total=$(mem_num SwapTotal)
  mem_swap_free=$(mem_num SwapFree)
  case "$mem_total" in ''|*[!0-9]*) mem_total=0 ;; esac
  case "$mem_avail" in ''|*[!0-9]*) mem_avail=0 ;; esac
  case "$mem_swap_total" in ''|*[!0-9]*) mem_swap_total=0 ;; esac
  case "$mem_swap_free" in ''|*[!0-9]*) mem_swap_free=0 ;; esac
  printf 'MEM_TOTAL_MB=%s\n' "$((mem_total / 1024))"
  printf 'MEM_AVAIL_MB=%s\n' "$((mem_avail / 1024))"
  printf 'MEM_CACHED_MB=%s\n' "$((mem_cached / 1024))"
  printf 'MEM_SWAP_TOTAL_MB=%s\n' "$((mem_swap_total / 1024))"
  printf 'MEM_SWAP_USED_MB=%s\n' "$(((mem_swap_total - mem_swap_free) / 1024))"
  mem_sw=$(cat /proc/sys/vm/swappiness 2>/dev/null)
  printf 'MEM_SWAPPINESS=%s\n' "${mem_sw:-—}"
  mem_zdir=$(mem_zram_dir)
  mem_z=$(cat "$mem_zdir/disksize" 2>/dev/null)
  case "$mem_z" in ''|*[!0-9]*) mem_z=0 ;; esac
  printf 'MEM_ZRAM_MB=%s\n' "$((mem_z / 1024 / 1024))"
  mem_zu=$(cat "$mem_zdir/mem_used_total" 2>/dev/null)
  case "$mem_zu" in ''|*[!0-9]*) mem_zu=$(cat "$mem_zdir/mm_stat" 2>/dev/null | awk '{print $3}') ;; esac
  case "$mem_zu" in ''|*[!0-9]*) mem_zu=0 ;; esac
  printf 'MEM_ZRAM_USED_MB=%s\n' "$((mem_zu / 1024 / 1024))"
  mem_vp=$(cat /proc/sys/vm/vfs_cache_pressure 2>/dev/null)
  printf 'MEM_VFS_PRESSURE=%s\n' "${mem_vp:-—}"
  if [ -w /proc/sys/vm/swappiness ]; then printf 'MEM_SUPPORTED=1\n'; else printf 'MEM_SUPPORTED=0\n'; fi
  return 0
}

mem_set_swappiness() {
  msw_v="$1"
  case "$msw_v" in ''|*[!0-9]*) log_error "swappiness 非法: $msw_v"; return 1 ;; esac
  [ "$msw_v" -le 200 ] || { log_error "swappiness 范围 0-200"; return 1; }
  [ -w /proc/sys/vm/swappiness ] || { log_error "本机不允许修改 swappiness"; return 1; }
  ensure_dirs
  [ -f "$MEM_SWAP_BAK" ] || cat /proc/sys/vm/swappiness > "$MEM_SWAP_BAK" 2>/dev/null
  printf '%s\n' "$msw_v" > /proc/sys/vm/swappiness 2>/dev/null
  log "内存: swappiness = $msw_v（原值 $(cat "$MEM_SWAP_BAK" 2>/dev/null)）"
  return 0
}

mem_reclaim() {
  have_cmd sync || return 1
  sync
  if [ -w /proc/sys/vm/drop_caches ]; then
    printf '3\n' > /proc/sys/vm/drop_caches 2>/dev/null
    log "内存: 已回收页缓存、dentry 与 inode"
    return 0
  fi
  log_error "本机不支持 drop_caches"
  return 1
}

mem_compact() {
  if [ -w /proc/sys/vm/compact_memory ]; then
    printf '1\n' > /proc/sys/vm/compact_memory 2>/dev/null
    log "内存: 已触发内存压缩"
    return 0
  fi
  log_error "本机不支持 compact_memory"
  return 1
}

mem_set_pressure() {
  msp_v="$1"
  case "$msp_v" in ''|*[!0-9]*) log_error "cache_pressure 非法: $msp_v"; return 1 ;; esac
  [ "$msp_v" -le 200 ] || { log_error "cache_pressure 范围 0-200"; return 1; }
  [ -w /proc/sys/vm/vfs_cache_pressure ] || return 1
  printf '%s\n' "$msp_v" > /proc/sys/vm/vfs_cache_pressure 2>/dev/null
  log "内存: vfs_cache_pressure = $msp_v"
  return 0
}

mem_reset() {
  if [ -f "$MEM_SWAP_BAK" ]; then
    mem_old=$(cat "$MEM_SWAP_BAK" 2>/dev/null)
    case "$mem_old" in ''|*[!0-9]*) : ;; *) printf '%s\n' "$mem_old" > /proc/sys/vm/swappiness 2>/dev/null ;; esac
  fi
  log "内存: swappiness 已恢复备份值"
  return 0
}

mem_set() {
  case "$1" in
    swappiness) mem_set_swappiness "$2" ;;
    pressure) mem_set_pressure "$2" ;;
    reclaim) mem_reclaim ;;
    compact) mem_compact ;;
    reset) mem_reset ;;
    status|'') mem_status ;;
    *) echo "用法: optctl mem status|swappiness <0-200>|pressure <0-200>|reclaim|compact|reset" >&2; return 1 ;;
  esac
}
