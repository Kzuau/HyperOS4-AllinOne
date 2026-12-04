#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 系统层调优库：按配置档调整 IO、属性、触感、刷新率、温控与待机策略
# 属性通过 resetprop 运行时写入（不落盘），重启自动恢复；
# 原始值记录在 backup/props.bak，切换档位或重置时按记录还原。
# 所有写入都先判断节点/命令是否存在，缺失即跳过，保证全机型可安全运行。

[ -n "$TUNE_LOADED" ] && return 0
TUNE_LOADED=1

# 通用硬件发现要早于 cpu.sh：cpu.sh 的策略组枚举会用到它
for _tt_hw in "$NETOPT_MODDIR/common/hwtune.sh" "${MODDIR:-}/common/hwtune.sh"; do
  [ -f "$_tt_hw" ] && . "$_tt_hw" && break
done
unset _tt_hw

for _tt_cpu in "$NETOPT_MODDIR/common/cpu.sh" "${MODDIR:-}/common/cpu.sh"; do
  [ -f "$_tt_cpu" ] && . "$_tt_cpu" && break
done
unset _tt_cpu

for _tt_hyperos in "$NETOPT_MODDIR/common/hyperos.sh" "${MODDIR:-}/common/hyperos.sh"; do
  [ -f "$_tt_hyperos" ] && . "$_tt_hyperos" && break
done
unset _tt_hyperos

TUNE_PROPS_BAK="$BACKUP_DIR/props.bak"
TUNE_REFRESH_BAK="$BACKUP_DIR/refresh.bak"

# ---------------------------------------------------------------- resetprop

RESETPROP=""
find_resetprop() {
  for rp in resetprop /data/adb/magisk/resetprop /data/adb/ksu/bin/resetprop \
            /data/adb/ap/bin/resetprop /data/adb/apatch/resetprop /debug_ramdisk/resetprop; do
    if command -v "$rp" >/dev/null 2>&1; then
      RESETPROP="$rp"
      return 0
    fi
  done
  RESETPROP=""
  return 1
}

prop_raw() {
  rp_key="$1"
  rp_val="$2"
  if [ -n "$RESETPROP" ]; then
    "$RESETPROP" -n "$rp_key" "$rp_val" >/dev/null 2>&1 && return 0
  fi
  setprop "$rp_key" "$rp_val" >/dev/null 2>&1
}

prop_backup_once() {
  pb_key="$1"
  ensure_dirs
  [ -f "$TUNE_PROPS_BAK" ] && grep -qF "$pb_key|" "$TUNE_PROPS_BAK" 2>/dev/null && return 0
  pb_val=$(getprop "$pb_key" 2>/dev/null)
  printf '%s|%s\n' "$pb_key" "$pb_val" >> "$TUNE_PROPS_BAK" 2>/dev/null
  return 0
}

prop_set() {
  ps_key="$1"
  ps_val="$2"
  # ro.* 是只读属性，运行期改写会让已经初始化过它的进程（SurfaceFlinger / HWC /
  # 温控 HAL / PackageManager）读到与启动时不一致的值，是系统崩溃与软重启的常见来源。
  # 运行期只允许改 persist./sys./debug./vendor. 这类可变前缀；ro.* 只能在
  # post-fs-data 阶段由 NETOPT_ALLOW_RO_PROPS=1 写入。
  case "$ps_key" in
    ro.*)
      if [ "${NETOPT_ALLOW_RO_PROPS:-0}" != "1" ]; then
        log_debug "跳过只读属性 $ps_key（运行期不允许改写 ro.*，需重启前写入）"
        return 0
      fi
      ;;
    persist.*|sys.*|debug.*|vendor.*|service.*) : ;;
    *) : ;;
  esac
  # 值已经一致就不重复写，避免每次切档几百次 resetprop 进程把系统拖住
  pv_cur=$(getprop "$ps_key" 2>/dev/null)
  if [ "$pv_cur" = "$ps_val" ]; then
    return 0
  fi
  prop_backup_once "$ps_key"
  prop_raw "$ps_key" "$ps_val"
  pv_now=$(getprop "$ps_key" 2>/dev/null)
  if [ "$pv_now" = "$ps_val" ]; then
    log "OK   $ps_key = $ps_val"
  else
    log "FAIL $ps_key 期望 $ps_val，当前 $pv_now"
  fi
  return 0
}

# 只还原“新档位不再需要”的属性：切档时不再先全量还原再全量重写（那是几百次
# resetprop 调用的来源），只把目标档位集合之外的旧键还原掉，目标内且值未变的键跳过。
prop_restore_except() {
  pre_keep=" $1 "
  [ -f "$TUNE_PROPS_BAK" ] || return 0
  : > "$TUNE_PROPS_BAK.new"
  while IFS='|' read -r pre_key pre_val || [ -n "$pre_key" ]; do
    [ -n "$pre_key" ] || continue
    case "$pre_keep" in
      *" $pre_key "*)
        printf '%s|%s\n' "$pre_key" "$pre_val" >> "$TUNE_PROPS_BAK.new"
        ;;
      *)
        if [ -z "$pre_val" ]; then
          [ -n "$RESETPROP" ] && "$RESETPROP" --delete "$pre_key" >/dev/null 2>&1
        else
          prop_raw "$pre_key" "$pre_val"
        fi
        log "还原属性 $pre_key"
        ;;
    esac
  done < "$TUNE_PROPS_BAK"
  mv -f "$TUNE_PROPS_BAK.new" "$TUNE_PROPS_BAK" 2>/dev/null
  return 0
}

# 只还原本模块改过的属性，然后清空记录，保证每次切换档位都是干净起点
prop_restore_all() {
  [ -f "$TUNE_PROPS_BAK" ] || return 0
  while IFS='|' read -r pr_key pr_val || [ -n "$pr_key" ]; do
    [ -n "$pr_key" ] || continue
    if [ -z "$pr_val" ]; then
      [ -n "$RESETPROP" ] && "$RESETPROP" --delete "$pr_key" >/dev/null 2>&1
      log "还原属性 $pr_key（删除）"
    else
      prop_raw "$pr_key" "$pr_val"
      log "还原属性 $pr_key = $pr_val"
    fi
  done < "$TUNE_PROPS_BAK"
  : > "$TUNE_PROPS_BAK"
  return 0
}

