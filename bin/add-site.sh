#!/usr/bin/env bash
####################################
# desc: 为已有项目登记一个站点：nginx 虚拟主机 + 重载 nginx。域名交互选择：
#       默认 <name>.xqkeji.dev（mkcert 本地证书 + hosts 解析）；其它域名走
#       nginx ACME 模块自动签发/续期 Let's Encrypt 证书（不写 hosts）
# usage: ./bin/add-site.sh <name> [project-dir]
# author: xqkeji.cn
# Copyright (C) 2025-2026 xqkeji.cn
# SPDX-License-Identifier: AGPL-3.0-or-later
####################################
# <name> 默认成为 <name>.xqkeji.dev。project-dir 默认是 www/<name>，
# 项目必须放在 www/ 下：nginx 与 php 容器只挂载了 www（容器内 /home/www），
# 放在别处容器里看不到，配置写了也是 404。
#
# 域名交互：回车用默认本地域名（mkcert 证书 + hosts，原行为不变）；输入其它
# 域名（如 crm.example.com）则用 ACME 模块自动签发公网证书。前提：该域名 DNS
# 已解析到本机公网 IP、80 端口公网可达、nginx 镜像带 ACME 模块（官方非 slim
# 镜像 1.29.4 / 1.28.1 起自带）、容器按新版 install.sh/win.bat 部署过（有 ACME
# 挂载）。非交互环境（钩子/管道）不提问直接用默认；ADD_SITE_DOMAIN 可显式指定。
#
# 幂等：conf.d/<name>.conf 已存在就不覆盖（可能已被手工改过），
# 域名已被别的虚拟主机占用就不再抢，hosts 里已解析该域名就不再追加。
# 全程不碰 default.conf，默认站点照常。
#
# PHP 后端可选（ADD_SITE_BACKEND，默认 fpm，不传就完全是原来的行为）：
#   fpm —— nginx fastcgi_pass 172.0.0.10:9000，共用 xqkeji 容器里的 php-fpm。
#   rr  —— nginx proxy_pass 到本站点自己的 rr-<name> 容器（RoadRunner 常驻 worker）。
#          一个 rr 进程只能服务一个站点：http 插件在 RR 里只注册一个实例，
#          Init 只读 `http` 一个配置段，`http.<名字>:` 这种具名写法根本不会被解析，
#          而 psr-worker.php 用进程级 const APP_ROOT 定位项目、每个项目还有各自
#          的 vendor/ 与 App 单例，隔离粒度天然是进程而不是请求。
#          所以 rr 是一站一容器：本脚本负责按需创建 rr-<name>，install.sh 不管它。
#          配置 .rr.yaml 属于项目本身（随 composer create-project 落到站点根），
#          容器把站点根挂到 /var/www/html，正好是镜像 CMD 里写的 rr serve 路径。
#
# 在宿主机上跑，不是在容器里跑：hosts 是宿主机的文件，重载要 docker exec。
# Windows + Docker Desktop 请用 win.bat site <name>。
# fast-admin 的 post-create 钩子找到本脚本就会自动调用它。
set -euo pipefail

