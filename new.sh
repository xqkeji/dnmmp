#!/usr/bin/env bash
####################################
# desc: 在宿主机一条命令创建 xqkeji 项目：php 容器里 composer create-project
#       （mongo 参数自动喂给安装钩子）+ 调用 bin/add-site.sh 登记站点。
# usage: ./new.sh <name> [project-dir]
# author: xqkeji.cn
# Copyright (C) 2025-2026 xqkeji.cn
# SPDX-License-Identifier: AGPL-3.0-or-later
####################################
# 原来建项目要三步：宿主机进容器（docker exec -it xqkeji /bin/bash）、容器里
# composer create-project、再回宿主机跑 bin/add-site.sh——最后一步必须回宿主机，
# 因为容器只挂载了 www/，看不到环境根目录里的登记脚本（骨架的 postCreate 找不到
# 它，只打印一行提示）。本脚本把三步合成一步，全程在宿主机执行。
#
# 建在项目目录里的是 www/<name>/www/index.php，默认站点的 root 就是 /home/www/default，
# 所以不要传 www/default/<name> 这种项目目录（add-site.sh 会警告，这里同样警告）。
#
# mongo 参数从容器现场取，不写死：地址取 mongo 容器的网络地址（install.sh 固定
# 172.0.0.100），账号密码取它的 MONGO_INITDB_ROOT_* 环境变量。骨架的安装钩子
# app/composer/Install.php 问五个问题（主机/端口/库名/用户/密码），每个都是
# readline() + 默认值，而 readline() 在无终端的 stdin 上返回 false（实测 bool(false)），
# 于是全部落到默认值——主机默认 localhost 在容器里连不上 mongo，那个 while(true)
# 重试循环就转不出来。所以端口/库名/账号必须显式喂，且喂之前先按框架自己的方式
# （Manager + listCollections）实测一次连通性，不通直接报错，不放进重试循环。
#
# 可选环境变量：
#   NEW_PACKAGE 骨架包名与版本约束，默认 xqkeji/fast-admin（预发布版自己写全：
#               xqkeji/fast-admin:1.2.0-beta1；换成其它包时提问数量对不上就回容器里手工跑）
#   NEW_DB      数据库名，默认 <name>_db（钩子把答案原样写进 config/container.php，
#               不加后缀——它自己的默认值就是 目录名_db，保持一致）
#   MONGO_HOST 覆盖 mongo 地址，如 192.168.1.20:27017（端口跟着它走，覆盖 MONGO_PORT）
#   NEW_DRY_RUN=1 只打印将要执行的命令，不创建任何东西
#   ADD_SITE_BACKEND=fpm|rr、ADD_SITE_DOMAIN 透传给 add-site.sh，语义与它一致；
#               后端这题 new.sh 会先问（rr 要多跑一次容器内装依赖），问过就不再重复
#
# rr 后端一站一容器，且要求项目根有 psr-worker.php / .rr.yaml / vendor/；骨架自带前两个，
# 依赖必须在容器里装（宿主机平台不同），所以 rr 时先装依赖再登记，否则 add-site.sh 拦下。
#
# Windows 请用 win.bat new <name>。
set -euo pipefail

BASE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
PHP_CONTAINER=${PHP_CONTAINER:-xqkeji}
MONGO_CONTAINER=${MONGO_CONTAINER:-mongo}
MONGO_PORT=${MONGO_PORT:-27017}
PACKAGE=${NEW_PACKAGE:-xqkeji/fast-admin}
DRY_RUN=${NEW_DRY_RUN:-}
BACKEND=${ADD_SITE_BACKEND:-fpm}

info() { printf '\033[32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[警告]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[31m[错误]\033[0m %s\n' "$*" >&2; exit 1; }