# ---------------------------------------------------------------- IO

# IO 参数备份：切档/还原时按记录写回，避免 read_ahead 与调度器残留
TUNE_IO_BAK="$BACKUP_DIR/io.bak"

tune_io_backup_once() {
  tib_path="$1"
  [ -f "$tib_path" ] || return 0
  ensure_dirs
  [ -f "$TUNE_IO_BAK" ] && grep -qF "$tib_path|" "$TUNE_IO_BAK" 2>/dev/null && return 0
  tib_val=$(cat "$tib_path" 2>/dev/null)
  [ -n "$tib_val" ] || return 0
  # 调度器文件形如 "[mq-deadline] kyber bfq none"，只记当前选中的名字
  case "$tib_path" in
    */scheduler) tib_val=$(printf '%s' "$tib_val" | sed -n 's/\[\([a-zA-Z0-9_-]*\)\].*/\1/p') ;;
  esac
  [ -n "$tib_val" ] || return 0
  printf '%s|%s\n' "$tib_path" "$tib_val" >> "$TUNE_IO_BAK" 2>/dev/null
  return 0
}

tune_io_restore_node() {
  tirn_path="$1"
  [ -f "$TUNE_IO_BAK" ] || return 0
  [ -e "$tirn_path" ] || return 0
  tirn_line=$(grep -F "$tirn_path|" "$TUNE_IO_BAK" 2>/dev/null | head -n 1)
  [ -n "$tirn_line" ] || return 0
  tirn_val=${tirn_line#*|}
  [ -n "$tirn_val" ] || return 0
  { printf '%s\n' "$tirn_val" > "$tirn_path"; } 2>/dev/null || true
  grep -vF "$tirn_path|" "$TUNE_IO_BAK" > "$TUNE_IO_BAK.tmp" 2>/dev/null
  mv "$TUNE_IO_BAK.tmp" "$TUNE_IO_BAK" 2>/dev/null
  return 0
}

tune_io_restore() {
  [ -f "$TUNE_IO_BAK" ] || return 0
  while IFS='|' read -r tir_path tir_val || [ -n "$tir_path" ]; do
    [ -n "$tir_path" ] || continue
    [ -e "$tir_path" ] || continue
    [ -n "$tir_val" ] || continue
    { printf '%s\n' "$tir_val" > "$tir_path"; } 2>/dev/null || true
  done < "$TUNE_IO_BAK"
  : > "$TUNE_IO_BAK" 2>/dev/null
  log "IO 参数已还原"
  return 0
}

tune_io() {
  tio_ra="$1"
  tio_iostats="$2"
  tio_nomerges="$3"
  tio_sched="$4"
  tio_root="${CPU_SYS_ROOT:-/sys}"
  for tio_dev in "$tio_root"/block/*; do
    [ -d "$tio_dev/queue" ] || continue
    tio_name=$(basename "$tio_dev")
    case "$tio_name" in loop*|ram*|zram*|dm-*|md*|nbd*|rbd*) continue ;; esac
    tio_rot=$(cat "$tio_dev/queue/rotational" 2>/dev/null)
    [ "$tio_rot" = "0" ] || continue
    # 参数为空表示本档不要求该节点：把上一档留下的改动还原，避免跨档残留
    if [ -f "$tio_dev/queue/iostats" ]; then
      if [ -n "$tio_iostats" ]; then
        tune_io_backup_once "$tio_dev/queue/iostats"
        { printf '%s\n' "$tio_iostats" > "$tio_dev/queue/iostats"; } 2>/dev/null || true
      else
        tune_io_restore_node "$tio_dev/queue/iostats"
      fi
    fi
    if [ -f "$tio_dev/queue/read_ahead_kb" ]; then
      if [ -n "$tio_ra" ]; then
        tune_io_backup_once "$tio_dev/queue/read_ahead_kb"
        { printf '%s\n' "$tio_ra" > "$tio_dev/queue/read_ahead_kb"; } 2>/dev/null || true
      else
        tune_io_restore_node "$tio_dev/queue/read_ahead_kb"
      fi
    fi
    if [ -f "$tio_dev/queue/nomerges" ]; then
      if [ -n "$tio_nomerges" ]; then
        tune_io_backup_once "$tio_dev/queue/nomerges"
        { printf '%s\n' "$tio_nomerges" > "$tio_dev/queue/nomerges"; } 2>/dev/null || true
      else
        tune_io_restore_node "$tio_dev/queue/nomerges"
      fi
    fi
    # IO 调度器：只在可用列表里选，写前不校验的话部分内核会拒绝
    if [ -z "$tio_sched" ] && [ -f "$tio_dev/queue/scheduler" ]; then
      # 均衡/省电不指定调度器：把竞技/性能档留下的改动恢复系统默认
      tune_io_restore_node "$tio_dev/queue/scheduler"
    fi
    if [ -n "$tio_sched" ] && [ -f "$tio_dev/queue/scheduler" ]; then
      tio_cur_sched=$(cat "$tio_dev/queue/scheduler" 2>/dev/null | tr -d '[]')
      case " $tio_cur_sched " in
        *" $tio_sched "*)
          tune_io_backup_once "$tio_dev/queue/scheduler"
          { printf '%s\n' "$tio_sched" > "$tio_dev/queue/scheduler"; } 2>/dev/null || true
          ;;
      esac
    fi
  done
  log "IO   read_ahead=${tio_ra:-保持}KB iostats=${tio_iostats:-保持} nomerges=${tio_nomerges:-保持} sched=${tio_sched:-保持}"
  return 0
}

# ---------------------------------------------------------------- 刷新率（按机型自适应）

# 读出本机支持的全部刷新率档位：优先用显示服务里的模式表，
# 取不到就退回系统设置里的峰值与常见档位阶梯
refresh_modes() {
  # 命中缓存直接返回：dumpsys display 很贵，控制台与守护每次调用都实时问一次
  # 会让界面"点一下卡一会儿"，缓存一天即可（刷新率档位不会变）
  if refresh_cache_valid; then
    rm_cached=$(refresh_cache_read modes)
    if [ -n "$rm_cached" ]; then
      printf '%s\n' "$rm_cached"
      return 0
    fi
  fi
  rm_out=""
  if have_cmd dumpsys; then
    rm_out=$(safe_cmd 6 dumpsys display 2>/dev/null \
      | tr -d '{}' | tr ',' '\n' \
      | grep -o 'fps=[0-9.]*' | cut -d= -f2 | cut -d. -f1 \
      | sort -n -u 2>/dev/null)
  fi
  case "$rm_out" in
    ''|*[!0-9[:space:]]*)
      # 显示服务读不到模式表时，用系统设置里的峰值当上限，按标准阶梯裁剪
      # settings 返回的是 "120.0" 这类浮点串，直接拿去比较会被判成非法值，
      # 旧实现因此把 90Hz 屏也当成 120Hz，均衡档反而写到屏幕不支持的值
      rm_peak=$(safe_cmd 4 settings get system peak_refresh_rate 2>/dev/null | cut -d. -f1)
      case "$rm_peak" in ''|*[!0-9]*) rm_peak=120 ;; esac
      rm_out=""
      for rm_l in 60 90 120 144 165 185 240; do
        [ "$rm_l" -le "$rm_peak" ] 2>/dev/null && rm_out="$rm_out $rm_l"
      done
      [ -n "$rm_out" ] || rm_out="60 90 120"
      ;;
  esac
  rm_final=$(printf '%s\n' "$rm_out" | tr ' ' '\n' | grep -E '^[5-9][0-9]$|^1[0-9][0-9]$|^2[0-9][0-9]$' | sort -n -u)
  rm_max=$(printf '%s\n' "$rm_final" | tail -n 1)
  case "$rm_max" in ''|*[!0-9]*) rm_max=120 ;; esac
  refresh_cache_put "$rm_max" "$(printf '%s' "$rm_final" | tr '\n' ' ')"
  printf '%s\n' "$rm_final"
  return 0
}

# 本机最高刷新率（识别不到时按 120 处理）
# settings/dumpsys display 上报的是"系统允许的上限"，HyperOS 有时把 144/165 收在
# 底层增强档里只报 120；SurfaceFlinger 的模式表才是面板真实档位，两者取较大值。
REFRESH_PANEL_CACHE="$NETOPT_DATA/panel.max"

# 面板上限探测一次缓存一天：dumpsys SurfaceFlinger 输出很大，不能每次状态刷新都跑
refresh_panel_max() {
  rpm_cache="$REFRESH_PANEL_CACHE"
  if [ -f "$rpm_cache" ]; then
    rpm_t=$(sed -n 's/^time=//p' "$rpm_cache" 2>/dev/null | head -n 1)
    rpm_v=$(sed -n 's/^max=//p' "$rpm_cache" 2>/dev/null | head -n 1)
    rpm_now=$(date '+%s' 2>/dev/null)
    case "$rpm_t$rpm_v$rpm_now" in
      *[!0-9]*) : ;;
      *) [ $((rpm_now - rpm_t)) -lt 86400 ] && [ -n "$rpm_v" ] && { printf '%s' "$rpm_v"; return 0; } ;;
    esac
  fi
  rpm_last=$(refresh_modes 2>/dev/null | tail -n 1)
  case "$rpm_last" in ''|*[!0-9]*) rpm_last=0 ;; esac
  rpm_sf=""
  if command -v sf_modes >/dev/null 2>&1; then
    rpm_sf=$(sf_modes 2>/dev/null | awk -F'|' '
      { r = $3 + 0; if (r >= 48 && r <= 240 && r > m) m = r }
      END { if (m > 0) print m }')
  fi
  case "$rpm_sf" in ''|*[!0-9]*) rpm_sf=0 ;; esac
  [ "$rpm_sf" -gt "$rpm_last" ] && rpm_last=$rpm_sf
  case "$rpm_last" in ''|0) rpm_last=120 ;; esac
  ensure_dirs 2>/dev/null
  {
    printf 'time=%s\n' "$(date '+%s' 2>/dev/null)"
    printf 'max=%s\n' "$rpm_last"
  } > "$rpm_cache" 2>/dev/null
  printf '%s' "$rpm_last"
}

refresh_max() { refresh_panel_max; }

# 在档位表里取"不超过目标值"的最大一档，没有就退到最小一档
refresh_pick() {
  rp_limit="$1"
  rp_list=$(refresh_modes 2>/dev/null)
  rp_best=""
  rp_small=""
  for rp_m in $rp_list; do
    [ -n "$rp_small" ] || rp_small="$rp_m"
    if [ "$rp_m" -le "$rp_limit" ] 2>/dev/null; then
      rp_best="$rp_m"
    fi
  done
  [ -n "$rp_best" ] || rp_best="${rp_small:-$rp_limit}"
  printf '%s' "$rp_best"
}

# 备份/还原表：格式为 命名空间|键|值（旧版两段式 key|value 兼容按 system 处理）
# MIUI/HyperOS 实测（社区模块 FpsSwitcher / XDA / 小米社区共识）：
# 只写 peak_refresh_rate 会被「智能刷新率」和 PowerKeeper 覆盖，必须写全：
#   system  : peak_refresh_rate / min_refresh_rate / is_smart_fps
#   secure  : user_refresh_rate / miui_refresh_rate
REFRESH_KEYS="system|peak_refresh_rate system|min_refresh_rate system|is_smart_fps secure|user_refresh_rate secure|miui_refresh_rate"

refresh_backup_once() {
  ensure_dirs
  [ -f "$TUNE_REFRESH_BAK" ] && return 0
  for rb_pair in $REFRESH_KEYS; do
    rb_ns=${rb_pair%%|*}
    rb_k=${rb_pair#*|}
    rb_v=$(settings get "$rb_ns" "$rb_k" 2>/dev/null)
    [ "$rb_v" = "null" ] && rb_v=""
    printf '%s|%s|%s\n' "$rb_ns" "$rb_k" "$rb_v" >> "$TUNE_REFRESH_BAK" 2>/dev/null
  done
  return 0
}

refresh_put() {
  rp_ns="$1"
  rp_key="$2"
  rp_val="$3"
  rp_cur=$(settings get "$rp_ns" "$rp_key" 2>/dev/null)
  [ "$rp_cur" = "null" ] && rp_cur=""
  if [ "$rp_cur" = "$rp_val" ]; then
    return 0
  fi
  refresh_backup_once
  settings put "$rp_ns" "$rp_key" "$rp_val" >/dev/null 2>&1
  log "显示 $rp_ns/$rp_key: $rp_cur -> $rp_val"
  return 0
}

# 智能刷新率（MIUI「智能刷新率」开关）：关掉后面板恒定在 peak，静态界面也不回落，
# 是模块里最容易被忽略的耗电点。日常档交给系统按画面回落，只有真正需要恒定
# 高帧的场景（性能/竞技/手动锁到面板峰值）才关闭。
refresh_smart_fps() {
  rsf_mode="$1"
  case "${NETOPT_SMART_FPS:-auto}" in
    on)  refresh_put system is_smart_fps 1; return 0 ;;
    off) refresh_put system is_smart_fps 0; return 0 ;;
  esac
  case "$rsf_mode" in
    performance|gaming|peak) refresh_put system is_smart_fps 0 ;;
    *)                       refresh_put system is_smart_fps 1 ;;
  esac
  return 0
}

# 档位落地：powersave 收到 60，balanced 取本机最高值的 75%，performance/gaming 锁到本机最高
# 例：120Hz → 90 / 120；144Hz → 90 / 144；165Hz → 120 / 165；185Hz → 120 / 185
# 同时关闭「智能刷新率」（is_smart_fps=1 时系统按内容动态压帧，档位设置形同虚设），
# 并写 secure 表的 user_refresh_rate / miui_refresh_rate（MIUI/HyperOS 实际读取的键）。
refresh_apply() {
  ra_mode="$1"
  have_cmd settings || { log "显示: settings 不可用，跳过刷新率"; return 0; }
  # 游戏帧率全开进行中：显示参数由 gamefps 接管，任何档位/复核都不能覆盖
  if [ -f "$NETOPT_DATA/game.mode" ]; then
    log "显示: 游戏帧率模式进行中，保持设备最高刷新"
    return 0
  fi
  # 视频适配进行中：临时锁 90Hz 由 appwatch 管理，档位/watchdog 不覆盖
  if [ -f "$NETOPT_DATA/video.mode" ]; then
    log "显示: 视频模式进行中，跳过档位刷新率应用"
    return 0
  fi
  # 动态刷新开启时由 dr_tick 每 2 秒接管刷新率；
  # 这里再按档位写一次会和它打架（看门狗 5 分钟一次，表现为周期性抖一下）。
  if [ -f "$NETOPT_DATA/dr.conf" ] && grep -q '^enabled=on' "$NETOPT_DATA/dr.conf" 2>/dev/null; then
    log "显示: 动态刷新进行中，跳过档位刷新率应用"
    return 0
  fi
  # 用户在显示页手动设过刷新率上限：以手动值为准，档位切换与看门狗复核都不覆盖
  if [ -f "$NETOPT_DATA/dm.manual" ]; then
    ra_man=$(sed -n 's/^max=//p' "$NETOPT_DATA/dm.manual" 2>/dev/null | head -n 1)
    case "$ra_man" in
      ''|*[!0-9]*) : ;;
      *)
        refresh_put system peak_refresh_rate "$ra_man"
        refresh_put secure user_refresh_rate "$ra_man"
        refresh_put secure miui_refresh_rate "$ra_man"
        # 手动值就是面板最高时，同样补一层底层锁，否则应用一投票还是掉 90；
        # 低于峰值时保留智能刷新，让静态画面照常回落到下限，不白白常亮高刷
        ra_man_max=$(refresh_max 2>/dev/null)
        if [ "$ra_man" = "$ra_man_max" ]; then
          refresh_smart_fps peak
          sf_lock_rate "$ra_man" || true
        else
          refresh_smart_fps balanced
          refresh_sf_unlock
        fi
        # 用户只锁了上限时，下限要还原：游戏模式退出后 min 仍是游戏里的最高档，
        # 不还原就等于把屏幕钉死在最高刷新，静态场景也不降，耗电且发烫
        ra_man_min=$(sed -n 's/^min=//p' "$NETOPT_DATA/dm.manual" 2>/dev/null | head -n 1)
        if [ -z "$ra_man_min" ]; then
          refresh_key_restore min_refresh_rate
        fi
        log "显示: 使用手动设定 ${ra_man}Hz（跳过档位刷新率）"
        return 0
        ;;
    esac
  fi
  ra_max=$(refresh_max)
  case "$ra_mode" in
    powersave)          ra_peak=$(refresh_pick 60) ;;
    balanced)
      # 75% 取档的初衷是"120Hz 屏日常给 90"，但 90Hz 屏算出来是 67 → 退到 60，
      # 反而比系统默认更卡；这里给均衡档一个 90Hz 保底（不超过本机峰值）
      ra_target=$((ra_max * 75 / 100))
      [ "$ra_target" -lt 90 ] && ra_target=90
      [ "$ra_target" -gt "$ra_max" ] && ra_target=$ra_max
      ra_peak=$(refresh_pick "$ra_target")
      ;;
    performance|gaming) ra_peak="$ra_max" ;;
    *)                  ra_peak="" ;;
  esac
  [ -n "$ra_peak" ] || { log "显示: 档位未定义刷新率，保持系统默认"; return 0; }
  # 低档位/日常档先解底层锁，否则 1035 锁死的最高模式会盖过档位设置；
  # 竞技/性能档不解锁，避免每次看门狗复核都先掉回原模式再锁回去，出现闪一下
  case "$ra_mode" in
    powersave|balanced) refresh_sf_unlock ;;
  esac

  refresh_put system peak_refresh_rate "$ra_peak"
  refresh_put secure user_refresh_rate "$ra_peak"
  refresh_put secure miui_refresh_rate "$ra_peak"
  # 日常档开回智能刷新：面板按画面在 peak 与 min 之间升降，静止不常亮高刷
  refresh_smart_fps "$ra_mode"

  # 性能/竞技锁帧区间（min=peak 强制恒定），其余档位还原 min 让系统在静态画面回落省电
  if [ "$ra_mode" = "performance" ] || [ "$ra_mode" = "gaming" ]; then
    refresh_put system min_refresh_rate "$ra_peak"
    sf_lock_rate "$ra_peak" || true
  else
    refresh_key_restore min_refresh_rate
    # 兜底：备份丢失（清过数据、首次落地）时，上一档留下的 min=peak 会原样保留，
    # 等于把面板钉在最高刷新——这正是"切回均衡还是费电"的典型原因。
    # 下限一律压回最低可用档，让系统真正能在静态画面回落。
    ra_low=$(refresh_pick 60 2>/dev/null)
    case "$ra_low" in ''|*[!0-9]*) ra_low=60 ;; esac
    ra_min_cur=$(settings get system min_refresh_rate 2>/dev/null)
    case "$ra_min_cur" in
      ''|*[!0-9]*) : ;;
      *) [ "$ra_min_cur" -gt "$ra_low" ] && refresh_put system min_refresh_rate "$ra_low" ;;
    esac
  fi
  log "显示: 本机最高 ${ra_max}Hz，当前 ${ra_mode} 档峰值 ${ra_peak}Hz"
  return 0
}

# 按备份把单项还原（键名不带命名空间时默认 system，兼容旧备份文件）
refresh_key_restore() {
  rkr_key="$1"
  [ -f "$TUNE_REFRESH_BAK" ] || return 0
  rkr_line=$(grep -F "|$rkr_key|" "$TUNE_REFRESH_BAK" 2>/dev/null | head -n 1)
  if [ -z "$rkr_line" ]; then
    # 旧格式 key|value
    rkr_line=$(grep -F "$rkr_key|" "$TUNE_REFRESH_BAK" 2>/dev/null | head -n 1)
    [ -n "$rkr_line" ] || return 0
    rkr_val=${rkr_line#*|}
    rkr_ns=system
  else
    rkr_ns=${rkr_line%%|*}
    rkr_rest=${rkr_line#*|}
    rkr_val=${rkr_rest#*|}
  fi
  if [ -n "$rkr_val" ]; then
    settings put "$rkr_ns" "$rkr_key" "$rkr_val" >/dev/null 2>&1
  else
    settings delete "$rkr_ns" "$rkr_key" >/dev/null 2>&1
  fi
  return 0
}

refresh_restore() {
  [ -f "$TUNE_REFRESH_BAK" ] || return 0
  have_cmd settings || return 0
  while IFS='|' read -r rr_f1 rr_f2 rr_f3 || [ -n "$rr_f1" ]; do
    [ -n "$rr_f1" ] || continue
    case "$rr_f1" in
      system|secure|global)
        rr_ns="$rr_f1"; rr_key="$rr_f2"; rr_val="$rr_f3"
        ;;
      *)
        rr_ns=system; rr_key="$rr_f1"; rr_val="$rr_f2"
        ;;
    esac
    [ -n "$rr_key" ] || continue
    if [ -n "$rr_val" ]; then
      settings put "$rr_ns" "$rr_key" "$rr_val" >/dev/null 2>&1
    else
      settings delete "$rr_ns" "$rr_key" >/dev/null 2>&1
    fi
  done < "$TUNE_REFRESH_BAK"
  log "显示刷新率已还原为系统默认（含智能刷新率开关）"
  return 0
}


# ---------------------------------------------------------------- SurfaceFlinger 底层锁帧
# MIUI/HyperOS 上只写 settings 会被应用自己的 setFrameRate 投票压回去：
# 游戏请求 90fps，DisplayManager 就把面板切到 90Hz，settings 里的 120 形同虚设。
# 1035 事务直接钉死显示模式，应用帧率投票失效，这是"王者锁 90"的关键一层。
# 只选与物理分辨率一致的最高模式，避免锁帧顺带改分辨率；失败会自动退回 settings。
SF_LOCK_FILE="$NETOPT_DATA/dm.sf"

sf_modes() {
  dumpsys SurfaceFlinger 2>/dev/null | tr '}' '\n' | awk '
    /refreshRate=/ {
      id=""; res=""; rate="";
      n=split($0, f, ",");
      for (i=1;i<=n;i++) {
        if (f[i] ~ /(^|[{ ])id=/) { s=f[i]; sub(/.*id=/, "", s); sub(/[^0-9].*/, "", s); id=s }
        if (f[i] ~ /(^|[{ ])resolution=/) { s=f[i]; sub(/.*resolution=/, "", s); sub(/[^0-9x].*/, "", s); res=s }
        if (f[i] ~ /(^|[{ ])refreshRate=/) { s=f[i]; sub(/.*refreshRate=/, "", s); sub(/[^0-9.].*/, "", s); rate=s }
      }
      if (id != "" && res != "" && rate != "") print id "|" res "|" rate
    }'
}

