#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 视频应用适配：识别前台短视频/视频 App，播放时锁 90Hz、抬高解码下限，
# 退出后按当前档位还原。
#
# 关键改动：识别只看 /proc（top-app cgroup），不再每 10 秒跑三四个 dumpsys。
# 旧实现每 10 秒读 dumpsys window / activity / power，在系统繁忙时会抢占
# system_server 的 binder 线程，是打游戏周期性卡顿与系统服务超时（软重启）的来源。

[ -n "${APPWATCH_LOADED:-}" ] && return 0
APPWATCH_LOADED=1

# 短视频 + 长视频 + 社区视频平台（包名精确匹配）
APPW_VIDEO_PKGS="
com.ss.android.ugc.aweme
com.ss.android.ugc.aweme.lite
com.ss.android.ugc.live
com.smile.gifmaker
com.kuaishou.nebula
com.tencent.qqlive
com.qiyi.video
tv.danmaku.bili
com.bilibili.app.in
com.youku.phone
com.hunantv.imgo.activity
com.miui.video
com.xingin.xhs
com.google.android.youtube
com.zhihu.android
com.xiaohongshu.video
com.ss.android.article.video
com.netflix.mediaclient
com.disney.disneyplus
com.amazon.avod.thirdpartyclient
com.sohu.newsclient
com.sohu.sohuvideo
com.letv.android.client
com.duokan.videodownloader
com.google.android.apps.youtube.music
org.telegram.messenger
"

# 只有“以影视剧/长片播放为主”的平台才在省电开关下压到 60Hz。
# B 站、YouTube 大量内容是 60/120fps 的竖屏与高帧视频，压到 60 会直接
# 表现为“视频平台跑不上高刷”，所以它们归到高刷名单。
APPW_LONG_VIDEO_PKGS="
com.tencent.qqlive
com.qiyi.video
com.youku.phone
com.hunantv.imgo.activity
com.miui.video
com.netflix.mediaclient
com.disney.disneyplus
com.amazon.avod.thirdpartyclient
com.sohu.sohuvideo
com.letv.android.client
"

# 以信息流/竖屏/高帧内容为主，进入时应当跑满面板峰值（或用户设定的上限），
# 不再套用“短视频统一 90Hz”的旧策略。
APPW_HIGH_HZ_PKGS="
com.ss.android.ugc.aweme
com.ss.android.ugc.aweme.lite
com.ss.android.ugc.live
com.smile.gifmaker
com.kuaishou.nebula
com.xingin.xhs
com.xiaohongshu.video
com.ss.android.article.video
com.zhihu.android
tv.danmaku.bili
com.bilibili.app.in
com.google.android.youtube
com.google.android.apps.youtube.music
org.telegram.messenger
"

appw_is_high_hz() {
  case " $(printf '%s' "$APPW_HIGH_HZ_PKGS" | tr '\n' ' ') " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

appw_is_long_video() {
  case " $(printf '%s' "$APPW_LONG_VIDEO_PKGS" | tr '
' ' ') " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# 视频场景目标刷新率：短视频按配置（60/90/120），长视频在 video_long_save
# 打开时降到 60Hz；最终不超过设备峰值。
appw_target_hz() {
  ath_cfg="${NETOPT_VIDEO_HZ:-0}"
  ath_peak=$(refresh_max)
  case "$ath_peak" in ''|*[!0-9]*) ath_peak=120 ;; esac

  # 长视频 + 省电开关：压到 60（面板不足 60 时按面板走）
  if appw_is_long_video "$1" && [ "${NETOPT_VIDEO_LONG_SAVE:-on}" = "on" ]; then
    ath_cfg=60
    [ "$ath_cfg" -gt "$ath_peak" ] && ath_cfg=$ath_peak
    printf '%s' "$ath_cfg"
    return 0
  fi

  # 0 / auto / peak：跟随面板最高刷新率，视频也能跑满高刷
  case "$ath_cfg" in
    ''|0|auto|peak|*[!0-9]*) ath_cfg=$ath_peak ;;
  esac
  if [ "$ath_cfg" -gt "$ath_peak" ]; then ath_cfg=$ath_peak; fi
  printf '%s' "$ath_cfg"
}