# 本脚本在 bin/ 里，环境根目录是它的上一级（与 ssl.sh 的 BASE_DIR 含义一致）
BASE_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
DOMAIN_SUFFIX=xqkeji.dev
CONF_DIR="$BASE_DIR/etc/nginx/conf.d"
# ACME 三件套的另外两件：main 级 load_module 片段 + http 级 issuer 配置
# （conf.d 在 http 内被 include，issuer 放这里合法）。只在首个公网域名站点时生成。
MODULES_DIR="$BASE_DIR/etc/nginx/modules-enabled"
MODULE_CONF="$MODULES_DIR/acme.conf"
ISSUER_CONF="$CONF_DIR/acme-issuer.conf"
# 本次运行新生成的文件；nginx -t 失败时全部删掉，不留半成品
CREATED_FILES=()
# 与 install.sh 的 IP_PHP 一致；nginx 容器通过它连 php-fpm
FASTCGI_PASS=172.0.0.10:9000
# PHP 后端：fpm（默认，原行为）/ rr（本站点一个 RoadRunner 容器）。
# 环境变量取值在这里，交互提问放在站点名与项目目录校验之后。
BACKEND=${ADD_SITE_BACKEND:-fpm}
# rr 容器：镜像名/端口/起始分配 IP。172.0.0.10 是 xqkeji(php-fpm)、2 是 nginx、
# 100 是 mongo、200 是 mysql，站点级 rr 从 11 往后找第一个没被占用的地址。
RR_IMAGE=${RR_IMAGE:-xqkeji/rr-xqkeji}
RR_PORT=8080
RR_IP_FROM=11
# 本次运行新建的 rr 容器名；nginx -t 失败时连同配置一起删掉，不留半套
RR_CONTAINER=
# 便于测试/非标准系统覆盖
HOSTS_FILE=${HOSTS_FILE:-/etc/hosts}

info() { printf '\033[32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[警告]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[31m[错误]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<EOF
用法：./bin/add-site.sh <name> [project-dir]
      域名交互选择：默认 <name>.${DOMAIN_SUFFIX}（本地证书 + hosts），
      其它域名用 ACME 模块自动签发 Let's Encrypt 证书（需公网 DNS 与 80 端口）
      PHP 后端交互选择（回车用 fpm，即 nginx 反代 xqkeji 容器的 php-fpm）；
      非交互环境不提问，用环境变量 ADD_SITE_BACKEND=rr 显式选 RoadRunner 容器
      例：./bin/add-site.sh crm
          ./bin/add-site.sh crm "$BASE_DIR/www/crm"
          ADD_SITE_BACKEND=rr ./bin/add-site.sh crm
EOF
    exit 1
}

