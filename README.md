# dnmmp

docker + nginx + mysql + mongodb + php 集成开发环境。

先下载 dnmmp 并解压，把 dnmmp 目录放到合适的位置：数据库数据保存在 `data/` 目录里，要确保磁盘有足够空间，并尽量避免中文路径。

## 快速开始

| 系统 | 命令 | 前置条件 |
| --- | --- | --- |
| Linux（各发行版） | `./install.sh` | 无。未安装 Docker 时脚本自动安装容器引擎 |
| Windows + WSL2 | 在 WSL 里 `./install.sh` | 已安装 WSL2 与 Linux 发行版 |
| macOS | `./install.sh` | 已自行安装并启动 Docker Desktop / OrbStack / Colima |
| Windows | `win.bat` | 已安装并启动 Docker Desktop |

`install.sh` 会自己判断操作系统，不需要再按系统挑脚本。

脚本按「入口 + 分系统」组织：`install.sh` 是入口，负责识别系统、共用函数和部署容器；准备 Docker 的逻辑拆在 `os/linux.sh`（自动安装引擎）与 `os/macos.sh`（只检查、不安装），运行时由入口 `source` 加载，不能单独执行。发行版分派集中在 `os/linux.sh`，以后新增发行版只改这一个文件。本地 HTTPS 证书由独立的 `ssl.sh` 生成（可单独重跑），nginx 监听 443 并把 80 跳转到 443。日常启停用 `start.sh` / `stop.sh`（Windows：`win.bat start` / `win.bat stop`），只操作已安装的容器。新建项目用 `new.sh`（Windows：`win.bat new`），见「创建项目」。登记单个站点用 `bin/add-site.sh`（Windows：`win.bat site`），见「新增站点」。数据库备份与导入用 `db.sh`（Windows：`win.bat backup` / `win.bat import`），见「数据库备份与导入」。环境程序自动升级用 `upgrade.sh`（Windows：`win.bat upgrade`），见「自动升级」。版本号以仓库根目录的 `VERSION` 文件为准。

## install.sh 做了什么

1. 识别操作系统：macOS、Linux 发行版（读 `/etc/os-release`）、是否 WSL 及 WSL 版本，并找出可用的包管理器。
2. 准备 Docker：
   - Linux 已装且正在运行 → 直接复用；
   - Linux 未装 → 用发行版包管理器安装 **Docker 引擎（只有容器运行时，不安装 Docker Desktop 桌面版）**，首次安装且没有 `/etc/docker/daemon.json` 时写入镜像加速配置，然后启动服务并设为开机自启；
   - Linux 非 root 执行 → 自动用 `sudo` 重新执行；
   - macOS → 只检查 Docker 是否已安装并运行，未运行则提示先启动，不做任何安装。
3. 询问是否安装 MySQL 容器（**默认安装**）：交互终端里提示 `是否安装 MySQL 容器？[Y/n]`，直接回车或 `y` 安装、`n` 跳过；非交互环境默认安装；也可用 `--with-mysql` / `--without-mysql` 免交互指定。
4. 创建 `code/`、`www/`、`log/*`、`data/*` 目录并放开写权限（MySQL 的 `log/mysql`、`data/mysql` 仅在安装 MySQL 时创建）。
5. 按选择拉取 `nginx`、`mysql`、`mongo`、`xqkeji/xqkeji` 镜像（不装 MySQL 时只拉三个）。每个镜像拉取后报告「已是最新」或「已更新到新版」；失败自动重试一次，仍失败但本地已有该镜像时用本地镜像继续并警告，本地也没有才报错中止。可用 `--tag 镜像名=tag` 固定版本，见「镜像升级与回退」。
6. 创建 `xqkeji-net` 网络（`172.0.0.0/24`）。
7. 用 `ssl.sh` 生成本地 HTTPS 证书（mkcert 本地 CA 优先，拉不到 mkcert 时退回 openssl 自签），覆盖 `localhost`、`127.0.0.1`、`*.xqkeji.dev` 等。
8. 启动容器（装 MySQL 时四个，否则三个），全部 `--restart=always`；nginx 监听 443（https），并把 80 自动跳转到 443。已存在的容器删除重建，本次不装 MySQL 时旧的 mysql 容器一并移除，`data/` 数据保留。
9. 访问 `https://127.0.0.1/` 校验站点是否真的可用，最后打印容器状态与连接信息。

## 支持的 Linux 发行版

按包管理器分派，覆盖主流发行版及其衍生版：

| 发行版 | 包管理器 | Docker 安装方式 |
| --- | --- | --- |
| Debian、Ubuntu、Mint、Deepin、UOS 等 | apt | `docker.io`；仓库没有时用 Docker 官方安装脚本 |
| CentOS、RHEL、Rocky、AlmaLinux、Anolis 等 | dnf / yum | `docker-engine` → `moby-engine` → 自建 Docker CE 仓库（阿里云 centos 镜像） |
| Fedora | dnf | `moby-engine` → 自建 Docker CE 仓库（阿里云 fedora 镜像） |
| openEuler | dnf | `docker-engine` → 自建 Docker CE 仓库 |
| openSUSE、SLES | zypper | `docker`；失败时用 Docker 官方安装脚本 |
| Arch、Manjaro | pacman | `docker` |
| Alpine | apk | `docker`（Alpine 需先 `apk add bash`，脚本用 bash 编写） |

「自建 Docker CE 仓库」指脚本直接写 `/etc/yum.repos.d/docker-ce.repo`，baseurl 指向 `https://mirrors.aliyun.com/docker-ce/linux/centos/$releasever/$basearch/stable`，再安装 `docker-ce docker-ce-cli containerd.io`。EL 衍生版统一走 centos 路径，因为阿里云镜像站没有 `rocky`/`almalinux` 目录——官方 `get.docker.com --mirror Aliyun` 在 Rocky 上会拼出 404 的仓库地址。

「Docker 官方安装脚本」指 `https://get.docker.com`，先以 `--mirror Aliyun` 调用，失败再不带镜像重试一次。

WSL2 里的发行版按上表同样处理；**WSL1 无法运行 Docker 引擎**，脚本会直接提示先升级到 WSL2。如果在 Windows 上装了 Docker Desktop 并开启了该发行版的 WSL 集成，脚本会直接复用，不再重复安装引擎。

## 1. Linux 安装

进入 dnmmp 目录后执行：

```bash
cd dnmmp
chmod +x install.sh
./install.sh
```

普通用户执行即可，安装 Docker 需要 root 权限时脚本会自动 `sudo`。没有 `sudo` 的机器请用 root 执行 `bash install.sh`。

