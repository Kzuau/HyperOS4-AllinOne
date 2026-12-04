#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# Joyose 云控定制：按机型写入本地云控策略，阻止云端把调优改回去
# 支持 21 款已知小米 / 红米 / POCO 设备，其余小米/红米机型自动回退到通用策略，
# 不再跳过云控定制（网络与系统优化照常生效）。

JOYOSE_PKG=com.xiaomi.joyose
JOYOSE_DEVICE=$(getprop ro.product.device 2>/dev/null)
# 通用回退：设备目录不存在时用 universal 目录
JOYOSE_DB_DIR="$NETOPT_MODDIR/joyose/db/${JOYOSE_DEVICE}"
[ -d "$JOYOSE_DB_DIR" ] || JOYOSE_DB_DIR="$NETOPT_MODDIR/joyose/db/universal"

joyose_supported() {
  [ -n "$JOYOSE_DEVICE" ] && [ -d "$JOYOSE_DB_DIR" ] && return 0
  return 1
}

joyose_device_name() {
  if joyose_supported; then
    if [ -d "$NETOPT_MODDIR/joyose/db/$JOYOSE_DEVICE" ]; then
      printf '%s' "$JOYOSE_DEVICE"
    else
      printf '%s' "$JOYOSE_DEVICE(通用)"
    fi
  else
    printf '%s' "unsupported"
  fi
}

joyose_mark() {
  ensure_dirs
  printf '%s' "$1" > "$NETOPT_DATA/joyose.applied" 2>/dev/null
}

joyose_applied_ver() {
  cat "$NETOPT_DATA/joyose.applied" 2>/dev/null
}

joyose_wait_db() {
  jw_tries=0
  # 只等 8 秒：旧版最长阻塞 30 秒，控制台点一下能卡半分钟
  while [ ! -f "/data/data/$JOYOSE_PKG/databases/SmartP.db" ] || \
        [ ! -f "/data/data/$JOYOSE_PKG/databases/teg_config.db" ]; do
    jw_tries=$((jw_tries + 1))
    [ "$jw_tries" -ge 8 ] && return 1
    sleep 1
  done
  return 0
}

joyose_kick() {
  have_cmd pm && safe_cmd 5 pm enable "$JOYOSE_PKG/$JOYOSE_PKG.cloud.CloudServerReceiver" >/dev/null 2>&1
  have_cmd pm && safe_cmd 5 pm enable "$JOYOSE_PKG/$JOYOSE_PKG.smartop.SmartOpService" >/dev/null 2>&1
  have_cmd am && safe_cmd 5 am startservice "$JOYOSE_PKG/$JOYOSE_PKG.smartop.SmartOpService" >/dev/null 2>&1
  have_cmd am && safe_cmd 5 am broadcast -a android.intent.action.BOOT_COMPLETED -p "$JOYOSE_PKG" >/dev/null 2>&1
  have_cmd am && safe_cmd 5 am broadcast "$JOYOSE_PKG/$JOYOSE_PKG.cloud.CloudServerReceiver" >/dev/null 2>&1
}

# 把 JSON 压成一行（去换行回车），输出到 stdout，由调用方重定向
joyose_compact() {
  tr -d '\n\r' < "$1" 2>/dev/null
}

