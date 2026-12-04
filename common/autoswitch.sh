#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 自动切档：按时段/电量/前台应用自动切换档位
# 兼容 busybox ash / mksh / dash，不使用 bash 专有语法

[ -n "${NETOPT_AUTOSWITCH_LOADED:-}" ] && return 0
NETOPT_AUTOSWITCH_LOADED=1

# 确保 functions.sh 已加载
NETOPT_MODDIR=${NETOPT_MODDIR:-/data/adb/modules/hyperos4_opt}
[ -z "${HYPERNET_FUNCTIONS_LOADED:-}" ] && . "$NETOPT_MODDIR/common/functions.sh" 2>/dev/null

# 日志分级兼容：T2 提供 log_info/log_warn/log_error/log_debug，此处 fallback
type log_info >/dev/null 2>&1 || log_info() { log "$@"; }
type log_warn >/dev/null 2>&1 || log_warn() { log "$@"; }
type log_error >/dev/null 2>&1 || log_error() { log "$@"; }
type log_debug >/dev/null 2>&1 || log_debug() { :; }

AUTOSWITCH_STATE_FILE="$NETOPT_DATA/autoswitch.state"

# 默认变量（load_config 未加载时的安全回退）
NETOPT_AUTOSWITCH="${NETOPT_AUTOSWITCH:-off}"
NETOPT_AUTOSWITCH_TIME="${NETOPT_AUTOSWITCH_TIME:-off}"
NETOPT_AUTOSWITCH_BATTERY="${NETOPT_AUTOSWITCH_BATTERY:-off}"
NETOPT_AUTOSWITCH_BATTERY_THRESHOLD="${NETOPT_AUTOSWITCH_BATTERY_THRESHOLD:-20}"
NETOPT_AUTOSWITCH_APP="${NETOPT_AUTOSWITCH_APP:-off}"
NETOPT_AUTOSWITCH_APP_PKGS="${NETOPT_AUTOSWITCH_APP_PKGS:-}"

# ---------------------------------------------------------------- 辅助函数

# 获取前台应用包名
get_foreground_pkg() {
  # 优先用 appwatch 的 /proc top-app 识别（不经过 binder）；
  # 读不到时再退回 dumpsys，并加超时，避免卡住调度循环
  if command -v appwatch_top >/dev/null 2>&1; then
    as_fg=$(appwatch_top 2>/dev/null)
    [ -n "$as_fg" ] && { printf '%s' "$as_fg"; return 0; }
  fi
  safe_cmd 5 dumpsys activity activities 2>/dev/null \
    | grep -E 'topResumedActivity|mResumedActivity|mFocusedApp' \
    | head -1 \
    | grep -oE '[a-zA-Z0-9_.]+/[a-zA-Z0-9_.]+' \
    | head -1 \
    | cut -d'/' -f1
}

# 获取电池电量百分比（0-100）
get_battery_level() {
  # 电池节点名因机型而异（battery / bms / BAT0 / BAT1），交给通用发现函数
  if command -v battery_capacity >/dev/null 2>&1; then
    as_bl=$(battery_capacity 2>/dev/null)
    case "$as_bl" in ''|*[!0-9]*) : ;; *) printf '%s' "$as_bl"; return 0 ;; esac
  fi
  for as_bd in "${AS_SYS_ROOT:-/sys}"/class/power_supply/*; do
    [ -f "$as_bd/capacity" ] || continue
    as_bl=$(cat "$as_bd/capacity" 2>/dev/null | tr -d ' \r\n')
    case "$as_bl" in ''|*[!0-9]*) continue ;; esac
    printf '%s' "$as_bl"; return 0
  done
  getprop sys.battery.level 2>/dev/null \
    || dumpsys battery 2>/dev/null | grep -i 'level' | head -1 | awk -F': ' '{print $2}' | tr -d ' '
}

# 从 config.conf 读取 autoswitch_time_rules 键
read_time_rules() {
  [ -f "$CONFIG_FILE" ] || return 1
  grep '^autoswitch_time_rules=' "$CONFIG_FILE" 2>/dev/null | cut -d'=' -f2-
}

# 去掉 date 输出/用户规则的前导零：ash/mksh 的 $((08)) 会被当成八进制直接报错
as_num() {
  # 先校验全是数字（08 / 00 都合法），再去前导零；"00" 去零后是空串，按 0 处理
  case "$1" in ''|*[!0-9]*) return 1 ;; esac
  asn_v=$(printf '%s' "$1" | sed 's/^0*//')
  [ -z "$asn_v" ] && asn_v=0
  printf '%s' "$asn_v"
}