appw_is_video() {
  case " $(printf '%s' "$APPW_VIDEO_PKGS" | tr '\n' ' ') " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

# 从 /proc 找出 top-app cgroup 里的进程（前台正在交互的进程组）。
# 纯文件读取，不经过 binder。一次扫描输出 "包名 pid"，识别失败返回 1。
# 游戏识别和前台应用监控共用同一个结果，避免每次 tick 扫两遍 /proc。
# 前台包名归一化：com.tencent.tmgp.sgame:MSF 这类子进程要折回主包，
# 否则游戏名单永远对不上，游戏模式形同虚设（实测王者就卡在这一步）。
appwatch_norm_pkg() {
  anp_v="$1"
  case "$anp_v" in
    *:*) anp_v="${anp_v%%:*}" ;;
  esac
  printf '%s' "$anp_v"
}

# 系统侧的"当前前台 Activity"，比遍历 /proc 更准，也带 3 秒缓存
APPW_RESUMED_CACHE="$NETOPT_DATA/resumed.state"
appwatch_resumed_pkg() {
  arp_now=$(date '+%s' 2>/dev/null)
  case "$arp_now" in ''|*[!0-9]*) arp_now=0 ;; esac
  arp_ts=$(sed -n 's/^time=//p' "$APPW_RESUMED_CACHE" 2>/dev/null | head -n 1)
  case "$arp_ts" in ''|*[!0-9]*) arp_ts=0 ;; esac
  if [ "$arp_ts" -gt 0 ] && [ $((arp_now - arp_ts)) -lt 3 ]; then
    arp_v=$(sed -n 's/^pkg=//p' "$APPW_RESUMED_CACHE" 2>/dev/null | head -n 1)
    [ -n "$arp_v" ] && { printf '%s' "$arp_v"; return 0; }
  fi
  have_cmd dumpsys || return 1
  arp_line=$(safe_cmd 5 dumpsys activity activities 2>/dev/null | grep -m1 -E 'mResumedActivity|topResumedActivity')
  [ -n "$arp_line" ] || return 1
  # 形如：mResumedActivity: ActivityRecord{... u0 com.tencent.tmgp.sgame/.MainActivity t123}
  arp_v=$(printf '%s' "$arp_line" | sed -n 's/.* u0 \([A-Za-z0-9_.]*\)\/.*/\1/p' | head -n 1)
  [ -n "$arp_v" ] || arp_v=$(printf '%s' "$arp_line" | sed -n 's/.* \([A-Za-z0-9_]*\.[A-Za-z0-9_.]*\)\/.*/\1/p' | head -n 1)
  [ -n "$arp_v" ] || return 1
  ensure_dirs
  printf 'time=%s\npkg=%s\n' "$arp_now" "$arp_v" > "$APPW_RESUMED_CACHE" 2>/dev/null
  printf '%s' "$arp_v"
}

appwatch_scan_top() {
  # 1) 先用系统记录的前台 Activity
  awt_r=$(appwatch_resumed_pkg 2>/dev/null)
  if [ -n "$awt_r" ]; then
    awt_r=$(appwatch_norm_pkg "$awt_r")
    awt_rpid=""
    for awt_q in /proc/[0-9]*; do
      [ -r "$awt_q/cmdline" ] || continue
      awt_qc=$(tr '\0' '\n' < "$awt_q/cmdline" 2>/dev/null | head -n 1)
      if [ "$awt_qc" = "$awt_r" ]; then
        awt_rpid=${awt_q##*/}
        break
      fi
    done
    [ -n "$awt_rpid" ] && { printf '%s %s' "$awt_r" "$awt_rpid"; return 0; }
    [ -n "$awt_r" ] && { printf '%s ' "$awt_r"; return 0; }
  fi

  # 2) 退回 /proc：只认 top-app，且取 oom_score_adj 最小的那个主进程
  awt_best_pid=""; awt_best_adj=9999; awt_best_pkg=""
  for awt_p in /proc/[0-9]*; do
    [ -r "$awt_p/cgroup" ] || continue
    awt_cg=$(cat "$awt_p/cgroup" 2>/dev/null)
    case "$awt_cg" in
      *top-app*) : ;;
      *) continue ;;
    esac
    awt_pid=${awt_p##*/}
    [ "$awt_pid" = "1" ] && continue
    awt_cmd=$(tr '\0' '\n' < "$awt_p/cmdline" 2>/dev/null | head -n 1)
    case "$awt_cmd" in
      ''|*' '*) continue ;;
    esac
    # 应用进程的 cmdline 就是包名（含点）；子进程折回主包
    case "$awt_cmd" in
      *.*) : ;;
      *) continue ;;
    esac
    awt_pkg=$(appwatch_norm_pkg "$awt_cmd")
    awt_adj=$(cat "$awt_p/oom_score_adj" 2>/dev/null)
    case "$awt_adj" in ''|*[!0-9-]*) awt_adj=9999 ;; esac
    # 前台应用通常是 0；常驻系统进程会是负数，这里给 0 最高的优先级，
    # 避免把 top-app 组里的通知、卡片类进程当成前台
    [ "$awt_adj" = "0" ] && awt_adj=-1000
    if [ "$awt_adj" -lt "$awt_best_adj" ]; then
      awt_best_adj=$awt_adj; awt_best_pid=$awt_pid; awt_best_pkg=$awt_pkg
    fi
  done
  [ -n "$awt_best_pkg" ] && { printf '%s %s' "$awt_best_pkg" "$awt_best_pid"; return 0; }
  return 1
}