执行过程中会询问是否安装 MySQL 容器（默认安装，直接回车即可）；不需要时输入 `n`，或免交互执行 `./install.sh --without-mysql`（想明确装回来用 `--with-mysql`）。其它可选参数：`--tag 镜像名=tag` 固定镜像版本（可重复）、`--backup-data` 重建前备份 `data/`，见「镜像升级与回退」。

执行完成后会自动拉取镜像并启动所选容器（默认 nginx、mysql、mongo、xqkeji（php-fpm）四个；跳过 MySQL 时三个）。Docker 服务已设为开机自启，容器为 `--restart=always`，重启机器后环境自动恢复。

## 2. Windows + WSL2 安装

### 一、安装 WSL2 的 Ubuntu 应用

（1）检查 CPU 是否开启虚拟化技术

在 Windows 打开「任务管理器」→「性能」→「CPU」，信息里显示「虚拟化：已启用」说明已开启。若未开启，需要重启进入主板 BIOS 启用 CPU 虚拟化技术。

（2）开启 WSL 功能

右键任务栏「开始」图标 →「系统」→「可选功能」→ 页面底部「相关设置」→「更多 Windows 功能」，勾选「适用于 Linux 的 Windows 子系统」和「虚拟机平台」，确定后重启。

（3）检查并升级 WSL

```powershell
wsl --update
wsl --status
```

状态里的「默认版本」需要为 **2**。若不是 2：

```powershell
wsl --set-default-version 2
```

已装好的发行版若是 WSL1，需要单独转换（脚本检测到 WSL1 会报错并给出该命令）：

```powershell
wsl --set-version Ubuntu 2
```

（4）安装 Ubuntu 应用

从「开始」菜单打开 Microsoft Store，搜索 Ubuntu 并安装。安装完成后可以用命令启动：

```powershell
wsl -d ubuntu
```

也可以在「开始」菜单的应用列表里直接点 Ubuntu 图标进入。

### 二、安装 dnmmp 服务

进入 Ubuntu 后，切到 dnmmp 目录（`/mnt/d/` 是 D 盘、`/mnt/e/` 是 E 盘，假设 dnmmp 在 D 盘）：

```bash
cd /mnt/d/dnmmp
./install.sh
```

后续行为与 Linux 一致。注意两点：

- 若 Windows 上的 Docker Desktop 已开启本发行版的 WSL 集成，请先启动 Docker Desktop，脚本会直接复用它；脚本不会在 WSL 里重复安装引擎。
- 若要在 WSL 内独立安装引擎，建议开启 systemd（`/etc/wsl.conf` 里 `[boot] systemd=true`，改完在 Windows 执行 `wsl --shutdown` 后重进），这样 Docker 才能随发行版启动自启；没有 systemd 时脚本会用 `service docker start` 启动，但重开窗口后需要再执行一次 `./install.sh`。

## 3. macOS 安装

### 一、先装好 Docker

macOS 上脚本**不会**自动安装 Docker，需要自行安装并启动其中一种：

- Docker Desktop：官网下载 `.dmg`，把 Docker 拖进「应用程序」，然后启动它；
- 或 OrbStack / Colima 等提供 `docker` 命令与 Docker 守护进程的运行时。

启动后在终端验证：

```bash
docker --version
docker info
```

`docker info` 能输出服务端信息才算就绪。脚本会做同样的检查，未就绪时直接提示先启动，不会继续往下跑。

### 二、安装 dnmmp 服务

```bash
cd dnmmp
chmod +x install.sh
./install.sh
```

macOS 上需要注意：

- **文件共享**：dnmmp 目录必须在 Docker Desktop 的 Settings → Resources → File Sharing 列表里（默认已共享 `/Users`、`/Volumes`、`/tmp`、`/private`）。放在其它位置时容器会挂载失败。
- **Apple Silicon（M 系列芯片）**：`xqkeji/xqkeji` 镜像是 `linux/amd64`，需要 Docker Desktop 开启 Settings → General →「Use Rosetta for x86/amd64 emulation」才能运行。是否有 arm64 版本可以用这条命令确认：`docker manifest inspect xqkeji/xqkeji`。
- macOS 上 `--net=host` 指的是 Docker 虚拟机而不是 Mac 本机，所以各容器统一走 `xqkeji-net` 桥接网络 + 端口发布，访问地址一律是 `127.0.0.1`。

## 4. Windows 安装

先安装并启动 Docker Desktop（官网 → Get Docker → Docker Desktop for Windows），在命令提示符里用 `docker --version` 验证。

然后进入 dnmmp 目录，双击或在命令行执行 `win.bat`。

`win.bat` 是 `install.sh` 的 Windows 原生批处理版（`install.sh` 不在 Windows Git Bash 里运行），用已装好的 Docker Desktop 完成等价部署：检查 Docker → 询问是否安装 MySQL（默认安装，回车确认；`win.bat no-mysql` 免交互跳过，可与 `force` 组合）→ 建目录 → 按选择拉取镜像（报告「已是最新 / 已更新到新版」，失败重试一次，仍失败用本地已有镜像兜底）→ 删除重建已存在的容器（`data/` 数据保留，不装 MySQL 时旧 mysql 容器一并移除）→ 确保 `xqkeji-net`（`172.0.0.0/24`）→ 生成本地 HTTPS 证书 → 启动所选容器（装 MySQL 时 nginx/mysql/mongo/xqkeji 四个，否则三个；nginx 监听 443 https、80 跳转 443，全部 `--restart=always`）→ 校验 `https://127.0.0.1/` → 打印状态与连接信息。可重复执行。日常启停：`win.bat start` / `win.bat stop`；自动升级：`win.bat upgrade`（见「自动升级」）；固定镜像版本 `win.bat --tag mysql=8.0`、重建前备份 `win.bat backup-data`（见「镜像升级与回退」）。

证书优先下载 `mkcert.exe` 到 `bin/`（受信任，绿锁），拉不到时退回宿主 `openssl` 自签（浏览器提示不受信任，测试无碍），覆盖域名与 `ssl.sh` 一致；已有证书默认不重签，强制重签：`win.bat force`（或 `set FORCE=1` 后重跑 `win.bat`）。`bin/` 与 `etc/nginx/ssl/` 已在 `.gitignore` 里，私钥不进 git。

dnmmp 目录需在 Docker Desktop 的共享盘里（WSL2 后端默认共享所有本地盘），否则容器挂载会失败。

## 服务、端口与目录

各容器都接在 `xqkeji-net`（`172.0.0.0/24`）上，宿主机统一通过 `127.0.0.1` 访问：

