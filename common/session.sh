#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 临时 Root 会话适配层
#
# 临时 Root 不是一个独立的 Root 框架，而是“只对当前开机会话提权”的访问方式：
#   - KernelSU LKM late-load / DirtyFrag / GhostLock / TimerRoot / 落花流水：加载 KSU，
#     late-load.sh 会替代 post-fs-data.sh，service.sh 仍会执行；
#   - 寻风等“面具环境”类工具：多数只保证当次会话可安装/启用模块，重启即失效；
#   - 只给 root shell 的工具：没有模块框架，需要从解压目录直接运行 optctl。
#
# 本文件把三种情况收敛成统一的“会话”状态：temp / persistent / stale。
# 临时会话只承诺运行期改动，不承诺开机注入、early HAL 屏蔽和 ro.* 早期属性。

[ -n "${HYPERNET_SESSION_LOADED:-}" ] && return 0
HYPERNET_SESSION_LOADED=1

SESSION_FILE="${SESSION_FILE:-$NETOPT_DATA/session.conf}"
SESSION_STATE_FILE="${SESSION_STATE_FILE:-$NETOPT_DATA/session.state}"

session_boot_id() {
  cat /proc/sys/kernel/random/boot_id 2>/dev/null | tr -d '\r\n'
}

session_uptime_sec() {
  su_raw=$(cut -d. -f1 /proc/uptime 2>/dev/null)
  case "$su_raw" in ''|*[!0-9]*) printf '0' ;; *) printf '%s' "$su_raw" ;; esac
}

# 当前提权来源。临时 Root 的 late-load 会设置 KSU_LATE_LOAD=1；
# 旧版/第三方 loader 可能只设置 KSU_RUNTIME_MODE=late-load，两个都认。
# 注意：持久 KernelSU 的 su shell 同样可能处于 u:r:ksu:s0，不能只凭 SELinux
# 域判断 late-load，否则会把每次普通 root 都误标成临时会话。
session_root_name() {
  if [ "$(id -u 2>/dev/null)" != "0" ]; then
    printf '%s' 'none'
    return 0
  fi
  if [ "${KSU_LATE_LOAD:-0}" = "1" ] || [ "${KSU_RUNTIME_MODE:-}" = "late-load" ]; then
    printf '%s' 'KernelSU Late-Load'
    return 0
  fi
  # KernelSU 主线及常见分支（KernelSU Next / SukiSU / ReSukiSU / Wild KSU /
  # BakaSU / FinaSU / diksu / kimisu7 等）都沿用 KSU 环境变量或 ksu 数据目录。
  if [ "${KSU:-}" = "true" ] || [ "${KSU:-}" = "1" ] || [ -n "${KSU_VER:-}" ] \
     || [ -n "${KSU_KERNEL_VER:-}" ] || [ "${KSU_NEXT:-}" = "true" ] \
     || [ "${SUKISU:-}" = "true" ] || [ "${REKSU:-}" = "true" ] \
     || [ "${BAKASU:-}" = "true" ] || [ "${FINASU:-}" = "true" ] \
     || [ -d /data/adb/ksu ] || [ -d /data/adb/suksu ] \
     || [ -d /data/adb/bakasu ] || [ -d /data/adb/finasu ]; then
    printf '%s' 'KernelSU'
    return 0
  fi
  if [ -n "${APATCH:-}" ] || [ -d /data/adb/ap ] || [ -d /data/adb/apatch ]; then
    printf '%s' 'APatch'
    return 0
  fi
  if [ -n "${MAGISK_VER:-}" ] || [ -d /data/adb/magisk ]; then
    printf '%s' 'Magisk'
    return 0
  fi
  srn_ctx=$(cat /proc/self/attr/current 2>/dev/null | tr -d '\000')
  case "$srn_ctx" in
    *u:r:ksu:s0*) printf '%s' 'KernelSU' ;;
    *) printf '%s' 'Root Shell' ;;
  esac
}

session_read_field() {
  sed -n "s/^$1=//p" "$SESSION_FILE" 2>/dev/null | head -n 1
}