sf_phys_res() {
  sfp_r=""
  if have_cmd wm; then
    sfp_r=$(wm size 2>/dev/null | sed -n 's/.*Physical size: *\([0-9]*x[0-9]*\).*/\1/p' | head -n 1)
  fi
  if [ -z "$sfp_r" ] && have_cmd dumpsys; then
    sfp_r=$(dumpsys display 2>/dev/null | sed -n 's/.*deviceWidth=\([0-9]*\), deviceHeight=\([0-9]*\).*/\1x\2/p' | head -n 1)
  fi
  printf '%s' "$sfp_r"
}

# 选与物理分辨率相同、且不超过目标刷新率的最高模式
sf_pick_mode() {
  sfm_target="$1"
  sfm_res=$(sf_phys_res)
  [ -n "$sfm_res" ] || return 1
  sf_modes | awk -F'|' -v res="$sfm_res" -v t="$sfm_target" '
    $2 == res {
      r = $3 + 0
      if (r <= t + 0 && r > best) { best = r; id = $1 }
    }
    END { if (id != "") print id "|" res "|" best }
  '
}

sf_current_hz() {
  dumpsys SurfaceFlinger 2>/dev/null \
    | sed -n 's/.*cur: *[0-9]*x[0-9]*, *\([0-9.]*\) *Hz.*/\1/p' | head -n 1
}