joyose_build_sql() {
  jb_dir="$JOYOSE_DB_DIR"
  jb_gen="$NETOPT_DATA/joyose.sql"
  jb_tmp="$NETOPT_DATA/joyose.compact.json"
  : > "$jb_gen"

  # booster 文件名：本机机型名或 universal 兜底
  jb_booster=$(ls "$jb_dir"/*_"$JOYOSE_DEVICE".json 2>/dev/null | head -n 1)
  [ -f "$jb_booster" ] || jb_booster=$(ls "$jb_dir"/*_universal.json 2>/dev/null | head -n 1)
  [ -f "$jb_booster" ] || { log "云控: 缺少 booster 配置"; return 1; }
  jb_common="$jb_dir/common_config.json"
  [ -f "$jb_common" ] || { log "云控: 缺少 common 配置"; return 1; }

  jb_booster_ver=$(basename "$jb_booster" | cut -d'_' -f1)

  for jb_pair in "common_config:$jb_common:2056010101" "booster_config:$jb_booster:$jb_booster_ver"; do
    jb_name=$(printf '%s' "$jb_pair" | cut -d: -f1)
    jb_file=$(printf '%s' "$jb_pair" | cut -d: -f2)
    jb_ver=$(printf '%s' "$jb_pair" | cut -d: -f3)

    printf '{"config_name":"%s","group_name":"%s","with_model":false,"enable":true,"version":%s,"params":' \
      "$jb_name" "$jb_name" "$jb_ver" > "$jb_tmp"
    joyose_compact "$jb_file" >> "$jb_tmp"
    printf '}' >> "$jb_tmp"
    joyose_compact "$jb_tmp" > "$jb_tmp.one"
    mv "$jb_tmp.one" "$jb_tmp" 2>/dev/null

    {
      printf "delete from rules where rule_module = '%s';\n" "$jb_name"
      printf "insert into rules (rule_id, rule_version, rule_module, rule_content) values "
      printf "(2147483646, 2147483646, '%s', CAST(readfile('%s') AS TEXT));\n" "$jb_name" "$jb_tmp"
      printf "select changes();\n"
    } >> "$jb_gen"
  done
  return 0
}

joyose_sqlite() {
  js_bin="$NETOPT_MODDIR/joyose/bin/sqlite3"
  [ -x "$js_bin" ] || js_bin="sqlite3"
  have_cmd "$js_bin" || command -v sqlite3 >/dev/null 2>&1 || {
    log "云控: 无 sqlite3，跳过"
    return 1
  }
  safe_cmd 12 "$js_bin" "/data/data/$JOYOSE_PKG/databases/teg_config.db" ".read $NETOPT_DATA/joyose.sql" >/dev/null 2>&1
}

joyose_apply() {
  ja_force="$1"
  if ! joyose_supported; then
    log "云控: 当前机型 ${JOYOSE_DEVICE:-未知} 未适配，跳过云控定制（网络与系统优化照常生效）"
    return 3
  fi
  have_cmd pm || { log "云控: pm 不可用，跳过"; return 1; }

  # 先判断策略是否已经落地，再决定要不要唤醒 Joyose。
  # 旧顺序是先 joyose_kick（5 次 pm/am 冷启动）再 joyose_wait_db（最长 8 秒），
  # 最后才比对版本——每次切档都要白等好几秒，这是"切档慢"的主要来源。
  js_cur=$(basename "$(ls "$JOYOSE_DB_DIR"/*_"$JOYOSE_DEVICE".json 2>/dev/null | head -n 1)")
  [ -n "$js_cur" ] || js_cur=$(basename "$(ls "$JOYOSE_DB_DIR"/*_universal.json 2>/dev/null | head -n 1)")
  if [ "$ja_force" != "force" ] && [ -n "$js_cur" ] && [ "$(joyose_applied_ver)" = "$js_cur" ]; then
    log "云控: 已是最新策略（$js_cur），跳过重复写入"
    return 0
  fi

  joyose_kick
  if ! joyose_wait_db; then
    # 不再用 pm clear 清 Joyose 数据：那会抹掉用户数据与云端配置，且清库后重建
    # 期间 Joyose 会反复崩溃，给系统带来额外不稳定性。这里只跳过并留给下次开机。
    log "云控: 数据库未就绪（Joyose 可能被冻结或尚未初始化），本次跳过，下次开机重试"
    return 4
  fi

  # 唤醒后库可能刚生成，重新取一次当前策略文件名
  js_cur=$(basename "$(ls "$JOYOSE_DB_DIR"/*_"$JOYOSE_DEVICE".json 2>/dev/null | head -n 1)")
  [ -n "$js_cur" ] || js_cur=$(basename "$(ls "$JOYOSE_DB_DIR"/*_universal.json 2>/dev/null | head -n 1)")

  safe_cmd 5 am force-stop "$JOYOSE_PKG" >/dev/null 2>&1
  # 写库前先留一份原库：直接在一张活库上做 delete+insert，一旦中途被系统打断
  # 这张库就废了，Joyose 起来后会一直崩，用户看到的就是莫名其妙的卡死/重启。
  ensure_dirs
  jb_db="/data/data/$JOYOSE_PKG/databases/teg_config.db"
  [ -f "$jb_db" ] && [ ! -f "$BACKUP_DIR/teg_config.db.orig" ] && \
    cp -f "$jb_db" "$BACKUP_DIR/teg_config.db.orig" 2>/dev/null
  joyose_build_sql || return 1
  if ! joyose_sqlite; then
    log "云控: 写入失败（数据库被占用或 sqlite3 不可执行），尝试回滚原库"
    [ -f "$BACKUP_DIR/teg_config.db.orig" ] && cp -f "$BACKUP_DIR/teg_config.db.orig" "$jb_db" 2>/dev/null
    return 1
  fi
  # 写后做一次完整性自检，坏库直接回滚，避免 Joyose 反复崩溃
  js_bin="$NETOPT_MODDIR/joyose/bin/sqlite3"
  [ -x "$js_bin" ] || js_bin="sqlite3"
  if command -v "$js_bin" >/dev/null 2>&1; then
    js_check=$("$js_bin" "$jb_db" "PRAGMA quick_check;" 2>/dev/null | head -n 1)
    case "$js_check" in
      ok) : ;;
      *)
        log "云控: 写入后完整性校验异常（$js_check），回滚原库"
        [ -f "$BACKUP_DIR/teg_config.db.orig" ] && cp -f "$BACKUP_DIR/teg_config.db.orig" "$jb_db" 2>/dev/null
        return 1
        ;;
    esac
  fi

  # 停掉云端下发，避免调优被覆盖
  safe_cmd 5 pm disable "$JOYOSE_PKG/$JOYOSE_PKG.cloud.CloudServerReceiver" >/dev/null 2>&1
  safe_cmd 5 am broadcast "$JOYOSE_PKG/$JOYOSE_PKG.JoyoseBroadCastReceiver" >/dev/null 2>&1
  joyose_mark "$js_cur"
  log "云控: 已写入 $JOYOSE_DB_DIR 本地云控策略，并冻结云端下发"
  return 0
}

joyose_restore() {
  if ! joyose_supported || [ ! -f "$NETOPT_DATA/joyose.applied" ]; then
    log "云控: 未应用过本地策略，无需还原"
    return 0
  fi
  if ! have_cmd pm; then
    log "云控: pm 不可用，跳过还原"
    return 1
  fi
  safe_cmd 5 pm enable "$JOYOSE_PKG/$JOYOSE_PKG.cloud.CloudServerReceiver" >/dev/null 2>&1
  safe_cmd 5 pm enable "$JOYOSE_PKG/$JOYOSE_PKG.smartop.SmartOpService" >/dev/null 2>&1
  # 还原时也不再 pm clear：清库会丢用户数据，而且重建过程本身容易崩。
  # 这里用写入前的原库直接覆盖回官方策略，再拉起服务即可。
  if [ -f "$BACKUP_DIR/teg_config.db.orig" ]; then
    safe_cmd 5 am force-stop "$JOYOSE_PKG" >/dev/null 2>&1
    cp -f "$BACKUP_DIR/teg_config.db.orig" "/data/data/$JOYOSE_PKG/databases/teg_config.db" 2>/dev/null \
      && log "云控: 已用写入前备份覆盖回官方策略库"
    rm -f "$BACKUP_DIR/teg_config.db.orig" 2>/dev/null
  fi
  joyose_kick
  rm -f "$NETOPT_DATA/joyose.applied" 2>/dev/null
  log "云控: 已恢复官方云控"
  return 0
}

joyose_status_word() {
  if ! joyose_supported; then
    printf 'unsupported'
    return 0
  fi
  if [ -f "$NETOPT_DATA/joyose.applied" ]; then
    printf 'applied'
  else
    printf 'ready'
  fi
}
