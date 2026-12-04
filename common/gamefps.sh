#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 游戏帧率全开：识别到游戏在前台时，把显示刷新、PowerKeeper 降帧、调度下限
# 全部拉到设备自身能给的最高档，退出游戏后按当前档位还原。
#
# 为什么王者会锁 90：
#   1) 均衡档把 peak_refresh_rate 按 75% 取档，120Hz 屏正好落到 90Hz，
#      游戏读到的"屏幕最高刷新"就是 90，帧率选项最多只给到 90；
#   2) PowerKeeper 的帧率状态机会按温度/场景再压一档；
#   3) 部分游戏用机型白名单决定帧率档位，系统侧放开后仍可能停在 90。
#   前两条本模块接管，第三条提供可选的机型伪装开关（默认关闭，副作用自负）。

[ -n "${GAMEFPS_LOADED:-}" ] && return 0
GAMEFPS_LOADED=1

GF_MODE_FILE="$NETOPT_DATA/game.mode"
GF_AUTO_CACHE="$NETOPT_DATA/game.auto"
GF_SPOOF_STAMP="$NETOPT_DATA/game.spoof"
GF_SUSPEND_FILE="$NETOPT_DATA/game.suspend"
GF_THERMAL_FILE="$NETOPT_DATA/game.thermal"
GF_THERMAL_AT="$NETOPT_DATA/game.thermal.at"
GF_EXIT_FILE="$NETOPT_DATA/game.exit"
# 退出游戏要连续确认 3 轮（约 15 秒）才还原：游戏加载、切后台回消息、
# 系统弹窗都会让前台短暂变成桌面，立即还原会让刷新率在最高档和 90Hz 之间反复跳
GF_EXIT_CONFIRM=3
# 上次给游戏下发系统级帧率覆盖的时间（epoch），每 60 秒复核一次
GF_FPS_STAMP="$NETOPT_DATA/game.fps"
GF_STAGE=0

# 内置常见游戏包名（可按需在 config.conf 的 game_list 里追加）
GF_BUILTIN_LIST="
com.tencent.tmgp.sgame
com.tencent.tmgp.sgamece
com.tencent.mm.oneg
com.tencent.tmgp.speedmobile
com.tencent.tmgp.cf
com.tencent.tmgp.pubgmhd
com.tencent.tmgp.pubgm
com.tencent.tmgp.speed
com.tencent.lolm
com.tencent.tmgp.dfm
com.tencent.tmgp.sgamehw
com.tencent.tmgp.qqsgame
com.tencent.tmgp.wefly
com.tencent.jkchess
com.tencent.tmgp.zzry
com.miHoYo.Yuanshen
com.miHoYo.yuanshen
com.miHoYo.GenshinImpact
com.miHoYo.hkrpg
com.miHoYo.bh3
com.HoYoverse.Yuanshen
com.HoYoverse.hkrpg
com.netease.lzt
com.netease.g78na
com.netease.mrzh
com.netease.dwrg
com.netease.party
com.netease.yysls
com.netease.onmyoji
com.hermes.h1game
com.papegames.nn4
com.papegames.duet
com.hypergryph.arknights
com.bilibili.azurlane
com.bluepoch.mr
com.shengqu.luocha
com.tencent.af
com.tencent.ig
com.activision.callofduty.shooter
com.garena.game.codm
com.ea.gp.apexlegendsmobile
com.riotgames.league.wildrift
com.riotgames.league.wildrifttw
com.supercell.clashofclans
com.supercell.brawlstars
com.mojang.minecraftpe
com.minitech.miniworld
com.tencent.mf.qqgame
com.tencent.game.qqgame
com.outfit7.talkingtomgoldrun
com.roblox.clientsettings
com.roblox.client
"

# 引擎特征库：自动识别"没写进清单的游戏"
GF_ENGINE_PATTERN="libUE4|libunity|libil2cpp|libcocos|libGameCore|libmain\.so|libmono|libMono|libGDX|libgdx"

gf_in_list() {
  gf_pkg="$1"
  [ -n "$gf_pkg" ] || return 1
  for gf_one in $GF_BUILTIN_LIST $NETOPT_GAME_LIST; do
    [ "$gf_pkg" = "$gf_one" ] && return 0
  done
  return 1
}

