#!/usr/bin/env bash
####################################
# desc: 上传目录备份（自动扫描 www 下所有项目，不写死项目名）。逻辑与 lnmp 版一致，
#       本版自包含，适用于 Docker Desktop / Git Bash 环境。
# usage: ./upload-backup.sh backup | list [项目名过滤] | restore <归档> [--force] [目标目录]
#        Windows: win.bat backup-upload / win.bat restore-upload <归档> [--force]
# Copyright (C) 2025-2026 xqkeji.cn
# SPDX-License-Identifier: AGPL-3.0-or-later
####################################
# 扫描规则：从站点根（默认 <仓库根>/www，可用 UPLOAD_BACKUP_WWW_DIR 覆盖）下找出
#   所有名为 upload / asset（可用 UPLOAD_BACKUP_DIRS 覆盖，空格分隔）的目录，
#   排除 vendor / node_modules / .git / .upgrade-backup。典型结构 www/<项目>/www/upload。
# 备份落点：backup/<年-月>/<时间戳>-upload-<项目>_<目录>.tar.gz，归档内保留相对站点根的路径。
# 恢复语义：默认解到 backup/.upload-restore/ 预览，加 --force 才覆盖站点根（或目标目录）。
# 与异地备份：backup-push 会连同本脚本产出的归档一并推送；远端取回后仍用本脚本恢复。
set -euo pipefail

BASE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BACKUP_DIR="$BASE_DIR/backup"
WWW_DIR="${UPLOAD_BACKUP_WWW_DIR:-$BASE_DIR/www}"
UPLOAD_DIRS="${UPLOAD_BACKUP_DIRS:-upload asset}"

info() { printf '\033[32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[警告]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[31m[错误]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
用法：./upload-backup.sh backup
      ./upload-backup.sh list [项目名过滤]
      ./upload-backup.sh restore <归档文件> [--force] [目标目录]

  backup                     扫描并打包所有项目的上传目录
  list                       列出本地上传目录归档（可按项目名过滤）
  restore <file> [--force]   恢复；默认仅解到临时目录预览，--force 才覆盖

站点根：$WWW_DIR（环境变量 UPLOAD_BACKUP_WWW_DIR 可覆盖）
扫描目录名：$UPLOAD_DIRS（环境变量 UPLOAD_BACKUP_DIRS 可覆盖，空格分隔）
Windows 请用：win.bat backup-upload / win.bat restore-upload <归档> [--force]
EOF
    exit 1
}

find_upload_dirs() {
    local root="$1"; shift
    local -a expr=()
    local first=1 d
    for d in "$@"; do
        if [ "$first" -eq 1 ]; then expr+=(-name "$d"); first=0
        else expr+=(-o -name "$d"); fi
    done
    [ "$first" -eq 0 ] || return 0
    find "$root" -type d \( "${expr[@]}" \) \
      -not -path '*/vendor/*' -not -path '*/node_modules/*' \
      -not -path '*/.git/*' -not -path '*/.upgrade-backup/*' \
      -print0 2>/dev/null
}

