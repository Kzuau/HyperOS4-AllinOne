#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 维护页后端：存储 TRIM、内存回收、系统缓存清理。
#
# 三件事都是 Android 自带能力，只是入口分散：
#   TRIM  → sm fstrim（Android 10+）或 fstrim 二进制；
#   回收   → /proc/sys/vm/drop_caches；
#   清缓存 → pm/cmd package trim-caches（只清各应用 cache，不碰用户数据）。
# 都不需要机型相关配置，任意设备可用；执行时间记录在 maintain.state。

[ -n "${MAINTAIN_LOADED:-}" ] && return 0
MAINTAIN_LOADED=1

MT_STATE_FILE="$NETOPT_DATA/maintain.state"

mt_stamp() {
  ensure_dirs
  mt_key="$1"
  { [ -f "$MT_STATE_FILE" ] && grep -v "^${mt_key}=" "$MT_STATE_FILE"; } > "$MT_STATE_FILE.tmp" 2>/dev/null
  printf '%s=%s\n' "$mt_key" "$(date '+%Y-%m-%d %H:%M:%S')" >> "$MT_STATE_FILE.tmp" 2>/dev/null
  mv "$MT_STATE_FILE.tmp" "$MT_STATE_FILE" 2>/dev/null
}

mt_get_stamp() {
  sed -n "s/^$1=//p" "$MT_STATE_FILE" 2>/dev/null | tail -n 1
}

mt_status() {
  mt_trim=$(mt_get_stamp last_trim)
  mt_drop=$(mt_get_stamp last_drop)
  mt_clean=$(mt_get_stamp last_clean)
  printf 'MT_TRIM_AT=%s\n' "${mt_trim:-从未}"
  printf 'MT_DROP_AT=%s\n' "${mt_drop:-从未}"
  printf 'MT_CLEAN_AT=%s\n' "${mt_clean:-从未}"
  mt_total=$(hw_ram_mb MemTotal)
  mt_avail=$(hw_ram_mb MemAvailable)
  printf 'MT_RAM_TOTAL=%s\n' "${mt_total:-—}"
  printf 'MT_RAM_AVAIL=%s\n' "${mt_avail:-—}"
  mt_zram=$(hw_zram_stat 2>/dev/null)
  if [ -n "$mt_zram" ]; then
    printf 'MT_ZRAM_ORIG=%s\n' "${mt_zram%%|*}"
    printf 'MT_ZRAM_USED=%s\n' "${mt_zram#*|}"
  else
    printf 'MT_ZRAM_ORIG=—\nMT_ZRAM_USED=—\n'
  fi
  mt_df=$(df -m /data 2>/dev/null | awk 'NR==2{print $4}')
  printf 'MT_DATA_FREE=%s\n' "${mt_df:-—}"
}

mt_trim() {
  mt_ok=0
  if have_cmd sm; then
    sm fstrim >/dev/null 2>&1 && mt_ok=1
  fi
  if [ "$mt_ok" = "0" ] && have_cmd fstrim; then
    fstrim -v /data >/dev/null 2>&1 && mt_ok=1
    fstrim -v /cache >/dev/null 2>&1 || true
  fi
  if [ "$mt_ok" = "0" ]; then
    log_error "TRIM 失败：设备没有可用的 fstrim 入口"
    return 1
  fi
  mt_stamp last_trim
  log "存储 TRIM 完成"
  return 0
}

mt_drop() {
  sync 2>/dev/null || true
  { printf '3\n' > /proc/sys/vm/drop_caches; } 2>/dev/null || {
    log_error "回收内存失败：drop_caches 不可写"
    return 1
  }
  mt_stamp last_drop
  log "已回收页缓存 / dentry / inode"
  return 0
}

mt_clean() {
  mt_ok=0
  if have_cmd cmd; then
    cmd package trim-caches 999G >/dev/null 2>&1 && mt_ok=1
  fi
  if [ "$mt_ok" = "0" ] && have_cmd pm; then
    pm trim-caches 999G >/dev/null 2>&1 && mt_ok=1
  fi
  if [ "$mt_ok" = "0" ]; then
    log_error "清理缓存失败：trim-caches 不可用"
    return 1
  fi
  mt_stamp last_clean
  log "系统应用缓存已清理（保留用户数据）"
  return 0
}