# 锁定到目标刷新率；成功返回 0，失败返回 1（调用方继续用 settings 那层）
sf_lock_rate() {
  sfl_target="$1"
  case "$sfl_target" in ''|*[!0-9]*) return 1 ;; esac
  have_cmd service || return 1
  have_cmd dumpsys || return 1
  sfl_mode=$(sf_pick_mode "$sfl_target" 2>/dev/null)
  [ -n "$sfl_mode" ] || return 1
  IFS='|' read -r sfl_id sfl_res sfl_rate <<EOF
$sfl_mode
EOF
  [ -n "$sfl_id" ] || return 1

  # 已经锁在目标上就不重复调 service（每次都是一次 binder 事务）
  if [ -f "$SF_LOCK_FILE" ]; then
    if grep -q "^id=$sfl_id$" "$SF_LOCK_FILE" 2>/dev/null; then
      sfl_now=$(sf_current_hz)
      case "$sfl_now" in ''|*[!0-9.]*) : ;; *) [ "$(printf '%.0f' "$sfl_now" 2>/dev/null)" = "$sfl_rate" ] && return 0 ;; esac
    fi
  fi

  # 记录原模式，退出游戏/回日常档时按原值还原
  if [ ! -f "$SF_LOCK_FILE" ]; then
    sfl_orig_hz=$(sf_current_hz)
    sfl_orig_id=""
    if [ -n "$sfl_orig_hz" ]; then
      sfl_orig_id=$(sf_modes | awk -F'|' -v res="$sfl_res" -v hz="$sfl_orig_hz" '
        $2 == res && ($3 + 0) == (hz + 0) { print $1; exit }')
    fi
    [ -n "$sfl_orig_id" ] || sfl_orig_id="$sfl_id"
    printf 'id=%s\nrate=%s\norig=%s\n' "$sfl_id" "$sfl_rate" "$sfl_orig_id" > "$SF_LOCK_FILE" 2>/dev/null
  fi

  service call SurfaceFlinger 1035 i32 "$sfl_id" >/dev/null 2>&1
  sleep 1 2>/dev/null || true
  sfl_now=$(sf_current_hz)
  case "$sfl_now" in
    ''|*[!0-9.]*) log_warn "底层锁帧: 读不到当前刷新率，未确认是否锁定 ${sfl_rate}Hz"; return 1 ;;
  esac
  sfl_now_i=$(printf '%.0f' "$sfl_now" 2>/dev/null)
  sfl_diff=$((sfl_now_i - sfl_rate))
  [ "$sfl_diff" -lt 0 ] && sfl_diff=$(( -sfl_diff ))
  if [ "$sfl_diff" -le 3 ]; then
    printf 'id=%s\nrate=%s\norig=%s\n' "$sfl_id" "$sfl_rate" "$sfl_orig_id" > "$SF_LOCK_FILE" 2>/dev/null
    log "底层锁帧: 已锁定 ${sfl_rate}Hz（mode=${sfl_id}，回读 ${sfl_now_i}Hz）"
    return 0
  fi
  log_warn "底层锁帧: 目标 ${sfl_rate}Hz，回读 ${sfl_now_i}Hz，未锁上（该机型可能不支持 1035）"
  return 1
}