[ $# -ge 1 ] || usage
NAME=$1
[[ $NAME =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || die "站点名只能包含字母、数字和连字符，且以字母或数字开头：$NAME"

PROJ_ARG=${2:-$BASE_DIR/www/$NAME}
[ -d "$PROJ_ARG" ] || die "找不到项目目录：$PROJ_ARG（请先把项目创建好，或用第二个参数指定）"
PROJ=$(cd -- "$PROJ_ARG" && pwd)
DOCROOT="$PROJ/www"
[ -d "$DOCROOT" ] || die "找不到站点入口目录：$DOCROOT"

# 换算成容器内路径。宿主机 www/ 就是容器内 /home/www/，所以只能取相对部分。
case "$PROJ" in
    "$BASE_DIR/www/"*) REL=${PROJ#"$BASE_DIR/www/"} ;;
    *) die "项目必须放在 $BASE_DIR/www 下，nginx/php 容器只挂载了 www：$PROJ" ;;
esac
CONTAINER_ROOT="/home/www/$REL/www"

# 站点约定放在 www/<name>，不要塞进 www/default 里：默认站点的 root 就是 /home/www/default，
# 项目放在它下面等于同一份代码又多一条任何人都能走到的入口（https://127.0.0.1/<子路径>/...）。
case "$REL" in
    default/*) warn "项目放在 www/default 下面（$REL）：默认站点（server_name _）的 root 就是它，同一份代码还能从 https://127.0.0.1/${REL#default/}/ 访问到；约定是放在 $BASE_DIR/www/$NAME" ;;
esac

# ---- PHP 后端选择 ----
# 与域名那一问同形的三段式：ADD_SITE_BACKEND 显式指定优先，有终端才提问，
# 非交互（钩子/管道）不提问直接用默认 fpm。
if [ -z "${ADD_SITE_BACKEND:-}" ]; then
    if [ -t 0 ]; then
        # read 在 EOF 时返回非零且把变量置空，所以失败也要走后面的默认值
        read -r -p "PHP 后端 [fpm/rr]（回车用 fpm；rr 要求项目根有 psr-worker.php 与 .rr.yaml，一站一容器）: " BACKEND || true
        BACKEND=${BACKEND:-fpm}
    else
        info "非交互环境，使用默认后端 fpm"
    fi
fi
# 空格与大小写照域名那一问的收法，"RR " 不该当成非法输入
BACKEND=$(printf '%s' "$BACKEND" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
case "$BACKEND" in
    fpm | rr) ;;
    *) die "PHP 后端只能是 fpm 或 rr（交互输入或 ADD_SITE_BACKEND），当前是：$BACKEND" ;;
esac

# ---- rr 后端：项目自检 + 站点容器 ----
# rr 与 fpm 的差别只有 nginx 的 php location 指向哪里，站点目录、证书、hosts 逻辑全部共用。
NET_NAME=xqkeji-net
if [ "$BACKEND" = rr ]; then
    [ -f "$PROJ/psr-worker.php" ] || die "rr 后端要求项目根有 psr-worker.php（RoadRunner 的 worker 桥接），$PROJ 里没有"
    [ -f "$PROJ/.rr.yaml" ] || die "rr 后端要求项目根有 .rr.yaml：容器按镜像 CMD 读 /var/www/html/.rr.yaml，$PROJ 里没有"
    # vendor/ 是 composer 产物，宿主机平台与容器不同，必须在容器里装（fast-admin 的 require 里有 roadrunner/http）
    [ -f "$PROJ/vendor/autoload.php" ] || die "项目依赖没装，先执行：docker exec xqkeji composer install -d /home/www/$REL"
fi

# rr 镜像不在 install.sh 的拉取清单里：rr 是可选后端，没站点就不该占几百 MB
pull_rr_image() {
    docker image inspect "$RR_IMAGE" >/dev/null 2>&1 && return 0
    info "拉取镜像 $RR_IMAGE"
    if ! docker pull "$RR_IMAGE"; then
        docker image inspect "$RR_IMAGE" >/dev/null 2>&1 || \
            die "镜像 $RR_IMAGE 拉取失败且本地不存在：请检查网络，或手工 docker pull 后重跑"
        warn "拉取失败，使用本地已有的 $RR_IMAGE 继续（可能不是最新版）"
    fi
}

# 取网络上已被占用的地址末段。逐行整值比对，避免 11 误命中 110。
rr_used_octets() {
    docker network inspect -f '{{range .Containers}}{{.IPv4Address}}
{{end}}' "$NET_NAME" 2>/dev/null | sed -n 's|^172\.0\.0\.\([0-9][0-9]*\)/.*|\1|p'
}

rr_pick_ip() {
    local i used
    used=$(rr_used_octets)
    for ((i = RR_IP_FROM; i <= 250; i++)); do
        if ! printf '%s\n' "$used" | grep -qx -- "$i"; then
            printf '172.0.0.%s' "$i"
            return 0
        fi
    done
    return 1
}

ensure_rr_container() {
    command -v docker >/dev/null 2>&1 || die "rr 后端需要 docker 命令（未安装或不在 PATH）"
    docker info >/dev/null 2>&1 || die "Docker 未运行，请先启动 Docker 再添加 rr 站点"
    docker network inspect "$NET_NAME" >/dev/null 2>&1 || die "缺少网络 $NET_NAME，请先运行 ./install.sh"

    # 已有容器就复用它的地址（重跑本脚本、或配置被回滚后再生成，都不能换 IP）
    if docker container inspect "rr-$NAME" >/dev/null 2>&1; then
        RR_IP=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "rr-$NAME" 2>/dev/null)
        [ -n "$RR_IP" ] || die "rr-$NAME 没有挂在 $NET_NAME 上，取不到地址：请先 docker rm -f rr-$NAME 再重跑"
        info "复用已存在的 rr-$NAME（$RR_IP:$RR_PORT）"
        return 0
    fi

    RR_IP=$(rr_pick_ip) || die "172.0.0.$RR_IP_FROM–172.0.0.250 没有空闲地址，无法给 $NAME 分配 rr 容器 IP"
    pull_rr_image
    info "启动 rr-$NAME 容器（$RR_IP:$RR_PORT）"
    # 站点根直接挂到 /var/www/html：镜像的 WORKDIR 与 CMD（rr serve -c /var/www/html/.rr.yaml）
    # 都按这个路径写，psr-worker.php 的 const APP_ROOT 也就等于 /var/www/html。
    # 其余挂载与 xqkeji（fpm）容器对齐——rr-xqkeji 就是那个镜像多加一层 rr 二进制，
    # code/（框架代码，容器内 /home/code）与 log/php 保持同路径，否则两套后端看到的目录不一样。
    docker run -d --name "rr-$NAME" --restart=always \
        --network "$NET_NAME" --ip "$RR_IP" \
        -v "$PROJ:/var/www/html" \
        -v "$BASE_DIR/code:/home/code" \
        -v "$BASE_DIR/etc/php/php.ini:/usr/local/etc/php/php.ini" \
        -v "$BASE_DIR/log/php:/home/log" \
        "$RR_IMAGE" >/dev/null
    RR_CONTAINER="rr-$NAME"
}

CONF="$CONF_DIR/$NAME.conf"
[ -d "$CONF_DIR" ] || die "缺少 $CONF_DIR，请在完整的 dnmmp 目录内运行本脚本"

# 域名交互：默认本地域名走 mkcert+hosts（原行为）；其它域名走 ACME。
# 非交互（钩子/管道）不提问直接用默认；ADD_SITE_DOMAIN 可显式指定（两平台一致）。
if [ -n "${ADD_SITE_DOMAIN:-}" ]; then
    DOMAIN=$ADD_SITE_DOMAIN
elif [ -t 0 ]; then
    read -r -p "站点域名 [$NAME.$DOMAIN_SUFFIX]（回车用默认；其它域名将用 ACME 自动签发证书）: " DOMAIN || DOMAIN=
    DOMAIN=${DOMAIN:-$NAME.$DOMAIN_SUFFIX}
else
    DOMAIN="$NAME.$DOMAIN_SUFFIX"
    info "非交互环境，使用默认本地域名 $DOMAIN"
fi
DOMAIN=$(printf '%s' "$DOMAIN" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')
[[ $DOMAIN =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]] \
    || die "域名格式不正确：$DOMAIN"
# mkcert 证书覆盖 *.xqkeji.dev 与 xqkeji.dev 本身，这两类走本地路径
LOCAL_MODE=
case "$DOMAIN" in
    *."$DOMAIN_SUFFIX" | "$DOMAIN_SUFFIX") LOCAL_MODE=1 ;;
esac

if [ -n "$LOCAL_MODE" ]; then
    info "添加本地站点：$DOMAIN"
else
    info "添加公网域名站点：$DOMAIN（ACME 自动签发证书）"
fi

# hosts 里是否已有该域名：按“主机名 token”精确比对，先剥掉注释，
# 再逐个比较一行里的每个名字，所以 othercrm.xqkeji.dev 不算 crm.xqkeji.dev，
# 被注释掉的那行也不算。
hosts_has() {
    [ -r "$HOSTS_FILE" ] || return 1
    awk -v d="$DOMAIN" '
        { sub(/#.*/, "")
          for (i = 2; i <= NF; i++) if (tolower($i) == tolower(d)) found = 1 }
        END { exit !found }' "$HOSTS_FILE"
}