gf_game_active() {
  [ -f "$GF_MODE_FILE" ]
}

gf_current() {
  cat "$GF_MODE_FILE" 2>/dev/null | head -n 1
}

# 自动识别结果缓存（1 = 游戏，0 = 非游戏），避免每次都读 maps
gf_cache_get() {
  [ -f "$GF_AUTO_CACHE" ] || return 1
  grep -F "$1=" "$GF_AUTO_CACHE" 2>/dev/null | head -n 1 | cut -d'=' -f2
}

gf_cache_put() {
  ensure_dirs
  if [ -f "$GF_AUTO_CACHE" ]; then
    grep -vF "$1=" "$GF_AUTO_CACHE" > "$GF_AUTO_CACHE.tmp" 2>/dev/null
  else
    : > "$GF_AUTO_CACHE.tmp"
  fi
  printf '%s=%s\n' "$1" "$2" >> "$GF_AUTO_CACHE.tmp"
  # 只保留最近 60 条，避免文件无限增长
  tail -n 60 "$GF_AUTO_CACHE.tmp" > "$GF_AUTO_CACHE" 2>/dev/null
  rm -f "$GF_AUTO_CACHE.tmp"
}

# 引擎库识别：读前台进程的 maps（纯文件，几毫秒）
gf_looks_like_game() {
  gf_pkg="$1"
  gf_pid="$2"
  case "$gf_pid" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ -r "/proc/$gf_pid/maps" ] || return 1
  grep -qE "$GF_ENGINE_PATTERN" "/proc/$gf_pid/maps" 2>/dev/null
}

# 识别当前前台游戏：命中返回包名，未命中返回空
gf_detect() {
  gf_line=$(command -v appwatch_top_info >/dev/null 2>&1 && appwatch_top_info 2>/dev/null)
  gf_p="${gf_line%% *}"
  gf_pid="${gf_line##* }"
  [ "$gf_pid" = "$gf_p" ] && gf_pid=""
  [ -n "$gf_p" ] || return 1
  if gf_in_list "$gf_p"; then
    printf '%s' "$gf_p"
    return 0
  fi
  [ "${NETOPT_GAME_AUTO:-on}" = "on" ] || return 1
  gf_cached=$(gf_cache_get "$gf_p")
  case "$gf_cached" in
    1) printf '%s' "$gf_p"; return 0 ;;
    0) return 1 ;;
  esac
  if gf_looks_like_game "$gf_p" "$gf_pid"; then
    gf_cache_put "$gf_p" 1
    printf '%s' "$gf_p"
    return 0
  fi
  gf_cache_put "$gf_p" 0
  return 1
}

# ---------------------------------------------------------------- 应用 / 还原

