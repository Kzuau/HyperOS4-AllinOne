#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 安全查杀：行为特征扫描（异常进程 / 临时目录载荷 / 高危权限组合）
#
# 说明：这是可解释的启发式检查，不是商业病毒库引擎。
# 自动策略：开机扫一遍，之后后台定时复扫；命中「高危」直接强制停止进程，
#           「中危」只记录并通知，不动用户数据、不删文件。
#
# 高危（自动强停）：
#   1) 可执行文件位于 /data/local/tmp、/dev/shm、外置存储的进程
#   2) 进程名命中已知挖矿 / 僵尸网络特征（xmrig、kdevtmpfsi、kinsing 等）
# 中危（提示核对）：
#   3) 临时目录里的 ELF 可执行载荷文件
#   4) 第三方安装的应用开启了无障碍服务
#   5) 第三方应用成为设备管理器
#   6) /data/adb 下的自定义开机脚本（可能被滥用做持久化）

[ -n "${AV_LOADED:-}" ] && return 0
AV_LOADED=1

AV_PROC_ROOT="${AV_PROC_ROOT:-/proc}"
AV_SCAN_DIRS="${AV_SCAN_DIRS:-/data/local/tmp}"
AV_STATE="$NETOPT_DATA/av_state.conf"
AV_LAST="$NETOPT_DATA/av_last.txt"
AV_LOCK="$NETOPT_DATA/av.lock"

AV_FOUND=0
AV_KILLED=0
AV_FINDINGS=""

av_add() {
  AV_FINDINGS="$AV_FINDINGS$1
"
  AV_FOUND=$((AV_FOUND + 1))
}

# 通知栏提示；没有 cmd 或发送失败时落到日志，界面照样能看到
av_notify() {
  an_title="安全查杀"
  an_text="$1"
  if have_cmd cmd; then
    if cmd notification post -S bigtext -t "$an_title" hyperos4_opt "$an_text" >/dev/null 2>&1; then
      return 0
    fi
  fi
  log "通知: $an_title - $an_text"
  return 1
}

av_lock_acquire() {
  ensure_dirs
  if [ -f "$AV_LOCK" ]; then
    ala_pid=$(cat "$AV_LOCK" 2>/dev/null)
    case "$ala_pid" in
      ''|*[!0-9]*) : ;;
      *) kill -0 "$ala_pid" 2>/dev/null && return 1 ;;
    esac
  fi
  printf '%s\n' "$$" > "$AV_LOCK" 2>/dev/null
  return 0
}

av_lock_release() {
  [ -f "$AV_LOCK" ] || return 0
  [ "$(cat "$AV_LOCK" 2>/dev/null)" = "$$" ] && rm -f "$AV_LOCK" 2>/dev/null
  return 0
}

av_is_elf() {
  [ "$(od -An -tx1 -N4 "$1" 2>/dev/null | tr -d ' \n')" = "7f454c46" ]
}

# 进程 uid：安全查杀只处理普通应用 uid（>=10000）。
# 旧版不区分 uid，遇到同名/同路径的系统或厂商守护进程也会直接 kill -9，
# 杀掉 system/vendor uid 的进程会触发 init 重启链路，表现就是无操作软重启。
av_uid_of() {
  au_pid="$1"
  awk '/^Uid:/{print $2; exit}' "/proc/$au_pid/status" 2>/dev/null
}

# ---------------------------------------------------------------- 进程扫描

