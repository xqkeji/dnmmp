# AGENTS.md — dnmmp 面向 AI 的速读地图

本仓库是 **xqkeji 服务器的 Docker 环境部署脚本集**：纯宿主机 shell/batch，不含应用代码，也**不构建镜像**。
`./install.sh`（Windows：`win.bat`）起 nginx + php-fpm + mongo（MySQL 可选），站点登记走 `bin/add-site.sh`
/ `win.bat site`，在容器里跑 composer 建项目走 `new.sh` / `win.bat new`。

边界先记住三条，能挡掉最常见的误操作：

- 镜像（`xqkeji/xqkeji`、`xqkeji/rr-xqkeji`）的构建与发布在 **php-xqkeji 仓库**的 CI 里，同一 tag 一起发；本仓库没有 Dockerfile，改这里改不到镜像内容。
- 框架本体是闭源 PHP 扩展 `xqkeji` + `code/` 下的框架代码；站点代码在 **fast-admin / xq-app-\*** 仓库。
- 面向人的安装与使用流程以 [README.md](README.md) 为准。本文件只写**跨脚本的执行契约**：拓扑常量、不变量、验证阶梯、已知雷区。
  改脚本时先按本文件的约束摆放逻辑，再把新增的用户步骤补进 README —— 不要在这里复述 README 的章节。

## 1. 环境拓扑（常量，别推算）

| 项 | 值 |
|---|---|
| Docker 网络 | `xqkeji-net`，网段 `172.0.0.0/24`，`--restart=always` |
| nginx | 容器名固定 `nginx`，`172.0.0.2`，宿主 `-p 80:443`（80 → 301 https） |
| php-fpm | 容器名 `xqkeji`，`172.0.0.10:9000`，宿主 `-p 9000` |
| mongo | 容器名 `mongo`，`172.0.0.100:27017`，`root / xqkeji.cn`，带 `--config /home/configdb/mongodb.conf` |
| mysql | 容器名 `mysql`，`172.0.0.200:3306`，`root / xqkeji.cn`，**可选**（`--without-mysql` / `no-mysql` 跳过） |
| rr 站点 | 容器名 `rr-<站点>`，从 `172.0.0.11` 起取网络上第一个空闲地址，监听容器内 `8080` |
| 站点域名 | 默认 `<站点>.xqkeji.dev`（mkcert 覆盖 `*.xqkeji.dev`）；其它域名走 nginx ACME 模块自动签发 |

`install.sh` 里的 `IP_NGINX/IP_PHP/IP_MONGO/IP_MYSQL` 与 `bin/add-site.sh` 里的 `FASTCGI_PASS`、`RR_IP_FROM` 是唯一真相源；
`add-site.sh` 生成的 `fastcgi_pass` 必须与 `IP_PHP` 一致，改一处要改另一处。

## 2. 挂载表（决定"容器里能不能看到"）

| 容器 | 宿主 → 容器 |
|---|---|
| nginx | `www → /home/www`、`log/nginx → /home/log`、`etc/nginx/nginx.conf`、`etc/nginx/conf.d`、`etc/nginx/modules-enabled`、`etc/nginx/ssl:ro`、`data/nginx/acme → /var/cache/nginx/acme` |
| xqkeji | `code → /home/code`、`www → /home/www`、`etc/php/php.ini → /usr/local/etc/php/php.ini`、`log/php → /home/log` |
| mongo | `log/mongo → /home/log`、`etc/mongo → /home/configdb`、`data/mongo → /data/db` |
| mysql | `etc/mysql → /etc/mysql/conf.d`、`log/mysql → /logs`、`data/mysql → /var/lib/mysql` |
| rr-<站点> | `<项目根> → /var/www/html`、`code → /home/code`、`etc/php/php.ini`、`log/php → /home/log`（与 xqkeji 对齐） |

推论，也是最常见的坑：**只挂载了 `www`，所以项目必须放在 `<仓库根>/www/` 下**；容器看不到环境根目录里的脚本，
`new.sh` 才需要在宿主机补一次站点登记。rr 容器把项目根挂成 `/var/www/html`，正好等于镜像 CMD 里的 `rr serve -c /var/www/html/.rr.yaml`。

## 3. 入口清单