slug_of() {
    local rel="$1" proj
    case "$rel" in
        */www/*) proj="${rel%%/www/*}" ;;
        *)       proj="$(dirname "$rel")" ;;
    esac
    if [ "$proj" = "." ] || [ "$proj" = "/" ]; then proj=root; fi
    proj="${proj//\//_}"
    printf '%s_%s' "$proj" "$(basename "$rel")"
}

do_backup() {
    [ -d "$WWW_DIR" ] || die "找不到站点根目录：$WWW_DIR（可用 UPLOAD_BACKUP_WWW_DIR 指定）"

    local -a names=() dirs=()
    read -ra names <<< "$UPLOAD_DIRS"
    [ "${#names[@]}" -gt 0 ] || die "UPLOAD_BACKUP_DIRS 为空，没有可扫描的目录名"
    mapfile -d '' -t dirs < <(find_upload_dirs "$WWW_DIR" "${names[@]}")
    if [ "${#dirs[@]}" -eq 0 ]; then
        warn "未在 $WWW_DIR 下找到目录：${names[*]}（无需备份）"
        return 0
    fi

    local dest="$BACKUP_DIR/$(date +%Y-%m)" ts failed=0 n=0
    mkdir -p "$dest"
    ts="$(date +%Y-%m-%d-%H%M%S)"
    local errlog="$dest/.upload-tar-$$.err"

    local d rel slug f firstline
    for d in "${dirs[@]}"; do
        rel="${d#"$WWW_DIR"/}"
        if [ -z "$(find "$d" -mindepth 1 -print -quit 2>/dev/null)" ]; then
            warn "跳过空目录：$rel"
            continue
        fi
        slug="$(slug_of "$rel")"
        f="$dest/${ts}-upload-${slug}.tar.gz"
        info "打包 $rel -> $(basename "$f")"
        if ! tar -czf "$f" -C "$WWW_DIR" "$rel" 2>"$errlog"; then
            firstline="$(head -1 "$errlog" 2>/dev/null || true)"
            if [ -s "$f" ]; then
                warn "打包 $rel 时部分文件变化或读取失败（归档已保留）：${firstline:-详见 tar 输出}"
            else
                rm -f "$f"
                warn "打包 $rel 失败，已跳过：${firstline:-详见 tar 输出}"
                failed=$((failed + 1))
                continue
            fi
        fi
        [ -s "$f" ] || { rm -f "$f"; warn "归档为空：$rel"; failed=$((failed + 1)); continue; }
        n=$((n + 1))
        info "  完成：$f（$(du -h "$f" | cut -f1)）"
    done

    rm -f "$errlog"
    info "上传目录备份完成：成功 $n 个归档，失败 $failed 个；落点 $dest"
    [ "$failed" -eq 0 ] || warn "有 $failed 个目录打包失败，详见上方输出"
}

do_list() {
    local filter="${1:-}" f
    info "本地上传目录归档（$BACKUP_DIR）："
    local found=0
    while IFS= read -r f; do
        [ -n "$filter" ] && [[ $f != *"$filter"* ]] && continue
        printf '%s\n' "$f"
        found=$((found + 1))
    done < <(find "$BACKUP_DIR" -maxdepth 2 -type f -name '*-upload-*.tar.gz' -print 2>/dev/null | sort)
    [ "$found" -gt 0 ] || info "（暂无归档）"
}

do_restore() {
    local file="${1:-}"
    [ -n "$file" ] || usage
    [ -s "$file" ] || die "找不到归档（或为空）：$file"
    shift || true

    local force=0 target=""
    while [ $# -gt 0 ]; do
        case "$1" in
            --force) force=1 ;;
            *)       target="$1" ;;
        esac
        shift
    done

    # 安全：拒绝归档内的绝对路径与 .. 穿越
    local bad
    bad="$(tar -tzf "$file" 2>/dev/null | grep -E '(^/|(^|/)\.\.(/|$))' | head -1 || true)"
    [ -z "$bad" ] || die "归档包含不安全路径（$bad），拒绝恢复"

    local out cnt
    if [ "$force" -eq 1 ]; then
        out="${target:-$WWW_DIR}"
        mkdir -p "$out"
    else
        out="$BACKUP_DIR/.upload-restore/$(basename "$file" .tar.gz)"
        mkdir -p "$out"
    fi

    info "解包 -> $out"
    tar -xzf "$file" -C "$out" || die "解包失败（归档保留：$file）"
    cnt="$(find "$out" -mindepth 1 -print 2>/dev/null | wc -l)"
    info "解包完成：$out（$cnt 个条目）"

    if [ "$force" -eq 1 ]; then
        info "已覆盖到目标目录；归档中不存在的现有文件不会被删除。"
    else
        info "仅预览，未改动站点目录。确认无误后执行："
        info "  ./upload-backup.sh restore $file --force"
        info "如需恢复到别处：./upload-backup.sh restore $file --force <目标目录>"
    fi
}

case "${1:-}" in
    backup)  do_backup ;;
    list)    do_list "${2:-}" ;;
    restore) do_restore "${2:-}" "${@:3}" ;;
    "")      usage ;;
    *)       die "未知命令：$1（可用：backup / list / restore）" ;;
esac