# 还原到进游戏/切档前的模式
refresh_sf_unlock() {
  [ -f "$SF_LOCK_FILE" ] || return 0
  sfu_orig=$(sed -n 's/^orig=//p' "$SF_LOCK_FILE" 2>/dev/null | head -n 1)
  rm -f "$SF_LOCK_FILE" 2>/dev/null
  case "$sfu_orig" in ''|*[!0-9]*) return 0 ;; esac
  have_cmd service || return 0
  service call SurfaceFlinger 1035 i32 "$sfu_orig" >/dev/null 2>&1
  log "底层锁帧: 已还原到原显示模式（mode=${sfu_orig}）"
  return 0
}

# 强制最高刷新：peak / min / user / miui 全部取本机最高模式，关智能刷新。
# 游戏帧率模式用这个，退出后由 refresh_apply 按档位还原。
refresh_force_max() {
  have_cmd settings || return 0
  rfm_max=$(refresh_max)
  case "$rfm_max" in ''|*[!0-9]*) rfm_max=120 ;; esac
  refresh_put system peak_refresh_rate "$rfm_max"
  refresh_put system min_refresh_rate "$rfm_max"
  refresh_put secure user_refresh_rate "$rfm_max"
  refresh_put secure miui_refresh_rate "$rfm_max"
  refresh_put system is_smart_fps 0
  # 底层 1035 锁帧：压住应用自己的 90fps 投票；失败不影响 settings 那层
  sf_lock_rate "$rfm_max" || true
  log "显示: 已强制最高刷新 ${rfm_max}Hz（peak=min=user=miui，智能刷新关闭）"
  return 0
}