# 游戏模式：显示恒定最高刷新 + 关掉智能刷新 + 调度上限放开 + 抬频率下限
gf_apply() {
  gfa_pkg="$1"
  ensure_dirs
  rm -f "$GF_SUSPEND_FILE" "$GF_EXIT_FILE" 2>/dev/null
  printf '%s\n' "$gfa_pkg" > "$GF_MODE_FILE" 2>/dev/null
  log "游戏模式: 前台 $gfa_pkg，刷新与调度拉到设备上限"

  # 1) 显示：peak / min / user / miui 全部取本机最高模式，关智能刷新
  if command -v refresh_force_max >/dev/null 2>&1; then
    refresh_force_max
  fi
  # 1b) 系统级帧率覆盖：Android 13+ 的 FPS 调节接口，把该游戏的帧率上限抬到面板最高。
  # 王者这类游戏会自己 setFrameRate(90)，只改显示设置压不住，这层能直接改它的目标帧率。
  command -v gf_fps_override >/dev/null 2>&1 && gf_fps_override "$gfa_pkg"

  # 2) PowerKeeper 降帧解除（温控降帧入口之一）
  if [ "${NETOPT_PK_FPS:-on}" = "on" ] && command -v pk_fps_disable >/dev/null 2>&1; then
    pk_fps_disable
  fi

  # 3) 调度：全局算力上限恢复到满值
  if command -v cpu_node_write >/dev/null 2>&1; then
    cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max" 1024
  fi

  # Uperf 在跑时由它接管调频，静态写会和它的策略互相覆盖：
  # 这里只把 Uperf 切到 fast 档，退出时再切回当前档位对应的模式。
  if command -v uperf_running >/dev/null 2>&1 && uperf_running; then
    command -v uperf_sync_profile >/dev/null 2>&1 && uperf_sync_profile gaming fast
    log "游戏模式: Uperf 动态调度已切到 fast 档（跳过静态频率写）"
    printf '0' > "$GF_THERMAL_FILE" 2>/dev/null
    GF_STAGE=0
    return 0
  fi

  # 满血：放开 CPU/GPU 频率上限（覆盖均衡 85%、省电 60% 的日常封印）
  if [ "${NETOPT_GAME_FULL_POWER:-on}" = "on" ] && command -v cpu_game_full_power_apply >/dev/null 2>&1; then
    cpu_game_full_power_apply
    log "游戏模式: CPU/GPU 频率上限已放开到硬件标称值"
  fi
  gfa_cpu_min="${NETOPT_GAME_CPU_MIN:-50}"
  case "$gfa_cpu_min" in ''|*[!0-9]*) gfa_cpu_min=50 ;; esac
  command -v cpu_game_boost_apply >/dev/null 2>&1 && \
    cpu_game_boost_apply "$gfa_cpu_min" "${NETOPT_GAME_GPU_MIN:-0}"
  # 竞技档：进游戏时把"全核在线 + 全策略组锁频"再确认一次。
  # 档位应用可能发生在几分钟前，期间系统热插拔/温控都可能改过 online 与下限，
  # 进游戏这一刻是最需要确定性的时刻。
  if [ "${NETOPT_PROFILE:-}" = "gaming" ]; then
    command -v cpu_all_cores_online >/dev/null 2>&1 && cpu_all_cores_online
    command -v cpu_lock_max_freqs >/dev/null 2>&1 && cpu_lock_max_freqs
    command -v cpu_apply_mtk_boost >/dev/null 2>&1 && cpu_apply_mtk_boost 1 2>/dev/null
  fi
  printf '0' > "$GF_THERMAL_FILE" 2>/dev/null
  GF_STAGE=0
  return 0
}

# 系统级帧率覆盖（cmd game set）：按包名把游戏帧率上限抬到本机最高。
# 不是所有 ROM 都实现了这条命令，失败只记一次日志，不影响刷新率与调频。
gf_fps_override() {
  gfo_pkg="$1"
  [ -n "$gfo_pkg" ] || return 0
  command -v cmd >/dev/null 2>&1 || return 0
  gfo_max=$(refresh_max 2>/dev/null)
  case "$gfo_max" in ''|*[!0-9]*) gfo_max=120 ;; esac
  if cmd game set --mode 2 --fps "$gfo_max" "$gfo_pkg" >/dev/null 2>&1; then
    date '+%s' > "$GF_FPS_STAMP" 2>/dev/null
    log "游戏帧率: 已向系统下发 ${gfo_max}fps 覆盖（$gfo_pkg）"
  else
    # 只提示一次，避免每 60 秒刷一条同样的失败日志
    if [ ! -f "$NETOPT_DATA/game.fps.unsupported" ]; then
      printf '1' > "$NETOPT_DATA/game.fps.unsupported" 2>/dev/null
      log_warn "游戏帧率: 本机不支持 cmd game 帧率覆盖，已退回刷新率锁帧"
    fi
  fi
  return 0
}

# 游戏内每 60 秒复核一次：系统/游戏可能把帧率覆盖重置
gf_fps_tick() {
  gft_fpkg="$1"
  [ -n "$gft_fpkg" ] || return 0
  gft_fat=$(cat "$GF_FPS_STAMP" 2>/dev/null)
  case "$gft_fat" in ''|*[!0-9]*) gft_fat=0 ;; esac
  gft_fnow=$(date '+%s' 2>/dev/null)
  case "$gft_fnow" in ''|*[!0-9]*) return 0 ;; esac
  [ $((gft_fnow - gft_fat)) -lt 60 ] && return 0
  gf_fps_override "$gft_fpkg"
}