# 根据当前时间匹配时段规则，输出对应档位名
# 规则格式：07:00=balanced,22:00=powersave
match_time_profile() {
  as_rules="$1"
  [ -z "$as_rules" ] && return 1

  as_cur_h=$(as_num "$(date '+%H' 2>/dev/null)") || as_cur_h=0
  as_cur_m=$(as_num "$(date '+%M' 2>/dev/null)") || as_cur_m=0
  as_cur_total=$(( as_cur_h * 60 + as_cur_m ))

  as_best_time=-1
  as_best_profile=""
  as_last_profile=""

  as_old_ifs="$IFS"
  IFS=','
  for as_rule in $as_rules; do
    as_rule=$(printf '%s' "$as_rule" | tr -d ' ')
    case "$as_rule" in *=*) : ;; *) continue ;; esac
    as_t_str="${as_rule%%=*}"
    as_profile="${as_rule#*=}"
    case "$as_profile" in
      balanced|powersave|performance|gaming) : ;;
      *) continue ;;
    esac
    case "$as_t_str" in
      *:*:*) continue ;;   # 只接受 HH:MM
      *:*) : ;;
      *) continue ;;
    esac
    as_hh=$(as_num "${as_t_str%%:*}") || continue
    as_mm=$(as_num "${as_t_str#*:}") || continue
    [ "$as_hh" -le 23 ] || continue
    [ "$as_mm" -le 59 ] || continue
    as_rule_total=$(( as_hh * 60 + as_mm ))
    if [ "$as_rule_total" -gt "${as_last_total:--1}" ]; then
      as_last_total="$as_rule_total"
      as_last_profile="$as_profile"
    fi
    if [ "$as_rule_total" -le "$as_cur_total" ] && [ "$as_rule_total" -gt "$as_best_time" ]; then
      as_best_time="$as_rule_total"
      as_best_profile="$as_profile"
    fi
  done
  IFS="$as_old_ifs"

  # 当前时间在所有规则之前 → 使用最后一个规则的档位（前一天晚间档位延续）
  if [ "$as_best_time" -eq -1 ] && [ -n "$as_last_profile" ]; then
    as_best_profile="$as_last_profile"
  fi

  [ -n "$as_best_profile" ] && printf '%s' "$as_best_profile" && return 0
  return 1
}

# 写自动切档状态文件
write_autoswitch_state() {
  ensure_dirs
  {
    echo "original_profile=$1"
    echo "active_trigger=$2"
    echo "switched_to=$3"
  } > "$AUTOSWITCH_STATE_FILE" 2>/dev/null
}

# 真正切档：网络参数 + 系统调优（IO/刷新率/调度/温控联动）+ WiFi 省电 + Uperf 模式，
# 最后写回配置。旧版只调 apply_profile，只改了 sysctl，调度与刷新率根本没跟着切，
# 而且内存里的档位每次被守护 load_config 读回原值，自动切档等于没生效。
autoswitch_apply() {
  asa_target="$1"
  apply_profile "$asa_target" 1 || return 1
  command -v apply_system_tune >/dev/null 2>&1 && apply_system_tune "$asa_target"
  command -v apply_wifi_powersave >/dev/null 2>&1 && apply_wifi_powersave "$(wifi_effective_mode)"
  command -v uperf_sync_profile >/dev/null 2>&1 && uperf_sync_profile "$asa_target"
  save_config
  save_state
  return 0
}

# ---------------------------------------------------------------- 主函数