# ---------------------------------------------------------------- PowerKeeper 帧率限制联动

# MIUI/HyperOS 的「电量与性能」(com.miui.powerkeeper) 会按前台应用与温度强制降帧
# （云控策略来源之一）。性能/竞技档停掉它的帧率状态机服务，其余档位恢复。
PK_PKG=com.miui.powerkeeper
PK_SVC="$PK_PKG/.statemachine.PowerStateMachineService"

pk_fps_disable() {
  have_cmd pm || return 0
  # pm 每次都是一次 app_process 冷启动；已经停用就不再重复调用
  [ "$(cat "$NETOPT_DATA/pk_fps.state" 2>/dev/null)" = "disabled" ] && return 0
  if pm disable-user --user 0 "$PK_SVC" >/dev/null 2>&1; then
    printf 'disabled' > "$NETOPT_DATA/pk_fps.state" 2>/dev/null
    log "PowerKeeper: 已停用帧率限制服务（.statemachine.PowerStateMachineService）"
  else
    log "PowerKeeper: 帧率限制服务停用失败（可能已停用或系统受限）"
  fi
  return 0
}

pk_fps_enable() {
  have_cmd pm || return 0
  [ "$(cat "$NETOPT_DATA/pk_fps.state" 2>/dev/null)" = "enabled" ] && return 0
  if pm enable "$PK_SVC" >/dev/null 2>&1; then
    printf 'enabled' > "$NETOPT_DATA/pk_fps.state" 2>/dev/null
    log "PowerKeeper: 帧率限制服务已恢复"
  fi
  return 0
}

