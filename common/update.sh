#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 系统更新屏蔽（v1.25.0 重做）
#
# 为什么不冻结 updater：
#   HyperOS 上 com.android.updater 属于「可卸载但不建议冻结」的系统组件。
#   pm disable-user（即冻结）会让更新客户端的服务在 system_server 里留下一个
#   反复重连的死 binder，部分机型表现为「系统更新 无响应 → 系统界面重启」，
#   在临时 Root（late-load，system_server 早已跑起来）下尤其明显。
#   现在改成 pm uninstall --user 0（只对当前用户移除，等同于官方可回滚的卸载），
#   恢复用 cmd package install-existing --user 0，不动系统分区、不冻结进程。
#
# 分层：
#   1) 用户级移除 updater 包（主手段，重启后仍然有效）
#   2) iptables 按 UID 阻断 updater 的出网（即使被系统重新装回也下不到包）
#   3) 版本号伪装（可选，默认关）：只在开机早期由 post-fs-data 写 ro.*，
#      运行期绝不改 ro.*（那是软重启的经典来源），临时 Root 自动跳过
#
# 全程不 stop/disable 任何 init 服务，不 kill HAL，不写 update_engine。

UPDATE_PKG_LIST="com.android.updater com.xiaomi.miui.update com.miui.updater com.xiaomi.ota"
UPDATE_BAK="$BACKUP_DIR/update.bak"
UPDATE_STATE="$NETOPT_DATA/update.block"
UPDATE_CHAIN="H4OTA"
UPDATE_RULE_MARK="h4ota"

# 动态发现本机真实存在的更新客户端（只返回已安装的包）；stdout 每行一个包名
update_discover() {
  have_cmd pm || return 1
  ud_list=$(safe_cmd 6 pm list packages 2>/dev/null | sed -n 's/^package://p')
  [ -n "$ud_list" ] || return 1
  for ud_pkg in $ud_list; do
    case "$ud_pkg" in
      com.android.updater|com.xiaomi.miui.update|com.miui.updater|com.xiaomi.ota) printf '%s\n' "$ud_pkg" ;;
      *updater*|*.miui.update) printf '%s\n' "$ud_pkg" ;;
      *.ota)
        # 只认最后一段正好是 ota 的包名，避免误伤 com.xxx.otacerts 之类的组件
        case "${ud_pkg##*.}" in ota) printf '%s\n' "$ud_pkg" ;; esac
        ;;
    esac
  done | sort -u
}

# 记录每个包在本模块动手前的状态：installed / absent
# 旧版记录 enabled/disabled（冻结口径），这里统一改成"是否对当前用户安装"
update_backup_once() {
  ensure_dirs
  [ -f "$UPDATE_BAK" ] || : > "$UPDATE_BAK" 2>/dev/null
  for ub_pkg in $1; do
    grep -qF "$ub_pkg|" "$UPDATE_BAK" 2>/dev/null && continue
    printf '%s|installed\n' "$ub_pkg" >> "$UPDATE_BAK" 2>/dev/null
  done
  return 0
}

# 包的 UID 列表（网络层拦截用）：必须在移除之前取，移除后 pm 就查不到了
update_pkg_uids() {
  upu_out=""
  if have_cmd cmd; then
    upu_dump=$(safe_cmd 8 cmd package list packages -U 2>/dev/null)
    for upu_pkg in $1; do
      upu_line=$(printf '%s\n' "$upu_dump" | grep -F "package:$upu_pkg " | head -n 1)
      upu_uid=$(printf '%s' "$upu_line" | sed -n 's/.*uid:\([0-9][0-9]*\).*/\1/p')
      [ -n "$upu_uid" ] && upu_out="$upu_out $upu_uid"
    done
  fi
  printf '%s' "${upu_out# }"
}