| 服务 | 容器名 | 宿主机端口 | 容器内 IP | 账号 |
| --- | --- | --- | --- | --- |
| nginx | nginx | 80（跳转）、443（https） | 172.0.0.2 | — |
| MySQL | mysql | 3306 | 172.0.0.200 | root / xqkeji.cn |
| MongoDB | mongo | 27017 | 172.0.0.100 | root / xqkeji.cn |
| PHP-FPM | xqkeji | 9000 | 172.0.0.10 | — |
| RoadRunner（可选，rr 后端站点） | `rr-<站点>` | 不发布宿主机端口 | 172.0.0.11 起第一个空闲地址 | — |

MySQL 是可选组件：安装时确认跳过就没有 mysql 容器，其余服务不受影响；`data/mysql` 里的旧数据始终保留。

nginx 默认通过 `fastcgi_pass 172.0.0.10:9000` 把 PHP 请求转给 xqkeji 容器（见 `etc/nginx/conf.d/default.conf`）；登记站点时选了 rr（或 `ADD_SITE_BACKEND=rr`）的改成 `proxy_pass` 到该站点自己的 `rr-<站点>` 容器，见「新增站点 → PHP 后端」。

| 目录 | 用途 | 容器内路径 |
| --- | --- | --- |
| `www/default/` | 默认站点根目录，对应 `https://127.0.0.1/`、`https://localhost/`（`default_server`，也是未匹配域名的兜底），不放项目 | `/home/www/default` |
| `www/<站点>/` | 项目站点根目录（`new.sh` / `add-site` 的默认位置） | `/home/www/<站点>` |
| `code/` | 框架代码 | `/home/code` |
| `data/mysql/`、`data/mongo/` | 数据库数据 | `/var/lib/mysql`、`/data/db` |
| `backup/` | 数据库逻辑备份（`db.sh` 生成，按年-月分目录） | 不挂载 |
| `log/nginx/`、`log/mysql/`、`log/mongo/`、`log/php/` | 各服务日志 | `/home/log`、`/logs` |
| `etc/` | nginx / php / mysql / mongo 配置 | 按服务挂载 |

访问 `https://127.0.0.1/` 应看到 dnmmp 首页（`http://127.0.0.1/` 会 301 跳转到 https），`https://127.0.0.1/phpinfo.php` 可验证 PHP 是否打通。

## HTTPS 本地证书

`localhost`、`127.0.0.1` 这类名字**申请不到公网证书**（Let's Encrypt 等只给可公网验证的域名签），所以这里用的是**本地 CA**，不是公网 ACME。证书由 `ssl.sh` 生成，`install.sh` 部署时会自动调用，也可单独重跑。

- **优先 mkcert（受信任，绿锁）**：`ssl.sh` 若找不到正版 mkcert，会自动从官方 GitHub 下载对应平台的二进制到 `bin/mkcert`（重试 3 次），然后 `mkcert -install` 建立本地根证书并装入系统/浏览器信任库，再签发叶子证书。
- **兜底 openssl 自签**：拉不到 mkcert（离线、受限网络、不支持的平台）时，自动改用 openssl 生成同样域名的自签证书。https 照常可用，只是浏览器会提示「不受信任」，测试无碍。
- **覆盖域名**：`localhost`、`127.0.0.1`、`::1`、`*.xqkeji.dev`、`xqkeji.dev`。
- **80 → 443**：nginx 的 80 端口一律 `301` 跳转到 https（见 `etc/nginx/conf.d/default.conf`）。

证书与私钥输出到 `etc/nginx/ssl/local.pem`、`local-key.pem`，挂载进 nginx 的 `/etc/nginx/ssl/`。该目录已加入 `.gitignore`，**私钥不会进 git**；`bin/` 只忽略自动下载的 mkcert 二进制，仓库自带的 `bin/add-site.sh` 照常入库。已有证书时默认不重签，强制重签：

```bash
FORCE=1 ./ssl.sh
```

几点说明：

- `*.xqkeji.dev` 是**本地测试占位域名**，不是公网解析。要用它访问，需在宿主机 hosts 里把具体子域指到本机，例如 `127.0.0.1 app.xqkeji.dev`，然后访问 `https://app.xqkeji.dev/`；这一步连同 nginx 配置可以用 `./bin/add-site.sh app` 自动完成，见「新增站点」。通配符只匹配一级（`a.b.xqkeji.dev` 不匹配）。
- **WSL2**：`ssl.sh` 在 WSL 里运行，mkcert 装的是 **WSL 内**的信任库；Windows 上的浏览器用的是 Windows 证书库，二者不相通。要让 Windows 浏览器也绿锁，用 `mkcert -CAROOT` 找到 `rootCA.pem`（在 `\\wsl$\<发行版>\home\<用户>\.local\share\mkcert\`），把它导入 Windows 的「受信任的根证书颁发机构」。
- **Firefox** 读 NSS 信任库，Linux 上需装 `libnss3-tools`（提供 `certutil`）mkcert 才能装入；缺失时 mkcert 会提示，系统信任仍可能生效。

## CRM 示例站点（crm.xqkeji.dev）

`etc/nginx/conf.d/crm.conf` 是一个 CRM 虚拟主机**示例配置**（只有 nginx 配置，不含项目代码）：`server_name crm.xqkeji.dev`、443 ssl、站点根 `/home/www/crm/www`、PHP 转发 `172.0.0.10:9000`，结构与默认站一致。

用法：

1. 把 CRM 项目代码放到 `www/crm/www`（容器内 `/home/www/crm/www`，入口 `index.php`）。
2. 证书已由 `ssl.sh` 覆盖 `*.xqkeji.dev`，`crm.xqkeji.dev` 直接匹配，**无需重签**。
3. 宿主机 hosts 加一行 `127.0.0.1 crm.xqkeji.dev`，访问 `https://crm.xqkeji.dev/`。放好代码后执行 `./bin/add-site.sh crm`（Windows 用 `win.bat site crm`）会自动加这一行；`crm.conf` 已存在，脚本不会覆盖它。
4. `conf.d` 整目录已挂载进 nginx，新增配置无需改 `install.sh`；已在跑的 nginx 执行 `docker exec nginx nginx -s reload` 即可生效（或重跑 `install.sh`）。

`default.conf` 的 80/443 已显式设为 `default_server`，所以 `localhost`、`127.0.0.1` 及任何未匹配域名仍走默认站，只有 `crm.xqkeji.dev` 命中 CRM——避免 `crm.conf` 按字母序排在前面时抢走默认站。新增其它站点同理：写自己的 `server_name`，不要动 `default_server`。

## 创建项目（一条命令建站）

`./new.sh <name>`（Linux / macOS / WSL）与 `win.bat new <name>`（Windows）把「进容器 → `composer create-project` → 回宿主机登记站点」合成一步：在 xqkeji 容器里跑 composer，然后把建好的项目交给现成的 `bin/add-site.sh` / `win.bat site` 登记（**不重复实现**虚拟主机、证书、hosts、rr 那套逻辑，Windows 侧就是 `call :add_site`）。

