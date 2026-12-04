#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# HyperOS 内部机制适配库：后台保活（Millet/Greezer/Aurogon）、PowerKeeper 后台留存、
# 幽灵进程上限、Doze 白名单、GMS 待机、广告/统计组件精简。
#
# 知识来源（shizukuapps.com 与开源项目的实测报告）：
#   - HyperOS-FCM-Fix 技术调查（GitHub: dingwen07/HyperOS-FCM-Fix）：
#       · Settings.System.MILLET_NO_RESTRICT_APP = 「无限制」包名单（逗号分隔），
#         Aurogon 快速冻结与 PowerStrategyMode 冻结前都会查这份名单；
#         PowerKeeper 会用自己的 UserConfigure 数据库重建投影、丢掉外部写入的条目，
#         因此需要 watchdog 周期性补写（与 FCM Fix 的修复策略一致）。
#       · dumpsys greezer IM GMS disable = 关闭 Greezer 的 GMS 限制器
#         （锁屏后冻结 GMS 的那条路径），易失开关，重启后需补写。
#       · dumpsys greezer LM add <pkg> = 加入 Aurogon 普通允许名单（辅助手段）。
#   - HyperOSUnfcker（GitHub: enki013/hyperosunfcker）：
#       · appops set com.miui.powerkeeper WRITE_SETTINGS/GET_USAGE_STATS/
#         RUN_IN_BACKGROUND deny = 阻止 PowerKeeper 强停后台，提升多任务留存。
#       · device_config activity_manager max_phantom_processes = 幽灵进程上限
#         （默认约 32，可提到 128/512/1024，终端/游戏多任务受益）。
#       · cmd deviceidle whitelist -<pkg> = 移出 Doze 白名单（清掉常唤醒大户）。
#       · am set-standby-bucket <pkg> 40 = GMS/GSF 待机桶降到 rare（省电）。
#       · pm disable-user com.miui.msa.global / com.miui.daemon = 广告与统计组件。
#
# 原则：全部改动记录到 backup/hyperos.bak，optctl reset / 卸载时按记录还原；
#       节点/命令缺失即跳过，不影响其它优化。

[ -n "${HYPEROS_LOADED:-}" ] && return 0
HYPEROS_LOADED=1

HYPEROS_BAK="$BACKUP_DIR/hyperos.bak"
HYPEROS_MILLET_KEY=MILLET_NO_RESTRICT_APP
HYPEROS_PK_PKG=com.miui.powerkeeper
HYPEROS_TELEMETRY_PKGS="com.miui.msa.global com.miui.daemon"
HYPEROS_DOZE_PKGS="com.facebook.services com.facebook.appmanager"

# ---------------------------------------------------------------- 备份记账

hyperos_bak_set() {
  ensure_dirs
  [ -f "$HYPEROS_BAK" ] && grep -qF "$1|" "$HYPEROS_BAK" 2>/dev/null && return 0
  printf '%s|%s\n' "$1" "$2" >> "$HYPEROS_BAK" 2>/dev/null
  return 0
}

hyperos_bak_has() {
  [ -f "$HYPEROS_BAK" ] && grep -qF "$1|" "$HYPEROS_BAK" 2>/dev/null
}

hyperos_bak_get() {
  [ -f "$HYPEROS_BAK" ] || return 1
  hb_line=$(grep -F "$1|" "$HYPEROS_BAK" 2>/dev/null | head -n 1)
  [ -n "$hb_line" ] || return 1
  printf '%s' "${hb_line#*|}"
}

hyperos_bak_drop() {
  [ -f "$HYPEROS_BAK" ] || return 0
  # 注意：grep -v 全部过滤掉时退出码为 1，不能用 && 串联 mv，
  # 否则删除最后一条时备份清不空（会导致还原不彻底）
  grep -vF "$1|" "$HYPEROS_BAK" > "$HYPEROS_BAK.t" 2>/dev/null
  mv "$HYPEROS_BAK.t" "$HYPEROS_BAK" 2>/dev/null
  return 0
}

