#!/system/bin/sh
# [作者标记 H4OPT-KZUAU-ORIGIN] KzuAU（鱿鱼炖墨汁）原版文件 · 二改分发须保留署名与来源 https://kzuau.github.io/
# 通用硬件发现层：不依赖机型代号，按内核实际暴露的节点工作。
#
# 设计依据（参考社区里做得比较通用的几个调度项目：CuprumTurbo、AKTune、
# Uperf 的节点抽象）：不同 SoC 的差异集中在"节点放在哪"，而不是"能不能调"。
# 所以这里只做三件事：
#   1) 枚举所有 cpufreq 策略组（policy*/ 或老内核的 cpu*/cpufreq）；
#   2) 枚举 GPU 频率接口（devfreq / kgsl / ged / gpufreq）；
#   3) 枚举温控 zone，并给出一个可信的最高温度。
# 上层功能拿不到节点就自动跳过，不再因为"机型不认识"整体失效。

[ -n "${HWTUNE_LOADED:-}" ] && return 0
HWTUNE_LOADED=1

HW_SYS_ROOT="${HW_SYS_ROOT:-${CPU_SYS_ROOT:-/sys}}"
HW_PROC_ROOT="${HW_PROC_ROOT:-${CPU_PROC_ROOT:-/proc}}"

# ---------------------------------------------------------------- CPU 频率组

# 列出所有 cpufreq 目录。新内核是 policy0/policy4…，老内核/部分天玑是
# cpu0/cpufreq、cpu4/cpufreq 这种按核暴露，这里两种都收。
hw_policy_dirs() {
  hpd_any=""
  for hpd_d in "$HW_SYS_ROOT"/devices/system/cpu/cpufreq/policy*; do
    [ -d "$hpd_d" ] || continue
    { [ -f "$hpd_d/cpuinfo_max_freq" ] || [ -f "$hpd_d/scaling_max_freq" ] || \
      [ -f "$hpd_d/scaling_available_frequencies" ]; } || continue
    hpd_any=1
    printf '%s\n' "$hpd_d"
  done
  [ -n "$hpd_any" ] && return 0
  for hpd_d in "$HW_SYS_ROOT"/devices/system/cpu/cpu[0-9]*/cpufreq; do
    [ -d "$hpd_d" ] || continue
    { [ -f "$hpd_d/cpuinfo_max_freq" ] || [ -f "$hpd_d/scaling_max_freq" ] || \
      [ -f "$hpd_d/scaling_available_frequencies" ]; } || continue
    printf '%s\n' "$hpd_d"
  done
  return 0
}

hw_policy_count() {
  hwc_n=$(hw_policy_dirs | grep -c . 2>/dev/null)
  printf '%s' "${hwc_n:-0}"
}

# 频率组里包含哪些核：related_cpus 最准，其次 affected_cpus，最后退回目录名
hw_policy_cores() {
  hpc_dir="$1"
  hpc_cpus=$(cat "$hpc_dir/related_cpus" 2>/dev/null)
  [ -n "$hpc_cpus" ] || hpc_cpus=$(cat "$hpc_dir/affected_cpus" 2>/dev/null)
  if [ -n "$hpc_cpus" ]; then
    printf '%s' "$hpc_cpus" | tr -d ' \n'
    return 0
  fi
  hpc_base=$(basename "$hpc_dir")
  case "$hpc_base" in
    policy*) printf '%s' "${hpc_base#policy}" ;;
    cpu*) printf '%s' "${hpc_base#cpu}" | sed 's/[^0-9].*//' ;;
  esac
}

# kHz -> GHz 文本（一位小数），读不到返回 —
hw_ghz() {
  case "$1" in ''|*[!0-9]*) printf '—'; return 0 ;; esac
  awk -v v="$1" 'BEGIN{printf "%.2f", v/1000000}' 2>/dev/null | sed 's/0$//; s/\.$//'
}

# GPU 频率单位不统一：devfreq 多为 Hz（800000000），少数为 kHz。
hw_gpu_ghz() {
  case "$1" in ''|*[!0-9]*) printf '—'; return 0 ;; esac
  if [ "$1" -ge 10000000 ]; then
    awk -v v="$1" 'BEGIN{printf "%.2f", v/1000000000}' 2>/dev/null | sed 's/0$//; s/\.$//'
  else
    awk -v v="$1" 'BEGIN{printf "%.2f", v/1000000}' 2>/dev/null | sed 's/0$//; s/\.$//'
  fi
}