# 交互选后端，文案与 bin/add-site.sh 那一问完全一致。做成函数是因为提问要放到
# 建项目之前：rr 分支后面还多一次容器内 composer install，问晚了就来不及了。
pick_backend() {
    if [ -z "${ADD_SITE_BACKEND:-}" ]; then
        if [ -t 0 ]; then
            read -r -p "PHP 后端 [fpm/rr]（回车用 fpm；rr 要求项目根有 psr-worker.php 与 .rr.yaml，一站一容器）: " BACKEND || true
            BACKEND=${BACKEND:-fpm}
        else
            info "非交互环境，使用默认后端 fpm"
        fi
    fi
    BACKEND=$(printf '%s' "$BACKEND" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
    case "$BACKEND" in
        fpm | rr) ;;
        *) die "PHP 后端只能是 fpm 或 rr（交互输入或 ADD_SITE_BACKEND），当前是：$BACKEND" ;;
    esac
}

usage() {
    cat <<EOF
用法：./new.sh <name> [project-dir]
      在 php 容器里创建 xqkeji 项目，建完自动登记站点
      两问都是交互选择：PHP 后端回车用 fpm（ADD_SITE_BACKEND 可显式指定），
      域名回车用 <name>.xqkeji.dev
      project-dir 默认 $BASE_DIR/www/<name>，必须放在 www/ 下（容器只挂载了 www）
      例：./new.sh app1
          ./new.sh app1 "$BASE_DIR/www/app1"
          ADD_SITE_BACKEND=rr ./new.sh app1        # 用本站点独立的 RoadRunner 容器
          NEW_DB=crm_new1_db ./new.sh crm_new      # 库名默认 <站点名>_db
      可选：NEW_PACKAGE 骨架包名 / MONGO_HOST 覆盖 mongo 地址 / NEW_DRY_RUN=1 只看命令
EOF
    exit 1
}

