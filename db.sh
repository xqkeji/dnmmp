#!/usr/bin/env bash
####################################
# desc: 数据库备份与导入（MySQL 可选 + MongoDB）。备份为压缩单文件，目录按
#       年-月（backup/YYYY-MM/），文件名按日期时间；导入直接指定一个备份文件。
# usage: ./db.sh backup | ./db.sh import <file>
# Copyright (C) 2025-2026 xqkeji.cn
# SPDX-License-Identifier: AGPL-3.0-or-later
####################################
# 压缩与解压都在容器内完成（mysqldump | gzip / mongodump --archive --gzip，
# 两个官方镜像都自带这些工具），宿主机不需要 gzip，Linux/macOS 与 win.bat 行为一致。
# MySQL 备份含全部库（--all-databases，带存储过程/触发器/事件）；MongoDB 备份为
# 整实例 archive。导入是整库还原：MongoDB 带 --drop（先删备份中涉及的同名集合），
# MySQL 的 dump 自带 DROP TABLE IF EXISTS，都会覆盖同名数据，导入前请确认文件。
#
# 文件名即类型：*-mysql.sql.gz / *-mongo.archive.gz（也认无压缩的 .sql / .archive，
# 以及不含 mysql/mongo 字样但扩展名明确的文件）。Windows 请用 win.bat backup / import。
set -euo pipefail

BASE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
BACKUP_DIR="$BASE_DIR/backup"

info() { printf '\033[32m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[31m[错误]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
用法：./db.sh backup              备份所有已安装的数据库（MySQL 未装自动跳过）
      ./db.sh import <file>       导入一个备份文件（按文件名识别 mysql / mongo）

备份落点：$BACKUP_DIR/<年-月>/<年-月-日-时分秒>-<mysql|mongo>.<sql.gz|archive.gz>
Windows 请用：win.bat backup / win.bat import <file>
EOF
    exit 1
}

command -v docker >/dev/null 2>&1 || die "未找到 docker 命令，请先运行 install.sh"
docker info >/dev/null 2>&1 || die "Docker 未运行，请先启动 Docker 后再执行本脚本"

# 容器存在且在运行才返回 0；存在但停了直接报错（备份/导入都需要活着的数据库），
# 不存在返回 1 由调用方决定跳过还是报错（MySQL 是可选组件）。
require_running() {
    local c=$1
    docker container inspect "$c" >/dev/null 2>&1 || return 1
    [ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" = "true" ] \
        || die "$c 容器未在运行，请先执行 ./start.sh（Windows：win.bat start）"
}

backup_mysql() {
    local f="$BACKUP_DIR/$(date +%Y-%m)/$(date +%Y-%m-%d-%H%M%S)-mysql.sql.gz"
    mkdir -p "$(dirname "$f")"
    info "备份 MySQL（全部库）-> $f"
    # pipefail 在容器内兜住 mysqldump 失败（否则 gzip 成功会掩盖上游错误）
    if ! docker exec mysql bash -c 'set -o pipefail; mysqldump -uroot -p"$MYSQL_ROOT_PASSWORD" --all-databases --single-transaction --routines --triggers --events | gzip' > "$f"; then
        rm -f "$f"
        die "MySQL 备份失败（详见上方输出），可用 docker logs mysql 排查"
    fi
    [ -s "$f" ] || { rm -f "$f"; die "MySQL 备份产出为空，已删除半成品"; }
    info "MySQL 备份完成：$f（$(du -h "$f" | cut -f1)）"
}

backup_mongo() {
    local f="$BACKUP_DIR/$(date +%Y-%m)/$(date +%Y-%m-%d-%H%M%S)-mongo.archive.gz"
    mkdir -p "$(dirname "$f")"
    info "备份 MongoDB（整实例 archive）-> $f"
    if ! docker exec mongo bash -c 'set -o pipefail; mongodump --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --archive --gzip' > "$f"; then
        rm -f "$f"
        die "MongoDB 备份失败（详见上方输出），可用 docker logs mongo 排查"
    fi
    [ -s "$f" ] || { rm -f "$f"; die "MongoDB 备份产出为空，已删除半成品"; }
    info "MongoDB 备份完成：$f（$(du -h "$f" | cut -f1)）"
}

do_backup() {
    local found=0
    if require_running mysql; then
        found=1
        backup_mysql
    else
        info "跳过 MySQL（容器不存在；未安装属正常）"
    fi
    if require_running mongo; then
        found=1
        backup_mongo
    else
        info "跳过 MongoDB（容器不存在）"
    fi
    [ "$found" = 1 ] || die "未找到任何数据库容器，请先运行 install.sh"
    info "备份目录：$BACKUP_DIR（导入：./db.sh import <文件>）"
}

do_import() {
    local file=${1:-}
    [ -n "$file" ] || usage
    [ -s "$file" ] || die "找不到备份文件（或为空）：$file"

    local bn db gz=
    bn=$(basename "$file")
    case "$bn" in
        *mysql*)             db=mysql ;;
        *mongo*)             db=mongo ;;
        *.sql | *.sql.gz)    db=mysql ;;
        *.archive | *.archive.gz) db=mongo ;;
        *) die "无法识别备份类型：$bn（文件名需含 mysql/mongo，或以 .sql/.sql.gz/.archive/.archive.gz 结尾）" ;;
    esac
    case "$bn" in *.gz) gz=1 ;; esac

    if [ "$db" = mysql ]; then
        require_running mysql || die "mysql 容器不存在（本环境未安装 MySQL），无法导入 MySQL 备份"
        info "导入 MySQL <- $file（dump 自带 DROP TABLE，同名表会被覆盖）"
        if [ -n "$gz" ]; then
            docker exec -i mysql bash -c 'set -o pipefail; gunzip -c | mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' < "$file" \
                || die "MySQL 导入失败（详见上方输出），可用 docker logs mysql 排查"
        else
            docker exec -i mysql bash -c 'exec mysql -uroot -p"$MYSQL_ROOT_PASSWORD"' < "$file" \
                || die "MySQL 导入失败（详见上方输出），可用 docker logs mysql 排查"
        fi
    else
        require_running mongo || die "mongo 容器不存在，请先运行 install.sh"
        info "导入 MongoDB <- $file（--drop：先删备份中涉及的同名集合）"
        if [ -n "$gz" ]; then
            docker exec -i mongo bash -c 'mongorestore --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --archive --gzip --drop' < "$file" \
                || die "MongoDB 导入失败（详见上方输出），可用 docker logs mongo 排查"
        else
            docker exec -i mongo bash -c 'mongorestore --username "$MONGO_INITDB_ROOT_USERNAME" --password "$MONGO_INITDB_ROOT_PASSWORD" --authenticationDatabase admin --archive --drop' < "$file" \
                || die "MongoDB 导入失败（详见上方输出），可用 docker logs mongo 排查"
        fi
    fi
    info "导入完成：$file"
}

case "${1:-}" in
    backup) do_backup ;;
    import) do_import "${2:-}" ;;
    *) usage ;;
esac