# ---------------------------------------------------------------- 推送/后台保活（Millet + Greezer + 自启动）

# 读取当前 MILLET 名单（逗号分隔，去掉空格）
millet_get() {
  have_cmd settings || return 1
  mg_v=$(settings --user 0 get system "$HYPEROS_MILLET_KEY" 2>/dev/null)
  case "$mg_v" in ''|null) mg_v=$(settings get system "$HYPEROS_MILLET_KEY" 2>/dev/null) ;; esac
  [ "$mg_v" = "null" ] && mg_v=""
  printf '%s' "$mg_v" | tr -d ' '
}

# 合并写入：保留系统已有条目，追加保活包（幂等，watchdog 反复调用安全）
millet_apply() {
  have_cmd settings || { log "保活: settings 不可用，跳过 Millet"; return 1; }
  ma_cur=$(millet_get)
  [ "$ma_cur" = "null" ] && ma_cur=""
  hyperos_bak_set millet "$ma_cur"
  ma_merged=""
  for ma_p in $(printf '%s' "$ma_cur" | tr ',' ' ') $NETOPT_PUSH_PKGS; do
    [ -n "$ma_p" ] || continue
    case ",$ma_merged," in
      *",$ma_p,"*) : ;;
      *) ma_merged="${ma_merged:+$ma_merged,}$ma_p" ;;
    esac
  done
  [ -n "$ma_merged" ] || return 0
  if [ "$ma_cur" != "$ma_merged" ]; then
    settings --user 0 put system "$HYPEROS_MILLET_KEY" "$ma_merged" >/dev/null 2>&1 \
      || settings put system "$HYPEROS_MILLET_KEY" "$ma_merged" >/dev/null 2>&1
    log "保活: MILLET_NO_RESTRICT_APP 已更新（$ma_merged）"
  fi
  return 0
}

millet_restore() {
  have_cmd settings || return 0
  hyperos_bak_has millet || return 0
  mv_val=$(hyperos_bak_get millet)
  if [ -n "$mv_val" ]; then
    settings --user 0 put system "$HYPEROS_MILLET_KEY" "$mv_val" >/dev/null 2>&1 \
      || settings put system "$HYPEROS_MILLET_KEY" "$mv_val" >/dev/null 2>&1
  else
    settings --user 0 delete system "$HYPEROS_MILLET_KEY" >/dev/null 2>&1 \
      || settings delete system "$HYPEROS_MILLET_KEY" >/dev/null 2>&1
  fi
  hyperos_bak_drop millet
  log "保活: MILLET_NO_RESTRICT_APP 已还原"
  return 0
}

# Greezer：关闭 GMS 限制器 + 保活包加入 Aurogon 普通允许名单（辅助）
greezer_apply() {
  have_cmd dumpsys || return 0
  dumpsys greezer IM GMS disable >/dev/null 2>&1 \
    && log "保活: Greezer GMS 限制器已关闭（易失，watchdog 周期补写）" || true
  for gp in $NETOPT_PUSH_PKGS; do
    [ -n "$gp" ] && dumpsys greezer LM add "$gp" >/dev/null 2>&1
  done
  return 0
}

greezer_restore() {
  have_cmd dumpsys || return 0
  dumpsys greezer IM GMS enable >/dev/null 2>&1 || true
  # LM 允许名单是运行期状态，重启自动清空，无需逐条移除
  log "保活: Greezer GMS 限制器已恢复"
  return 0
}

# 小米自启动 AppOps（AUTO_START）：保住推送目标进程被杀后还能被拉起
push_autostart_allow() {
  hy_has_appops || return 0
  for pa_p in $NETOPT_PUSH_PKGS; do
    [ -n "$pa_p" ] || continue
    hyperos_bak_has "autostart.$pa_p" && continue
    pa_mode=$(hy_appops get "$pa_p" AUTO_START 2>/dev/null | sed -n 's/^[^:]*: *//p' | awk '{print $1}' | tr -d ';')
    [ "$pa_mode" = "allow" ] && continue
    hyperos_bak_set "autostart.$pa_p" "${pa_mode:-default}"
    hy_appops set "$pa_p" AUTO_START allow >/dev/null 2>&1 \
      && log "保活: $pa_p 自启动 AUTO_START=${pa_mode:-default} -> allow"
  done
  return 0
}

