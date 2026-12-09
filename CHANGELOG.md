# 更新日志

按版本记录本项目的变更，新版本在上。
段落由 `bin/release.sh` 在打标签时按提交记录自动生成，需要补充说明可以直接改这个文件。

## 2.9.10 - 2026-12-09

### 其他

- feat(site): PHP 后端改为交互选择（回车 fpm (`a1a1ada`)

## 2.9.9 - 2026-12-08

### 文档

- 新增 AGENTS.md（面向 AI 的跨脚本执行契约：拓扑常量、挂载表、平台分流、环境变量、验证阶梯、已知雷区、发布约定） (`24006a7`)

### 其他

- docs(rr): 会话禁缓存头与会话写回改归框架负责，补上"先 build 再换入口"的顺序警告 (`c718cd1`)

## 2.9.8 - 2026-12-08

### 其他

- feat(new): 一条命令建项目，宿主机 new.sh / win.bat new 取代「进容器跑 composer 再回宿主机登记站点」 (`aaafb46`)

## 2.9.7 - 2026-12-08

### 其他

- rr 容器的挂载表与 fpm 容器对齐，补上 code 目录（rr-xqkeji 只是 xqkeji 镜像加了 rr 二进制，共享代码的位置不该两边不同） (`a9666ef`)

## 2.9.6 - 2026-12-07

### 其他

- feat(site): 站点可选 RoadRunner 后端，nginx 用 proxy_pass 反代本站 rr 容器取代 fastcgi_pass (`746b817`)
- VERSION 2.9.4 -> 2.9.6（2.9.5 那次发布漏改本文件，一并补上） (`c89cc29`)

## 2.9.5 - 2026-12-01

### 其他

- security: nginx 站点补齐 asset/upload 目录禁执行 PHP (`4aab8f8`)

## 2.9.4 - 2026-11-30

### 其他

- 异地备份默认保留天数 30 -> 90 (`a8a01e7`)
- VERSION 2.9.3 -> 2.9.4 (`dee7179`)

## 2.9.3 - 2026-11-30

### 新增

- 新增上传目录备份并按批次推送异地 (`7484b2e`)

### 其他

- VERSION 2.9.2 -> 2.9.3 (`3f3c371`)

## 2.9.2 - 2026-11-30

### 新增

- 异地备份 rclone 免预装，自动下载并 SHA256 校验（Win/Linux 双平台） (`c279323`)

### 其他

- VERSION 2.9.1 -> 2.9.2 (`8f76ad9`)

## 2.9.1 - 2026-11-30

### 新增

- 新增 remote-backup.sh 异地备份（rclone crypt 加密），win.bat 接入，升级白名单同步（VERSION 2.9.1） (`46d0067`)

### 修复

- remote-backup.sh 补充可执行位（与仓库其他脚本一致，100755） (`c9382c8`)

## 2.9.0 - 2026-11-29

### 新增

- 新增 db.sh 实现 MySQL/MongoDB 逻辑备份与导入，win.bat 增加 backup/import 命令（VERSION 2.9.0） (`b855354`)

## 2.8.0 - 2026-11-19

### 新增

- 新增站点支持公网域名（nginx ACME 模块自动签发 Let's Encrypt 证书）：add-site.sh / win.bat site 站点域名改为交互询问（回车默认 <name>.xqkeji.dev 走 mkcert 本地证书+hosts 行为不变，其它域名走 ACME 自动签发并续期… (`849021b`)

## 2.7.0 - 2026-11-19

### 其他

- os/linux.sh / os/macos.sh 入库模式补 100755（与其余 .sh 对齐，core.filemode=false 时新建文件默认 644 漏了这两个）：两文件虽由 install.sh source 加载不直接执行、功能无影响… (`e0f8ff0`)
- VERSION 升 2.7.0：随 os/linux.sh / os/macos.sh 入库模式补 100755（e0f8ff0）发布，git clone 与 GitHub zip/tar 下载解压三条渠道的执行位全部一致，无功能改动 (`0096cef`)

## 2.6.0 - 2026-11-19

### 新增

- 新增环境程序自动升级（upgrade.sh / win.bat upgrade + bin/upgrade.ps1）：经 GitHub API 取最新 tag 下载源码 zip，按白名单覆盖程序文件与基础配置（覆盖前旧文件备份到 .upgrade-backup/<旧版本>-<时间戳>/，覆盖中途失败自动回滚）… (`7040eb9`)

## 2.5.0 - 2026-11-19

### 其他

- 安装时 MySQL 改为可选（默认安装需确认）：install.sh 交互提示 [Y/n]（回车/y 装、n 跳过、非法重问），非交互默认装，--with-mysql / --without-mysql 免交互指定 (`10819c4`)
- start.sh / stop.sh 入库模式补 100755（core.filemode=false 时磁盘 chmod 不进索引，与 install.sh / ssl.sh / bin/add-site.sh 对齐，Linux/macOS 克隆后可直接执行） (`ec63d07`)

## 2.4.0 - 2026-11-18

### 新增

- 新增 add-site.sh 与 win.bat site 子命令：一条命令登记一个本地站点，生成 etc/nginx/conf.d/<name>.conf（443 ssl、server_name <name>.xqkeji.dev、error_log /home/log/<name>.log… (`53a4cbd`)

### 其他

- add-site.sh 移入 bin/，与 wnmmp 的 bin\add-site.bat 位置对齐：BASE_DIR 改取脚本所在目录的上一级（否则 conf 会写进 bin/etc），usage 与 install.sh 摘要、README、win.bat 注释里的路径同步 (`4ed85dd`)

## 2.3.0 - 2026-11-17

### 修复

- 完善 win.bat 原生 Windows 部署脚本，修复 install.sh 443 发布，补 README (`5ea701d`)

## 2.2.0 - 2026-11-16

### 新增

- 新增 CRM 示例站点配置 crm.conf（crm.xqkeji.dev 的 443 vhost，仅配置不含项目代码） (`d9a2896`)

### 其他

- 清理 etc/php/conf.d：移除未使用的 apcu/mysqli/psr/xdebug 扩展配置 (`a95c48e`)

## 2.1.0 - 2026-11-16

### 新增

- 新增 ssl.sh 本地 HTTPS 证书模块（mkcert 优先、openssl 兜底），nginx 443 ssl + 80→443 跳转 (`1b629a2`)

## 2.0.0 - 2026-11-16

### 变更

- 重构为统一 install.sh：自动识别系统并安装 Docker 引擎，拆分 os/ 子目录，协议改为 AGPL-3.0 (`f5a2e74`)

## 1.0.3 - 2025-09-02

### 其他

- 更新README的内容 (`3d6193f`)

## 1.0.2 - 2025-08-30

### 其他

- 更新index.html (`0465877`)

## 1.0.1 - 2025-08-30

### 其他

- Initial commit (`7080927`)
- 初始化 (`47ebc50`)