[ $# -ge 1 ] || usage
NAME=$1
[[ $NAME =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || die "站点名只能包含字母、数字和连字符，且以字母或数字开头：$NAME"

PROJ_ARG=${2:-$BASE_DIR/www/$NAME}
[ -d "$BASE_DIR/www" ] || die "缺少 $BASE_DIR/www，请先运行 ./install.sh 部署环境"
mkdir -p "$PROJ_ARG"
PROJ=$(cd -- "$PROJ_ARG" && pwd)
case "$PROJ" in
    "$BASE_DIR/www/"*) REL=${PROJ#"$BASE_DIR/www/"} ;;
    *) die "项目必须放在 $BASE_DIR/www 下，nginx/php 容器只挂载了 www：$PROJ" ;;
esac
CONTAINER_DIR="/home/www/$REL"
DB_NAME=${NEW_DB:-${NAME}_db}
# 骨架把目录名当默认站点名校验，规则与 add-site.sh 的域名标签一致；
# 不匹配时它只是不自动登记，这里仍会显式调用 add-site.sh，所以只提示不拦。
case "$REL" in
    */*) warn "项目建在子目录 $REL 里：骨架的安装钩子按目录名推导站点名，请用第一个参数做站点名" ;;
esac
case "$REL" in
    default | default/*) warn "项目放在 www/default 下面（$REL）：默认站点（server_name _）的 root 就是它，同一份代码还能从 https://127.0.0.1/${REL#default/}/ 访问到；约定是放在 $BASE_DIR/www/$NAME" ;;
esac

if [ -n "$(ls -A "$PROJ" 2>/dev/null)" ]; then
    die "$PROJ 不是空目录：composer create-project 只接受空目录（含隐藏文件），已登记过的站点用 ./bin/add-site.sh $NAME"
fi

command -v docker >/dev/null 2>&1 || die "未找到 docker 命令：Linux/macOS 先装 Docker，Windows 请用 win.bat new"
docker info >/dev/null 2>&1 || die "Docker 未运行，请先启动 Docker 再创建项目"
[ "$(docker inspect -f '{{.State.Running}}' "$PHP_CONTAINER" 2>/dev/null)" = "true" ] || \
    die "容器 $PHP_CONTAINER 没有在运行：先执行 ./start.sh 或 ./install.sh"

pick_backend

# 容器里的 composer 缓存不在 install.sh 的挂载清单里（只挂 www/code/etc/log），所以每次都重新下载包；
# 有意不加缓存目录，多一个数据卷的收益不值得那份复杂度。
info "在容器里创建项目：$PACKAGE -> $PHP_CONTAINER:$CONTAINER_DIR"

MONGO_IP=
MONGO_ADDR=
MONGO_USER=
MONGO_PASS=
mongo_answers() {
    # 账号密码取 mongo 容器的环境变量：docker inspect 的 Config.Cmd 里那串
    # root:xxxxxx 是 mongosh 自己的连接地址，不是凭据，别当密码用
    MONGO_USER=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$MONGO_CONTAINER" 2>/dev/null | sed -n 's|^MONGO_INITDB_ROOT_USERNAME=||p' | head -1 || true)
    MONGO_PASS=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$MONGO_CONTAINER" 2>/dev/null | sed -n 's|^MONGO_INITDB_ROOT_PASSWORD=||p' | head -1 || true)

    if [ -n "${MONGO_HOST:-}" ]; then
        case "$MONGO_HOST" in
            *:*) MONGO_IP=${MONGO_HOST%:*} MONGO_PORT=${MONGO_HOST##*:} ;;
            *) MONGO_IP=$MONGO_HOST ;;
        esac
        MONGO_ADDR="$MONGO_IP:$MONGO_PORT"
        info "mongo 地址用 MONGO_HOST 指定的 $MONGO_ADDR"
        return 0
    fi
    MONGO_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$MONGO_CONTAINER" 2>/dev/null || true)
    if [ -z "$MONGO_IP" ]; then
        warn "取不到 $MONGO_CONTAINER 容器的地址（没部署 mongo 容器？）：按 localhost 试，mongo 在宿主机或别的机器上用 MONGO_HOST=<地址> 指定"
        MONGO_IP=localhost
    fi
    MONGO_ADDR="$MONGO_IP:$MONGO_PORT"
    if [ -z "$MONGO_USER" ] && [ -z "$MONGO_PASS" ]; then
        info "取不到 $MONGO_CONTAINER 的 MONGO_INITDB_ROOT_* 环境变量：这两问留空，用安装钩子的默认值 root / xqkeji.cn"
    fi
}

# 预检必须在 create-project 之前：钩子的重试循环是无上限 while(true)，
# 喂进去的地址连不上就永远出不来（--no-interaction 也绕不开，那五个是裸 readline()）。
# 主机用 MONGO_IP、端口用 MONGO_PORT（钩子是两问分开的，答1 里带端口会拼成非法 URI）；
# php 自己跑挂了（非零退出）只警告，不因探测脚本的问题挡住建项目。
mongo_probe() {
    local out
    if ! out=$(docker exec "$PHP_CONTAINER" php -d display_errors=0 -r '
$a = array_slice($argv, 1);   // -r 时 $argv[0] 是 "Standard input code"，真参数从 1 开始
try {
    $m = new MongoDB\Driver\Manager("mongodb://{$a[1]}:{$a[2]}@{$a[0]}:'"$MONGO_PORT"'", ["serverSelectionTryOnce" => false, "serverSelectionTimeoutMS" => 800, "connectTimeoutMS" => 800]);
    $m->executeCommand("admin", new MongoDB\Driver\Command(["listCollections" => 1]));
    echo "PROBE_OK\n";
} catch (Throwable $e) {
    echo "PROBE_FAIL " . get_class($e) . ": " . $e->getMessage() . "\n";
}' "$MONGO_IP" "${MONGO_USER:-root}" "${MONGO_PASS:-xqkeji.cn}" 2>&1); then
        warn "mongo 预检没能执行（容器里的 php 或 mongodb 扩展有问题？），继续创建项目：$(printf '%s' "$out" | head -2)"
        return 0
    fi
    case "$out" in
        PROBE_OK*) return 0 ;;
        *)
            printf '%s\n' "$out" | sed 's/^/[mongo] /' >&2
            die "容器里连不上 mongo（$MONGO_ADDR，用户 ${MONGO_USER:-root}）：骨架的安装钩子会卡在重试循环里出不来，所以这里先拦住。请确认 mongo 容器在跑（./start.sh、docker logs $MONGO_CONTAINER），mongo 不在本环境就用 MONGO_HOST=<地址:端口> 重跑"
            ;;
    esac
}

# 五个答案对应 Install.php 的提问顺序：主机 / 端口 / 库名 / 用户 / 密码
# 主机必须是纯地址：钩子拼的是 mongodb://user:pass@{答1}:{答2}，答1 里带端口会报
# "Port string is not a valid integer"（实测）
create_project() {
    printf '%s\n' "$MONGO_IP" "$MONGO_PORT" "$DB_NAME" "$MONGO_USER" "$MONGO_PASS" |
        docker exec -i "$PHP_CONTAINER" composer create-project "$PACKAGE" "$CONTAINER_DIR"
}

install_deps_rr() {
    info "rr 后端：在容器里安装项目依赖"
    docker exec "$PHP_CONTAINER" composer install -d "$CONTAINER_DIR" --no-interaction
}

# 校验交给宿主机文件（root 属主的产物在容器里 ls 也一样），别用容器内路径判断
verify_project() {
    [ -f "$PROJ/www/index.php" ] || die "找不到站点入口 $PROJ/www/index.php：进容器看产物 docker exec $PHP_CONTAINER ls -l $CONTAINER_DIR"
    # config/container.php 里 db 段是纯值（hostname/hostport/database/username/password），
    # 钩子把答案原样写进去；核对这两项只为确认提问顺序没变，没变就不出声
    local f="$PROJ/config/container.php"
    if [ ! -f "$f" ]; then
        warn "找不到 config/container.php，无法核对 mongo 配置"
        return 0
    fi
    if ! grep -q "$MONGO_IP" "$f"; then
        warn "config/container.php 里没有 $MONGO_IP：mongo 地址可能没喂进去，请核对项目里 app/composer/Install.php 的提问顺序"
    fi
    if ! grep -q "$DB_NAME" "$f"; then
        warn "config/container.php 的 database 不是 $DB_NAME：库名参数可能没喂进去，手工核对 $f"
    fi
}

if [ -n "$DRY_RUN" ]; then
    mongo_answers
    cat <<EOF
# NEW_DRY_RUN：只打印将要执行的命令，不创建任何东西
docker exec -i $PHP_CONTAINER composer create-project $PACKAGE $CONTAINER_DIR
# 依次喂给安装钩子的五个答案：
#   $MONGO_IP
#   $MONGO_PORT
#   $DB_NAME
#   ${MONGO_USER:-<mongo 容器 env 里的用户名>}
#   ${MONGO_PASS:-<mongo 容器 env 里的密码>}
EOF
    [ "$BACKEND" = rr ] && echo "docker exec $PHP_CONTAINER composer install -d $CONTAINER_DIR --no-interaction"
    echo "ADD_SITE_BACKEND=$BACKEND $BASE_DIR/bin/add-site.sh $NAME $PROJ"
    exit 0
fi

mongo_answers
mongo_probe
create_project
verify_project
if [ "$BACKEND" = rr ]; then
    install_deps_rr
fi

info "登记站点"
# 显式把选定的后端交下去，否则 add-site.sh 会再问一遍
ADD_SITE_BACKEND="$BACKEND" "$BASE_DIR/bin/add-site.sh" "$NAME" "$PROJ"

cat <<EOF

项目目录：$PROJ（容器内 $CONTAINER_DIR）
数据库：$MONGO_ADDR，库名 $DB_NAME（钩子把答案原样写进 config/container.php）
进容器：docker exec -it $PHP_CONTAINER /bin/bash ；依赖日志：docker logs $PHP_CONTAINER
EOF