push_autostart_restore() {
  hy_has_appops || return 0
  [ -f "$HYPEROS_BAK" ] || return 0
  # 先用命令替换取全 key 列表再逐条处理，避免边读边改备份文件的竞态
  for pa_key in $(grep -F "autostart." "$HYPEROS_BAK" 2>/dev/null | cut -d'|' -f1); do
    [ -n "$pa_key" ] || continue
    pa_val=$(grep -F "$pa_key|" "$HYPEROS_BAK" 2>/dev/null | head -n 1 | cut -d'|' -f2)
    pa_pkg=${pa_key#autostart.}
    hy_appops set "$pa_pkg" AUTO_START "${pa_val:-default}" >/dev/null 2>&1
    hyperos_bak_drop "$pa_key"
  done
  return 0
}

# 推送/后台保活总开关
push_keep_apply() {
  [ "$NETOPT_PUSH_KEEP" = "on" ] || return 0
  millet_apply
  greezer_apply
  push_autostart_allow
  return 0
}

push_keep_restore() {
  millet_restore
  greezer_restore
  push_autostart_restore
  return 0
}

# ---------------------------------------------------------------- 系统命令兼容
# 部分 ROM 只保留 `cmd appops` / `cmd device_config`，没有旧的 appops /
# device_config 二进制。旧实现 have_cmd appops 判定失败就直接跳过，
# 看起来"开关打开了但完全没效果"。

hy_appops() {
  if have_cmd appops; then
    safe_cmd 6 appops "$@"
  elif have_cmd cmd; then
    safe_cmd 6 cmd appops "$@"
  else
    return 1
  fi
}

hy_has_appops() { have_cmd appops || have_cmd cmd; }

hy_device_config() {
  if have_cmd device_config; then
    safe_cmd 6 device_config "$@"
  elif have_cmd cmd; then
    safe_cmd 6 cmd device_config "$@"
  else
    return 1
  fi
}

hy_has_device_config() { have_cmd device_config || have_cmd cmd; }

# ---------------------------------------------------------------- PowerKeeper 后台留存（AppOps）

# 限制 PowerKeeper 的 WRITE_SETTINGS / GET_USAGE_STATS / RUN_IN_BACKGROUND，
# 防止它强停后台应用（性能/竞技档：游戏语音、下载任务不掉线）
pk_appops_set() {
  hy_has_appops || return 0
  for po_op in WRITE_SETTINGS GET_USAGE_STATS RUN_IN_BACKGROUND; do
    hy_appops set "$HYPEROS_PK_PKG" "$po_op" "$1" >/dev/null 2>&1
  done
  return 0
}

pk_appops_restrict() {
  hyperos_bak_has pk_appops && { pk_appops_set deny; return 0; }
  hyperos_bak_set pk_appops applied
  pk_appops_set deny
  log "后台留存: PowerKeeper AppOps 已限制（WRITE_SETTINGS/GET_USAGE_STATS/RUN_IN_BACKGROUND=deny）"
  return 0
}

pk_appops_restore() {
  hyperos_bak_has pk_appops || return 0
  pk_appops_set allow
  hyperos_bak_drop pk_appops
  log "后台留存: PowerKeeper AppOps 已恢复 allow"
  return 0
}

# ---------------------------------------------------------------- 幽灵进程上限

# Android 幽灵进程监控默认 ~32 个子进程上限，Termux/模拟器/游戏多服务场景不够用
phantom_set() {
  hy_has_device_config || return 0
  ph_cur=$(hy_device_config get activity_manager max_phantom_processes 2>/dev/null)
  [ "$ph_cur" = "null" ] && ph_cur=""
  hyperos_bak_set phantom "$ph_cur"
  if [ -z "$1" ]; then
    # 还原到备份里的原值，而不是一律 delete：
    # 系统原本就是 512/1024 的机型，delete 会把上限压回默认值，比原厂更紧
    ph_val=$(hyperos_bak_get phantom 2>/dev/null)
    if [ -n "$ph_val" ] && [ "$ph_val" != "$ph_cur" ]; then
      hy_device_config put activity_manager max_phantom_processes "$ph_val" >/dev/null 2>&1
      log "幽灵进程: 还原为原值 $ph_val"
    else
      hy_device_config delete activity_manager max_phantom_processes >/dev/null 2>&1
      log "幽灵进程: 已还原系统默认上限"
    fi
    return 0
  fi
  hy_device_config put activity_manager max_phantom_processes "$1" >/dev/null 2>&1 \
    && log "幽灵进程: 上限 -> $1（默认约 32）"
  return 0
}

phantom_restore() {
  hy_has_device_config || return 0
  hyperos_bak_has phantom || return 0
  ph_val=$(hyperos_bak_get phantom)
  if [ -n "$ph_val" ]; then
    hy_device_config put activity_manager max_phantom_processes "$ph_val" >/dev/null 2>&1
  else
    hy_device_config delete activity_manager max_phantom_processes >/dev/null 2>&1
  fi
  hyperos_bak_drop phantom
  return 0
}

# ---------------------------------------------------------------- Doze 白名单 / GMS 待机

# 把常唤醒大户移出 Doze 白名单（在名单里才动，不在就不记账），减少待机耗电
doze_clean() {
  have_cmd cmd || return 0
  # 白名单在一次切档里是固定值，放在循环里会让每个包都冷启动一次 cmd
  dz_list=$(safe_cmd 6 cmd deviceidle whitelist 2>/dev/null)
  for dz_p in $HYPEROS_DOZE_PKGS; do
    hyperos_bak_has "doze.$dz_p" && continue
    case "$dz_list" in
      *"$dz_p"*)
        if cmd deviceidle whitelist -"$dz_p" >/dev/null 2>&1; then
          hyperos_bak_set "doze.$dz_p" removed
          log "省电: $dz_p 已移出 Doze 白名单"
        fi
        ;;
      *)
        hyperos_bak_set "doze.$dz_p" absent
        ;;
    esac
  done
  return 0
}