# 判断是否已有 OTA 包待安装：update_engine 守护进程常驻，pidof 不能作为判据，
# 这里以 /data/ota_package 下的待安装包为准；存在就完全不干预，避免打断安装流程。
update_ota_in_progress() {
  for uoi_dir in /data/ota_package /data/ota; do
    [ -d "$uoi_dir" ] || continue
    for uoi_f in "$uoi_dir"/*.zip; do
      if [ -f "$uoi_f" ] && [ -s "$uoi_f" ]; then
        return 0
      fi
    done
  done
  return 1
}

# 用户级移除：等价于系统设置里的"卸载更新客户端"，可 install-existing 回滚
# 去掉 DISABLED_UNTIL_USED(3) 兜底：那会把包留在"首次使用才启用"的中间态，
# HyperOS 的更新服务会反复尝试拉起它，反而更容易触发界面重启。
update_remove_batch() {
  for urb_pkg in $1; do
    safe_cmd 8 pm uninstall --user 0 "$urb_pkg" >/dev/null 2>&1
  done
  return 0
}

# 当前仍对用户安装的包（换行分隔）
update_installed_now() {
  safe_cmd 6 pm list packages 2>/dev/null | sed -n 's/^package://p'
}

# ---------------------------------------------------------------- 网络层拦截
# iptables owner 匹配只在 OUTPUT 链生效；Android 12+ 默认有 iptables 兼容层。
# 只拦 updater 自己的 UID，不碰系统其它流量；失败不影响主手段，仅记录。
update_netguard_apply() {
  ung_uids="$1"
  [ -n "$ung_uids" ] || return 0
  ung_ipt=""
  for ung_c in iptables /system/bin/iptables /data/adb/magisk/iptables; do
    command -v "$ung_c" >/dev/null 2>&1 && { ung_ipt="$ung_c"; break; }
  done
  [ -n "$ung_ipt" ] || { log "更新屏蔽: 无 iptables，跳过网络层拦截"; return 0; }
  update_netguard_one "$ung_ipt" "$ung_uids"
  # 只拦 IPv4 不够：系统更新下载会优先走 IPv6，漏掉 v6 等于没拦。
  ung_ipt6=""
  for ung_c in ip6tables /system/bin/ip6tables /data/adb/magisk/ip6tables; do
    command -v "$ung_c" >/dev/null 2>&1 && { ung_ipt6="$ung_c"; break; }
  done
  [ -n "$ung_ipt6" ] && update_netguard_one "$ung_ipt6" "$ung_uids"
  log "更新屏蔽: 已按 UID 阻断 updater 出网（${ung_uids}，IPv4${ung_ipt6:++IPv6}）"
  return 0
}

# 单个 iptables 族落规则：建链 → 按 UID 跳转 → 链内只 REJECT 80/443
update_netguard_one() {
  uno_ipt="$1"
  uno_uids="$2"
  [ -n "$uno_ipt" ] || return 0
  "$uno_ipt" -w -nL "$UPDATE_CHAIN" >/dev/null 2>&1 || \
    "$uno_ipt" -w -N "$UPDATE_CHAIN" >/dev/null 2>&1
  for uno_uid in $uno_uids; do
    "$uno_ipt" -w -C OUTPUT -m owner --uid-owner "$uno_uid" -j "$UPDATE_CHAIN" >/dev/null 2>&1 || \
      "$uno_ipt" -w -A OUTPUT -m owner --uid-owner "$uno_uid" -j "$UPDATE_CHAIN" >/dev/null 2>&1
  done
  for uno_port in 80 443; do
    "$uno_ipt" -w -C "$UPDATE_CHAIN" -p tcp --dport "$uno_port" -j REJECT >/dev/null 2>&1 || \
      "$uno_ipt" -w -A "$UPDATE_CHAIN" -p tcp --dport "$uno_port" -j REJECT >/dev/null 2>&1
  done
  return 0
}

update_netguard_clear() {
  ung_ipt=""
  for ung_c in iptables /system/bin/iptables /data/adb/magisk/iptables; do
    command -v "$ung_c" >/dev/null 2>&1 && { ung_ipt="$ung_c"; break; }
  done
  [ -n "$ung_ipt" ] || return 0
  for ung_c in "$ung_ipt" ip6tables /system/bin/ip6tables /data/adb/magisk/ip6tables; do
    command -v "$ung_c" >/dev/null 2>&1 || continue
    for ung_uid in $(sed -n 's/^uids=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1); do
      "$ung_c" -w -D OUTPUT -m owner --uid-owner "$ung_uid" -j "$UPDATE_CHAIN" >/dev/null 2>&1
    done
    "$ung_c" -w -F "$UPDATE_CHAIN" >/dev/null 2>&1
    "$ung_c" -w -X "$UPDATE_CHAIN" >/dev/null 2>&1
  done
  return 0
}

# ---------------------------------------------------------------- 版本号伪装（可选）
# 只在开机早期（post-fs-data / late-load 之前的持久环境）由 post-fs-data.sh 调用。
# 运行期改 ro.* 会让已经初始化过它的 PackageManager / system_server 读到不一致的值，
# 这是「模块装完手机自己重启」的典型原因，因此这里只允许早期写、且默认关闭。
update_spoof_value() {
  usv_cur=$(getprop ro.build.version.incremental 2>/dev/null)
  case "$usv_cur" in ''|*h4ota*) printf '%s' "$usv_cur" ; return 0 ;; esac
  printf '%s-h4ota' "$usv_cur"
}

update_spoof_early() {
  [ "${NETOPT_OTA_SPOOF:-off}" = "on" ] || return 0
  # 临时会话（late-load / 热安装 / 纯 root shell）绝不动 ro.*：
  # 这时 system_server 已经在跑，改只读属性等于给系统换血
  if [ "${SESSION_MODE:-persistent}" = "temp" ] || [ "${KSU_LATE_LOAD:-0}" = "1" ]; then
    log_warn "更新屏蔽: 临时 Root 下跳过版本号伪装（运行期改 ro.* 会触发系统服务重启）"
    return 0
  fi
  usp_val=$(update_spoof_value)
  [ -n "$usp_val" ] || return 0
  command -v resetprop >/dev/null 2>&1 || { log "更新屏蔽: 无 resetprop，跳过版本号伪装"; return 0; }
  for usp_key in ro.build.version.incremental ro.mi.os.version.incremental; do
    usp_cur=$(getprop "$usp_key" 2>/dev/null)
    [ -n "$usp_cur" ] || continue
    [ "$usp_cur" = "$usp_val" ] && continue
    # -n：只改属性表，不触发 init 的 property 触发器
    resetprop -n "$usp_key" "$usp_val" >/dev/null 2>&1 || \
      resetprop "$usp_key" "$usp_val" >/dev/null 2>&1
    log "更新屏蔽: 版本号伪装 ${usp_key} -> ${usp_val}"
  done
  return 0
}

update_spoof_restore() {
  for usr_key in ro.build.version.incremental ro.mi.os.version.incremental; do
    usr_cur=$(getprop "$usr_key" 2>/dev/null)
    case "$usr_cur" in *h4ota) resetprop -n "$usr_key" "${usr_cur%-h4ota}" >/dev/null 2>&1 ;; esac
  done
  return 0
}

# ---------------------------------------------------------------- 主流程
update_apply() {
  if ! have_cmd pm; then
    log "更新屏蔽: pm 不可用，跳过"
    return 1
  fi

  ud_pkgs=$(update_discover | tr '\n' ' ')
  if [ -z "$(printf '%s' "$ud_pkgs" | tr -d ' ')" ]; then
    # 之前移除过（pm list packages 不再列出）也算成功，只要状态文件在
    ud_prev=$(sed -n 's/^pkgs=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
    if [ -n "$ud_prev" ]; then
      log "更新屏蔽: 更新客户端仍处于移除状态（$(printf '%s' "$ud_prev")）"
      return 0
    fi
    log_warn "更新屏蔽: 没有发现任何更新客户端包，跳过"
    return 1
  fi

  if update_ota_in_progress; then
    log_warn "更新屏蔽: 检测到 update_engine 正在运行（可能有 OTA 正在安装），本次不做任何改动"
    return 1
  fi

  # 已落地就不重复动（每次 pm 都是一次 app_process 冷启动）
  ud_marked=$(sed -n 's/^removed=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
  if [ -n "$ud_marked" ]; then
    ud_now=$(update_installed_now)
    ud_ok=1
    for ud_pkg in $ud_marked; do
      case " $ud_now " in
        *"$ud_pkg"*) ud_ok=0; break ;;
      esac
    done
    if [ "$ud_ok" = "1" ]; then
      update_netguard_apply "$(sed -n 's/^uids=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)"
      return 0
    fi
  fi

  ud_uids=$(update_pkg_uids "$ud_pkgs")
  update_backup_once "$ud_pkgs"
  # 开机阶段 PackageManager 可能还没完全就绪，失败时等一会儿重试，避免"这次没屏蔽上"
  ud_done=""
  ud_fail=""
  for ud_try in 1 2 3; do
    update_remove_batch "$ud_pkgs"
    ud_now=$(update_installed_now)
    ud_done=""
    ud_fail=""
    for ud_pkg in $ud_pkgs; do
      case " $ud_now " in
        *"$ud_pkg"*)
          ud_fail="$ud_fail $ud_pkg"
          ;;
        *)
          ud_done="$ud_done $ud_pkg"
          safe_cmd 6 am force-stop "$ud_pkg" >/dev/null 2>&1
          ;;
      esac
    done
    [ -z "$(printf '%s' "$ud_fail" | tr -d ' ')" ] && break
    [ "$ud_try" = "3" ] && break
    sleep 5
  done

  # 网络层兜底：被移除的包也可能被系统重新装回，UID 拦截照样生效
  [ -n "$ud_uids" ] && update_netguard_apply "$ud_uids"

  ensure_dirs
  if [ -n "$ud_done" ] || [ -n "$ud_uids" ]; then
    {
      printf 'apply=1\n'
      printf 'pkgs=%s\n' "${ud_done# }"
      printf 'removed=%s\n' "${ud_done# }"
      printf 'uids=%s\n' "$ud_uids"
      printf 'netguard=%s\n' "$( [ -n "$ud_uids" ] && echo on || echo off )"
      printf 'at=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
    } > "$UPDATE_STATE" 2>/dev/null
    [ -n "$ud_done" ] && log "更新屏蔽: 已对当前用户移除${ud_done}（不再检查/下载 OTA）"
    [ -n "$ud_fail" ] && log_warn "更新屏蔽: 未能移除:${ud_fail}（已用 UID 拦截兜底）"
    return 0
  fi
  rm -f "$UPDATE_STATE" 2>/dev/null
  log_error "更新屏蔽: 移除与拦截均失败，请确认设备已 root 且包名存在"
  return 1
}

update_restore() {
  update_netguard_clear
  if [ -f "$UPDATE_BAK" ]; then
    while IFS='|' read -r ur_pkg ur_orig || [ -n "$ur_pkg" ]; do
      [ -n "$ur_pkg" ] || continue
      # 旧版备份里的 enabled/disabled 也一并装回：本版改用移除，先装回再谈启用
      case "$ur_orig" in
        absent) continue ;;
        *) safe_cmd 8 pm install-existing --user 0 "$ur_pkg" >/dev/null 2>&1 && \
             log "更新屏蔽: 已恢复 $ur_pkg（可正常检查 OTA）" ;;
      esac
    done < "$UPDATE_BAK"
  else
    ur_marked=$(sed -n 's/^removed=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
    for ur_pkg in $ur_marked; do
      safe_cmd 8 pm install-existing --user 0 "$ur_pkg" >/dev/null 2>&1 && \
        log "更新屏蔽: 已恢复 $ur_pkg"
    done
  fi
  # 兼容旧版状态文件里的 "pkgs="（冻结口径）
  ur_legacy=$(sed -n 's/^pkgs=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
  if [ ! -f "$UPDATE_BAK" ]; then
    for ur_pkg in $ur_legacy; do
      safe_cmd 8 pm enable --user 0 "$ur_pkg" >/dev/null 2>&1
    done
  fi
  update_spoof_restore
  rm -f "$UPDATE_STATE" "$UPDATE_BAK" 2>/dev/null
  return 0
}

# 控制台高频调用：只读状态文件，不跑 pm
update_is_on() {
  [ -f "$UPDATE_STATE" ] || { printf 'off'; return 0; }
  us_pkgs=$(sed -n 's/^pkgs=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
  us_rm=$(sed -n 's/^removed=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
  if [ -n "$us_pkgs" ] || [ -n "$us_rm" ]; then printf 'on'; else printf 'off'; fi
}

# 详细状态（optctl update-block status 用）
update_status() {
  us_state=$(update_is_on)
  us_marked=$(sed -n 's/^removed=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
  [ -n "$us_marked" ] || us_marked=$(sed -n 's/^pkgs=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)
  echo "state=$us_state"
  echo "marker=$([ -f "$UPDATE_STATE" ] && echo yes || echo no)"
  echo "removed=$us_marked"
  echo "netguard=$(sed -n 's/^netguard=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)"
  echo "uids=$(sed -n 's/^uids=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)"
  echo "spoof=${NETOPT_OTA_SPOOF:-off}"
  echo "spoof_value=$(getprop ro.build.version.incremental 2>/dev/null)"
  echo "at=$(sed -n 's/^at=//p' "$UPDATE_STATE" 2>/dev/null | head -n 1)"
  us_now=$(update_installed_now)
  us_still=""
  for us_pkg in $us_marked; do
    case " $us_now " in *"$us_pkg"*) us_still="$us_still $us_pkg" ;; esac
  done
  echo "still_installed=${us_still# }"
  echo "candidates=$(update_discover | tr '\n' ' ')"
  echo "ota_engine=$(pidof update_engine 2>/dev/null)"
}