| 命令 | 作用 | 重复执行 |
|---|---|---|
| `install.sh` / `win.bat` | 拉镜像、建网络、`docker rm -f` 四个固定容器后重建，并调 `ssl.sh` | 幂等；`data/` 与 `www/` 不动，**rr-\* 站点容器不在重建清单里** |
| `start.sh` / `stop.sh` / `win.bat start\|stop` | 按网络上存在的容器启停，会枚举 `rr-*` 补齐 | 幂等 |
| `new.sh <name>` / `win.bat new <name>` | 容器里 `composer create-project` + 自动喂 mongo 五问 + 调 `add-site.sh`；后端在建项目之前就问（rr 多一步容器内装依赖） | 项目目录非空即报错退出 |
| `bin/add-site.sh <name> [dir]` / `win.bat site` | 生成 `etc/nginx/conf.d/<name>.conf`、`nginx -t`、reload、写 hosts | 配置已存在不覆盖；域名被占用不抢 |
| `ssl.sh` | mkcert 优先、openssl 兜底签本地证书 → `etc/nginx/ssl/local.pem` | `FORCE=1` 才覆盖已有证书 |
| `db.sh backup\|import <file>` / `win.bat backup\|import` | 容器内 `mysqldump\|gzip`、`mongodump --archive --gzip` → `backup/YYYY-MM/` | 导入是**整库覆盖**（mongo 带 `--drop`） |
| `upload-backup.sh backup\|list\|restore` / `win.bat backup-upload\|restore-upload` | 扫 `www/` 下所有项目的 `upload`/`asset` 目录归档 | restore 默认解到 `backup/.upload-restore/` 预览，`--force` 才落回站点 |
| `remote-backup.sh init\|backup-push\|push\|list\|prune\|verify\|restore` / `win.bat *-remote` | rclone + crypt 加密推远端，按需自动下载固定版本 rclone 并校验 SHA256 | 全程非交互（除一次性 init），可挂 cron |
| `upgrade.sh [--force] [--local <zip>] [--backup-data]` / `win.bat upgrade` | 取 GitHub 最新 tag，只覆盖脚本与 `etc` 基础配置，旧文件进 `.upgrade-backup/`，中途失败回滚 | 绝不触碰 `data/ www/ code/ log/ etc/nginx/ssl/` 与 conf.d 自定义站点 |

## 4. 平台分流

- Windows 一律 `win.bat`；Linux / macOS / WSL 一律 `*.sh`。同一功能两个实现（`bin/add-site.sh` ↔ `win.bat :add_site`、`new.sh` ↔ `:new_project`），**语义与环境变量必须保持一致**，改一边要同步另一边。
- `win.bat` 的子命令分派集中在文件前几十行（`new/site/start/stop/backup/import/*-remote/backup-upload/restore-upload/upgrade`），无参即部署。加子命令要同时改分派、`:usage`/REM 头两处说明。
- 写 `win.bat` 的硬约束（改错会当场炸中文输出或参数）：
  - `chcp 65001` + `setlocal enabledelayedexpansion`；**中文只能 `set "MSG=…"` 再 `echo !MSG!`**，命令行本身保持 ASCII；
    `REM ---- keep the lines above this label 100% ASCII` 标记之前的行必须是纯 ASCII。
  - cmd 会在 `=` 处拆未加引号的参数，所以 `--tag name=tag` 这类值要靠 `:raw_value`（读 `%*` + PowerShell 正则）取原文。
  - 需要动宿主 `hosts` 且无写权限时走提权分支（`:site_hosts_elevate`），不要静默失败。
  - PowerShell 里 `-join` 优先级低于 `+`：`@(...) -join [char]10 + [char]10` 会得到 `\n\n` 分隔，必须加括号。

## 5. 环境变量契约

| 变量 | 读取方 | 默认 | 说明 |
|---|---|---|---|
| `ADD_SITE_BACKEND` | add-site.sh / win.bat site / new.sh | `fpm` | `fpm` \| `rr`，其它值直接报错；不设且有终端时**交互问一次**（回车 fpm），非交互不提问 |
| `ADD_SITE_DOMAIN` | 同上 | 空 | 显式指定域名，跳过交互提问 |
| `ADD_SITE_HOSTS` / `HOSTS_FILE` | win.bat / add-site.sh | 系统 hosts | 测试用覆盖 |
| `NEW_PACKAGE` | new.sh | `xqkeji/fast-admin` | 骨架包名与版本约束（预发布版写全 `包:1.2.0-beta1`） |
| `NEW_DB` | new.sh | `<站点名>_db` | 钩子把答案原样写进 `config/container.php` |
| `NEW_DRY_RUN=1` | new.sh / win.bat new | 空 | 只打印将要执行的命令 |
| `PHP_CONTAINER` / `MONGO_CONTAINER` / `MONGO_PORT` | new.sh | `xqkeji` / `mongo` / `27017` | 容器名与端口 |
| `MONGO_HOST` | new.sh | 空 | `地址[:端口]`，覆盖容器地址探测与 `MONGO_PORT` |
| `RR_IMAGE` | add-site.sh | `xqkeji/rr-xqkeji` | rr 站点镜像 |
| `FORCE=1` | ssl.sh | 空 | 重签本地证书 |
| `UPLOAD_BACKUP_WWW_DIR` / `UPLOAD_BACKUP_DIRS` | upload-backup.sh | `www` / `upload asset` | 扫描根与目录名 |
| `RCLONE_CONFIG_DIR` / `RCLONE_VERSION` / `RCLONE_PLATFORM` | remote-backup.sh | 见脚本 | 远端配置与自动下载的版本 |