```bash
./new.sh app1                                   # 建 www/app1 并登记 https://app1.xqkeji.dev/
ADD_SITE_BACKEND=rr ./new.sh app1               # 顺便用 rr 后端（一站一个 rr-app1 容器）
NEW_DRY_RUN=1 ./new.sh app1                     # 只打印将要执行的命令和五个答案
```

```bat
win.bat new app1
set ADD_SITE_BACKEND=rr&& win.bat new app1
```

为什么要在容器里跑 composer：`vendor/` 的产物跟平台相关（extension、二进制依赖），宿主机装的拿到容器里不一定能用；容器里的 composer 是镜像自带的（`xqkeji/xqkeji`，2.11 系）。

骨架的安装钩子 `app/composer/Install.php` 会问五个问题（数据库地址 / 端口 / 库名 / 用户 / 密码），本脚本按顺序喂答案，答案来源是**当前环境**而不是写死的值：

| 问题 | 取值 | 说明 |
| --- | --- | --- |
| 地址 | `docker inspect` 取 mongo 容器的网络地址（`172.0.0.100`） | 默认值 `localhost` 在容器里指 php 容器自己，连不上 |
| 端口 | `27017`（`MONGO_PORT` 可覆盖） | 与地址分开问，喂 `ip:端口` 会拼成非法 URI |
| 库名 | `<name>_db`（`NEW_DB` 可覆盖） | 钩子把答案**原样**写进 `config/container.php` 的 `database`，不加后缀 |
| 用户 / 密码 | mongo 容器的 `MONGO_INITDB_ROOT_USERNAME/PASSWORD` 环境变量 | `docker inspect` 的 `Config.Cmd` 里那串 `root:xxxxxx` 是 mongosh 自己的连接串，不是凭据 |

两个坑（都已实测）：

- 钩子用的是裸 `readline()`，非交互 stdin 下返回 `false` 而不是空串，于是**五问全落到默认值**——默认值是 `localhost`，连不上 mongo，而它外面是无上限的 `while(true)` 重试循环，就永远转不出来（`--no-interaction` 也绕不开）。所以答案必须显式喂，脚本还要在创建**之前**先按框架自己的方式（`MongoDB\Driver\Manager` + `listCollections`）实测一次连通性，不通就直接报错拦下。
- Windows 侧的答案文件必须是 **LF** 结尾：`readline()` 会把 `行内容\r\n` 读成「一次内容 + 一次空串」，于是每个答案都往后挪一问（第一问落回 `localhost`）。脚本用 PowerShell 写文件并显式用 `[char]10` 作分隔。

建完会核对 `config/container.php` 里的地址与库名，对不上只警告——配置文件改一行比重下一遍依赖便宜。依赖装到一半失败不会自动删目录，`composer` 报的错在屏幕上。

可选环境变量：`NEW_PACKAGE`（骨架包名与版本约束，默认 `xqkeji/fast-admin`，预发布版要写全 `xqkeji/fast-admin:1.2.0-beta1`）、`NEW_DB`、`MONGO_HOST`（mongo 不在本环境时指定地址；Windows 只填主机，端口用 `MONGO_PORT`）、`NEW_DRY_RUN=1`，以及透传给登记步骤的 `ADD_SITE_BACKEND` / `ADD_SITE_DOMAIN`。

## 新增站点（本地 / 公网域名）

`bin/add-site.sh`（Linux / macOS）与 `win.bat site`（Windows）一条命令登记一个站点，不必重跑 `install.sh`：

```bash
./bin/add-site.sh crm                                  # 项目目录默认 www/crm
./bin/add-site.sh crm "/path/to/dnmmp/www/crm"         # 也可显式指定（仍要在 www/ 下）
```

```bat
win.bat site crm
win.bat site crm "D:\dnmmp\www\crm"
```

命令会**交互询问站点域名**（两平台行为一致）：

- **回车用默认 `<name>.xqkeji.dev`** → 本地站点：mkcert 本地证书 + hosts 解析，行为与旧版完全一致。
- **输入其它域名（如 `crm.example.com`）** → 公网站点：nginx ACME 模块自动签发并续期 Let's Encrypt 证书，不写 hosts。
- 非交互环境（管道、钩子）不提问，直接用默认本地域名；环境变量 `ADD_SITE_DOMAIN=<域名>` 可显式指定（供脚本化使用）。

本地路径做三件事（与旧版一致）：

1. 生成 `etc/nginx/conf.d/<name>.conf`：443 ssl（证书用 `etc/nginx/ssl/local.pem`）、`server_name <域名>`、`error_log /home/log/<name>.log`、PHP 转发 `172.0.0.10:9000`（rr 后端换成反代本站点的 `rr-<域名>` 容器，见下面「PHP 后端」），并带上 `asset/`、`upload/` 目录禁止执行 PHP 的规则。root 写的是容器内路径：宿主机 `www/` 就是容器 `/home/www/`，所以**项目必须放在 `www/` 下**，脚本自己换算，放在外面直接报错。约定放在 `www/<name>`：放进 `www/default/` 里时，默认站点那条 `server_name _` 的 root 就是 `/home/www/default`，同一份代码会多一条 `https://127.0.0.1/<name>/` 的访问入口（实测走的正是默认站点的 php-fpm，框架入口照样执行、出错时把绝对路径和堆栈打给访问者），脚本会警告。站点入口目录是 `<项目目录>/www`，不存在就报错，不写任何配置。
2. 宿主机 hosts 追加 `127.0.0.1 <域名>`。Linux / macOS 没有写权限时走 `sudo`；Windows 先直接写，被拒绝就弹一次 UAC 提权重试。
3. `docker exec nginx nginx -t` 通过后 `docker exec nginx nginx -s reload`。nginx 容器没在跑就跳过重载，下次启动自然用新配置。

公网域名（ACME）路径额外做：

1. 首次使用生成两份共享配置（已存在就不覆盖）：`etc/nginx/modules-enabled/acme.conf`（`load_module` 加载 ACME 模块；`nginx.conf` 顶层用通配 `include modules-enabled/*.conf;` 引入，没有匹配文件时是合法空操作，纯本地环境不受影响）和 `etc/nginx/conf.d/acme-issuer.conf`（Let's Encrypt issuer + Docker 内置 DNS `resolver 127.0.0.11`）。
2. 站点 conf 的证书改用 `acme_certificate letsencrypt` + `$acme_certificate` 变量，重载后模块自动签发，到期前**自动续期**，不需要 cron 或 acme.sh。
3. 账户密钥与已签证书存在 `data/nginx/acme/`（挂载到容器 `/var/cache/nginx/acme`），容器重建不丢状态，避免撞 Let's Encrypt 速率限制。
4. 不写 hosts；重载后签发是异步的（首次需几秒到几十秒），进度与失败原因看 `docker logs nginx`。