appwatch_top_info() {
  awt_line=$(appwatch_scan_top 2>/dev/null)
  [ -n "$awt_line" ] || return 1
  printf '%s' "$awt_line"
  return 0
}

appwatch_top() {
  awt_line=$(appwatch_scan_top 2>/dev/null)
  [ -n "$awt_line" ] || return 1
  printf '%s' "${awt_line%% *}"
  return 0
}

appwatch_top_pid() {
  awt_line=$(appwatch_scan_top 2>/dev/null)
  [ -n "$awt_line" ] || return 1
  printf '%s' "${awt_line##* }"
  return 0
}

# 屏幕状态：优先读背光节点（毫秒级），读不到才退回 dumpsys（带超时、结果缓存 60 秒）
APPW_SCREEN_CACHE="$NETOPT_DATA/screen.state"

appwatch_screen_on() {
  aws_val=""
  for aws_f in /sys/class/backlight/*/brightness /sys/class/leds/lcd-backlight/brightness; do
    [ -r "$aws_f" ] || continue
    aws_val=$(cat "$aws_f" 2>/dev/null | tr -d ' \r\n')
    case "$aws_val" in ''|*[!0-9]*) aws_val="" ;; esac
    break
  done
  if [ -n "$aws_val" ]; then
    [ "$aws_val" -gt 0 ] && return 0
    return 1
  fi

  aws_ts=$(sed -n 's/^time=//p' "$APPW_SCREEN_CACHE" 2>/dev/null | head -n 1)
  aws_now=$(date '+%s' 2>/dev/null)
  case "$aws_now" in ''|*[!0-9]*) aws_now=0 ;; esac
  case "$aws_ts" in ''|*[!0-9]*) aws_ts=0 ;; esac
  if [ "$aws_ts" -gt 0 ] && [ $((aws_now - aws_ts)) -lt 60 ]; then
    [ "$(sed -n 's/^on=//p' "$APPW_SCREEN_CACHE" 2>/dev/null | head -n 1)" = "1" ]
    return $?
  fi
  aws_out=$(safe_cmd 4 dumpsys power 2>/dev/null | grep -m1 'mWakefulness=')
  case "$aws_out" in
    *Awake*) aws_on=1 ;;
    *) aws_on=0 ;;
  esac
  ensure_dirs
  printf 'time=%s\non=%s\n' "$aws_now" "$aws_on" > "$APPW_SCREEN_CACHE" 2>/dev/null
  [ "$aws_on" = "1" ]
}

APPW_VIDEO_FLAG="$NETOPT_DATA/video.mode"
APPW_PID_FILE="$NETOPT_DATA/appwatch.pid"
APPW_STATE_FILE="$NETOPT_DATA/appwatch.state"

# 视频模式：放开峰值上限（默认跟随面板峰值）+ 抬解码下限，
# 下限保持 60、保留智能刷新，退出后按当前档位还原
appwatch_video_on() {
  awv_peak=$(appw_target_hz "$1")
  if appw_is_long_video "$1" && [ "${NETOPT_VIDEO_LONG_SAVE:-on}" = "on" ]; then
    log "视频模式: 前台 $1（长视频省电），锁 ${awv_peak}Hz"
  elif appw_is_high_hz "$1"; then
    log "视频模式: 前台 $1（高刷平台），上限放开到 ${awv_peak}Hz，下限 60Hz 待机回落"
  else
    log "视频模式: 前台 $1，锁 ${awv_peak}Hz"
  fi
  # 先解底层锁：竞技档/游戏留下的 1035 最高模式会盖过视频档的上限，
  # 也会让面板在整段视频里钉死最高刷新
  command -v refresh_sf_unlock >/dev/null 2>&1 && refresh_sf_unlock
  if have_cmd settings; then
    refresh_put system peak_refresh_rate "$awv_peak"
    refresh_put secure user_refresh_rate "$awv_peak"
    refresh_put secure miui_refresh_rate "$awv_peak"
    # 只放上限，不钉死：旧版把 min 也抬到峰值并关掉智能刷新，等于整段视频
    # 不管内容是 24fps 还是 120fps 都按最高刷常亮，是模块里最贵的一笔电。
    # 现在下限压到 60、保留系统按内容升降，滑列表照样能冲到峰值。
    awv_low=$(refresh_pick 60 2>/dev/null)
    case "$awv_low" in ''|*[!0-9]*) awv_low=60 ;; esac
    [ "$awv_low" -gt "$awv_peak" ] && awv_low="$awv_peak"
    refresh_put system min_refresh_rate "$awv_low"
    # auto 档：视频不是"恒定高帧"场景，交给智能刷新按画面回落
    if command -v refresh_smart_fps >/dev/null 2>&1; then
      refresh_smart_fps video
    else
      refresh_put system is_smart_fps 1
    fi
  fi
  # 视频解码走硬解，不需要算力下限；旧版在这里写 uclamp_min=512，
  # 等于给整段视频一个 50% 的算力地板，schedutil 会把大小核一路拉到最高频，
  # 实测抖音 10 分钟就 97℃、硬件热降频后掉到 45fps（越"优化"越卡）。
  # 这里只保证不要有别的档位残留的抬升，其余交给系统按负载调频。
  # 清理后台默认关闭：am kill-all 会连带杀掉音乐、下载、导航等后台任务，
  # 只在用户明确开启时才执行一次
  if [ "${NETOPT_APWATCH_KILLBG:-off}" = "on" ] && have_cmd am; then
    safe_cmd 6 am kill-all >/dev/null 2>&1 && log "视频模式: 已清理一次后台进程"
  fi
  ensure_dirs
  printf '%s\n' "$1" > "$APPW_VIDEO_FLAG" 2>/dev/null
  return 0
}

appwatch_video_off() {
  log "视频模式: 已退出，按当前档位还原显示与解码参数"
  rm -f "$APPW_VIDEO_FLAG" 2>/dev/null
  cpu_node_restore_from_bak "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_min"
  cpu_node_restore_from_bak "$CPU_PROC_ROOT/sys/kernel/sched_util_clamp_min_rt_default"
  # 视频模式写过的 min 与 peak 一起交回档位策略，避免残留“恒定最高”
  refresh_apply "$NETOPT_PROFILE" >/dev/null 2>&1
  return 0
}

# 单次检测（由 common/daemon.sh 统一调度）：只在「视频 ↔ 非视频」切换时动作
appwatch_tick() {
  [ "$NETOPT_APWATCH" = "on" ] || return 0
  # 游戏帧率模式优先级更高：不做视频适配，避免把刷新率拉回 90
  [ -f "$NETOPT_DATA/game.mode" ] && return 0
  appwatch_screen_on || return 0
  awt_now=$(appwatch_top 2>/dev/null)
  awt_want=0
  if [ -n "$awt_now" ] && appw_is_video "$awt_now"; then
    awt_want=1
  fi
  awt_last=$(cat "$APPW_STATE_FILE" 2>/dev/null | tr -d ' \r\n')
  case "$awt_last" in ''|*[!0-9]*) awt_last=0 ;; esac
  [ "$awt_want" = "$awt_last" ] && return 0
  printf '%s' "$awt_want" > "$APPW_STATE_FILE" 2>/dev/null
  if [ "$awt_want" = "1" ]; then
    appwatch_video_on "$awt_now"
  else
    appwatch_video_off
  fi
  return 0
}

appwatch_running() {
  awr_pid=$(cat "$APPW_PID_FILE" 2>/dev/null)
  case "$awr_pid" in
    ''|*[!0-9]*) return 1 ;;
  esac
  [ -d "/proc/$awr_pid" ] || return 1
  awr_stat=$(awk '{print $3}' "/proc/$awr_pid/stat" 2>/dev/null)
  [ "$awr_stat" = "Z" ] && return 1
  return 0
}

appwatch_state_word() {
  case "$NETOPT_APWATCH" in
    on) printf '%s' 'on' ;;
    *) printf '%s' 'off' ;;
  esac
}