# 解析当前会话，不写文件。参数为调用来源（late-load / service / optctl / ...）。
session_detect() {
  sd_source="${1:-}"
  SESSION_BOOT=$(session_boot_id)
  SESSION_UPTIME=$(session_uptime_sec)
  SESSION_MODE=persistent
  SESSION_SOURCE="$sd_source"
  SESSION_STARTED=""
  SESSION_APPLIED=0
  SESSION_LAST_TEMP=0
  SESSION_STALE=0

  if [ -f "$SESSION_FILE" ]; then
    sd_boot=$(session_read_field boot_id)
    sd_mode=$(session_read_field mode)
    sd_source_saved=$(session_read_field source)
    sd_started=$(session_read_field started)
    sd_applied=$(session_read_field applied)
    if [ "$sd_boot" = "$SESSION_BOOT" ]; then
      [ -n "$sd_source_saved" ] && SESSION_SOURCE="$sd_source_saved"
      SESSION_STARTED="$sd_started"
      case "$sd_applied" in 1) SESSION_APPLIED=1 ;; *) SESSION_APPLIED=0 ;; esac
      case "$sd_mode" in
        temp) SESSION_MODE=temp ;;
        *) SESSION_MODE=persistent ;;
      esac
    else
      # 重启后旧会话一定已经失效。保留“上次是临时会话”的信息，供控制台提示。
      case "$sd_mode" in
        temp)
          SESSION_MODE=stale
          SESSION_STALE=1
          SESSION_LAST_TEMP=1
          SESSION_STARTED="$sd_started"
          ;;
      esac
    fi
  fi

  # 环境变量是强信号：KSU late-load 不执行 post-fs-data，但会执行 late-load.sh。
  if [ "${NETOPT_SESSION_FORCE:-0}" = "1" ] || [ "${KSU_LATE_LOAD:-0}" = "1" ] \
     || [ "${KSU_RUNTIME_MODE:-}" = "late-load" ]; then
    SESSION_MODE=temp
  fi

  # 不在标准模块目录里运行，说明是从解压目录/临时目录手动执行，必然是会话级。
  case "$NETOPT_MODDIR" in
    /data/adb/modules/hyperos4_opt|/data/adb/modules_update/hyperos4_opt) ;;
    *) SESSION_MODE=temp ;;
  esac

  # 没有 post-fs-data 标记，说明这次提权没有走过标准开机链路：
  # KernelSU late-load / 面具环境 / 纯 root shell / 刚刷入尚未重启，均按会话级处理。
  # post-fs-data 自己调用时会随后强制写 persistent，不受影响。
  if [ ! -f "$SESSION_FILE" ]; then
    case "$sd_source" in
      service|optctl|info|status) SESSION_MODE=temp ;;
    esac
  fi

  SESSION_ROOT=$(session_root_name)
  case "$SESSION_ROOT" in
    none) SESSION_MODE=preview ;;
  esac

  # service.sh / WebUI 的 root shell 不一定继承 KSU_LATE_LOAD，但会话标记里保留了
  # 最初的 late-load 来源与提权来源；temp 会话下据此把来源标回 Late-Load。
  if [ "$SESSION_MODE" = "temp" ]; then
    if [ "$SESSION_SOURCE" = "late-load" ] && [ "$SESSION_ROOT" = "KernelSU" ]; then
      SESSION_ROOT='KernelSU Late-Load'
    fi
    if [ -f "$SESSION_FILE" ] && [ "$(session_read_field boot_id)" = "$SESSION_BOOT" ]; then
      sd_root_saved=$(session_read_field root)
      case "$sd_root_saved" in
        'KernelSU Late-Load')
          case "$SESSION_ROOT" in
            'Root Shell'|'KernelSU') SESSION_ROOT='KernelSU Late-Load' ;;
          esac
          ;;
        KernelSU|APatch|Magisk)
          [ "$SESSION_ROOT" = "Root Shell" ] && SESSION_ROOT="$sd_root_saved"
          ;;
      esac
    fi
  fi

  case "$SESSION_MODE" in
    temp)      SESSION_NOTE='重启后自动失效；重新提权后请点“重新应用”。' ;;
    stale)     SESSION_NOTE='改动已随重启还原；重新提权后可再次应用。' ;;
    persistent) SESSION_NOTE='持久 Root：开机脚本会自动应用。' ;;
    preview)   SESSION_NOTE='未连接 Root：当前为只读预览。' ;;
  esac

  case "$SESSION_MODE" in
    temp|stale)
      SESSION_LIMITS='运行期功能可用；KernelSU late-load 下电池解锁可运行期 bind 屏蔽 HAL；initrc/preinit 注入与 ro.* 早期属性不可用。'
      ;;
    *) SESSION_LIMITS='' ;;
  esac
}