# 按档位与配置落地（幂等，watchdog 复核时重复调用安全）
pk_fps_apply() {
  pap_profile="$1"
  # 游戏帧率模式进行中：保持 PowerKeeper 降帧服务停用状态，不被档位复核改回去
  if [ -f "$NETOPT_DATA/game.mode" ] && [ "$NETOPT_PK_FPS" = "on" ]; then
    return 0
  fi
  [ "$NETOPT_PK_FPS" = "on" ] || { pk_fps_enable; return 0; }
  case "$pap_profile" in
    performance|gaming) pk_fps_disable ;;
    *)                  pk_fps_enable ;;
  esac
  return 0
}

# ---------------------------------------------------------------- 待机省电开关

# 应用待机（App Standby）与自适应电池：让后台 App 按使用频率分级限制，减少待机耗电
tune_power_settings_on() {
  have_cmd settings || { log "待机省电: settings 不可用，跳过"; return 0; }
  settings_put_same global app_standby_enabled 1
  settings_put_same global adaptive_battery_management_enabled 1
  log "待机省电: App Standby 与自适应电池已开启"
  return 0
}

# 非省电档：把待机策略交还系统（按首次记录的原值还原，原值为空则删除该项）
tune_power_settings_restore() {
  have_cmd settings || return 0
  [ -f "$SETTINGS_BAK" ] || return 0
  for tk in app_standby_enabled adaptive_battery_management_enabled; do
    tv=$(grep -F "global|$tk|" "$SETTINGS_BAK" 2>/dev/null | head -n 1 | cut -d'|' -f3)
    if [ -z "$tv" ]; then
      settings delete global "$tk" >/dev/null 2>&1
    else
      settings put global "$tk" "$tv" >/dev/null 2>&1
    fi
    log "待机省电: $tk 还原为 ${tv:-<系统默认>}"
  done
  return 0
}

# ---------------------------------------------------------------- 属性组

# 关闭前台预编译 / 预加载 / 预启动，减少后台 CPU 与内存占用
tune_prefetch_off() {
  prop_set persist.sys.precache.enable false
  prop_set persist.sys.preload.enable false
  prop_set persist.sys.prestart.feedback.enable false
  prop_set persist.sys.prestart.proc false
}

# 温控放开（性能、竞技档）：渐进式松绑，避免瞬间全放开导致温控反弹
# 参数 $1：松绑阶段（1=渐进80%，2=完全100%），默认2兼容旧调用
tune_thermal_off() {
  # 同上：解锁状态由 thermal_apply 写入，档位侧不再插手，避免还原备份
  # 把解锁值当成"系统原值"记下来
  [ "${NETOPT_THERMAL_UNLOCK:-off}" = "on" ] && return 0
  tt_stage="${1:-2}"
  if [ "$tt_stage" = "1" ]; then
    # 渐进式：温度阈值设为 85°C，先松绑大部分限制但不全开
    prop_set persist.sys.enable_templimit false
    prop_set persist.sys.smartpower.display_thermal_temp_threshold 85
    prop_set ro.vendor.display.hwc_thermal_dimming false
    prop_set ro.vendor.fps.switch.thermal false
    prop_set ro.vendor.thermal.dimming.enable false
    prop_set ro.vendor.mi_sf.pq_thermal false
    prop_set ro.vendor.mi_sf.disable_temp 85
    prop_set ro.vendor.mi_sf.enable_temp 83
    prop_set ro.vendor.gpu.thermal.throttle false
  else
    # 完全松绑：温度阈值拉到最高，持续高负载后全放开
    prop_set persist.sys.enable_templimit false
    prop_set persist.sys.smartpower.display_thermal_temp_threshold 99
    prop_set ro.vendor.display.hwc_thermal_dimming false
    prop_set ro.vendor.fps.switch.thermal false
    prop_set ro.vendor.thermal.dimming.enable false
    prop_set ro.vendor.mi_sf.pq_thermal false
    prop_set ro.vendor.mi_sf.disable_temp 99
    prop_set ro.vendor.mi_sf.enable_temp 97
    prop_set ro.vendor.gpu.thermal.throttle false
  fi
}

# 温控收紧（省电档）：把温度墙交还系统，长时间使用更凉、更省
tune_thermal_on() {
  # 温控解锁开启时，温控属性由 thermal_apply 统一接管；这里再写 true
  # 会把用户打开的温控解锁悄悄关掉（表现为"开了解锁但一换档又限频"）
  [ "${NETOPT_THERMAL_UNLOCK:-off}" = "on" ] && return 0
  prop_set persist.sys.enable_templimit true
  prop_set ro.vendor.fps.switch.thermal true
  prop_set ro.vendor.display.hwc_thermal_dimming true
  prop_set ro.vendor.thermal.dimming.enable true
}

# 关闭 Wi-Fi/蓝牙常扫（省电档）：省电又减少唤醒，退出省电时还原
tune_scan_always_off() {
  have_cmd settings || return 0
  for sk in wifi_scan_always_enabled ble_scan_always_enabled; do
    settings_put_same global "$sk" 0
  done
  log "省电: 已关闭 Wi-Fi/蓝牙常扫"
}