add_hosts() {
    if hosts_has; then
        info "hosts 里已有 $DOMAIN 的解析，不重复添加"
        return 0
    fi
    local text="127.0.0.1 $DOMAIN"
    # 原文件末尾没有换行时先补一个，否则会和最后一行黏在一起
    if [ -s "$HOSTS_FILE" ] && [ -n "$(tail -c1 "$HOSTS_FILE" 2>/dev/null)" ]; then
        text=$'\n'"$text"
    fi
    if [ -w "$HOSTS_FILE" ]; then
        printf '%s\n' "$text" >> "$HOSTS_FILE"
    elif command -v sudo >/dev/null 2>&1; then
        info "写入 $HOSTS_FILE 需要 root，正在用 sudo 追加"
        sudo sh -c 'printf "%s\n" "$1" >> "$2"' _ "$text" "$HOSTS_FILE" || {
            warn "无法写入 hosts，请手动加一行：127.0.0.1 $DOMAIN"
            return 0
        }
    else
        warn "无法写入 hosts（需要 root），请手动加一行：127.0.0.1 $DOMAIN"
        return 0
    fi
    if hosts_has; then
        info "hosts 已添加：127.0.0.1 $DOMAIN"
    else
        warn "hosts 写入后仍未查到解析，请手动确认：127.0.0.1 $DOMAIN"
    fi
}