gf_restore() {
  gfr_pkg=$(gf_current)
  # 保留 game.suspend：息屏暂停时正是先置位再调用本函数，这里不能把它清掉
  rm -f "$GF_MODE_FILE" "$GF_THERMAL_FILE" "$GF_THERMAL_AT" "$GF_EXIT_FILE" 2>/dev/null
  log "游戏模式: 已退出${gfr_pkg:+（$gfr_pkg）}，按当前档位还原"
  GF_STAGE=0
  command -v cpu_game_boost_restore >/dev/null 2>&1 && cpu_game_boost_restore
  command -v cpu_game_full_power_restore >/dev/null 2>&1 && cpu_game_full_power_restore
  # 进游戏时把全局算力上限写到 1024，退出必须还原成档位值：
  # 旧版漏了这一步，省电档退出游戏后 sched_util_clamp_max 仍是满值，省电档实际失效
  command -v cpu_node_restore_from_bak >/dev/null 2>&1 && \
    cpu_node_restore_from_bak "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max"
  if command -v uperf_running >/dev/null 2>&1 && uperf_running; then
    command -v uperf_sync_profile >/dev/null 2>&1 && uperf_sync_profile "$NETOPT_PROFILE"
  fi
  command -v refresh_apply >/dev/null 2>&1 && refresh_apply "$NETOPT_PROFILE" 2>/dev/null
  command -v pk_fps_apply >/dev/null 2>&1 && pk_fps_apply "$NETOPT_PROFILE" 2>/dev/null
  # 退出游戏时上面把频率还原成了"模块动手前"的值；如果当前档位仍是竞技档，
  # 那是错的——竞技档本身就要求锁频。这里按档位重新落一次，避免"退一次游戏锁频就没了"。
  if [ "${NETOPT_PROFILE:-}" = "gaming" ]; then
    command -v cpu_all_cores_online >/dev/null 2>&1 && cpu_all_cores_online
    command -v cpu_lock_max_freqs >/dev/null 2>&1 && cpu_lock_max_freqs
  fi
  return 0
}