hw_policy_summary() {
  hps_n=0
  hw_policy_dirs | while IFS= read -r hps_dir; do
    [ -n "$hps_dir" ] || continue
    hps_n=$((hps_n + 1))
    hps_name=$(basename "$hps_dir")
    hps_cores=$(hw_policy_cores "$hps_dir")
    hps_hw=$(cat "$hps_dir/cpuinfo_max_freq" 2>/dev/null)
    [ -n "$hps_hw" ] || hps_hw=$(cat "$hps_dir/scaling_available_frequencies" 2>/dev/null \
      | tr ' ' '\n' | sort -n | tail -n 1)
    hps_cur=$(cat "$hps_dir/scaling_max_freq" 2>/dev/null)
    hps_gov=$(cat "$hps_dir/scaling_governor" 2>/dev/null)
    printf 'P%s|%s|%s|%s|%s|%s\n' "$hps_n" "$hps_name" "${hps_cores:-?}" \
      "$(hw_ghz "$hps_cur")" "$(hw_ghz "$hps_hw")" "${hps_gov:-—}"
  done
}

# ---------------------------------------------------------------- GPU

# GPU 控制目录：先按名字扫 devfreq，再退回各家固定位置。
hw_gpu_dir() {
  hgd_any=""
  for hgd_d in "$HW_SYS_ROOT"/class/devfreq/*; do
    [ -d "$hgd_d" ] || continue
    hgd_name=$(basename "$hgd_d" | tr 'A-Z' 'a-z')
    # 总线/带宽/缓存类节点的名字里也常带 gpu，写错会去调总线频率
    case "$hgd_name" in
      *bus*|*bw*|*ddr*|*mem*|*noc*|*llcc*|*cci*|*l3*|*cache*) continue ;;
    esac
    case "$hgd_name" in
      *kgsl*|*mali*|*adreno*|*gpufreq*|*g3d*) ;;
      *gpu*) ;;
      *) continue ;;
    esac
    [ -f "$hgd_d/max_freq" ] || [ -f "$hgd_d/cur_freq" ] || continue
    printf '%s\n' "$hgd_d"
    hgd_any=1
  done
  [ -n "$hgd_any" ] && return 0
  for hgd_d in \
    "$HW_SYS_ROOT/class/kgsl/kgsl-3d0" \
    "$HW_SYS_ROOT/class/misc/mali0/device" \
    "$HW_SYS_ROOT/kernel/gpu" \
    "$HW_SYS_ROOT/kernel/mali" \
    "$HW_SYS_ROOT/class/ged/ged_gpu_dir" \
    "$HW_PROC_ROOT/gpufreq"; do
    [ -d "$hgd_d" ] && { printf '%s\n' "$hgd_d"; return 0; }
  done
  return 0
}

hw_gpu_summary() {
  hgs_dir=$(hw_gpu_dir)
  [ -n "$hgs_dir" ] || { printf 'none|none|none\n'; return 0; }
  # 当前实际频率优先取 cur_freq；上限取 max_freq（这就是限频会写的节点）
  hgs_cur=$(cat "$hgs_dir/cur_freq" 2>/dev/null)
  [ -n "$hgs_cur" ] || hgs_cur=$(cat "$hgs_dir/max_freq" 2>/dev/null)
  hgs_hw=$(cat "$hgs_dir/available_frequencies" 2>/dev/null | tr ' ' '\n' | sort -n | tail -n 1)
  [ -n "$hgs_hw" ] || hgs_hw=$(cat "$hgs_dir/max_freq" 2>/dev/null)
  printf '%s|%s|%s\n' "$(basename "$hgs_dir")" "$(hw_gpu_ghz "$hgs_cur")" "$(hw_gpu_ghz "$hgs_hw")"
}

# ---------------------------------------------------------------- 温控

# 温度 zone：跳过电池/充电/USB 这类与 SoC 热点无关的 zone，避免充电时误判
hw_thermal_zones() {
  htz_keep=""
  htz_fallback=""
  for htz in "$HW_SYS_ROOT"/class/thermal/thermal_zone*; do
    [ -d "$htz" ] || continue
    htz_type=$(cat "$htz/type" 2>/dev/null)
    case "$htz_type" in
      *batt*|*BATT*|*charg*|*CHARG*|*usb*|*USB*) continue ;;
    esac
    htz_fallback="$htz_fallback$htz|${htz_type:-unknown}
"
    case "$htz_type" in
      *skin*|*SKIN*|*pa_*|*PA_*) continue ;;
    esac
    htz_keep="$htz_keep$htz|${htz_type:-unknown}
"
  done
  if [ -n "$htz_keep" ]; then
    printf '%s' "$htz_keep"
  else
    printf '%s' "$htz_fallback"
  fi
}

# 摄氏温度：部分内核给毫摄氏度（>1000），这里统一换算
hw_temp_c() {
  htc_raw=$(cat "$1/temp" 2>/dev/null)
  case "$htc_raw" in ''|*[!0-9-]*) return 1 ;; esac
  # 内核温度单位不统一：毫摄氏度(38000)、十分之一度(3800)、整数度(38) 都有。
  # 按候选值是否落在合理体温区间(15~110℃)来判定，比按数量级猜更可靠。
  if [ "$htc_raw" -le 200 ] && [ "$htc_raw" -ge -20 ]; then
    htc_c=$htc_raw
  else
    htc_m=$((htc_raw / 1000))
    htc_c2=$((htc_raw / 100))
    htc_d=$((htc_raw / 10))
    if [ "$htc_m" -ge 15 ] && [ "$htc_m" -le 110 ]; then
      htc_c=$htc_m
    elif [ "$htc_c2" -ge 15 ] && [ "$htc_c2" -le 110 ]; then
      htc_c=$htc_c2
    elif [ "$htc_d" -ge 15 ] && [ "$htc_d" -le 110 ]; then
      htc_c=$htc_d
    else
      htc_c=$htc_m
    fi
  fi
  printf '%s' "$htc_c"
}

hw_temp_max() {
  htm_best=""
  htm_zone=""
  while IFS='|' read -r htm_dir htm_type; do
    [ -n "$htm_dir" ] || continue
    htm_c=$(hw_temp_c "$htm_dir") || continue
    [ -n "$htm_c" ] || continue
    # 明显不合理的读数（<-20 或 >150）跳过，避免坏节点带偏判断
    [ "$htm_c" -ge -20 ] && [ "$htm_c" -le 150 ] || continue
    if [ -z "$htm_best" ] || [ "$htm_c" -gt "$htm_best" ]; then
      htm_best=$htm_c
      htm_zone=$htm_type
    fi
  done <<EOF
$(hw_thermal_zones)
EOF
  [ -n "$htm_best" ] || return 1
  printf '%s|%s\n' "$htm_best" "$htm_zone"
}

hw_thermal_count() {
  hwc_n=$(hw_thermal_zones | grep -c . 2>/dev/null)
  printf '%s' "${hwc_n:-0}"
}

# ---------------------------------------------------------------- 其它

hw_ram_mb() {
  hrm_key="$1"
  awk -v k="$hrm_key" '/^MemTotal:|^MemAvailable:/{gsub(":",""); if($1==k) printf "%d", $2/1024}' "$HW_PROC_ROOT/meminfo" 2>/dev/null
}

hw_zram_stat() {
  # /sys/block/zram0/mm_stat: orig_data_size compr_data_size mem_used_total ...
  hzs_f="$HW_SYS_ROOT/block/zram0/mm_stat"
  [ -f "$hzs_f" ] || return 1
  set -- $(cat "$hzs_f" 2>/dev/null)
  [ -n "$1" ] || return 1
  awk -v a="$1" -v b="$3" 'BEGIN{printf "%d|%d", a/1048576, b/1048576}'
}

hw_soc_model() {
  hsm=$(getprop ro.soc.model 2>/dev/null)
  [ -n "$hsm" ] || hsm=$(getprop ro.board.platform 2>/dev/null)
  [ -n "$hsm" ] || hsm=$(getprop ro.hardware 2>/dev/null)
  printf '%s' "${hsm:-未知}"
}