**公网域名的前提**（脚本管不了，使用前自行确认）：

- 域名 DNS A 记录已指向本机公网 IP；
- 80 端口公网可达（HTTP-01 验证走 80；`default.conf` 已把 `/.well-known/acme-challenge/` 路径豁免出 80→443 跳转）；
- nginx 镜像带 ACME 模块：官方**非 slim** 镜像自 `1.29.4` / `1.28.1`（2026-01）起自带，默认 `nginx:latest` 满足；用 `--tag nginx=1.27` 等锁了旧版的需换 tag 重新部署；
- 容器按新版 `install.sh` / `win.bat` 部署过（才有 ACME 的两个挂载）。旧部署直接加公网站点会被脚本拦下并提示先重新部署；
- ACME 模块不支持 DNS-01，**签不了泛域名证书**，每个站点各签一张。

**幂等**：`<name>.conf` 已存在、或该域名已被 `conf.d` 里其它配置使用，就跳过生成；hosts 里已有该域名（大小写不同、与其它域名写在同一行都算已有）就跳过追加。重复执行不会覆盖手工改过的配置。`nginx -t` 不通过时会删掉刚生成的配置（含本次新建的 ACME 共享配置）再报错，原有站点不受影响；本地路径还没签证书时只提示先跑 `ssl.sh`。

新站点只写自己的 `server_name`，不碰 `default.conf` 的 `default_server`。

fast-admin 用 `composer create-project` 建项目时会自动向上找到并执行本脚本。**在 php 容器里创建的项目看不到环境根目录**（容器只挂载了 `www`），这时脚本不执行、只打印提示，回到宿主机补上面那条命令即可——用 `./new.sh` / `win.bat new` 建项目就不用手补，它本来就跑在宿主机上，建完直接调用本脚本。

### PHP 后端：fpm（默认）与 rr（RoadRunner 常驻）

`add-site.sh` / `win.bat site` 的 PHP 后端**交互选择**，回车即 fpm，**行为与旧版一致**（两个平台的生成结果都实测比对过：与改动前的脚本输出只差一行 `# PHP backend: fpm` 注释）；`ADD_SITE_BACKEND` 显式指定时不发问，非交互环境（钩子、管道）也不发问、直接 fpm：

```bash
./bin/add-site.sh crm                            # Linux / macOS：会问一次「PHP 后端 [fpm/rr]」
ADD_SITE_BACKEND=rr ./bin/add-site.sh crm        # 跳过提问直接 rr
```

```bat
win.bat site crm                                 # Windows：同样问一次
set ADD_SITE_BACKEND=rr&& win.bat site crm       # 跳过提问直接 rr
```

`new.sh` / `win.bat new` 把这一问放在**建项目之前**（rr 分支要多跑一次容器内 `composer install`），选完的结果会透传给登记步骤，不会问第二遍。

rr 与 fpm 的差别只有 nginx 那个 `location ~ \.php` 指向哪里：fpm 是 `fastcgi_pass 172.0.0.10:9000`（共用 xqkeji 容器），rr 是 `proxy_pass http://172.0.0.<n>:8080`（本站点自己的容器）。**静态文件仍由 nginx 发**，`asset/`、`upload/` 禁止执行 PHP 的规则、证书、hosts、ACME 逻辑全部共用。

- **一站一容器**：RoadRunner 3.3.2 没有具名插件实例——`container/plugins.go` 只把 http 插件注册一次，插件 `Init()` 只读 `http` 这一个配置段，官方 63 KB 的配置样例里也没有任何带点的插件实例键。上游 http 插件的配置 schema 顶层键也没有 `vhosts`（且 `additionalProperties: false`），`plugin.go` 里整个进程只有一个 `p.pool`（注释原文 "Pool which attached to all servers"），仓库全树没有任何 vhost 相关文件——**一个 rr 进程只能有一个 http pool、只能服务一个站点**。
  一个容器里跑 N 个 rr 进程并非不行（标准发行版编译进了 service 插件，`roadrunner-server/service` 的 schema 支持 `service.<名>.command` 起多个受监督进程），但不采纳：站点 `.rr.yaml` 把 `http.address` 钉在 `0.0.0.0:8080`、把 `server.command` 与 `uploads.dir` 钉在 `/var/www/html`，同容器里第二份直接端口撞车、路径也各自要改成与挂载点无关；再改中央配置还要重启容器，会让无关 rr 站点跟着断一次。容器名 `rr-<站点>`，由 `add-site.sh` 按需创建，`install.sh` 不管它（没 rr 站点就不占那几百 MB）。
- **前置条件**（缺任一直接被脚本拦下）：站点根有 `psr-worker.php` 和 `.rr.yaml`（`xqkeji/fast-admin` 骨架自带，随 `composer create-project` 落到项目根）、`vendor/autoload.php` 已存在。依赖要在容器里装：`docker exec xqkeji composer install -d /home/www/<站点>`。
- **容器**：镜像默认 `xqkeji/rr-xqkeji`（`RR_IMAGE` 可覆盖），站点根挂到 `/var/www/html`——正好是镜像 `CMD rr serve -c /var/www/html/.rr.yaml` 的路径。其余挂载与 xqkeji（fpm）容器逐条对齐（`code/` → `/home/code`、`etc/php/php.ini`、`log/php` → `/home/log`）：rr-xqkeji 就是 xqkeji 镜像加一层 rr 二进制，两套后端看到的目录不该有差别；静态文件仍由 nginx 发，所以 rr 容器不挂 `www/`。地址在 `172.0.0.11`–`172.0.0.250` 里挑第一个空闲的（172.0.0.2 是 nginx、10 是 xqkeji、100 是 mongo、200 是 mysql）；已有 `rr-<站点>` 就复用它的地址，重跑不换 IP。只监听容器网段，不发布宿主机端口。
- **配置回滚**：`nginx -t` 不通过时，本次新建的 conf 与 rr 容器一起删掉，不留一个没人反代的常驻进程。
- **已是 fpm 的站点想切 rr**：脚本只警告、不改动既有 conf（可能已被手工改过）。删掉 `etc/nginx/conf.d/<name>.conf` 再带 `ADD_SITE_BACKEND=rr` 重跑。
- **改配置 / 改代码**：RR 不热加载 `.rr.yaml`，改完必须 `docker restart rr-<站点>`；改 PHP 代码是否立刻生效取决于 opcache（镜像里 `opcache.enable_cli=1`），要稳就同样重启容器。日志 `docker logs rr-<站点>`。
- **启停**：`./start.sh` / `./stop.sh` 与 `win.bat start` / `win.bat stop` 会枚举 `xqkeji-net` 上的 `rr-*` 一起处理，不用记容器名。
- **超时对齐**：nginx 侧 `proxy_read_timeout 300s`（与 http 级 `fastcgi_read_timeout` 同值），站点 `.rr.yaml` 的 `http.pool.supervisor.exec_ttl` 要与之一致，否则 RR 先杀 worker、nginx 拿到半截响应。
- **上传临时目录**：`.rr.yaml` 的 `http.uploads.dir`（骨架里是 `runtime/rr-uploads`）RR 不会自动创建，缺目录时上传请求照样返回 200 但文件已被丢弃，日志里只有一行 `error opening the file`。`psr-worker.php` 起进程时自建，站点不必预先准备该目录。

