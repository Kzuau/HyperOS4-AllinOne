#!/system/bin/sh
# 澎湃OS 4 全能优化 · 作者标记与完整性校验
# 目的：防止恶意二改分发。清单在作者打包时生成（sig.manifest），
# 运行时逐文件比对 sha256；任何脚本被改动（塞后门/挖矿/改署名重新分发）
# 都会在开机日志与控制台「关于」处暴露。
# 兼容 busybox ash / mksh / dash，不使用 bash 专有语法

[ -n "${HYPERNET_AUTHORSIG_LOADED:-}" ] && return 0
HYPERNET_AUTHORSIG_LOADED=1

# ── 作者标记（独特指纹，多处冗余，删除部分仍可识别）──────────
AUTHOR_NAME="KzuAU（鱿鱼炖墨汁）"
AUTHOR_ID="KzuAU"
AUTHOR_PAGE="https://kzuau.github.io/"
AUTHOR_QQ_GROUP="1054931641"
AUTHOR_MARK="H4OPT-KZUAU-ORIGIN-MARK-7C2F9A"
# 该标记同时散布在：本文件、module.prop、index.html / lite.html 注释、
# common 各脚本头部。二改者即使删掉这里，其余位置仍可鉴定来源。

sig_manifest() { printf '%s/sig.manifest' "${NETOPT_MODDIR:-/data/adb/modules/hyperos4_opt}"; }

# sig_verify：比对清单，结果写 $NETOPT_DATA/sig.state
# 输出：ok 或 changed:<N>；清单缺失输出 no-manifest（老版本覆盖安装，不告警）
sig_verify() {
  _sig_m=$(sig_manifest)
  [ -f "$_sig_m" ] || { echo "no-manifest"; return 0; }
  command -v sha256sum >/dev/null 2>&1 || { echo "no-sha256"; return 0; }

  _sig_dir="${NETOPT_MODDIR:-/data/adb/modules/hyperos4_opt}"
  _sig_bad=""; _sig_cnt=0; _sig_missing=0
  while IFS='  ' read -r _sig_hash _sig_file; do
    case "$_sig_file" in ""|\#*) continue ;; esac
    if [ ! -f "$_sig_dir/$_sig_file" ]; then
      _sig_missing=$((_sig_missing + 1)); _sig_bad="$_sig_bad$_sig_file "
      continue
    fi
    _sig_now=$(sha256sum "$_sig_dir/$_sig_file" 2>/dev/null | cut -d' ' -f1)
    [ "$_sig_now" = "$_sig_hash" ] || { _sig_cnt=$((_sig_cnt + 1)); _sig_bad="$_sig_bad$_sig_file "; }
  done < "$_sig_m"

  _sig_total=$((_sig_cnt + _sig_missing))
  {
    echo "time=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
    echo "state=$([ "$_sig_total" -eq 0 ] && echo ok || echo changed)"
    echo "changed=$_sig_total"
    echo "files=$_sig_bad"
  } > "${NETOPT_DATA}/sig.state" 2>/dev/null

  if [ "$_sig_total" -eq 0 ]; then echo "ok"; else echo "changed:$_sig_total"; fi
}

# sig_word：给人看的状态词（info / status 用）
sig_word() {
  if [ ! -f "$(sig_manifest)" ]; then echo "未安装清单"; return 0; fi
  if [ ! -f "${NETOPT_DATA}/sig.state" ]; then echo "待校验"; return 0; fi
  _sig_s=$(sed -n 's/^state=//p' "${NETOPT_DATA}/sig.state" 2>/dev/null)
  _sig_c=$(sed -n 's/^changed=//p' "${NETOPT_DATA}/sig.state" 2>/dev/null)
  case "${_sig_s:-}" in
    ok) echo "通过" ;;
    changed) echo "发现 ${_sig_c:-?} 处改动" ;;
    *) echo "待校验" ;;
  esac
}

# sig_changed_files：列出被改文件（verify 命令展示用）
sig_changed_files() {
  sed -n 's/^files=//p' "${NETOPT_DATA}/sig.state" 2>/dev/null
}