# 分级温控（只在游戏模式生效）：帧率优先，但不能让功耗把机器拖进系统级降频。
# 阈值按 CPU 结温读（实测王者/抖音在 95~97℃ 区间），不用外壳温度：
#   阶段 1  ≥80℃：撤掉 GPU 下限（省一点功耗）
#   阶段 2  ≥85℃：CPU 上限收到 90%
#   阶段 3  ≥90℃：CPU 上限收到 80%
#   阶段 4  ≥94℃：CPU 上限收到 75%（不再"回满"，旧版在这里放开到档位上限，
#                   结果是机器一直在 96℃ 附近被硬件强制降频，帧率来回抖）
# 回落 4℃ 以上且距上次切换 ≥30 秒才逐级回升，避免阈值附近来回切。
gf_thermal_stage() {
  gftT_temp="$1"
  case "$gftT_temp" in ''|*[!0-9]*) return 0 ;; esac
  gf_game_active || return 0
  gft_stage=0
  [ "$gftT_temp" -ge 80 ] && gft_stage=1
  [ "$gftT_temp" -ge 85 ] && gft_stage=2
  [ "$gftT_temp" -ge 90 ] && gft_stage=3
  [ "$gftT_temp" -ge 94 ] && gft_stage=4
  # 回落带：比当前阶段对应的阈值低 4℃ 才降阶段，且距上次切换至少 30 秒。
  # 回差太小会在 44℃ 附近 0/1 阶段来回切，每次切换都重写频率上限，帧率就跟着抖。
  gft_prev=$(cat "$GF_THERMAL_FILE" 2>/dev/null)
  case "$gft_prev" in ''|*[!0-9]*) gft_prev=0 ;; esac
  if [ "$gft_stage" -lt "$gft_prev" ]; then
    gft_at=$(cat "$GF_THERMAL_AT" 2>/dev/null)
    gft_now=$(date '+%s' 2>/dev/null)
    case "$gft_at" in ''|*[!0-9]*) gft_at=0 ;; esac
    case "$gft_now" in ''|*[!0-9]*) gft_now=0 ;; esac
    if [ $((gft_now - gft_at)) -lt 30 ]; then
      gft_stage=$gft_prev
    else
      [ $((gftT_temp + 4)) -ge 80 ] && [ "$gft_prev" -ge 1 ] && gft_stage=1
      [ $((gftT_temp + 4)) -ge 85 ] && [ "$gft_prev" -ge 2 ] && gft_stage=2
      [ $((gftT_temp + 4)) -ge 90 ] && [ "$gft_prev" -ge 3 ] && gft_stage=3
    fi
  fi
  [ "$gft_stage" = "$gft_prev" ] && return 0
  printf '%s' "$gft_stage" > "$GF_THERMAL_FILE" 2>/dev/null
  date '+%s' > "$GF_THERMAL_AT" 2>/dev/null

  case "$gft_stage" in
    0)
      log "游戏温控: 温度回落，恢复满血频率"
      command -v cpu_node_write >/dev/null 2>&1 && cpu_node_write "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_max" 1024
      command -v cpu_game_full_power_apply >/dev/null 2>&1 && cpu_game_full_power_apply
      # 竞技档恢复时要把 min 也拉回 max：上面只放开了上限，
      # min 还停在温控下移后的值，不补这一步就变成"上限回去了、频率仍被压着"
      if [ "${NETOPT_PROFILE:-}" = "gaming" ]; then
        command -v cpu_lock_max_freqs >/dev/null 2>&1 && cpu_lock_max_freqs
      fi
      ;;
    1)
      # 竞技档不撤 GPU 下限：GPU 频率一旦上下跳，帧时间立刻抖，
      # 这与"竞技档保帧率稳定"直接冲突。竞技档阶段 1 只记录，不动频率；
      # 其它档位仍然照旧撤 GPU 下限省功耗。
      if [ "${NETOPT_PROFILE:-}" = "gaming" ]; then
        log "游戏温控: ${gftT_temp}℃，竞技档保持 GPU 下限（帧率优先，85℃ 起才压 CPU 上限）"
      else
        log "游戏温控: ${gftT_temp}℃，撤掉 GPU 频率下限"
        # 只撤 GPU 下限（CPU 下限保留，帧率优先）；旧版这里错调了满血函数，
        # 44℃ 时不但没降功耗，反而又把 GPU 顶到最高频。
        # 节点用统一解析，避免在老 kgsl / MTK 上只认 devfreq 的 min_freq
        gfs_gdir=$(hw_gpu_dir 2>/dev/null)
        if [ -n "$gfs_gdir" ]; then
          gfs_if=$(gpu_resolve_iface "$gfs_gdir" 2>/dev/null)
          if [ -n "$gfs_if" ]; then
            IFS='|' read -r gfs_maxp gfs_minp gfs_kind gfs_base <<EOF
$gfs_if
EOF
            [ -n "$gfs_minp" ] && cpu_node_restore_from_bak "$gfs_minp"
          fi
        fi
      fi
      ;;
    2)
      log "游戏温控: ${gftT_temp}℃，CPU 上限收到 90%"
      cpu_apply_max_pct 90
      ;;
    3)
      log "游戏温控: ${gftT_temp}℃，CPU 上限收到 80%"
      cpu_apply_max_pct 80
      ;;
    4)
      log "游戏温控: ${gftT_temp}℃，CPU 上限收到 75% 保帧率不保满血"
      cpu_apply_max_pct 75
      ;;
  esac
  return 0
}