# 检查所有启用的触发条件，需要切档时执行切换，条件消失时恢复
# 输出：action=none|switched|restored  from=<档位>  to=<档位>  reason=time|battery|app|none
autoswitch_check() {
  # 游戏帧率模式进行中不做自动切档：切档会重写显示与调度，把游戏拉满的帧率打断
  if [ -f "$NETOPT_DATA/game.mode" ]; then
    echo "action=none"
    echo "reason=game_active"
    return 0
  fi
  if [ "$NETOPT_AUTOSWITCH" != "on" ]; then
    echo "action=none"
    echo "from=$NETOPT_PROFILE"
    echo "to=$NETOPT_PROFILE"
    echo "reason=none"
    return 0
  fi

  # 读取当前自动切档状态
  as_orig=""
  as_trig=""
  as_sw=""
  if [ -f "$AUTOSWITCH_STATE_FILE" ]; then
    while IFS='=' read -r as_sk as_sv || [ -n "$as_sk" ]; do
      case "$as_sk" in
        original_profile) as_orig="$as_sv" ;;
        active_trigger) as_trig="$as_sv" ;;
        switched_to) as_sw="$as_sv" ;;
      esac
    done < "$AUTOSWITCH_STATE_FILE" 2>/dev/null
  fi

  # 检测手动切档：state 存在但当前档位 != switched_to → 用户手动切了
  if [ -n "$as_sw" ] && [ "$NETOPT_PROFILE" != "$as_sw" ]; then
    log_info "检测到手动切档，清除自动切档状态"
    rm -f "$AUTOSWITCH_STATE_FILE" 2>/dev/null
    as_orig=""
    as_trig=""
    as_sw=""
  fi

  # 评估触发条件，优先级：app > battery > time
  as_target=""
  as_reason="none"

  # 前台应用触发
  if [ "$NETOPT_AUTOSWITCH_APP" = "on" ] && [ -n "$NETOPT_AUTOSWITCH_APP_PKGS" ]; then
    as_fg_pkg=$(get_foreground_pkg)
    if [ -n "$as_fg_pkg" ]; then
      for as_pkg in $NETOPT_AUTOSWITCH_APP_PKGS; do
        if [ "$as_fg_pkg" = "$as_pkg" ]; then
          as_target="gaming"
          as_reason="app"
          break
        fi
      done
    fi
  fi

  # 电量触发
  if [ -z "$as_target" ] && [ "$NETOPT_AUTOSWITCH_BATTERY" = "on" ]; then
    as_bat=$(get_battery_level)
    if [ -n "$as_bat" ] && [ "$as_bat" -le "$NETOPT_AUTOSWITCH_BATTERY_THRESHOLD" ] 2>/dev/null; then
      as_target="powersave"
      as_reason="battery"
    fi
  fi

  # 时段触发
  if [ -z "$as_target" ] && [ "$NETOPT_AUTOSWITCH_TIME" = "on" ]; then
    as_rules=$(read_time_rules)
    if [ -n "$as_rules" ]; then
      as_tp=$(match_time_profile "$as_rules")
      if [ -n "$as_tp" ]; then
        as_target="$as_tp"
        as_reason="time"
      fi
    fi
  fi

  # 决策
  if [ -n "$as_sw" ]; then
    # 当前处于自动切换状态
    if [ -n "$as_target" ]; then
      if [ "$as_target" = "$as_sw" ]; then
        # 目标档位不变，无需操作
        echo "action=none"
        echo "from=$NETOPT_PROFILE"
        echo "to=$NETOPT_PROFILE"
        echo "reason=$as_reason"
        return 0
      else
        # 触发条件变化，切换到新档位
        as_old_target="$as_sw"
        autoswitch_apply "$as_target" || {
          log_error "自动切档失败: $as_target"
          echo "action=none"
          echo "from=$NETOPT_PROFILE"
          echo "to=$NETOPT_PROFILE"
          echo "reason=$as_reason"
          return 1
        }
        write_autoswitch_state "$as_orig" "$as_reason" "$as_target"
        log_info "自动切档: $as_old_target → $as_target (原因: $as_reason)"
        echo "action=switched"
        echo "from=$as_old_target"
        echo "to=$as_target"
        echo "reason=$as_reason"
        return 0
      fi
    else
      # 触发条件消失，恢复原档位
      as_restore="${as_orig:-$NETOPT_PROFILE}"
      autoswitch_apply "$as_restore" || {
        log_error "恢复原档位失败: $as_restore"
        echo "action=none"
        echo "from=$NETOPT_PROFILE"
        echo "to=$NETOPT_PROFILE"
        echo "reason=none"
        return 1
      }
      rm -f "$AUTOSWITCH_STATE_FILE" 2>/dev/null
      log_info "自动切档恢复: $as_sw → $as_restore"
      echo "action=restored"
      echo "from=$as_sw"
      echo "to=$as_restore"
      echo "reason=none"
      return 0
    fi
  else
    # 当前不在自动切换状态
    if [ -n "$as_target" ]; then
      as_from="$NETOPT_PROFILE"
      autoswitch_apply "$as_target" || {
        log_error "自动切档失败: $as_target"
        echo "action=none"
        echo "from=$NETOPT_PROFILE"
        echo "to=$NETOPT_PROFILE"
        echo "reason=$as_reason"
        return 1
      }
      write_autoswitch_state "$as_from" "$as_reason" "$as_target"
      log_info "自动切档: $as_from → $as_target (原因: $as_reason)"
      echo "action=switched"
      echo "from=$as_from"
      echo "to=$as_target"
      echo "reason=$as_reason"
      return 0
    else
      echo "action=none"
      echo "from=$NETOPT_PROFILE"
      echo "to=$NETOPT_PROFILE"
      echo "reason=none"
      return 0
    fi
  fi
}

# 输出自动切档状态
autoswitch_status() {
  as_st_orig=""
  as_st_trig=""
  as_st_sw=""
  if [ -f "$AUTOSWITCH_STATE_FILE" ]; then
    while IFS='=' read -r as_st_k as_st_v || [ -n "$as_st_k" ]; do
      case "$as_st_k" in
        original_profile) as_st_orig="$as_st_v" ;;
        active_trigger) as_st_trig="$as_st_v" ;;
        switched_to) as_st_sw="$as_st_v" ;;
      esac
    done < "$AUTOSWITCH_STATE_FILE" 2>/dev/null
  fi

  echo "enabled=$NETOPT_AUTOSWITCH"
  echo "time=$NETOPT_AUTOSWITCH_TIME"
  echo "battery=$NETOPT_AUTOSWITCH_BATTERY"
  echo "battery_threshold=$NETOPT_AUTOSWITCH_BATTERY_THRESHOLD"
  echo "app=$NETOPT_AUTOSWITCH_APP"
  echo "app_pkgs=$NETOPT_AUTOSWITCH_APP_PKGS"
  echo "time_rules=${NETOPT_AUTOSWITCH_TIME_RULES:-none}"
  echo "current_profile=$NETOPT_PROFILE"
  echo "original_profile=${as_st_orig:-none}"
  echo "active_trigger=${as_st_trig:-none}"
}