doze_restore() {
  have_cmd cmd || return 0
  [ -f "$HYPEROS_BAK" ] || return 0
  for dz_key in $(grep -F "doze." "$HYPEROS_BAK" 2>/dev/null | cut -d'|' -f1); do
    [ -n "$dz_key" ] || continue
    dz_val=$(grep -F "$dz_key|" "$HYPEROS_BAK" 2>/dev/null | head -n 1 | cut -d'|' -f2)
    dz_pkg=${dz_key#doze.}
    [ "$dz_val" = "removed" ] && cmd deviceidle whitelist +"$dz_pkg" >/dev/null 2>&1
    hyperos_bak_drop "$dz_key"
  done
  return 0
}

# GMS/GSF 待机桶降到 rare(40)：减少后台任务唤醒（与推送保活互斥时才用）
gms_standby_restrict() {
  have_cmd am || return 0
  am set-standby-bucket com.google.android.gms 40 >/dev/null 2>&1 \
    && log "省电: GMS 待机桶 -> rare(40)"
  am set-standby-bucket com.google.android.gsf 40 >/dev/null 2>&1
  hyperos_bak_set gms_standby restricted
  return 0
}

gms_standby_restore() {
  have_cmd am || return 0
  hyperos_bak_has gms_standby || return 0
  am set-standby-bucket com.google.android.gms 10 >/dev/null 2>&1
  am set-standby-bucket com.google.android.gsf 10 >/dev/null 2>&1
  hyperos_bak_drop gms_standby
  return 0
}

# ---------------------------------------------------------------- 广告/统计组件精简

# MSA 广告服务与统计守护：禁用失败（系统限制）时退回当前用户卸载，均可还原
telemetry_apply() {
  [ "$NETOPT_TELEMETRY" = "on" ] || return 0
  have_cmd pm || return 0
  for tp in $HYPEROS_TELEMETRY_PKGS; do
    hyperos_bak_has "telemetry.$tp" && continue
    if pm disable-user --user 0 "$tp" >/dev/null 2>&1; then
      hyperos_bak_set "telemetry.$tp" disabled
      log "精简: $tp 已禁用（广告/统计）"
    elif pm uninstall -k --user 0 "$tp" >/dev/null 2>&1; then
      hyperos_bak_set "telemetry.$tp" uninstalled
      log "精简: $tp 已卸载（当前用户，广告/统计）"
    else
      log "精简: $tp 禁用失败（系统限制，跳过）"
    fi
  done
  return 0
}

telemetry_restore() {
  have_cmd pm || return 0
  [ -f "$HYPEROS_BAK" ] || return 0
  for tr_key in $(grep -F "telemetry." "$HYPEROS_BAK" 2>/dev/null | cut -d'|' -f1); do
    [ -n "$tr_key" ] || continue
    tr_val=$(grep -F "$tr_key|" "$HYPEROS_BAK" 2>/dev/null | head -n 1 | cut -d'|' -f2)
    tr_pkg=${tr_key#telemetry.}
    [ "$tr_val" = "uninstalled" ] && pm install-existing --user 0 "$tr_pkg" >/dev/null 2>&1
    pm enable --user 0 "$tr_pkg" >/dev/null 2>&1
    hyperos_bak_drop "$tr_key"
  done
  log "精简: 广告/统计组件已恢复"
  return 0
}

# ---------------------------------------------------------------- 档位联动与总还原

# 随档位落地：幽灵进程上限 + 后台留存 + Doze 清理
# 推送保活与遥测是独立开关，不随档位变化
hyperos_apply_profile() {
  hap_profile="$1"
  case "$hap_profile" in
    balanced)
      phantom_set 128
      pk_appops_restore
      doze_restore
      gms_standby_restore
      ;;
    powersave)
      phantom_set ""
      pk_appops_restore
      doze_clean
      # 推送保活开启时不动 GMS 待机桶，避免互相打架
      if [ "$NETOPT_PUSH_KEEP" != "on" ]; then
        gms_standby_restrict
      fi
      ;;
    performance)
      phantom_set 512
      pk_appops_restrict
      doze_restore
      gms_standby_restore
      ;;
    gaming)
      phantom_set 1024
      pk_appops_restrict
      doze_restore
      gms_standby_restore
      ;;
    *)
      phantom_set ""
      pk_appops_restore
      ;;
  esac
  return 0
}

# optctl reset / 卸载：撤销本库的全部改动
hyperos_restore_all() {
  push_keep_restore
  telemetry_restore
  phantom_restore
  pk_appops_restore
  doze_restore
  gms_standby_restore
  return 0
}

# ---------------------------------------------------------------- 状态

push_state_word() {
  case "$NETOPT_PUSH_KEEP" in
    on) printf '%s' 'on' ;;
    *) printf '%s' 'off' ;;
  esac
}

telemetry_state_word() {
  case "$NETOPT_TELEMETRY" in
    on) printf '%s' 'on' ;;
    *) printf '%s' 'off' ;;
  esac
}

phantom_current() {
  # 与 phantom_set 用同一套兼容判断：只有 cmd 没有 device_config 二进制的 ROM 也要能读
  hy_has_device_config || { printf '%s' 'unknown'; return 0; }
  phc=$(hy_device_config get activity_manager max_phantom_processes 2>/dev/null)
  case "$phc" in ''|null) printf '%s' 'default' ;; *) printf '%s' "$phc" ;; esac
}