# 写入/更新会话标记。session_init 只应在启动脚本或显式 apply 时调用。
session_init() {
  ensure_dirs
  session_detect "${1:-}"
  [ "$SESSION_MODE" = "preview" ] && return 0

  # 启动脚本本身就是证据：post-fs-data 能跑，说明本次是持久 Root 开机；
  # late-load / hotinstall / temp-run 则一定是会话级。
  case "${1:-}" in
    post-fs-data) SESSION_MODE=persistent ;;
    late-load|hotinstall|temp-run) SESSION_MODE=temp ;;
  esac

  # 同一开机会话里已经有 temp 标记，任何后续调用都不能把它降级成 persistent
  if [ -f "$SESSION_FILE" ] && [ "$(session_read_field boot_id)" = "$SESSION_BOOT" ] \
     && [ "$(session_read_field mode)" = "temp" ]; then
    SESSION_MODE=temp
  fi
  # 新开机不继承上一会话的开始时间与“已应用”状态
  if [ -f "$SESSION_FILE" ] && [ "$(session_read_field boot_id)" != "$SESSION_BOOT" ]; then
    SESSION_STARTED=""
    SESSION_APPLIED=0
  fi
  si_started="$SESSION_STARTED"
  [ -n "$si_started" ] || si_started=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)
  si_applied="$SESSION_APPLIED"
  si_source="${1:-}"
  # 同一开机会话里，service.sh / optctl 继续沿用它最初的来源（late-load /
  # hotinstall / temp-run），不要把“临时会话”写成泛化的 service/optctl。
  if [ -f "$SESSION_FILE" ] && [ "$(session_read_field boot_id)" = "$SESSION_BOOT" ] \
     && [ "$(session_read_field mode)" = "temp" ]; then
    si_prev_source=$(session_read_field source)
    case "$si_prev_source" in
      late-load|hotinstall|temp-run) si_source="$si_prev_source" ;;
    esac
  fi
  {
    printf 'mode=%s\n' "$SESSION_MODE"
    printf 'boot_id=%s\n' "$SESSION_BOOT"
    printf 'root=%s\n' "$SESSION_ROOT"
    printf 'source=%s\n' "$si_source"
    printf 'started=%s\n' "$si_started"
    printf 'applied=%s\n' "$si_applied"
    printf 'updated=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
  } > "$SESSION_FILE" 2>/dev/null
  chmod 0644 "$SESSION_FILE" 2>/dev/null
  return 0
}

session_mark_applied() {
  ensure_dirs
  [ -f "$SESSION_FILE" ] || session_init "${1:-service}"
  sa_boot=$(session_read_field boot_id)
  [ "$sa_boot" = "$(session_boot_id)" ] || session_init "${1:-service}"
  # 先把字段读到变量，再打开重定向；否则 { ... } > file 会先截断文件，
  # 组内的 session_read_field 只能读到空值。
  sm_mode=$(session_read_field mode)
  sm_boot=$(session_read_field boot_id)
  sm_root=$(session_read_field root)
  sm_source=$(session_read_field source)
  sm_started=$(session_read_field started)
  {
    printf 'mode=%s\n' "$sm_mode"
    printf 'boot_id=%s\n' "$sm_boot"
    printf 'root=%s\n' "$sm_root"
    printf 'source=%s\n' "$sm_source"
    printf 'started=%s\n' "$sm_started"
    printf 'applied=1\n'
    printf 'applied_at=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
    printf 'updated=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
  } > "$SESSION_FILE" 2>/dev/null
  chmod 0644 "$SESSION_FILE" 2>/dev/null
  return 0
}

session_state_set() {
  ensure_dirs
  {
    printf 'state=%s\n' "$1"
    printf 'mode=%s\n' "${SESSION_MODE:-persistent}"
    printf 'pid=%s\n' "${2:-}"
    printf 'updated=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
  } > "$SESSION_STATE_FILE" 2>/dev/null
  return 0
}

session_cleanup() {
  rm -f "$SESSION_FILE" "$SESSION_STATE_FILE" 2>/dev/null
  return 0
}

session_is_temp() {
  [ "$SESSION_MODE" = "temp" ] || [ "$SESSION_MODE" = "stale" ]
}

# 输出给 optctl info 的 KEY=VALUE，值里不要出现换行
session_status_kv() {
  kv SESSION_MODE "${SESSION_MODE:-persistent}"
  kv SESSION_ROOT "${SESSION_ROOT:-none}"
  kv SESSION_SOURCE "${SESSION_SOURCE:-}"
  kv SESSION_APPLIED "${SESSION_APPLIED:-0}"
  kv SESSION_STARTED "${SESSION_STARTED:-}"
  kv SESSION_NOTE "${SESSION_NOTE:-}"
  kv SESSION_LIMITS "${SESSION_LIMITS:-}"
}

session_status_text() {
  echo "会话模式  : ${SESSION_MODE}"
  echo "提权来源  : ${SESSION_ROOT}"
  echo "会话来源  : ${SESSION_SOURCE:-—}"
  echo "会话开始  : ${SESSION_STARTED:-—}"
  echo "本次已应用: $([ "${SESSION_APPLIED:-0}" = "1" ] && echo 是 || echo 否)"
  echo "说明      : ${SESSION_NOTE}"
  [ -n "${SESSION_LIMITS:-}" ] && echo "临时限制  : ${SESSION_LIMITS}"
}