> **可用性**（实测）：rr 站点跑 `xqkeji/rr-xqkeji`（默认 `latest`；自 v1.3.10 起的镜像都带常驻出口 `Response::toPsrResponse()`），站点、反代、容器这套是通的。
> 框架侧的常驻改造见 `xqkeji/php-xqkeji` 仓库 README 的「RoadRunner 镜像说明」。

**与 fpm 后端的差异**（同一站点两套后端逐请求实测）：

- **docroot 里的独立 `.php` 不再被执行**。fpm 下 nginx 把任意 `.php` 交给 fastcgi，`www/phpinfo.php`、临时探针这类文件能直接跑；rr 下 `location ~ \.php` 整段反代给本站 worker，`psr-worker.php` 用固定的 `APP_ROOT` 只认框架路由，`/phpinfo.php` 走到路由解析即 500（`The request url:/phpinfo.php not found`）。要从 rr 站点取同类信息，就在框架里挂个路由，别指望文件路径。
- **错误页详略不同**：fpm 下未捕获异常由框架渲染成 HTML（HTTP 常是 200），rr 下由桥接捕获，回 500 + `text/plain`（`XQ_DEVELOP` 打开时带堆栈），异常详情不再混进正常页面。
- **会话禁缓存头与会话写回由框架负责**：fpm 下 `session_start()` 经 SAPI 发出的 `Expires` / `Cache-Control: no-store, no-cache, must-revalidate` / `Pragma: no-cache` 三个头，纯 cli 里没人发；现在由 `App::handle()` 在会话激活时补进响应头袋（框架自设过同名的以框架为准），入口不再管。差别只剩 `X-Powered-By: PHP/x.y.z` —— rr 侧不出现，属泄露减少而非功能缺失。
- **会话在每轮末尾写回**（框架 `App::handle()` 内 `Manager::endRound()`）：worker 里 PHP 没有"每请求关闭"这一步，此前只有 `App::reset()` 在下一轮开头才写回，等于要求"下一个请求恰好落在同一个 worker"。池里 `num_workers > 1` 时上一个请求存的验证码 / CSRF token，下一个请求根本读不到，表现为**图象验证码和 csrf 同时校验不过**（时好时坏）。
- ⚠️ **上面两条都要求重新 build 过扩展**：`psr-worker.php` 的新版删掉了自己补禁缓存头的那段，若先同步入口、扩展还是旧的，禁缓存头会丢。顺序必须是**先 `zephir generate && zephir build` 装新扩展，再替换 `psr-worker.php`**。

## 重复执行、停止与启动

`install.sh`（Windows：`win.bat`）可以重复执行：已存在的容器会被删除重建，网络存在且网段一致时直接复用，**`data/` 里的数据库数据不会丢**。重复执行时会再次询问是否安装 MySQL；本次选择不装时，旧的 mysql 容器会被移除（数据保留在 `data/mysql`），之后想装回来再跑一次并确认安装即可。

日常启停用专门的脚本，只操作已安装的容器（没装 MySQL 就自动跳过，不必记容器名）：

```bash
./start.sh     # 启动（网络不存在时自动创建）
./stop.sh      # 停止（数据保留在 data/）
```

```bat
win.bat start
win.bat stop
```

容器为 `--restart=always`，Docker 启动后会自动运行；手动停止后用 `start` 恢复。排查时仍可直接用 docker 命令：

```bash
docker ps --filter network=xqkeji-net    # 查看状态
docker logs nginx                        # 查看日志
```

## 数据库备份与导入

`db.sh`（Windows：`win.bat backup` / `win.bat import`）做数据库的**逻辑备份**（导出 SQL / archive，不是拷 `data/` 目录），压缩成单文件，按年-月分目录、按日期时间命名：

```bash
./db.sh backup                # 备份所有已安装的数据库（MySQL 未装自动跳过）
./db.sh import backup/2026-11/2026-11-20-153012-mongo.archive.gz   # 指定一个文件导入
```

```bat
win.bat backup
win.bat import backup\2026-11\2026-11-20-153012-mysql.sql.gz
```

- 落点：`backup/<年-月>/<年-月-日-时分秒>-mysql.sql.gz` 与 `...-mongo.archive.gz`（`backup/` 已加入 `.gitignore`）。文件名带时分秒，同一天多次备份不互相覆盖。
- 压缩与解压都在**容器内**完成（`mysqldump | gzip`、`mongodump --archive --gzip`，两个官方镜像都自带这些工具），宿主机不需要装 gzip，Linux/macOS 与 Windows 行为一致。
- MySQL 备份含**全部库**（`--all-databases`，带存储过程/触发器/事件，`--single-transaction` 不锁表）；MongoDB 备份为整实例 archive。
- 导入按**文件名**识别类型（含 `mysql`/`mongo` 字样，或 `.sql`/`.sql.gz`/`.archive`/`.archive.gz` 扩展名），也认未压缩的 `.sql`/`.archive`。整库还原会覆盖同名数据：MongoDB 带 `--drop`（先删备份中涉及的集合），MySQL 的 dump 自带 `DROP TABLE IF EXISTS`，导入前请确认文件。
- 需要容器在运行：停了会提示先 `./start.sh`（Windows：`win.bat start`）。MySQL 容器不存在时备份自动跳过；导入 MySQL 文件而容器不存在则报错。
- 与 `backup-data`（重建前整目录拷 `data/`）互补：那个是防升级事故的物理快照，这个是可跨版本、跨机器迁移的逻辑备份。

## 上传目录备份

`upload-backup.sh`（Windows：`win.bat backup-upload`）备份站点上传目录里的**用户数据**，
与 `db.sh` 的数据库逻辑备份互补。它**自动扫描** `www/` 下所有项目的 `upload`/`asset`
目录（典型结构 `www/<项目>/www/upload`），不写死 edu / crm 等项目名——新增项目无需改脚本。