write_conf() {
    local cert_block php_block
    if [ -n "$LOCAL_MODE" ]; then
        cert_block=$(cat <<'CERT'
	ssl_certificate     /etc/nginx/ssl/local.pem;
	ssl_certificate_key /etc/nginx/ssl/local-key.pem;
CERT
)
    else
        cert_block=$(cat <<'CERT'
	acme_certificate letsencrypt;
	ssl_certificate     $acme_certificate;
	ssl_certificate_key $acme_certificate_key;
	ssl_certificate_cache max=2;
CERT
)
    fi
    if [ "$BACKEND" = rr ]; then
        php_block=$(cat <<PROXY
	# PHP 后端是本站点的 RoadRunner 容器（一站一容器），反代而非 fastcgi。
	# Host 必须透传：RR 用它拼绝对 URI；PATH_INFO 不用给，框架路由读的是 REQUEST_URI。
	# proxy_pass 必须带 \$request_uri：上面 try_files 把请求内部重写到 /index.php，
	# 不带它转给 RR 的就是重写后的 URI，框架按原始路径路由会全站「url:/index.php not found」。
	location ~ \.php(.*)\$  {
		try_files		\$uri = 404;
		proxy_pass     http://$RR_IP:$RR_PORT\$request_uri;
		proxy_http_version 1.1;
		proxy_set_header Host              \$host;
		proxy_set_header X-Real-IP         \$remote_addr;
		proxy_set_header X-Forwarded-For   \$proxy_add_x_forwarded_for;
		# 证书在 nginx 终结，RR 自己看到的恒是 http；psr-worker.php 靠这个头定协议
		proxy_set_header X-Forwarded-Proto \$scheme;
		# 与 http 级 fastcgi_*_timeout 对齐；.rr.yaml 的 supervisor.exec_ttl 要与之一致
		proxy_connect_timeout 30s;
		proxy_send_timeout    300s;
		proxy_read_timeout    300s;
	}
PROXY
)
    else
        php_block=$(cat <<FCGI
	location ~ \.php(.*)\$  {
		try_files		\$uri = 404;
		fastcgi_pass   $FASTCGI_PASS;
		fastcgi_index  index.php;
		fastcgi_split_path_info  ^((?U).+\.php)(/?.+)\$;
		fastcgi_param  SCRIPT_FILENAME  \$document_root\$fastcgi_script_name;
		fastcgi_param  PATH_INFO  \$fastcgi_path_info;
		fastcgi_param  PATH_TRANSLATED  \$document_root\$fastcgi_path_info;
		include        fastcgi_params;
	}
FCGI
)
    fi
    cat > "$CONF" <<EOF
# Generated by add-site.sh for $DOMAIN -- edit freely.
# Re-running add-site.sh never overwrites an existing file.
# PHP backend: $BACKEND_NOTE
server {
	listen       443 ssl;
	server_name  $DOMAIN;
	error_log  /home/log/$NAME.log;

$cert_block
	ssl_protocols       TLSv1.2 TLSv1.3;
	ssl_ciphers         HIGH:!aNULL:!MD5;
	ssl_session_cache   shared:SSL:10m;
	ssl_session_timeout 10m;

	root    "$CONTAINER_ROOT";
	# 禁止 asset 与 upload 目录里的 php 被执行，必须排在下面的 php 处理之前
	location ~* (?:^|/)(?:asset|upload)/.*\.(?:php[0-9]*|phtml[0-9]*|phps|phar|cgi|pl|py|sh)\$ {
		return 404;
	}
	location / {
		index  index.html index.htm index.php;
		autoindex  off;
		try_files \$uri \$uri/ /index.php?_url=\$uri&\$args;
	}
$php_block
}
EOF
    CREATED_FILES+=("$CONF")
    info "已生成 $CONF"
}