## 6. 不变量与禁止事项

- 项目一律 `www/<name>/`，nginx root 是 `www/<name>/www`。**不要把项目放进 `www/default/`**：默认站点（`server_name _`）的 root 就是 `/home/www/default`，同一份代码会多一条任何人都能走到的入口。
- 站点登记/建站脚本必须在**宿主机**跑，容器里跑看不到 `bin/` 与 `hosts`。
- `etc/nginx/conf.d/default.conf` 不要动：它带 `default_server`，兜住所有未登记域名。新站点靠 `server_name` 精确匹配分流（conf.d 按字母序加载）。
- rr 后端是**一站一容器**：一个 rr 进程只有一个 http pool（上游 http 插件的 schema 顶层无 `vhosts` 且 `additionalProperties:false`，`plugin.go` 全进程单池），`psr-worker.php` 用进程级 `APP_ROOT` 定位项目，隔离粒度是进程不是请求。**多站点共用一个 rr 进程不成立**；一个容器里跑 N 个 rr 进程技术上可行（发行版内置 service 插件），但不采纳——骨架 `.rr.yaml` 把 `http.address` 钉 `0.0.0.0:8080`、`server.command`/`uploads.dir` 钉 `/var/www/html`，同容器要先改骨架，且改中央配置得重启容器、连累其它 rr 站点。
- rr 站点的前置文件（`psr-worker.php`、`.rr.yaml`）属于**项目本身**（随 create-project 落地），依赖必须在容器里装（宿主平台不同）；`add-site.sh` 会拦住缺 `vendor/autoload.php` 的情况。
- 公网域名（非 `*.xqkeji.dev`）前提：DNS 已指本机公网 IP、80 端口公网可达、nginx 容器有 `modules-enabled` 与 `data/nginx/acme` 挂载（旧部署缺挂载会被 `check_acme_mounts` 拦住，需重跑 `install.sh`）。
- 别提交：`etc/nginx/ssl/`、`etc/nginx/modules-enabled/`、`data/`、`backup/`、`.upgrade-backup/`、`data.backup-*/`、`code/*` 与 `bin/*`（`.gitignore` 里 `bin/*` 用通配是为排除 mkcert/rclone 二进制，`add-site.sh` 与 `upgrade.ps1` 靠 `!` 例外入库）。

## 7. 改完必跑的验证阶梯

按顺序走，每步都有明确判据，别把"没报错"当成功：

1. 语法：`bash -n <脚本>`；win.bat 侧至少跑一次真实命令路径。
2. 只看命令不执行：`NEW_DRY_RUN=1 ./new.sh demo`（或 `set NEW_DRY_RUN=1 && win.bat new demo`）。
3. nginx 自检：`docker exec nginx nginx -t` —— 通过前不要 reload；`add-site.sh` 失败时会删除本次新生成的文件与 rr 容器，别绕过它手工留配置。
4. 连通性：`curl -sk -o /dev/null -w '%{http_code}' -H 'Host: <域名>' https://127.0.0.1/<路径>`。
   判据：`200`/`302` 正常；`404` 多半是 root 路径或 try_files 写错；`502` 是后端容器没起或 `proxy_pass`/`fastcgi_pass` 地址不对；
   rr 站点的 `The request url:/index.php not found!` = `proxy_pass` 漏了 `$request_uri`。
5. 落点核对：`docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' <容器>` 比对生成的 conf；
   `grep -n 'proxy_pass\|fastcgi_pass\|root' etc/nginx/conf.d/<name>.conf`。
6. 产物核对：`www/<name>/www/index.php` 存在；`config/container.php` 里的 hostname/database 与喂进去的答案一致。

## 8. 已知雷区（实测踩过，改脚本前先读）