av_scan_procs() {
  for asp_dir in "$AV_PROC_ROOT"/[0-9]*; do
    [ -d "$asp_dir" ] || continue
    asp_pid=${asp_dir##*/}
    [ "$asp_pid" = "$$" ] && continue
    [ "$asp_pid" = "1" ] && continue

    asp_cmd=$(tr '\0' ' ' < "$asp_dir/cmdline" 2>/dev/null)
    case "$asp_cmd" in *[![:space:]]*) : ;; *) continue ;; esac
    asp_base=${asp_cmd%% *}
    asp_base=${asp_base##*/}

    asp_exe=$(readlink "$asp_dir/exe" 2>/dev/null)
    if [ -z "$asp_exe" ]; then
      asp_exe=$(ls -l "$asp_dir/exe" 2>/dev/null | sed -n 's/.*-> //p')
    fi

    asp_reason=""
    case "$asp_exe" in
      /data/local/tmp/*|/dev/shm/*) asp_reason="可执行文件位于临时目录" ;;
      /sdcard/*|/storage/*|/mnt/*|/mnt/media_rw/*) asp_reason="可执行文件位于外部存储" ;;
      /system/*|/vendor/*|/apex/*|/product/*|/odm/*|/data/adb/*|/data/app/*) asp_reason="" ;;
    esac
    if [ -z "$asp_reason" ]; then
      case "$asp_base" in
        xmrig|minerd|cpuminer|ccminer|ethminer|kdevtmpfsi|kinsing|watchbog|dbused)
          asp_reason="进程名匹配已知挖矿/僵尸网络特征" ;;
      esac
    fi
    [ -n "$asp_reason" ] || continue

    # 白名单：终端模拟器、模块自身工具链
    case "$asp_exe $asp_cmd" in
      *com.termux*|*com.omarea*|*bin.mt.plus*|*data/adb/magisk*|*data/adb/ksu*|*data/adb/ap/*|*hyperos4_opt*) continue ;;
    esac

    # 只对普通应用 uid 动手；system(1000) / vendor 等低 uid 一律只记录不强停
    asp_uid=$(av_uid_of "$asp_pid")
    case "$asp_uid" in
      ''|*[!0-9]*) asp_uid=0 ;;
    esac
    if [ "$asp_uid" -lt 10000 ]; then
      av_add "关注 进程 pid=$asp_pid 名=${asp_base:-未知} uid=$asp_uid 原因=$asp_reason（系统进程，不自动强停）"
      log "安全查杀: pid=$asp_pid（${asp_base}）属于系统 uid=$asp_uid，仅记录"
      continue
    fi

    av_add "高危 进程 pid=$asp_pid 名=${asp_base:-未知} uid=$asp_uid 原因=$asp_reason 路径=${asp_exe:-未知}"
    if kill -9 "$asp_pid" 2>/dev/null; then
      AV_KILLED=$((AV_KILLED + 1))
      log "安全查杀: 已强制停止 pid=$asp_pid（${asp_base}）- $asp_reason"
    else
      log "安全查杀: 停止 pid=$asp_pid 失败（${asp_base}）- $asp_reason"
    fi
  done
}

# ---------------------------------------------------------------- 载荷文件扫描

av_scan_payloads() {
  for apd in $AV_SCAN_DIRS; do
    [ -d "$apd" ] || continue
    for apf in "$apd"/*; do
      [ -f "$apf" ] || continue
      av_is_elf "$apf" || continue
      av_add "中危 文件 $apf 为 ELF 可执行载荷（未自动删除，建议手动清理）"
      log "安全查杀: 发现载荷文件 $apf"
    done
  done
}

# ---------------------------------------------------------------- 权限组合扫描

av_scan_accessibility() {
  ava_services=$(settings get secure enabled_accessibility_services 2>/dev/null)
  case "$ava_services" in ''|null|*null*) return 0 ;; esac
  for ava_s in $(printf '%s' "$ava_services" | tr ':' ' '); do
    ava_pkg=${ava_s%%/*}
    [ -n "$ava_pkg" ] || continue
    ava_path=$(pm path "$ava_pkg" 2>/dev/null | head -n 1)
    case "$ava_path" in
      *"/data/app/"*)
        av_add "中危 应用 $ava_pkg 为第三方安装且已开启无障碍服务（高风险权限，建议核对）"
        log "安全查杀: 第三方无障碍服务 $ava_pkg"
        ;;
    esac
  done
}

av_scan_admins() {
  avd_out=$(dumpsys device_policy 2>/dev/null)
  [ -n "$avd_out" ] || return 0
  avd_list=$(printf '%s\n' "$avd_out" | sed -n 's/^[[:space:]]*\([A-Za-z0-9_.]*\)\/\..*/\1/p' | sort -u)
  [ -n "$avd_list" ] || return 0
  for avd_pkg in $avd_list; do
    [ -n "$avd_pkg" ] || continue
    avd_path=$(pm path "$avd_pkg" 2>/dev/null | head -n 1)
    case "$avd_path" in
      *"/data/app/"*)
        av_add "中危 应用 $avd_pkg 为第三方设备管理器（可锁屏/清数据，建议核对）"
        log "安全查杀: 第三方设备管理器 $avd_pkg"
        ;;
    esac
  done
}

# ---------------------------------------------------------------- 持久化检查

av_scan_persist() {
  for app_dir in /data/adb/service.d /data/adb/post-fs-data.d; do
    [ -d "$app_dir" ] || continue
    for app_f in "$app_dir"/*.sh; do
      [ -f "$app_f" ] || continue
      case "$app_f" in *hyperos4_opt*) continue ;; esac
      av_add "关注 开机脚本 $app_f（如非本人添加，建议核对来源）"
    done
  done
}

# ---------------------------------------------------------------- 主流程

av_scan() {
  if ! av_lock_acquire; then
    log "安全查杀: 已有扫描在进行，跳过本次"
    return 0
  fi

  ensure_dirs
  AV_FOUND=0
  AV_KILLED=0
  AV_FINDINGS=""

  av_scan_procs
  av_scan_payloads
  av_scan_accessibility
  av_scan_admins
  av_scan_persist

  av_time=$(date '+%Y-%m-%d %H:%M:%S')
  {
    echo "time=$av_time"
    echo "found=$AV_FOUND"
    echo "killed=$AV_KILLED"
  } > "$AV_STATE" 2>/dev/null

  if [ "$AV_FOUND" -gt 0 ]; then
    printf '%s' "$AV_FINDINGS" > "$AV_LAST" 2>/dev/null
    log "安全查杀: 发现 $AV_FOUND 项，已强停 $AV_KILLED 个进程"
    av_notify "发现 $AV_FOUND 项可疑，已强制停止 $AV_KILLED 个进程。打开控制台查看详情"
  else
    : > "$AV_LAST" 2>/dev/null
    log "安全查杀: 未发现可疑项"
  fi

  av_lock_release
  return 0
}

# 状态词：on / off（供 info 与界面显示）
av_state_word() {
  case "$NETOPT_AV" in
    on) printf '%s' 'on' ;;
    *) printf '%s' 'off' ;;
  esac
}

av_last_field() {
  alf_k="$1"
  [ -f "$AV_STATE" ] || { printf '%s' ''; return 0; }
  sed -n "s/^${alf_k}=//p" "$AV_STATE" 2>/dev/null | head -n 1
}