# ACME 基础设施：main 级 load_module 片段 + http 级 issuer。
# 只在首个公网域名站点时生成；已存在就不覆盖（可能被手工改过）。
write_acme_base() {
    mkdir -p "$MODULES_DIR"
    if [ ! -e "$MODULE_CONF" ]; then
        printf 'load_module /usr/lib/nginx/modules/ngx_http_acme_module.so;\n' > "$MODULE_CONF"
        CREATED_FILES+=("$MODULE_CONF")
        info "已生成 $MODULE_CONF"
    fi
    if [ ! -e "$ISSUER_CONF" ]; then
        cat > "$ISSUER_CONF" <<'EOF'
# Generated by add-site.sh -- ACME issuer shared by all ACME sites.
# 127.0.0.11 是 Docker 内置 DNS；state_path 挂载在宿主机 data/nginx/acme，
# 容器重建不丢账户密钥与已签证书（避免撞 Let's Encrypt 速率限制）。
resolver 127.0.0.11 valid=30s ipv6=off;
acme_issuer letsencrypt {
    uri https://acme-v02.api.letsencrypt.org/directory;
    state_path /var/cache/nginx/acme;
    accept_terms_of_service;
}
acme_shared_zone zone=ngx_acme_shared:1M;
EOF
        CREATED_FILES+=("$ISSUER_CONF")
        info "已生成 $ISSUER_CONF"
    fi
}

# 旧版部署的 nginx 容器没有 ACME 挂载：配置写了容器里也看不到，先拦住。
check_acme_mounts() {
    command -v docker >/dev/null 2>&1 || return 0
    docker container inspect nginx >/dev/null 2>&1 || return 0
    local mounts
    mounts=$(docker inspect -f '{{range .Mounts}}{{.Destination}} {{end}}' nginx 2>/dev/null) || return 0
    case "$mounts" in
        */etc/nginx/modules-enabled*) return 0 ;;
    esac
    die "nginx 容器缺少 ACME 挂载（旧版部署），请先重新部署：./install.sh（Windows：win.bat），再添加公网域名站点"
}

cleanup_created() {
    local f
    for f in ${CREATED_FILES[@]+"${CREATED_FILES[@]}"}; do
        rm -f "$f"
    done
    # rr 容器若是本次新建的，配置回滚就一并删掉，别留一个没人反代的常驻进程
    if [ -n "$RR_CONTAINER" ]; then
        if docker rm -f "$RR_CONTAINER" >/dev/null 2>&1; then
            info "已删除本次新建的容器 $RR_CONTAINER"
        else
            warn "容器 $RR_CONTAINER 删除失败，请手工执行：docker rm -f $RR_CONTAINER"
        fi
        RR_CONTAINER=
    fi
}