```bash
./upload-backup.sh backup                                        # 扫描并打包所有项目
./upload-backup.sh list                                          # 列出本地上传归档
./upload-backup.sh list crm                                      # 只看 crm 项目
./upload-backup.sh restore backup/2026-11/...-upload-crm_upload.tar.gz
./upload-backup.sh restore <归档> --force                        # 确认后覆盖回站点
./upload-backup.sh restore <归档> --force /tmp/somewhere         # 覆盖到指定目录
```

```bat
win.bat backup-upload
win.bat restore-upload backup\2026-11\...-upload-crm_upload.tar.gz
win.bat restore-upload <归档> --force
```

- 扫描起点：`<仓库根>/www`（环境变量 `UPLOAD_BACKUP_WWW_DIR` 可覆盖），目录名
  `upload asset`（`UPLOAD_BACKUP_DIRS` 可覆盖，空格分隔），自动排除 `vendor/`、
  `node_modules/`、`.git/`、`.upgrade-backup/`，空目录跳过。
- 落点：`backup/<年-月>/<时间戳>-upload-<项目>_<目录>.tar.gz`，例如
  `2026-11-30-094900-upload-crm_upload.tar.gz`；嵌套项目 `default/crm` 记为
  `default_crm_upload`。归档内保留相对 `www/` 的路径，恢复时原样放回。
- **恢复默认只预览**：不加 `--force` 会解到 `backup/.upload-restore/` 并列出条目，
  不改动站点；加 `--force` 才解回 `www/`，且只覆盖归档内同名文件，不会删除当前
  已有的其它文件。归档内含绝对路径或 `..` 时直接拒绝恢复。
- 上传目录是持续写入的数据，打包时若某个文件正被写入可能被跳过，脚本会告警但保留
  其余归档；对一致性要求高时建议在业务低峰执行。
- 与异地备份：`backup-push` 会把本轮数据库归档与上传归档**一并**加密推送；从远端
  取回解密后用本脚本 `restore` 恢复，`remote-backup.sh restore` 只走数据库导入。

## 异地备份（rclone）