tune_scan_always_restore() {
  have_cmd settings || return 0
  [ -f "$SETTINGS_BAK" ] || return 0
  for sk in wifi_scan_always_enabled ble_scan_always_enabled; do
    sv=$(grep -F "global|$sk|" "$SETTINGS_BAK" 2>/dev/null | head -n 1 | cut -d'|' -f3)
    if [ -z "$sv" ]; then
      settings delete global "$sk" >/dev/null 2>&1
    else
      settings put global "$sk" "$sv" >/dev/null 2>&1
    fi
  done
  return 0
}

# 触感低功耗（省电档）
tune_haptic_low() {
  prop_set sys.haptic.lowPowerMode true
  prop_set sys.haptic.BCLMode true
  prop_set ro.odm.mm.vibrator.lowPowerMode true
}

# 游戏与影音增强（性能、竞技档）
tune_gaming_props() {
  prop_set debug.game.video.support true
  prop_set ro.vendor.gpp.frc.support true
  prop_set ro.vendor.media.video.frc.support true
  prop_set ro.vendor.media.video.vpp.support true
  prop_set ro.audio.ullunique true
  prop_set vendor.audio.ull.playback.support true
  prop_set ro.vendor.perf.scroll_opt 1
}

# 通用显示顺滑（性能、竞技）
tune_display_smooth() {
  prop_set persist.sys.flingpromotion.enable 1
  prop_set persist.sys.mi.prerender true
}

# ---------------------------------------------------------------- 总入口

apply_system_tune() {
  ast_profile="$1"
  # 切档不再“全量还原 → 全量重写”，只还原新档位用不到的旧属性，
  # 值没变的键直接跳过，切档耗时从十几秒降到 1~2 秒。
  case "$ast_profile" in
    balanced)
      ast_keep="persist.sys.precache.enable persist.sys.preload.enable persist.sys.prestart.feedback.enable persist.sys.prestart.proc"
      ;;
    powersave)
      ast_keep="persist.sys.precache.enable persist.sys.preload.enable persist.sys.prestart.feedback.enable persist.sys.prestart.proc persist.sys.enable_templimit ro.vendor.fps.switch.thermal sys.haptic.lowPowerMode sys.haptic.BCLMode"
      ;;
    performance|gaming)
      ast_keep="debug.game.video.support ro.vendor.gpp.frc.support ro.vendor.media.video.frc.support ro.vendor.media.video.vpp.support ro.audio.ullunique vendor.audio.ull.playback.support ro.vendor.perf.scroll_opt persist.sys.flingpromotion.enable persist.sys.mi.prerender persist.sys.enable_templimit persist.sys.smartpower.display_thermal_temp_threshold"
      ;;
    *) ast_keep="persist.sys.precache.enable persist.sys.preload.enable" ;;
  esac
  prop_restore_except "$ast_keep"
  cpu_restore_all 2>/dev/null

  case "$ast_profile" in
    balanced)
      # 均衡：CPU 上限走档位文件（92%），刷新 90Hz，后台按使用频率分级
      tune_io 256 1 ""
      tune_prefetch_off
      tune_power_settings_on
      # Wi-Fi/蓝牙常扫在息屏后仍会周期性唤醒射频扫描，日常档没有理由开着
      tune_scan_always_off
      refresh_apply balanced
      ;;
    powersave)
      # 省电：网络降 CPU 开销 + 缓冲，系统侧做减法
      tune_io 96 0 ""
      tune_prefetch_off
      tune_thermal_on
      tune_haptic_low
      tune_power_settings_on
      tune_scan_always_off
      refresh_apply powersave
      ;;
    performance)
      # 性能：下限抬到一半、GPU 锁最高频、放开任务提升，持续输出优先
      tune_io 512 1 2 none
      tune_thermal_off 1
      tune_gaming_props
      tune_display_smooth
      tune_power_settings_restore
      tune_scan_always_restore
      refresh_apply performance
      ;;
    gaming)
      # 竞技：温控渐进式（首次 80%）
      tune_io 384 1 0 none
      tune_thermal_off 1
      tune_gaming_props
      tune_display_smooth
      tune_power_settings_restore
      tune_scan_always_restore
      refresh_apply gaming
      ;;
    *)
      log "未知档位: $ast_profile，按均衡处理"
      tune_io 256 1 ""
      tune_prefetch_off
      tune_power_settings_on
      tune_scan_always_restore
      refresh_apply balanced
      ;;
  esac

  # 先同步 Uperf 模式，再落地静态频率：若 Uperf 被拉起，cpu_apply_profile 会自动让路，
  # 避免先写静态上限再被动态调度覆盖造成"切档瞬间抖动"
  command -v uperf_sync_profile >/dev/null 2>&1 && uperf_sync_profile "$ast_profile"
  # 频率/策略/任务提升按档位配置落地，配置里没有的键保持系统默认
  cpu_apply_profile "$ast_profile" 2>/dev/null
  # 游戏中手动切档：档位写入会覆盖游戏满血上限，这里按游戏模式再放开一次，
  # 否则切完档帧率就掉到日常档，直到退出重进游戏才恢复
  if [ -f "$NETOPT_DATA/game.mode" ]; then
    command -v cpu_game_full_power_apply >/dev/null 2>&1 && cpu_game_full_power_apply
    command -v cpu_game_boost_apply >/dev/null 2>&1 && \
      cpu_game_boost_apply "${NETOPT_GAME_CPU_MIN:-50}" "${NETOPT_GAME_GPU_MIN:-0}"
    command -v cpu_node_write >/dev/null 2>&1 && \
      cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max" 1024
    log "游戏模式: 切档后已重新放开 CPU/GPU 上限"
  fi
  # PowerKeeper 帧率限制按档位联动（性能/竞技解除，其余恢复）
  pk_fps_apply "$ast_profile"
  # HyperOS 内部机制按档位联动（幽灵进程上限 / 后台留存 / Doze 清理）
  command -v hyperos_apply_profile >/dev/null 2>&1 && hyperos_apply_profile "$ast_profile"
  log "===== 系统层调优完成: $ast_profile ====="
  return 0
}