# nginx 容器在跑才自检+重载；没跑就留给下次启动，配置照样写好。
reload_nginx() {
    command -v docker >/dev/null 2>&1 || { info "未找到 docker 命令，跳过重载"; return 0; }
    docker container inspect nginx >/dev/null 2>&1 || { info "nginx 容器不存在，下次部署会直接使用新配置"; return 0; }
    [ "$(docker inspect -f '{{.State.Running}}' nginx 2>/dev/null)" = "true" ] || {
        info "nginx 容器当前没有运行，下次启动会直接使用新配置"
        return 0
    }
    if ! docker exec nginx nginx -t; then
        cleanup_created
        die "nginx 自检未通过，已删除刚生成的配置，原有站点未受影响。若报 ngx_http_acme_module.so 找不到，说明镜像太旧：请重新部署（./install.sh / win.bat）拉取新镜像"
    fi
    docker exec nginx nginx -s reload || { warn "重载失败，请手动执行：docker exec nginx nginx -s reload"; return 0; }
    info "已通知 nginx 重新加载配置"
}

SKIP_CONF=
if [ -e "$CONF" ]; then
    info "配置已存在，不覆盖：$CONF"
    SKIP_CONF=1
elif grep -rqi -- "$DOMAIN" "$CONF_DIR" 2>/dev/null; then
    info "$DOMAIN 已被 conf.d 里其它配置使用，不再重复添加"
    SKIP_CONF=1
fi

if [ -z "$SKIP_CONF" ]; then
    if [ -z "$LOCAL_MODE" ]; then
        check_acme_mounts
        write_acme_base
    fi
    # rr 后端要先有容器和地址，write_conf 才能把它写进 proxy_pass
    if [ "$BACKEND" = rr ]; then
        ensure_rr_container
        BACKEND_NOTE="rr (container rr-$NAME, $RR_IP:$RR_PORT)"
    else
        BACKEND_NOTE=fpm
    fi
    write_conf
    reload_nginx
elif [ "$BACKEND" = rr ] && ! grep -q '^# PHP backend: rr' "$CONF" 2>/dev/null; then
    warn "$CONF 是按 fpm 后端生成的，本次没有改动它。要切到 rr：删掉该文件后重跑 ADD_SITE_BACKEND=rr ./bin/add-site.sh $NAME"
fi
if [ -n "$LOCAL_MODE" ]; then
    add_hosts
else
    info "公网域名不写 hosts：请确保 $DOMAIN 的 DNS A 记录已指向本机公网 IP"
fi

if [ -n "$LOCAL_MODE" ]; then
    if [ -f "$BASE_DIR/etc/nginx/ssl/local.pem" ]; then
        CERT_NOTE="证书由 ssl.sh 生成，已覆盖 *.$DOMAIN_SUFFIX，无需重签"
    else
        CERT_NOTE="[警告] 未找到 etc/nginx/ssl/local.pem，请先运行 ./ssl.sh 签发证书，否则 nginx 起不来"
    fi
else
    CERT_NOTE="证书由 nginx ACME 模块自动向 Let's Encrypt 签发并续期（首次需几秒到几十秒；前提：80 端口公网可达；进度见 docker logs nginx）"
fi

cat <<EOF

站点目录：$DOCROOT（容器内 $CONTAINER_ROOT）
PHP 后端：$BACKEND_NOTE
访问地址：https://$DOMAIN/（http://$DOMAIN/ 自动跳转 https）
$CERT_NOTE
EOF
if [ "$BACKEND" = rr ]; then
    cat <<EOF

rr 容器：rr-$NAME，配置在项目根 $PROJ/.rr.yaml（容器内 /var/www/html/.rr.yaml）
  改 .rr.yaml 必须重启容器才生效（RR 不热加载配置）：docker restart rr-$NAME
  改 PHP 代码：worker 常驻，是否立刻生效取决于 opcache（镜像 php-cli.ini 里 opcache.enable_cli=1），
  要稳就 docker restart rr-$NAME
  看 worker 日志：docker logs rr-$NAME ；装依赖：docker exec xqkeji composer install -d /home/www/$REL
EOF
fi