- **heredoc 里的 `$`**：`set -u` 下未加引号 heredoc 的正文里出现 `$request_uri` 会被当变量并中断脚本。nginx 变量一律写成 `\$uri`、`\$request_uri`，**注释里也要转义**。
- **fast-admin 安装钩子的提问**：`app/composer/Install.php` 五个裸 `readline()`（主机 / 端口 / 库名 / 用户 / 密码），外面套着无上限 `while(true)` 连通性重试。无终端 stdin 时 `readline()` 返回 `false` → 全部落到默认值 → 死循环；`--no-interaction` 绕不开。所以答案必须显式喂，且喂之前先按框架自己的方式（`Manager` + `listCollections`）探测一次，不通就报错拦住（`new.sh:mongo_probe`）。
- **答案 1 不能带端口**：钩子拼的是 `mongodb://user:pass@{答1}:{答2}`，答 1 里带端口会报 `Port string is not a valid integer`。
- **答案文件必须 LF**：CRLF 下 `readline()` 会交替返回"值 / 空串"，答案整体错位一问（表现为"明明喂了地址却用 localhost 重试"）。
- **Git Bash 的路径改写**：`docker exec <容器> ls /home/www/...` 会被 MSYS 换成宿主路径，前置 `MSYS_NO_PATHCONV=1`。
- **`php -r` 的 `$argv`**：下标 0 是 `Standard input code`，真参数从 1 开始。
- **mongo 凭据的来源**：只从 `docker inspect` 的 `Config.Env` 取 `MONGO_INITDB_ROOT_*`；`Config.Cmd` 里那串 `root:xxxxxx` 是 mongosh 自己的连接串，不是密码。
- **容器里的 php 会把告警打到 stdout**：仓库自带的 `etc/php/php.ini` 开着错误显示，用 `php -r` 取版本或做探测要加 `-d display_errors=0` 才拿到干净输出（`display_startup_errors` 只在 `display_errors` 为 On 时才输出，所以这一个 `-d` 就够；`log_errors` 不受影响，日志照写）。开关的当前值以 `etc/php/php.ini` 为准，收紧或放开都不用改本文件。
- **自动升级依赖远端标签**：`upgrade.sh` 取 `api.github.com/repos/xqkeji/dnmmp/tags`，标签没推上去时用户侧永远升不到；所以发布必须"提交 → 打标签 → 推送标签"三步齐全（见下节）。

## 9. 发布与提交约定

- 发布走 `bin/release.sh`（一条命令：写 `CHANGELOG.md` 段落 → 提交 → 打标签 → 推送）；不带参数即在最近标签上 patch +1，`--dry-run` 只看段落，`--regen` 按全部历史标签重建整份 CHANGELOG。
- 版本号在根 `VERSION` 文件，脚本会同步递增它并纳入发布提交；手工改代码时也在同一次提交里递增。
- 标签：**无 `v` 前缀的附注标签**（`2.9.8` 这种），中文说明；标签名不带 `-php` 之类后缀。
- `CHANGELOG.md` 的版本段落由提交标题生成，所以提交信息先说做了什么再说为什么；`feat(new): …` / `fix: …` 前缀照现有历史，脚本据此分组（feat→新增、fix→修复、docs→文档）。
- 手工 `git tag` 会被 `.githooks/reference-transaction` 拦住（git 没有 pre-tag 钩子，能在建标签前中止的只有它）：被标提交的 `CHANGELOG.md` 里没有该版本段落就拒绝，改用 `bin/release.sh` 即可。钩子由 `core.hooksPath=.githooks` 启用，`bin/release.sh` 首次运行自动设置。
- 推送前先 `git status` 核对不要把 `data/`、`backup/`、`etc/nginx/ssl/` 等本地产物带进去；发布后核对远端标签与 `VERSION` 一致。

## 10. 外部依赖（本仓库看不到、但决定行为的地方）

- **php-xqkeji**（闭源扩展）：`xqkeji:*` 的 API、rr 与 fpm 的行为差异、镜像里 `xqkeji.so` 的版本 —— 需要签名或内部行为时先问维护者，别靠猜；composer 依赖要写 `ext-xqkeji:*`。
- **fast-admin 骨架**：`app/composer/Install.php` 的提问顺序与默认值、`postCreate` 找 `bin/add-site.sh` 的上溯逻辑。
- **站点项目里的 `psr-worker.php`**：rr 的桥接层（`APP_ROOT`、`hydrateServer`、`resolvePost`），属于 app 仓库，不在 dnmmp。