本地备份由 `db.sh`（数据库）与 `upload-backup.sh`（上传目录）完成；`remote-backup.sh`
在此基础上做**异地备份**：用开源工具
[rclone](https://rclone.org/)（MIT 许可）把备份**加密后**传到远端（SFTP / OSS / S3 /
WebDAV 等），防止本机磁盘损坏、勒索病毒、机房故障导致本地备份一起丢失。默认对
**文件内容与文件名都加密**（rclone crypt），远端管理方也看不到明文。

**准备**：① rclone **无需预装**——脚本首次运行会自动下载固定版本（当前 v1.76.0）到 `bin/rclone`
（Windows 为 `bin\rclone.exe`，由 `win.bat` 引导），按官方 `SHA256SUMS` 校验；也可手动把
`rclone(.exe)` 放到 `bin/` 直接用，或让脚本退回系统 PATH 里已装的 rclone；② 用
`bin/rclone config`（Windows）或 `rclone config` 配好一个底层远端并记住名称。二进制被
`.gitignore` 忽略、不入库；rclone 为 MIT 许可，见 `RCLONE-LICENSE.txt`。

```bash
./remote-backup.sh init                    # 一次性向导：选底层远端、设目录、生成 crypt 密码、测试连通
./remote-backup.sh backup-push             # 本地备份 -> 加密上传 -> 校验 -> 按策略保留
./remote-backup.sh list                    # 列出远端备份
./remote-backup.sh verify                  # 校验配置与连通性
./remote-backup.sh prune                   # 手动清理过期备份
./remote-backup.sh restore 2026-11/xxx     # 从远端取回解密并导入（整库覆盖，谨慎）
```

Windows 对应入口（需安装 Git for Windows，确保 `bash` 在 PATH）：

```bat
win.bat init-remote
win.bat backup-remote
win.bat list-remote
win.bat verify-remote
win.bat prune-remote
win.bat import-remote 2026-11\xxx-mongo.archive.gz
```

- **向导交互只此一次**：`init` 选底层远端、填远端目录、保留天数与文件名前缀，随机生成
  crypt 密码并测试连通。其余命令全程非交互，可挂 cron / 任务计划。
- **凭据隔离**：配置与密码写在 `backup/.remote-backup/`（权限 600），而 `backup/` 已在
  `.gitignore` 中，凭据不会入库；**crypt 密码只存本机**，丢失将无法解密远端备份，
  请把该目录单独备份到安全处。
- **校验**：上传后比对字节数与 sha256（下载回来算），一致才算成功；失败保留本地备份不删。
- **保留**：按 `init` 设定的天数（默认 90）删除远端与本地旧备份，`keep_count>0` 时额外保留最近 N 个。
- **一次推送全部**：`backup-push` 会把本轮新产生的归档一并推送——`db.sh` 的 MySQL
  (`*-mysql.sql.gz`) 与 MongoDB (`*-mongo.archive.gz`) 备份，以及 `upload-backup.sh`
  产出的各项目上传归档 (`*-upload-*.tar.gz`)；文件名带 `mysql`/`mongo`/`upload` 标记
  便于恢复时识别。数据库恢复仍走 `import-remote`，上传目录恢复走 `restore-upload`。

## 自动升级

`upgrade.sh`（Windows：`win.bat upgrade`）把**环境程序本身**升级到 GitHub 上的最新发行版：查询最新 tag、下载源码 zip、按白名单覆盖程序文件，数据库数据与站点内容不受影响。

```bash
./upgrade.sh        # Linux / macOS
```

```bat
win.bat upgrade     :: Windows
```

流程：读本地 `VERSION` → 经 GitHub API 查最新 tag → 版本相同则提示「已是最新」退出 → 下载并解压该 tag 的源码 zip → 校验文件齐全 → 旧文件备份到 `.upgrade-backup/<旧版本>-<时间戳>/` → 按白名单覆盖 → 询问是否立即重新部署 `[Y/n]`（默认是；非交互环境跳过并提示手动执行）。覆盖中途失败会**自动回滚**到升级前的文件；重新部署失败不回滚（升级本身已成功，按安装脚本的报错处理即可）。

**只覆盖程序文件**：`install.sh`、`win.bat`、`ssl.sh`、`start.sh`、`stop.sh`、`db.sh`、`upload-backup.sh`、`remote-backup.sh`、`upgrade.sh`、`os/`、`bin/add-site.sh`、`bin/upgrade.ps1`、`README.md`、`LICENSE`、`RCLONE-LICENSE.txt`、`VERSION`、`.gitignore`、`.gitattributes`，以及基础配置 `etc/nginx/nginx.conf`、`etc/nginx/conf.d/default.conf`、`etc/php/php.ini`、`etc/php/conf.d/*.ini`、`etc/mysql/my.ini`、`etc/mongo/mongodb.conf`。**绝不触碰**：`data/`、`www/`、`code/`、`log/`、`backup/`、`etc/nginx/ssl/`、`etc/nginx/modules-enabled/`、`bin/mkcert*`、`conf.d` 里的自定义站点配置（如 `crm.conf`、`acme-issuer.conf`）、hosts。

可选参数（两平台等价）：

| 参数 | 作用 |
| --- | --- |
| `--force`（Windows 也可写 `force`） | 版本相同也重新覆盖一遍 |
| `--local <zip>` | 离线升级：使用已从 GitHub tag 页下载的源码 zip，不联网 |
| `--backup-data`（Windows 也可写 `backup-data`） | 升级后重新部署前备份 `data/`（透传给安装脚本） |

重新部署时的 MySQL 取舍按现有容器推导：有 mysql 容器 → 装；有其它容器但没有 mysql → 不装；一个容器都没有 → 交给安装脚本询问/默认（首次部署不会被误跳过）。

几点说明：

- Linux / macOS 需要 `curl` 与 `unzip`；Windows 走 PowerShell 内置能力，无额外依赖。网络到不了 GitHub 时，在别的机器下载 zip 后用 `--local` 升级。
- **2.5.0 及以前没有升级入口**：第一次需手动下载新版 zip 解压覆盖一次（或 `git pull`），之后就能用 `upgrade.sh` / `win.bat upgrade` 了。
- 升级本身只换程序文件；镜像更新发生在升级后的重新部署一步（拉 latest 并重建容器）。跳过重新部署时，稍后手动跑安装脚本即可。

## 镜像升级与回退

镜像默认跟随 `latest`：重跑 `install.sh` / `win.bat`（或在 `upgrade.sh` 后确认重新部署）会拉取最新镜像并重建容器，`data/` 数据保留。每个镜像拉取后报告「已是最新」或「已更新到新版」；失败自动重试一次，仍失败但本地已有该镜像时用本地镜像继续并警告，本地也没有才报错中止。

**固定版本 / 回退**：`--tag 镜像名=tag` 把任意镜像钉在指定版本（可重复；可用名：`nginx` / `mysql` / `mongo` / `xqkeji`，不指定则跟随 latest）：

```bash
./install.sh --tag mysql=8.0 --tag nginx=1.27
```

```bat
win.bat --tag mysql=8.0 --tag nginx=1.27
```

数据库升上新大版本后起不来时，这就是回退工具：钉回旧版 tag 重跑。

**跨大版本风险**：mysql/mongo 跟随 latest 可能跨大版本（如 MySQL 8.0 → 8.4/9.x、MongoDB 7 → 8），新版可能无法直接启动旧数据目录，且新版一旦启动可能改写数据格式，之后想回退也回不去。安装脚本检测到已有 mysql/mongo 容器时会固定提醒一次；升级后用 `docker logs mysql` / `docker logs mongo` 核对启动是否正常。两个保险：

- `--backup-data`（Windows：`backup-data`）：重建前把 `data/` 整目录复制到 `data.backup-<时间戳>/`（可选，数据量大时耗时）。升坏时：停止容器 → 把备份目录恢复为 `data/` → `--tag` 钉回旧版重跑。
- 未备份时先试 `--tag mysql=<旧版>` 直接回退；若新版已改写数据格式则可能无法启动，只能恢复备份——所以提醒里建议担心就先备份。

## 发布与 CHANGELOG

- 发布走 `bin/release.sh`：按提交记录生成 `CHANGELOG.md` 的版本段落 → 同步递增 `VERSION` → 提交 → 打标签 → 推送，一条命令完成。不带参数即在最近标签上 patch +1（`2.9.10` → `2.9.11`）；`--dry-run` 只打印段落，`--regen` 按全部历史标签重建整份文件。
- git 没有 pre-tag 钩子，能在建标签前中止的只有 reference-transaction（git>=2.34）。`.githooks/reference-transaction` 用的就是它：手工 `git tag 2.9.11` 时，被标提交的 `CHANGELOG.md` 里没有 `## 2.9.11` 段落就拒绝，提示改跑 `bin/release.sh 2.9.11`。脚本首次运行会自动 `git config core.hooksPath .githooks`。
- 提交标题的头一句就是 changelog 正文，写成「主题：做了什么；为什么」，`feat`/`fix`/`docs` 前缀会自动分组。

## 常见问题

**镜像拉取失败**：脚本首次安装 Docker 时会写入 `/etc/docker/daemon.json` 配置镜像加速（`https://docker.m.daocloud.io`）；已存在该文件时保留原配置不动。该加速站会代理并缓存 Docker Hub 上游，`xqkeji/xqkeji` 也能经它拉取（已实测：manifest 与全部 blob 均返回 200）。拉取失败脚本会自动重试一次；仍失败但本地已有该镜像时用本地镜像继续（有警告，可能不是最新版），本地也没有才报错。若拉取仍失败，多为网络中断（表现为 `unexpected EOF`），重跑脚本即可；也可换成其它可用的 `registry-mirrors`，改完 `systemctl restart docker` 再重跑。

**提示 `iptables: false` 冲突**：旧版 `ubuntu.sh` / `wsl.sh` 会往 `/etc/docker/daemon.json` 写 `"iptables": false`，它会让 `-p` 端口映射失效。删掉该配置项并 `systemctl restart docker` 后重跑即可。

**端口被占用**：80 / 443 / 3306 / 27017 / 9000 已被本机其它服务（含另一套 WSL 环境）占用时，容器会启动失败。先停掉占用方，或改 `install.sh` 里 `-p` 的宿主机端口。

**浏览器提示证书不受信任**：说明当前用的是 openssl 自签兜底证书（mkcert 没拉下来或没装信任）。要绿锁，装好 mkcert 后 `FORCE=1 ./ssl.sh` 重签；WSL 场景另见「HTTPS 本地证书」一节把根证书导入 Windows。

**`bad interpreter: /bin/bash^M`**：脚本被改成 CRLF 换行了。仓库已用 `.gitattributes` 固定 `*.sh` 为 LF；从 Windows 手工拷贝过的副本执行 `sed -i 's/\r$//' install.sh` 修复。

**Alpine 上提示找不到 bash**：先 `apk add bash`。

## 开源协议

本项目采用 **AGPL-3.0-or-later**（GNU Affero 通用公共许可证第 3 版或更新版本），完整文本见 [LICENSE](LICENSE)。

与普通 GPL 相比，AGPL 额外要求：如果你修改本程序并**通过网络向用户提供服务**，也必须向这些用户提供修改后的完整源码。集成或二次分发时请保留版权与许可声明。