# 单次评估（由统一守护调度）：只在「进游戏 / 出游戏」时动作
gf_tick() {
  [ "${NETOPT_GAME_FPS:-on}" = "on" ] || {
    gf_game_active && gf_restore
    return 0
  }
  # 息屏时还原，避免锁屏状态还保持最高刷新与满血频率；亮屏后重新识别
  if ! appwatch_screen_on; then
    if gf_game_active && [ "$(cat "$GF_SUSPEND_FILE" 2>/dev/null)" != "1" ]; then
      printf '1' > "$GF_SUSPEND_FILE" 2>/dev/null
      gf_restore
      log "游戏模式: 已息屏，暂停满血状态"
    fi
    return 0
  fi
  gft_pkg=$(gf_detect 2>/dev/null)
  if [ -n "$gft_pkg" ]; then
    rm -f "$GF_EXIT_FILE" 2>/dev/null
    if [ "$(gf_current)" = "$gft_pkg" ]; then
      command -v gf_fps_tick >/dev/null 2>&1 && gf_fps_tick "$gft_pkg"
      return 0
    fi
    # 从视频模式切进游戏：先走一遍视频退出还原，否则视频模式写下的
    # 90Hz 上限 / sched_util_clamp_min 会残留到游戏里
    if [ -f "$NETOPT_DATA/video.mode" ] && command -v appwatch_video_off >/dev/null 2>&1; then
      appwatch_video_off
    fi
    gf_apply "$gft_pkg"
    # 清掉视频状态标记，避免视频策略在游戏退出后又被判定为"仍在视频"
    rm -f "$NETOPT_DATA/video.mode" 2>/dev/null
    printf '0' > "$NETOPT_DATA/appwatch.state" 2>/dev/null
  else
    if gf_game_active; then
      # 前台短暂离开游戏（加载、回桌面点通知、系统弹窗）不算退出，
      # 连续 3 轮都识别不到游戏才还原，避免刷新率与频率来回跳
      gft_gone=$(cat "$GF_EXIT_FILE" 2>/dev/null)
      case "$gft_gone" in ''|*[!0-9]*) gft_gone=0 ;; esac
      gft_gone=$((gft_gone + 1))
      if [ "$gft_gone" -ge "$GF_EXIT_CONFIRM" ]; then
        rm -f "$GF_EXIT_FILE" 2>/dev/null
        gf_restore
      else
        printf '%s' "$gft_gone" > "$GF_EXIT_FILE" 2>/dev/null
      fi
    fi
  fi
  return 0
}

gf_status() {
  printf 'GAME_FPS=%s\n' "${NETOPT_GAME_FPS:-on}"
  printf 'GAME_NOW=%s\n' "$(gf_current)"
  gf_max=$(refresh_max)
  printf 'GAME_MAX_HZ=%s\n' "$gf_max"
  gf_now_hz=$(command -v sf_current_hz >/dev/null 2>&1 && sf_current_hz 2>/dev/null)
  case "$gf_now_hz" in ''|*[!0-9.]*) gf_now_hz="—" ;; *) gf_now_hz=$(printf '%.0f' "$gf_now_hz" 2>/dev/null) ;; esac
  printf 'GAME_NOW_HZ=%s\n' "$gf_now_hz"
  printf 'GAME_CPU_MIN=%s\n' "${NETOPT_GAME_CPU_MIN:-50}"
  printf 'GAME_AUTO=%s\n' "${NETOPT_GAME_AUTO:-on}"
  printf 'GAME_SPOOF=%s\n' "$( [ -f "$GF_SPOOF_STAMP" ] && cat "$GF_SPOOF_STAMP" 2>/dev/null || printf 'off' )"
  printf 'GAME_ACTIVE=%s\n' "$(gf_game_active && printf 1 || printf 0)"
}

# 机型伪装（可选）：仅在 post-fs-data 阶段执行，重启前恢复，不用于运行期
gf_spoof_apply() {
  gf_model="${NETOPT_GAME_MODEL_SPOOF:-}"
  [ -n "$gf_model" ] || return 0
  command -v custom_set_prop >/dev/null 2>&1 || return 0
  ensure_dirs
  [ -f "$GF_SPOOF_STAMP" ] || printf '%s\n' "$(getprop ro.product.model 2>/dev/null)" > "$GF_SPOOF_STAMP" 2>/dev/null
  NETOPT_ALLOW_RO_PROPS=1
  export NETOPT_ALLOW_RO_PROPS
  custom_set_prop "ro.product.model=$gf_model" 2>/dev/null
  custom_set_prop "ro.product.vendor.model=$gf_model" 2>/dev/null
  log "机型伪装: 已写入 ro.product.model=$gf_model（重启恢复原值）"
  return 0
}
