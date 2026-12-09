@echo off
chcp 65001 >nul
setlocal enabledelayedexpansion
title dnmmp deploy (Windows + Docker Desktop)
REM Copyright (C) 2025-2026 xqkeji.cn
REM SPDX-License-Identifier: AGPL-3.0-or-later
REM
REM Native Windows deployment script. Requires Docker Desktop installed and running.
REM Equivalent to install.sh: deploys nginx/mysql/mongo/xqkeji on xqkeji-net
REM (172.0.0.0/24) with static IPs; nginx listens on 443 (https) and redirects 80 to 443.
REM Local HTTPS cert: mkcert.exe first (downloaded into bin\), openssl self-signed fallback.
REM Re-runnable: existing containers are removed and recreated, data\ is preserved.
REM Force re-issue cert: win.bat force  (or set FORCE=1 then re-run win.bat).
REM MySQL is optional: the installer asks [Y/n], default is install.
REM Unattended skip: win.bat no-mysql  (combinable: win.bat force no-mysql).
REM Pin image versions: win.bat --tag mysql=8.0 --tag nginx=1.27  (repeatable;
REM names: nginx / mysql / mongo / xqkeji). Without --tag images follow latest.
REM Back up data\ before recreate: win.bat backup-data  (opt-in, can be slow).
REM Start/stop installed containers: win.bat start / win.bat stop.
REM Database backup/restore: win.bat backup / win.bat import <file>.
REM   Compressed single-file dumps in backup\YYYY-MM\ (mysql optional + mongo).
REM Upload directory backup: win.bat backup-upload (scan all projects under www\).
REM   Restore: win.bat restore-upload <archive> [--force] (Git Bash required).
REM Self-upgrade from the latest GitHub tag: win.bat upgrade
REM   (force / backup-data / --local <zip> supported; see bin\upgrade.ps1).
REM Register one site: win.bat site <name> [project-dir]  (vhost + reload).
REM Create a project and register it: win.bat new <name> [project-dir]
REM   (composer create-project inside the xqkeji container with the mongo answers
REM   piped to the install hook, then the same registration as win.bat site).
REM   Interactive domain: default <name>.xqkeji.dev = mkcert cert + hosts entry;
REM   any other domain = ACME auto-issued Let's Encrypt cert (no hosts entry).
REM   ADD_SITE_DOMAIN=<fqdn> overrides the prompt (scripts / hooks).
REM
REM NOTE: cmd.exe mis-parses unquoted UTF-8 Chinese on echo/REM lines under chcp 65001,
REM so every Chinese message is stored via set "MSG=..." and printed with echo !MSG!
REM (the same pattern wnmmp\bin\make-ssl.bat uses). Keep command lines ASCII.

cd /d "%~dp0"
set "BASE=%CD%"
set "FORCE=0"
set "NO_MYSQL=0"
set "BACKUP_DATA=0"
set "TAG_nginx="
set "TAG_mysql="
set "TAG_mongo="
set "TAG_xqkeji="
REM win.bat site <name> [project-dir] -- register one local site without
REM redeploying: nginx vhost + hosts entry + reload. See :add_site below.
if /i "%~1"=="new" goto :new_project
if /i "%~1"=="site" goto :add_site
if /i "%~1"=="start" goto :start_env
if /i "%~1"=="stop" goto :stop_env
if /i "%~1"=="backup" goto :db_backup
if /i "%~1"=="import" goto :db_import
if /i "%~1"=="backup-remote" goto :rb_backup_push
if /i "%~1"=="import-remote" goto :rb_restore
if /i "%~1"=="init-remote" goto :rb_init
if /i "%~1"=="list-remote" goto :rb_list
if /i "%~1"=="verify-remote" goto :rb_verify
if /i "%~1"=="prune-remote" goto :rb_prune
if /i "%~1"=="backup-upload" goto :upload_backup
if /i "%~1"=="restore-upload" goto :upload_restore
if /i "%~1"=="upgrade" goto :upgrade_handoff

REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:arg_loop
if "%~1"=="" goto :arg_done
if /i "%~1"=="force" (
  set "FORCE=1"
  shift
  goto :arg_loop
)
if /i "%~1"=="no-mysql" (
  set "NO_MYSQL=1"
  shift
  goto :arg_loop
)
if /i "%~1"=="backup-data" (
  set "BACKUP_DATA=1"
  shift
  goto :arg_loop
)
if /i "%~1"=="--tag" (
  REM cmd splits unquoted name=tag at the '=' into two args; rejoin them.
  set "TAGARG=%~2"
  set "TAGSHIFT=2"
  set "HASEQ="
  for /f "tokens=1,* delims==" %%a in ("!TAGARG!") do if not "%%b"=="" set "HASEQ=1"
  if defined TAGARG if not defined HASEQ if not "%~3"=="" (
    set "TAGARG=!TAGARG!=%~3"
    set "TAGSHIFT=3"
  )
  call :parse_tag "!TAGARG!" || goto :fail
  if "!TAGSHIFT!"=="3" shift
  shift
  shift
  goto :arg_loop
)
set "MSG=[错误] 未知参数：%~1（可用：force / no-mysql / backup-data / --tag 镜像名=tag）"
echo !MSG!
goto :fail
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:arg_done
goto :deploy_start

REM ===================== raw argument value (bypass cmd '=' splitting) =====================
REM cmd splits UNQUOTED batch parameters at spaces and '=', so %3 cannot
REM carry values like name=tag or paths containing '=' or spaces. %* keeps
REM the original text; locate RAW_FLAG in it and return the verbatim remainder
REM (up to the next known flag when RAW_STOP=1), outer quotes stripped.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:raw_value
set "RAW_VALUE="
for /f "usebackq delims=" %%v in (`powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=$env:RAW_TAIL; $f=$env:RAW_FLAG; $ms=[regex]::Matches($t,'\S+'); $idx=-1; for($i=0;$i -lt $ms.Count;$i++){ if($ms[$i].Value.Trim([char]34) -ieq $f){ $idx=$i; break } }; if($idx -ge 0){ $start=$ms[$idx].Index+$ms[$idx].Length; $end=$t.Length; if($env:RAW_STOP){ for($j=$idx+1;$j -lt $ms.Count;$j++){ $v=$ms[$j].Value.Trim([char]34); if($v -ieq 'force' -or $v -ieq '--force' -or $v -ieq 'backup-data' -or $v -ieq '--backup-data' -or $v -ieq '--local'){ $end=$ms[$j].Index; break } } }; $val=$t.Substring($start,$end-$start).Trim(); if($val.Length -ge 2 -and $val[0] -eq [char]34 -and $val[$val.Length-1] -eq [char]34){ $val=$val.Substring(1,$val.Length-2) }; Write-Output $val }"`) do set "RAW_VALUE=%%v"
exit /b 0

REM ===================== parse --tag name=tag =====================
REM Whitelist: nginx / mysql / mongo / xqkeji (xqkeji maps to xqkeji/xqkeji).
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:parse_tag
set "TV=%~1"
if not defined TV (
  set "MSG=[错误] --tag 需要参数，形如 --tag mysql=8.0"
  echo !MSG!
  exit /b 1
)
set "TN="
set "TT="
for /f "tokens=1,* delims==" %%a in ("!TV!") do (
  set "TN=%%a"
  set "TT=%%b"
)
if not defined TT (
  set "MSG=[错误] --tag 格式应为 镜像名=tag，如 mysql=8.0（可用：nginx / mysql / mongo / xqkeji）"
  echo !MSG!
  exit /b 1
)
set "TAGOK=0"
for %%k in (nginx mysql mongo xqkeji) do if /i "!TN!"=="%%k" set "TAGOK=1"
if "!TAGOK!"=="0" (
  set "MSG=[错误] --tag 不支持的镜像名：!TN!（可用：nginx / mysql / mongo / xqkeji）"
  echo !MSG!
  exit /b 1
)
set "TAG_!TN!=!TT!"
set "MSG=[√] 已固定镜像版本：!TN!:!TT!"
echo !MSG!
exit /b 0

REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:deploy_start
echo ==============================================================
set "MSG= dnmmp 部署（Windows + Docker Desktop）"
echo !MSG!
set "MSG= docker + nginx + mysql + mongodb + php 集成开发环境"
echo !MSG!
echo ==============================================================
echo.

call :check_docker || goto :fail
call :ask_mysql
call :prepare_dirs || goto :fail
call :pull_images || goto :fail
call :backup_data || goto :fail
call :warn_db_upgrade
call :remove_old || goto :fail
call :ensure_network || goto :fail
call :make_ssl || goto :fail
call :run_containers || goto :fail
call :verify
call :summary
echo.
set "MSG=[√] 部署完成。"
echo !MSG!
pause
exit /b 0

:fail
echo.
set "MSG=部署未完成，请根据上面的错误处理后重新运行 win.bat。"
echo !MSG!
pause
exit /b 1

REM ===================== ask whether to install MySQL =====================
REM Default is install (Enter or y). n skips it; data\mysql is preserved.
REM win.bat no-mysql skips the prompt entirely (unattended opt-out).
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:ask_mysql
set "WITH_MYSQL=1"
if "%NO_MYSQL%"=="1" (
  set "WITH_MYSQL=0"
  set "MSG=按参数跳过 MySQL 容器（data\mysql 旧数据保留）"
  echo !MSG!
  exit /b 0
)
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:ask_mysql_prompt
set "MSG=是否安装 MySQL 容器？[Y/n]（默认安装）: "
set /p "=!MSG!" <nul
set "MYSQL_ANS="
set /p "MYSQL_ANS="
if "!MYSQL_ANS!"=="" exit /b 0
if /i "!MYSQL_ANS!"=="y" exit /b 0
if /i "!MYSQL_ANS!"=="n" (
  set "WITH_MYSQL=0"
  set "MSG=跳过 MySQL 容器（data\mysql 旧数据保留）"
  echo !MSG!
  exit /b 0
)
set "MSG=[警告] 请输入 y 或 n（直接回车默认安装）"
echo !MSG!
goto :ask_mysql_prompt

REM ===================== check Docker Desktop =====================
:check_docker
docker --version >nul 2>&1
if errorlevel 1 (
  set "MSG=[错误] 未找到 docker 命令。请先安装 Docker Desktop 并启动。"
  echo !MSG!
  exit /b 1
)
docker info >nul 2>&1
if errorlevel 1 (
  set "MSG=[错误] Docker 未在运行。请启动 Docker Desktop，待其就绪后重试。"
  echo !MSG!
  exit /b 1
)
set "DVER="
for /f "delims=" %%v in ('docker version --format "{{.Server.Version}}" 2^>nul') do set "DVER=%%v"
set "MSG=[√] Docker 服务端版本：!DVER!"
echo !MSG!
exit /b 0

REM ===================== prepare dirs and required config =====================
:prepare_dirs
for %%d in (code www log\nginx log\mongo log\php data\mongo etc\nginx\ssl etc\nginx\modules-enabled data\nginx\acme) do (
  if not exist "%BASE%\%%d" md "%BASE%\%%d"
)
if "%WITH_MYSQL%"=="1" for %%d in (log\mysql data\mysql) do (
  if not exist "%BASE%\%%d" md "%BASE%\%%d"
)
for %%f in (etc\nginx\nginx.conf etc\php\php.ini etc\mongo\mongodb.conf) do (
  if not exist "%BASE%\%%f" (
    set "MSG=[错误] 缺少 %%f，请在完整的 dnmmp 目录内运行 win.bat"
    echo !MSG!
    exit /b 1
  )
)
for %%d in (etc\nginx\conf.d) do (
  if not exist "%BASE%\%%d" (
    set "MSG=[错误] 缺少 %%d 目录，请在完整的 dnmmp 目录内运行 win.bat"
    echo !MSG!
    exit /b 1
  )
)
if "%WITH_MYSQL%"=="1" if not exist "%BASE%\etc\mysql" (
  set "MSG=[错误] 缺少 etc\mysql 目录，请在完整的 dnmmp 目录内运行 win.bat"
  echo !MSG!
  exit /b 1
)
exit /b 0

REM ===================== image reference (latest or pinned tag) =====================
REM %1 = full image name, %2 = short whitelist key; sets REF for the caller.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:image_ref
set "REF=%~1"
if defined TAG_%~2 set "REF=%~1:!TAG_%~2!"
exit /b 0

REM ===================== pull images (retry once, local fallback) =====================
:pull_images
set "IMG_LIST="
for %%i in (nginx mysql mongo xqkeji/xqkeji) do (
  if /i "%%i"=="mysql" (
    if "%WITH_MYSQL%"=="1" (
      for %%k in ("%%i") do call :image_ref "%%i" "%%~nk"
      set "IMG_LIST=!IMG_LIST! !REF!"
      call :pull_one "!REF!" || exit /b 1
    )
  ) else (
    for %%k in ("%%i") do call :image_ref "%%i" "%%~nk"
    set "IMG_LIST=!IMG_LIST! !REF!"
    call :pull_one "!REF!" || exit /b 1
  )
)
exit /b 0

REM ---- pull one image; output goes to a temp log so the Status line can be
REM ---- translated (for /f would swallow errorlevel). Retry once after 5s;
REM ---- if that fails but a local image exists, warn and continue with it.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:pull_one
set "MSG=拉取镜像 %~1"
echo !MSG!
set "PLOG=%TEMP%\dnmmp-pull-%RANDOM%.log"
docker pull %~1 > "!PLOG!" 2>&1
if errorlevel 1 (
  set "MSG=[警告] 拉取 %~1 失败，5 秒后重试"
  echo !MSG!
  timeout /t 5 >nul
  docker pull %~1 > "!PLOG!" 2>&1
  if errorlevel 1 (
    docker image inspect %~1 >nul 2>&1
    if not errorlevel 1 (
      set "MSG=[警告] 拉取仍失败，使用本地已有镜像 %~1 继续（可能不是最新版）"
      echo !MSG!
      del "!PLOG!" >nul 2>&1
      exit /b 0
    )
    set "MSG=[错误] 镜像 %~1 拉取失败且本地不存在。请检查网络，或在 Docker Desktop 配置可用的 registry-mirrors 后重试。"
    echo !MSG!
    del "!PLOG!" >nul 2>&1
    exit /b 1
  )
  set "MSG=[√] %~1 重试拉取成功"
  echo !MSG!
  del "!PLOG!" >nul 2>&1
  exit /b 0
)
findstr /c:"Image is up to date" "!PLOG!" >nul 2>&1
if not errorlevel 1 (
  set "MSG=[√] %~1 已是最新"
  echo !MSG!
)
findstr /c:"Downloaded newer image" "!PLOG!" >nul 2>&1
if not errorlevel 1 (
  set "MSG=[√] %~1 已更新到新版"
  echo !MSG!
)
del "!PLOG!" >nul 2>&1
exit /b 0

REM ===================== optional data\ backup before recreate =====================
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:backup_data
if not "%BACKUP_DATA%"=="1" exit /b 0
if not exist "%BASE%\data" (
  set "MSG=[警告] data\ 不存在，跳过备份"
  echo !MSG!
  exit /b 0
)
set "STAMP="
for /f "delims=" %%t in ('powershell -NoProfile -Command "Get-Date -Format yyyyMMdd-HHmmss"') do set "STAMP=%%t"
set "DEST=%BASE%\data.backup-!STAMP!"
set "MSG=备份 data\ 到 !DEST!（可能耗时，取决于数据量）"
echo !MSG!
xcopy "%BASE%\data" "!DEST!\" /e /i /h /q >nul
if errorlevel 1 (
  set "MSG=[错误] 备份 data\ 失败，中止部署。请检查磁盘空间与权限后重试。"
  echo !MSG!
  exit /b 1
)
set "MSG=[√] 备份完成：!DEST!"
echo !MSG!
exit /b 0

REM ===================== warn about latest-tag database upgrades =====================
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:warn_db_upgrade
set "DBFOUND=0"
for %%c in (mysql mongo) do (
  docker container inspect %%c >nul 2>&1
  if not errorlevel 1 set "DBFOUND=1"
)
if "!DBFOUND!"=="0" exit /b 0
set "MSG=[警告] mysql/mongo 镜像跟随 latest：跨大版本升级可能无法启动旧数据。担心请先备份（win.bat backup-data 自动备份 data\）；升坏可用 --tag mysql=<旧版> 重跑回退"
echo !MSG!
exit /b 0

REM ===================== remove existing containers (data preserved) =====================
:remove_old
for %%c in (nginx mysql mongo xqkeji) do (
  docker container inspect %%c >nul 2>&1
  if not errorlevel 1 (
    set "MSG=重新创建已存在的容器 %%c（数据库数据保留在 data\ 目录）"
    if /i "%%c"=="mysql" if "%WITH_MYSQL%"=="0" set "MSG=按选择移除已存在的 mysql 容器（数据保留在 data\mysql）"
    echo !MSG!
    docker rm -f %%c >nul 2>&1
  )
)
exit /b 0

REM ===================== ensure network (reuse if subnet matches) =====================
:ensure_network
docker network inspect xqkeji-net >nul 2>&1
if errorlevel 1 (
  docker network create --subnet 172.0.0.0/24 xqkeji-net >nul
  set "MSG=[√] 已创建网络 xqkeji-net（172.0.0.0/24）"
  echo !MSG!
  exit /b 0
)
set "SUBNET="
for /f "delims=" %%s in ('docker network inspect -f "{{range .IPAM.Config}}{{.Subnet}}{{end}}" xqkeji-net 2^>nul') do set "SUBNET=%%s"
if "!SUBNET!"=="172.0.0.0/24" (
  set "MSG=[√] 复用已存在的网络 xqkeji-net（172.0.0.0/24）"
  echo !MSG!
  exit /b 0
)
set "MSG=[警告] 已存在的 xqkeji-net 网段为 !SUBNET!，与 172.0.0.0/24 不符，重新创建"
echo !MSG!
docker network rm xqkeji-net >nul 2>&1
docker network create --subnet 172.0.0.0/24 xqkeji-net >nul
set "MSG=[√] 已创建网络 xqkeji-net（172.0.0.0/24）"
echo !MSG!
exit /b 0

REM ===================== local HTTPS certificate =====================
:make_ssl
set "SSL_DIR=%BASE%\etc\nginx\ssl"
set "CERT=%SSL_DIR%\local.pem"
set "KEY=%SSL_DIR%\local-key.pem"
if not exist "%SSL_DIR%" md "%SSL_DIR%"
if exist "%CERT%" if exist "%KEY%" (
  if not "%FORCE%"=="1" (
    set "MSG=[√] 已存在本地证书，跳过签发（强制重签：win.bat force）"
    echo !MSG!
    exit /b 0
  )
)
call :gen_mkcert && exit /b 0
call :gen_openssl && exit /b 0
set "MSG=[错误] 证书生成失败：mkcert 与 openssl 均不可用。"
echo !MSG!
set "MSG=       请安装 Git for Windows（自带 openssl），或手动把 mkcert.exe 放到 bin\ 后重试。"
echo !MSG!
exit /b 1

REM ---- mkcert primary: trusted local CA, browser green lock ----
:gen_mkcert
set "MKCERT=%BASE%\bin\mkcert.exe"
set "ARCH=amd64"
if /i "%PROCESSOR_ARCHITECTURE%"=="ARM64" set "ARCH=arm64"
set "MKCERT_URL=https://github.com/FiloSottile/mkcert/releases/download/v1.4.4/mkcert-v1.4.4-windows-%ARCH%.exe"
if not exist "%BASE%\bin" md "%BASE%\bin"
if exist "%MKCERT%" (
  "%MKCERT%" -CAROOT >nul 2>&1
  if errorlevel 1 del "%MKCERT%" >nul 2>&1
)
if not exist "%MKCERT%" (
  for /l %%i in (1,1,3) do (
    if not exist "%MKCERT%" (
      set "MSG=  下载 mkcert v1.4.4（windows-%ARCH%，第 %%i/3 次）..."
      echo !MSG!
      curl.exe -fsSL --retry 2 --max-time 120 -o "%MKCERT%" "%MKCERT_URL%" >nul 2>&1
      if exist "%MKCERT%" (
        "%MKCERT%" -CAROOT >nul 2>&1
        if errorlevel 1 del "%MKCERT%" >nul 2>&1
      )
      if not exist "%MKCERT%" timeout /t 3 >nul
    )
  )
)
if not exist "%MKCERT%" exit /b 1
set "MSG=使用 mkcert 本地 CA 签发受信任证书"
echo !MSG!
"%MKCERT%" -install >nul 2>&1
if errorlevel 1 (
  set "MSG=[警告] mkcert -install 未完全成功（装入信任库可能需更高权限），证书仍会生成"
  echo !MSG!
)
"%MKCERT%" -cert-file "%CERT%" -key-file "%KEY%" localhost 127.0.0.1 ::1 *.xqkeji.dev xqkeji.dev
if errorlevel 1 exit /b 1
if not exist "%CERT%" exit /b 1
if not exist "%KEY%" exit /b 1
set "MSG=[√] 证书：%CERT%"
echo !MSG!
set "MSG=[√] 私钥：%KEY%"
echo !MSG!
set "CAROOT="
for /f "delims=" %%c in ('"%MKCERT%" -CAROOT 2^>nul') do set "CAROOT=%%c"
if defined CAROOT (
  set "MSG=[√] 本地 CA 目录：!CAROOT!（mkcert -install 已尝试装入 Windows 信任库）"
  echo !MSG!
)
exit /b 0

REM ---- openssl fallback: self-signed, browser shows untrusted (fine for testing) ----
:gen_openssl
set "OPENSSL="
where openssl >nul 2>&1
if not errorlevel 1 set "OPENSSL=openssl"
if not defined OPENSSL if exist "%ProgramFiles%\Git\mingw64\bin\openssl.exe" set "OPENSSL=%ProgramFiles%\Git\mingw64\bin\openssl.exe"
if not defined OPENSSL if exist "%ProgramFiles%\Git\usr\bin\openssl.exe" set "OPENSSL=%ProgramFiles%\Git\usr\bin\openssl.exe"
if not defined OPENSSL exit /b 1
set "MSG=[警告] 改用 openssl 自签证书：浏览器会提示不受信任（测试无碍）"
echo !MSG!
set "CNF=%TEMP%\dnmmp-ssl-%RANDOM%.cnf"
> "%CNF%" (
  echo [req]
  echo distinguished_name=dn
  echo x509_extensions=v3
  echo prompt=no
  echo [dn]
  echo CN=localhost
  echo O=dnmmp local dev
  echo [v3]
  echo subjectAltName=@alt
  echo basicConstraints=CA:FALSE
  echo keyUsage=digitalSignature,keyEncipherment
  echo extendedKeyUsage=serverAuth
  echo [alt]
  echo DNS.1=localhost
  echo DNS.2=*.xqkeji.dev
  echo DNS.3=xqkeji.dev
  echo IP.1=127.0.0.1
  echo IP.2=::1
)
"%OPENSSL%" req -x509 -nodes -newkey rsa:2048 -days 825 -keyout "%KEY%" -out "%CERT%" -config "%CNF%" >nul 2>&1
set "RC=%errorlevel%"
del "%CNF%" >nul 2>&1
if not "%RC%"=="0" exit /b 1
if not exist "%CERT%" exit /b 1
if not exist "%KEY%" exit /b 1
set "MSG=[√] 证书：%CERT%"
echo !MSG!
set "MSG=[√] 私钥：%KEY%"
echo !MSG!
exit /b 0

REM ===================== start the four containers =====================
:run_containers
set "MSG=启动 nginx 容器"
echo !MSG!
call :image_ref nginx nginx
docker run -d --name nginx --restart=always ^
  --network xqkeji-net --ip 172.0.0.2 -p 80:80 -p 443:443 ^
  -v "%BASE%\www:/home/www" ^
  -v "%BASE%\log\nginx:/home/log" ^
  -v "%BASE%\etc\nginx\nginx.conf:/etc/nginx/nginx.conf" ^
  -v "%BASE%\etc\nginx\conf.d:/etc/nginx/conf.d" ^
  -v "%BASE%\etc\nginx\modules-enabled:/etc/nginx/modules-enabled" ^
  -v "%BASE%\etc\nginx\ssl:/etc/nginx/ssl:ro" ^
  -v "%BASE%\data\nginx\acme:/var/cache/nginx/acme" ^
  !REF! >nul
if errorlevel 1 (
  set "MSG=[错误] 启动 nginx 容器失败（常见原因：80/443 被占用，或 dnmmp 目录不在 Docker Desktop 共享盘）"
  echo !MSG!
  exit /b 1
)

if "%WITH_MYSQL%"=="0" goto :run_mongo
set "MSG=启动 mysql 容器"
echo !MSG!
call :image_ref mysql mysql
docker run -d --name mysql --restart=always ^
  --network xqkeji-net --ip 172.0.0.200 -p 3306:3306 ^
  -v "%BASE%\etc\mysql:/etc/mysql/conf.d" ^
  -v "%BASE%\log\mysql:/logs" ^
  -v "%BASE%\data\mysql:/var/lib/mysql" ^
  -e MYSQL_ROOT_PASSWORD=xqkeji.cn ^
  !REF! >nul
if errorlevel 1 (
  set "MSG=[错误] 启动 mysql 容器失败（常见原因：3306 被占用）"
  echo !MSG!
  exit /b 1
)

REM ---- mysql block above is skipped when WITH_MYSQL=0 ----
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:run_mongo
set "MSG=启动 mongo 容器"
echo !MSG!
call :image_ref mongo mongo
docker run -d --name mongo --restart=always ^
  --network xqkeji-net --ip 172.0.0.100 -p 27017:27017 ^
  -v "%BASE%\log\mongo:/home/log" ^
  -v "%BASE%\etc\mongo:/home/configdb" ^
  -v "%BASE%\data\mongo:/data/db" ^
  -e MONGO_INITDB_ROOT_USERNAME=root ^
  -e MONGO_INITDB_ROOT_PASSWORD=xqkeji.cn ^
  !REF! --config /home/configdb/mongodb.conf >nul
if errorlevel 1 (
  set "MSG=[错误] 启动 mongo 容器失败（常见原因：27017 被占用）"
  echo !MSG!
  exit /b 1
)

set "MSG=启动 xqkeji（php-fpm）容器"
echo !MSG!
call :image_ref xqkeji/xqkeji xqkeji
docker run -d --name xqkeji --restart=always ^
  --network xqkeji-net --ip 172.0.0.10 -p 9000:9000 ^
  -v "%BASE%\code:/home/code" ^
  -v "%BASE%\www:/home/www" ^
  -v "%BASE%\etc\php\php.ini:/usr/local/etc/php/php.ini" ^
  -v "%BASE%\log\php:/home/log" ^
  !REF! >nul
if errorlevel 1 (
  set "MSG=[错误] 启动 xqkeji 容器失败（常见原因：9000 被占用）"
  echo !MSG!
  exit /b 1
)
exit /b 0

REM ===================== verify site reachability =====================
:verify
where curl.exe >nul 2>&1
if errorlevel 1 (
  set "MSG=[警告] 未找到 curl，跳过站点连通性检查"
  echo !MSG!
  exit /b 0
)
for /l %%i in (1,1,30) do (
  curl.exe -fsSk -o nul --max-time 3 https://127.0.0.1/ >nul 2>&1
  if not errorlevel 1 (
    set "MSG=[√] 站点已可访问：https://127.0.0.1/（80 自动跳转 443）"
    echo !MSG!
    exit /b 0
  )
  timeout /t 1 >nul
)
set "MSG=[警告] 30 秒内 https://127.0.0.1/ 未响应，请检查：docker ps 与 docker logs nginx"
echo !MSG!
exit /b 0

REM ===================== print status and connection info =====================
:summary
echo.
docker ps --filter "network=xqkeji-net" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
echo.
set "MSG=站点目录：%BASE%\www\default"
echo !MSG!
set "MSG=访问地址：https://127.0.0.1/（http://127.0.0.1/ 自动跳转 https）"
echo !MSG!
if "%WITH_MYSQL%"=="1" (
  set "MSG=MySQL   ：127.0.0.1:3306   root / xqkeji.cn"
) else (
  set "MSG=MySQL   ：本次未安装（data\mysql 旧数据保留；需要时重跑 win.bat 并确认安装）"
)
echo !MSG!
set "MSG=MongoDB ：127.0.0.1:27017  root / xqkeji.cn"
echo !MSG!
set "MSG=PHP-FPM ：127.0.0.1:9000   容器内 172.0.0.10:9000"
echo !MSG!
set "MSG=数据目录：%BASE%\data"
echo !MSG!
set "MSG=日志目录：%BASE%\log"
echo !MSG!
set "MSG=使用镜像：!IMG_LIST!"
echo !MSG!
echo.
set "MSG=容器已设置 --restart=always，Docker 启动后会自动运行。"
echo !MSG!
set "MSG=常用命令：win.bat start 启动 / win.bat stop 停止（Linux/macOS：./start.sh / ./stop.sh）"
echo !MSG!
set "MSG=自动升级：win.bat upgrade（Linux/macOS：./upgrade.sh）"
echo !MSG!
set "MSG=子域名用 win.bat site <name> 自动登记（nginx 配置 + hosts + 重载），例如：win.bat site crm"
echo !MSG!
exit /b 0

REM ===================== add-site: register one local site =====================
REM win.bat site <name> [project-dir]
REM
REM The Windows counterpart of bin/add-site.sh: writes etc\nginx\conf.d\<name>.conf,
REM then reloads nginx in its container. The domain is asked interactively: the
REM default <name>.xqkeji.dev keeps the local path (mkcert cert + 127.0.0.1 hosts
REM entry); any other domain switches to ACME (Let's Encrypt) auto-issuance via
REM the nginx acme module and skips hosts. Does NOT redeploy anything, so it is
REM safe to run on a live env.
REM
REM Idempotent: an existing <name>.conf is never overwritten, a domain already
REM claimed by another vhost is not claimed twice, and a hosts entry that already
REM resolves the domain is not appended again. default.conf is never touched.
REM
REM The project must live under www\ : that is the only directory mounted into
REM the nginx and php containers (as /home/www), so the vhost root is written as
REM a CONTAINER path, not a Windows path.
REM
REM fast-admin's post-create hook calls this automatically when it finds win.bat
REM next to the project. Inside the php container it cannot be found (the dnmmp
REM root is not mounted there), so the hook prints this command instead.
REM ---- keep the lines above this label 100% ASCII: cmd.exe locates a
REM ---- CALL/GOTO target label by byte offset inside a UTF-8 batch file,
REM ---- and the Chinese text elsewhere in this file makes that offset
REM ---- drift, so execution can land a few lines ABOVE the label. Whatever
REM ---- sits there then runs, so it has to stay a harmless ASCII remark.
REM ----
REM ----
REM ----
:add_site
set "NAME=%~2"
REM cmd splits unquoted paths at '=' and spaces, so the project path is taken
REM verbatim from the raw argument tail %* (everything after the site name).
set "RAW_TAIL=%*"
set "RAW_FLAG=%~2"
set "RAW_STOP="
set "RAW_VALUE="
call :raw_value
set "PROJ_ARG=!RAW_VALUE!"
if not defined NAME goto :site_usage
REM Validation goes through PowerShell, not findstr: findstr's regex character
REM classes are case-INsensitive ([a-z] matches CRM), and piping a variable into
REM it is unsafe -- the left side of a pipe runs in a child cmd that re-parses
REM the expanded text, so a name like a&b really does execute b. The name is
REM handed over as an environment variable, so it is never part of the command
REM text and cannot inject anything.
set "AS_NAME=%NAME%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "if($env:AS_NAME -match '^[A-Za-z0-9][A-Za-z0-9-]*$'){exit 0}else{exit 1}"
if errorlevel 1 goto :site_bad_name
if defined PROJ_ARG (
  for %%i in ("%PROJ_ARG%") do set "PROJ=%%~fi"
) else (
  set "PROJ=%BASE%\www\%NAME%"
)
set "DOCROOT=%PROJ%\www"
if not exist "%DOCROOT%" goto :site_no_docroot
REM Host www\ == container /home/www/, so only the part below www\ is usable.
REM OrdinalIgnoreCase because a user may type the path in a different case.
set "AS_PROJ=%PROJ%"
set "AS_WWW=%BASE%\www\"
set "REL="
for /f "delims=" %%r in ('powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:AS_PROJ; $b=$env:AS_WWW; if($p.StartsWith($b,[System.StringComparison]::OrdinalIgnoreCase)){ $p.Substring($b.Length).Replace([char]92,[char]47) }"') do set "REL=%%r"
if not defined REL goto :site_outside
set "CONTAINER_ROOT=/home/www/%REL%/www"
REM Sites go in www\<name>, not inside www\default: the default vhost's root IS
REM /home/www/default, so a project nested there gets a second, unintended entry
REM point (https://127.0.0.1/<sub>/...). Warn only - the vhost still works.
set "NESTED="
if /i "!REL:~0,8!"=="default/" set "NESTED=1"
if defined NESTED (
  set "SUB=!REL:default/=!"
  set "MSG=[警告] 项目放在 www\default 下面（!REL!）：默认站点的 root 就是 /home/www/default，同一份代码还能从 https://127.0.0.1/!SUB!/ 访问到；约定是放在 %BASE%\www\%NAME%"
  echo !MSG!
)
REM PHP backend, interactive choice with the same env-var override as bin/add-site.sh:
REM   fpm (default, Enter)  nginx fastcgi_pass -> php-fpm inside the xqkeji container
REM   rr                    nginx proxy_pass   -> a per-site RoadRunner container named rr-<site>
REM One rr process can only serve one site: RR registers the http plugin exactly
REM once, its Init() reads a single "http" config section, and the endure container
REM has no named-instance mechanism, so an "http.<name>:" key is never parsed.
REM So rr means one container per site, created lazily right below.
REM :site_pick_backend owns the choice: env override first, prompt when nothing was
REM pinned, then normalize (Enter / redirected stdin -> fpm).
call :site_pick_backend
if errorlevel 1 goto :site_bad_backend
if not defined RR_IMAGE set "RR_IMAGE=xqkeji/rr-xqkeji"
set "RR_CREATED="
set "RR_IP="
set "CONF=%BASE%\etc\nginx\conf.d\%NAME%.conf"
set "HOSTS_FILE=%SystemRoot%\System32\drivers\etc\hosts"
REM Override for tests / non-standard Windows directories.
if defined ADD_SITE_HOSTS set "HOSTS_FILE=%ADD_SITE_HOSTS%"
REM Interactive domain choice (parity with bin/add-site.sh): Enter keeps the
REM default <name>.xqkeji.dev local path (mkcert + hosts); any other domain
REM switches to ACME auto-issuance. ADD_SITE_DOMAIN overrides without asking.
REM set /p with redirected stdin returns at once leaving DOMAIN unset, which
REM falls back to the default -- the equivalent of the sh [ -t 0 ] guard.
REM The prompt text goes through MSG (Chinese on a command line mis-parses
REM under chcp 65001); the set /p prompt itself stays ASCII.
if defined ADD_SITE_DOMAIN (
  set "DOMAIN=!ADD_SITE_DOMAIN!"
) else (
  set "MSG=站点域名 [默认 %NAME%.xqkeji.dev]（回车用默认；其它域名将用 ACME 自动签发证书）："
  echo !MSG!
  set "DOMAIN="
  set /p "DOMAIN=> "
  if not defined DOMAIN set "DOMAIN=%NAME%.xqkeji.dev"
)
REM Validate + lowercase + strip whitespace via PowerShell (env-var handover,
REM no interpolation into the command text). Invalid input produces no output,
REM leaving DOMAIN unset.
set "AS_DOMAIN_IN=!DOMAIN!"
set "DOMAIN="
for /f "delims=" %%d in ('powershell -NoProfile -ExecutionPolicy Bypass -Command "$d=($env:AS_DOMAIN_IN -replace '\s',''); if($d -match '^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$'){ $d.ToLower() }"') do set "DOMAIN=%%d"
if not defined DOMAIN goto :site_bad_domain
REM mkcert covers *.xqkeji.dev and the apex xqkeji.dev itself -> local path.
set "AS_DOMAIN=!DOMAIN!"
set "LOCAL_MODE="
powershell -NoProfile -ExecutionPolicy Bypass -Command "if($env:AS_DOMAIN -eq 'xqkeji.dev' -or $env:AS_DOMAIN.EndsWith('.xqkeji.dev')){exit 0}else{exit 1}"
if not errorlevel 1 set "LOCAL_MODE=1"
echo ==============================================================
if defined LOCAL_MODE (
  set "MSG= 添加本地站点：%DOMAIN%"
) else (
  set "MSG= 添加公网域名站点：%DOMAIN%（ACME 自动签发证书）"
)
echo !MSG!
echo ==============================================================
REM rr: create/attach this site's RoadRunner container before the vhost is
REM written (prepare also runs when the conf already exists, so a deleted
REM container comes back on the next run).
if not "!BACKEND!"=="rr" goto :site_rr_done
call :site_rr_prepare
if errorlevel 1 goto :site_fail
:site_rr_done
call :site_check_existing
if defined SKIP_CONF goto :site_hosts
if defined LOCAL_MODE (
  call :site_write_conf
) else (
  call :site_acme_mounts
  if errorlevel 1 goto :site_fail
  call :site_acme_base
  call :site_write_conf
)
call :site_reload
if errorlevel 1 goto :site_fail
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_hosts
if not defined LOCAL_MODE goto :site_dns_note
call :site_add_hosts
call :site_report
exit /b 0
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_dns_note
set "MSG=[提示] 公网域名不写 hosts：请确保 %DOMAIN% 的 DNS A 记录已指向本机公网 IP，且 80 端口公网可达"
echo !MSG!
call :site_report
exit /b 0

REM ===================== helper :site_check_existing =====================
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_check_existing
set "SKIP_CONF="
if exist "%CONF%" (
  set "MSG=[跳过] 配置已存在，不覆盖：%CONF%"
  echo !MSG!
  REM An existing vhost keeps the backend it was generated with, so say which one
  REM it is instead of silently ignoring the requested switch.
  set "CONF_BACKEND=fpm"
  findstr /c:"# PHP backend: rr" "%CONF%" >nul 2>&1
  if not errorlevel 1 set "CONF_BACKEND=rr"
  if not "!CONF_BACKEND!"=="!BACKEND!" (
    set "MSG=[警告] 该配置是 !CONF_BACKEND! 后端生成的，本次未改动。切换后端：删掉该文件后重跑（rr 需 set ADD_SITE_BACKEND=rr）"
    echo !MSG!
  )
  set "SKIP_CONF=1"
  goto :eof
)
findstr /i /m /c:"%DOMAIN%" "%BASE%\etc\nginx\conf.d\*.conf" >nul 2>&1
if not errorlevel 1 (
  set "MSG=[跳过] %DOMAIN% 已被 conf.d 里其它配置使用，不再重复添加"
  echo !MSG!
  set "SKIP_CONF=1"
)
goto :eof

REM ===================== helper :site_rr_prepare =====================
REM rr backend: this site's own RoadRunner container, created lazily so an
REM fpm-only env never even pulls the image. The config file belongs to the
REM project (.rr.yaml at the site root) because the image CMD reads
REM /var/www/html/.rr.yaml and the site root is mounted exactly there.
REM RR_IP / RR_CREATED feed :site_write_conf and the :site_reload rollback.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_rr_prepare
if exist "%PROJ%\psr-worker.php" goto :site_rr_yaml
set "MSG=[错误] rr 后端要求项目根有 psr-worker.php（RoadRunner 的 worker 桥接），%PROJ% 里没有"
echo !MSG!
exit /b 1
:site_rr_yaml
if exist "%PROJ%\.rr.yaml" goto :site_rr_vendor
set "MSG=[错误] rr 后端要求项目根有 .rr.yaml：容器按镜像 CMD 读 /var/www/html/.rr.yaml，%PROJ% 里没有"
echo !MSG!
exit /b 1
:site_rr_vendor
if exist "%PROJ%\vendor\autoload.php" goto :site_rr_docker
set "MSG=[错误] 项目依赖没装，先在 php 容器里执行：docker exec xqkeji composer install -d /home/www/%REL%"
echo !MSG!
exit /b 1
:site_rr_docker
docker info >nul 2>&1
if errorlevel 1 (
  set "MSG=[错误] Docker 未运行，请先启动 Docker 再添加 rr 站点"
  echo !MSG!
  exit /b 1
)
docker network inspect xqkeji-net >nul 2>&1
if errorlevel 1 (
  set "MSG=[错误] 缺少网络 xqkeji-net，请先运行 win.bat 部署环境"
  echo !MSG!
  exit /b 1
)
REM An existing container keeps its address: regenerating the vhost must not move
REM the site to a different IP.
docker container inspect rr-%NAME% >nul 2>&1
if errorlevel 1 goto :site_rr_alloc
set "RR_IP="
for /f "delims=" %%i in ('docker inspect -f "{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}" rr-%NAME% 2^>nul') do set "RR_IP=%%i"
if not defined RR_IP (
  set "MSG=[错误] rr-%NAME% 没有挂在 xqkeji-net 上，取不到地址：请先 docker rm -f rr-%NAME% 再重跑"
  echo !MSG!
  exit /b 1
)
set "MSG=[√] 复用已存在的 rr-%NAME%（!RR_IP!:8080）"
echo !MSG!
exit /b 0
:site_rr_alloc
REM First free 172.0.0.x from 11 up, read from the live network (10 is the fpm
REM container, 2 nginx, 100 mongo, 200 mysql). The JSON is parsed by PowerShell
REM instead of a Go template: cmd quoting around {{...}} is fragile, and the
REM command text only ever sees fixed literals.
set "RR_IP="
REM Carets are NOT escapes inside the double-quoted -Command string: cmd passes
REM them through verbatim, PowerShell then fails to parse and RR_IP stays empty.
REM So the command below is written pipe-free and redirect-free instead.
for /f "delims=" %%i in ('powershell -NoProfile -ExecutionPolicy Bypass -Command "$used=@(); $txt=(docker network inspect xqkeji-net) -join ''; if($txt.Length -gt 2){ $j=ConvertFrom-Json $txt; if($j.Containers){ $used=@($j.Containers.PSObject.Properties.Value.IPv4Address) } }; for($n=11;$n -le 250;$n++){ if($used -notcontains ('172.0.0.'+$n+'/24')){ '172.0.0.'+$n; break } }"') do set "RR_IP=%%i"
if not defined RR_IP (
  set "MSG=[错误] 172.0.0.11-172.0.0.250 没有空闲地址，无法给 %NAME% 分配 rr 容器 IP"
  echo !MSG!
  exit /b 1
)
docker image inspect %RR_IMAGE% >nul 2>&1
if errorlevel 1 (
  set "MSG=拉取镜像 %RR_IMAGE%"
  echo !MSG!
  docker pull %RR_IMAGE% >nul 2>&1
  if errorlevel 1 (
    set "MSG=[错误] 镜像 %RR_IMAGE% 拉取失败：请检查网络，或手工 docker pull 后重跑"
    echo !MSG!
    exit /b 1
  )
)
set "MSG=启动 rr-%NAME% 容器（!RR_IP!:8080）"
echo !MSG!
REM rr-xqkeji is the xqkeji image plus the rr binary, so the mount table matches the
REM fpm container: code/ and log/php keep the same container paths. Only the site
REM root moves to /var/www/html; static files stay on the nginx side (/home/www).
docker run -d --name rr-%NAME% --restart=always ^
  --network xqkeji-net --ip !RR_IP! ^
  -v "%PROJ%:/var/www/html" ^
  -v "%BASE%\code:/home/code" ^
  -v "%BASE%\etc\php\php.ini:/usr/local/etc/php/php.ini" ^
  -v "%BASE%\log\php:/home/log" ^
  %RR_IMAGE% >nul
if errorlevel 1 (
  set "MSG=[错误] 启动 rr-%NAME% 容器失败，详见 docker logs rr-%NAME%"
  echo !MSG!
  exit /b 1
)
REM Created in this run: :site_reload removes it again if nginx -t fails.
set "RR_CREATED=1"
exit /b 0

REM ===================== helper :site_write_conf =====================
REM Written line by line with >> instead of one parenthesized block: outside a
REM block the regex parentheses need no escaping, only ^ | & do. The two literal
REM ! in ssl_ciphers must be ^^! because delayed expansion is on -- a single !
REM silently eats "!aNULL:" as if it were a variable name.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_write_conf
if exist "%CONF%" del "%CONF%" >nul 2>&1
> "%CONF%" echo # Generated by win.bat site for %DOMAIN% -- edit freely.
>> "%CONF%" echo # Re-running win.bat site never overwrites an existing file.
>> "%CONF%" echo # PHP backend: %BACKEND%
>> "%CONF%" echo server {
>> "%CONF%" echo 	listen       443 ssl;
>> "%CONF%" echo 	server_name  %DOMAIN%;
>> "%CONF%" echo 	error_log  /home/log/%NAME%.log;
>> "%CONF%" echo.
if defined LOCAL_MODE (
>> "%CONF%" echo 	ssl_certificate     /etc/nginx/ssl/local.pem;
>> "%CONF%" echo 	ssl_certificate_key /etc/nginx/ssl/local-key.pem;
) else (
>> "%CONF%" echo 	acme_certificate letsencrypt;
>> "%CONF%" echo 	ssl_certificate     $acme_certificate;
>> "%CONF%" echo 	ssl_certificate_key $acme_certificate_key;
>> "%CONF%" echo 	ssl_certificate_cache max=2;
)
>> "%CONF%" echo 	ssl_protocols       TLSv1.2 TLSv1.3;
>> "%CONF%" echo 	ssl_ciphers         HIGH:^^!aNULL:^^!MD5;
>> "%CONF%" echo 	ssl_session_cache   shared:SSL:10m;
>> "%CONF%" echo 	ssl_session_timeout 10m;
>> "%CONF%" echo.
>> "%CONF%" echo 	root    "%CONTAINER_ROOT%";
set "MSG=	# 禁止 asset 与 upload 目录里的 php 被执行，必须排在下面的 php 处理之前"
>> "%CONF%" echo !MSG!
>> "%CONF%" echo 	location ~* ^^/(?:asset^|upload)/.*\.(?:php\d?^|phtml\d?^|phar)$ {
>> "%CONF%" echo 		deny all;
>> "%CONF%" echo 	}
>> "%CONF%" echo 	location / {
>> "%CONF%" echo 		index  index.html index.htm index.php;
>> "%CONF%" echo 		autoindex  off;
>> "%CONF%" echo 		try_files $uri $uri/ /index.php?_url=$uri^&$args;
>> "%CONF%" echo 	}
if not "!BACKEND!"=="rr" goto :site_php_fpm
REM rr: plain HTTP reverse proxy to the site's RoadRunner container. Host must be
REM forwarded (RR builds the absolute URI from it); PATH_INFO is not needed
REM because the framework routes on REQUEST_URI.
REM proxy_pass needs the trailing $request_uri: the try_files above internally
REM rewrites to /index.php, and without it RR would receive the REWRITTEN uri,
REM which the framework cannot route ("The request url:/index.php not found").
>> "%CONF%" echo 	# rr backend: container rr-%NAME% at !RR_IP!:8080, plain HTTP proxy (not fastcgi)
>> "%CONF%" echo 	location ~ \.php(.*)$  {
>> "%CONF%" echo 		try_files		$uri = 404;
>> "%CONF%" echo 		proxy_pass     http://!RR_IP!:8080$request_uri;
>> "%CONF%" echo 		proxy_http_version 1.1;
>> "%CONF%" echo 		proxy_set_header Host              $host;
>> "%CONF%" echo 		proxy_set_header X-Real-IP         $remote_addr;
>> "%CONF%" echo 		proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
>> "%CONF%" echo 		proxy_set_header X-Forwarded-Proto $scheme;
>> "%CONF%" echo 		proxy_connect_timeout 30s;
>> "%CONF%" echo 		proxy_send_timeout    300s;
>> "%CONF%" echo 		proxy_read_timeout    300s;
>> "%CONF%" echo 	}
>> "%CONF%" echo }
set "MSG=[√] 已生成 %CONF%"
echo !MSG!
exit /b 0
:site_php_fpm
>> "%CONF%" echo 	location ~ \.php(.*)$  {
>> "%CONF%" echo 		try_files		$uri = 404;
>> "%CONF%" echo 		fastcgi_pass   172.0.0.10:9000;
>> "%CONF%" echo 		fastcgi_index  index.php;
>> "%CONF%" echo 		fastcgi_split_path_info  ^^((?U).+\.php)(/?.+)$;
>> "%CONF%" echo 		fastcgi_param  SCRIPT_FILENAME  $document_root$fastcgi_script_name;
>> "%CONF%" echo 		fastcgi_param  PATH_INFO  $fastcgi_path_info;
>> "%CONF%" echo 		fastcgi_param  PATH_TRANSLATED  $document_root$fastcgi_path_info;
>> "%CONF%" echo 		include        fastcgi_params;
>> "%CONF%" echo 	}
>> "%CONF%" echo }
set "MSG=[√] 已生成 %CONF%"
echo !MSG!
exit /b 0

REM ===================== helper :site_acme_mounts =====================
REM An nginx container deployed by an older win.bat lacks the ACME mounts:
REM the generated files would be invisible inside it, so refuse early.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_acme_mounts
docker container inspect nginx >nul 2>&1
if errorlevel 1 exit /b 0
set "MOUNTS="
for /f "delims=" %%m in ('docker inspect -f "{{range .Mounts}}{{.Destination}} {{end}}" nginx 2^>nul') do set "MOUNTS=%%m"
set "AS_MOUNTS=!MOUNTS!"
powershell -NoProfile -ExecutionPolicy Bypass -Command "if($env:AS_MOUNTS -like '*/etc/nginx/modules-enabled*'){exit 0}else{exit 1}"
if errorlevel 1 (
  set "MSG=[错误] nginx 容器缺少 ACME 挂载（旧版部署），请先重新部署（win.bat），再添加公网域名站点"
  echo !MSG!
  exit /b 1
)
exit /b 0

REM ===================== helper :site_acme_base =====================
REM First ACME site only: main-level load_module snippet + http-level issuer
REM (conf.d is included inside http, so the issuer file belongs there).
REM Existing files are never overwritten. ACMOD_NEW / ACISS_NEW mark what this
REM run created so :site_reload can remove them again if nginx -t fails.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_acme_base
set "ACMOD_NEW="
set "ACISS_NEW="
if not exist "%BASE%\etc\nginx\modules-enabled" md "%BASE%\etc\nginx\modules-enabled"
set "AMOD=%BASE%\etc\nginx\modules-enabled\acme.conf"
if not exist "%AMOD%" (
  > "%AMOD%" echo load_module /usr/lib/nginx/modules/ngx_http_acme_module.so;
  set "ACMOD_NEW=1"
  set "MSG=[√] 已生成 %AMOD%"
  echo !MSG!
)
set "AISS=%BASE%\etc\nginx\conf.d\acme-issuer.conf"
if not exist "%AISS%" (
  > "%AISS%" echo # Generated by win.bat site -- ACME issuer shared by all ACME sites.
  set "MSG=# 127.0.0.11 是 Docker 内置 DNS；state_path 挂载在宿主机 data/nginx/acme，"
  >> "%AISS%" echo !MSG!
  set "MSG=# 容器重建不丢账户密钥与已签证书（避免撞 Let's Encrypt 速率限制）。"
  >> "%AISS%" echo !MSG!
  >> "%AISS%" echo resolver 127.0.0.11 valid=30s ipv6=off;
  >> "%AISS%" echo acme_issuer letsencrypt {
  >> "%AISS%" echo     uri https://acme-v02.api.letsencrypt.org/directory;
  >> "%AISS%" echo     state_path /var/cache/nginx/acme;
  >> "%AISS%" echo     accept_terms_of_service;
  >> "%AISS%" echo }
  >> "%AISS%" echo acme_shared_zone zone=ngx_acme_shared:1M;
  set "ACISS_NEW=1"
  set "MSG=[√] 已生成 %AISS%"
  echo !MSG!
)
exit /b 0

REM ===================== helper :site_reload =====================
REM Only a RUNNING nginx container can be tested and reloaded. A failed -t means
REM the new file is removed again, so a typo can never take the other sites down.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_reload
docker container inspect nginx >nul 2>&1
if errorlevel 1 (
  set "MSG=nginx 容器不存在，下次 win.bat 部署会直接使用新配置"
  echo !MSG!
  exit /b 0
)
set "RUNNING="
for /f "delims=" %%s in ('docker inspect -f "{{.State.Running}}" nginx 2^>nul') do set "RUNNING=%%s"
if not "!RUNNING!"=="true" (
  set "MSG=nginx 容器当前没有运行，下次启动会直接使用新配置"
  echo !MSG!
  exit /b 0
)
docker exec nginx nginx -t
if errorlevel 1 (
  del "%CONF%" >nul 2>&1
  if defined ACMOD_NEW del "%AMOD%" >nul 2>&1
  if defined ACISS_NEW del "%AISS%" >nul 2>&1
  REM A container created by this run is rolled back too, so a broken vhost never
  REM leaves a resident worker nobody proxies to.
  if defined RR_CREATED (
    docker rm -f rr-%NAME% >nul 2>&1
    set "MSG=[√] 已删除本次新建的容器 rr-%NAME%"
    echo !MSG!
  )
  set "MSG=[错误] nginx 自检未通过，已删除刚生成的配置，原有站点未受影响。若报 ngx_http_acme_module.so 找不到，说明镜像太旧：请重新部署（win.bat）拉取新镜像"
  echo !MSG!
  exit /b 1
)
docker exec nginx nginx -s reload
if errorlevel 1 (
  set "MSG=[警告] 重载失败，请手动执行：docker exec nginx nginx -s reload"
  echo !MSG!
  exit /b 0
)
set "MSG=[√] 已通知 nginx 重新加载配置"
echo !MSG!
exit /b 0

REM ===================== helper :site_add_hosts =====================
REM hosts is append-only here: the domain is looked up as an exact hostname
REM token (comments stripped, every name on a line compared), so a line for
REM othercrm.xqkeji.dev does not count as a hit for crm.xqkeji.dev.
REM Writing hosts needs admin: try directly first, and only on "access denied"
REM ask for one UAC elevation.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_add_hosts
call :site_hosts_apply
set "RC=!errorlevel!"
if "!RC!"=="2" (
  set "MSG=[跳过] hosts 里已有 %DOMAIN% 的解析，不重复添加"
  echo !MSG!
  exit /b 0
)
if "!RC!"=="0" (
  set "MSG=[√] hosts 已添加：127.0.0.1 %DOMAIN%"
  echo !MSG!
  exit /b 0
)
call :site_hosts_elevate
call :site_hosts_apply
set "RC=!errorlevel!"
if "!RC!"=="2" (
  set "MSG=[√] hosts 已添加（提权后）：127.0.0.1 %DOMAIN%"
  echo !MSG!
  exit /b 0
)
set "MSG=[警告] 无法写入 hosts（需要管理员权限）。请手动加一行：127.0.0.1 %DOMAIN%"
echo !MSG!
set "MSG=        文件：%HOSTS_FILE%"
echo !MSG!
exit /b 0

REM ===================== helper :site_hosts_apply =====================
REM exit 2 = already resolved, 0 = appended, 3 = denied/failed. Domain and path
REM are passed as environment variables rather than interpolated, so an
REM apostrophe in the Windows profile path cannot break out of the script text.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_hosts_apply
set "AS_DOMAIN=%DOMAIN%"
set "AS_HOSTS=%HOSTS_FILE%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$d=$env:AS_DOMAIN; $p=$env:AS_HOSTS; $hit=$false; if(Test-Path -LiteralPath $p){ foreach($l in (Get-Content -LiteralPath $p)){ $t=($l -split '#')[0].Trim(); if($t){ $f=$t -split '\s+'; for($i=1;$i -lt $f.Count;$i++){ if($f[$i] -eq $d){ $hit=$true } } } } }; if($hit){ exit 2 }; try{ Add-Content -LiteralPath $p -Value ('127.0.0.1 '+$d) -Encoding ASCII -ErrorAction Stop; exit 0 }catch{ exit 3 }"
set "RC=!errorlevel!"
exit /b !RC!

REM ===================== helper :site_hosts_elevate =====================
REM One UAC prompt running a one-line script from the system temp dir. A file is
REM used instead of an inline -Command because the nested quoting of
REM Start-Process plus Add-Content is not survivable in batch. Deleted afterwards.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_hosts_elevate
set "PS1=%TEMP%\dnmmp-add-host.ps1"
> "%PS1%" echo Add-Content -LiteralPath "%HOSTS_FILE%" -Value "127.0.0.1 %DOMAIN%" -Encoding ASCII
set "MSG=写入 hosts 需要管理员权限，正在请求提权（会弹出 UAC 确认框）..."
echo !MSG!
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','%PS1%'" >nul 2>&1
del "%PS1%" >nul 2>&1
exit /b 0

REM ===================== helper :site_report =====================
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_report
echo ==============================================================
set "MSG= 站点目录：%DOCROOT%（容器内 %CONTAINER_ROOT%）"
echo !MSG!
if not "!BACKEND!"=="rr" goto :site_report_backend_done
set "MSG= PHP 后端：rr（容器 rr-%NAME%，!RR_IP!:8080；配置 %PROJ%\.rr.yaml = 容器内 /var/www/html/.rr.yaml）"
echo !MSG!
set "MSG= 改 .rr.yaml 要重启容器才生效（RR 不热加载）：docker restart rr-%NAME%；日志：docker logs rr-%NAME%"
echo !MSG!
:site_report_backend_done
set "MSG= 访问地址：https://%DOMAIN%/（http 会被 301 跳到 https）"
echo !MSG!
if defined LOCAL_MODE (
  if exist "%BASE%\etc\nginx\ssl\local.pem" (
    set "MSG= 证书由 ssl.sh / win.bat 生成，已覆盖 *.xqkeji.dev，无需重签"
  ) else (
    set "MSG=[警告] 未找到 etc\nginx\ssl\local.pem，请先运行 win.bat 签发证书，否则 nginx 起不来"
  )
) else (
  set "MSG= 证书由 nginx ACME 模块自动向 Let's Encrypt 签发并续期（首次需几秒到几十秒；前提：80 端口公网可达；进度见 docker logs nginx）"
)
echo !MSG!
echo ==============================================================
exit /b 0

REM ===================== add-site usage / errors =====================
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_usage
set "MSG=用法：win.bat site <name> [project-dir]"
echo !MSG!
set "MSG=      域名交互选择：默认 <name>.xqkeji.dev（本地证书 + hosts），其它域名用 ACME 自动签发 Let's Encrypt 证书（需公网 DNS 与 80 端口）"
echo !MSG!
set "MSG=      PHP 后端交互选择（回车用 fpm，即 nginx 反代 xqkeji 容器的 php-fpm）；非交互环境不提问，用 set ADD_SITE_BACKEND=rr 显式选本站点独立的 RoadRunner 容器"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_pick_backend
set "BACKEND=fpm"
if defined ADD_SITE_BACKEND set "BACKEND=%ADD_SITE_BACKEND%"
REM Prompt only when the environment pinned nothing. Redirected stdin makes set /p
REM return at once leaving BACKEND empty, and the normalizer below turns that back
REM into fpm -- the equivalent of the sh [ -t 0 ] guard in bin/add-site.sh.
if not defined ADD_SITE_BACKEND (
  set "MSG=PHP 后端 [fpm/rr]（回车用 fpm；rr 要求项目根有 psr-worker.php 与 .rr.yaml，一站一容器）："
  echo !MSG!
  set "BACKEND="
  set /p "BACKEND=> "
)
REM Trim whitespace + lowercase via PowerShell (same effect as the sh tr), empty -> fpm.
set "AS_BACKEND_IN=!BACKEND!"
set "BACKEND="
for /f "delims=" %%b in ('powershell -NoProfile -ExecutionPolicy Bypass -Command "$b=($env:AS_BACKEND_IN -replace '\s','').ToLower(); if($b){$b}else{'fpm'}"') do set "BACKEND=%%b"
if not "!BACKEND!"=="fpm" if not "!BACKEND!"=="rr" exit /b 1
exit /b 0
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_bad_backend
set "MSG=[错误] PHP 后端只能是 fpm 或 rr（交互输入或 ADD_SITE_BACKEND），当前是：%BACKEND%"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_bad_name
set "MSG=[错误] 站点名只能包含字母、数字和连字符，且以字母或数字开头：%NAME%"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_bad_domain
REM The raw input is NOT echoed back: it is unvalidated user text and could
REM contain quotes that break out of the set "MSG=..." quoting.
set "MSG=[错误] 域名格式不正确（应为字母、数字、连字符组成的多级域名，如 crm.example.com）"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_no_docroot
set "MSG=[错误] 找不到站点入口目录：%DOCROOT%"
echo !MSG!
set "MSG=       请先把项目创建好，或用第三个参数指定项目目录"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_outside
set "MSG=[错误] 项目必须放在 %BASE%\www 下，nginx/php 容器只挂载了 www：%PROJ%"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:site_fail
exit /b 1

REM ===================== create a project (win.bat new) =====================
REM win.bat new <name> [project-dir] -- one command for what used to be three:
REM   1. composer create-project inside the php container, with the mongo
REM      answers piped to the skeleton install hook,
REM   2. the site registration, done by CALLing :add_site with exactly the
REM      argument shape a user would type, so no vhost/hosts/rr logic is
REM      duplicated here.
REM The step this removes is going back to the host by hand: the hook looks for
REM win.bat next to the project, cannot find it inside the container (only www\
REM is mounted) and prints this very command instead.
REM app\composer\Install.php asks five questions with plain readline() calls.
REM readline() returns false at EOF, so piping nothing silently takes every
REM default -- and the default host localhost is the php container itself, which
REM has no mongo, so the hook's retry loop never ends. Hence the answers always
REM come from the live environment: the mongo container's address plus its
REM MONGO_INITDB_ROOT_* variables (its Config.Cmd string root:xxxxxx is mongosh's
REM own connection string, not a credential). The answer file is written with LF
REM endings on purpose: readline() splits a CRLF line into the value plus one
REM empty read, which shifts every answer one question down (observed, and the
REM hook's trim() cannot undo it).
REM MONGO_HOST overrides the address (bare host, the port stays MONGO_PORT),
REM NEW_DB the database name (default <name>_db), NEW_PACKAGE the skeleton
REM package, NEW_DRY_RUN=1 prints the commands instead of running them.
REM ADD_SITE_BACKEND / ADD_SITE_DOMAIN are read by :add_site as usual.
REM bin\new.sh is the Linux/macOS twin.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_project
set "NAME=%~2"
set "RAW_TAIL=%*"
set "RAW_FLAG=%~2"
set "RAW_STOP="
set "RAW_VALUE="
call :raw_value
set "PROJ_ARG=!RAW_VALUE!"
if not defined NAME goto :new_usage
set "AS_NAME=%NAME%"
powershell -NoProfile -ExecutionPolicy Bypass -Command "if($env:AS_NAME -match '^[A-Za-z0-9][A-Za-z0-9-]*$'){exit 0}else{exit 1}"
if errorlevel 1 goto :site_bad_name
if not exist "%BASE%\www" goto :new_no_www
if defined PROJ_ARG (
  for %%i in ("%PROJ_ARG%") do set "PROJ=%%~fi"
) else (
  set "PROJ=%BASE%\www\%NAME%"
)
set "AS_PROJ=%PROJ%"
set "AS_WWW=%BASE%\www\"
set "REL="
for /f "delims=" %%r in ('powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:AS_PROJ; $b=$env:AS_WWW; if($p.StartsWith($b,[System.StringComparison]::OrdinalIgnoreCase)){ $p.Substring($b.Length).Replace([char]92,[char]47) }"') do set "REL=%%r"
if not defined REL goto :site_outside
set "CONTAINER_DIR=/home/www/%REL%"
set "PACKAGE=xqkeji/fast-admin"
if defined NEW_PACKAGE set "PACKAGE=!NEW_PACKAGE!"
set "DB_NAME=%NAME%_db"
if defined NEW_DB set "DB_NAME=!NEW_DB!"
if not defined MONGO_PORT set "MONGO_PORT=27017"
REM Backend before the heavy work: the rr branch runs one extra composer install
REM inside the container. Same subroutine as :add_site, so the wording matches.
call :site_pick_backend
if errorlevel 1 goto :site_bad_backend
mkdir "%PROJ%" >nul 2>&1
set "HAS_FILE="
for /f "delims=" %%f in ('dir /a /b /s "%PROJ%" 2^>nul') do set "HAS_FILE=1"
if defined HAS_FILE goto :new_not_empty
docker info >nul 2>&1
if errorlevel 1 goto :new_no_docker
set "PHP_RUN="
for /f "delims=" %%i in ('docker inspect -f "{{.State.Running}}" xqkeji 2^>nul') do set "PHP_RUN=%%i"
if not "!PHP_RUN!"=="true" goto :new_no_php
set "MONGO_IP="
if defined MONGO_HOST (
  set "MONGO_IP=!MONGO_HOST!"
  set "MSG= mongo 地址用 MONGO_HOST 指定的 !MONGO_IP!:!MONGO_PORT!"
  echo !MSG!
) else (
  for /f "delims=" %%i in ('docker inspect -f "{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}" mongo 2^>nul') do set "MONGO_IP=%%i"
  if not defined MONGO_IP goto :new_no_mongo
)
set "MONGO_USER="
set "MONGO_PASS="
for /f "delims=" %%e in ('docker inspect -f "{{range .Config.Env}}{{println .}}{{end}}" mongo 2^>nul') do (
  set "ENV_LINE=%%e"
  call :new_mongo_env
)
set "NEW_A1=!MONGO_IP!"
set "NEW_A2=!MONGO_PORT!"
set "NEW_A3=!DB_NAME!"
set "NEW_A4=!MONGO_USER!"
set "NEW_A5=!MONGO_PASS!"
set "NEW_ANS=%TEMP%\dnmmp-new-answers-%RANDOM%.txt"
if defined NEW_DRY_RUN goto :new_dry_run
REM Five answers, LF separated, handed over as environment variables so no value
REM is ever part of the command text. The -join needs its own parentheses: -join
REM binds looser than +, so without them the separator is two line feeds and every
REM answer lands one prompt late.
powershell -NoProfile -ExecutionPolicy Bypass -Command "[IO.File]::WriteAllText($env:NEW_ANS,((@($env:NEW_A1,$env:NEW_A2,$env:NEW_A3,$env:NEW_A4,$env:NEW_A5) -join [char]10)) + [char]10)"
call :new_probe || goto :new_failed
set "MSG=在 php 容器里创建项目：!PACKAGE! -> xqkeji:!CONTAINER_DIR!"
echo !MSG!
docker exec -i xqkeji composer create-project !PACKAGE! !CONTAINER_DIR! < "!NEW_ANS!"
if errorlevel 1 goto :new_create_failed
del "!NEW_ANS!" >nul 2>&1
call :new_verify || goto :new_no_index
if not "!BACKEND!"=="rr" goto :new_site
set "MSG=rr 后端：在容器里安装项目依赖"
echo !MSG!
docker exec xqkeji composer install -d !CONTAINER_DIR! --no-interaction
if errorlevel 1 goto :new_deps_failed
:new_site
set "MSG=登记站点"
echo !MSG!
REM Hand the chosen backend down; otherwise :add_site would ask the same question again.
set "ADD_SITE_BACKEND=!BACKEND!"
call :add_site site "!NAME!" "!PROJ!"
if errorlevel 1 goto :new_failed
echo ==============================================================
set "MSG= 项目目录：!PROJ!（容器内 !CONTAINER_DIR!）"
echo !MSG!
set "MSG= 数据库：!MONGO_IP!:!MONGO_PORT!，库名 !DB_NAME!（钩子把答案原样写进 config\container.php）"
echo !MSG!
set "MSG= 进容器：docker exec -it xqkeji bash ；依赖日志：docker logs xqkeji"
echo !MSG!
echo ==============================================================
exit /b 0
REM ===================== helper :new_mongo_env =====================
REM One env line of the mongo container. Both keys are 27 characters with the
REM '=', so the same offset strips either prefix.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_mongo_env
if "!ENV_LINE:~0,27!"=="MONGO_INITDB_ROOT_USERNAME=" set "MONGO_USER=!ENV_LINE:~27!"
if "!ENV_LINE:~0,27!"=="MONGO_INITDB_ROOT_PASSWORD=" set "MONGO_PASS=!ENV_LINE:~27!"
exit /b 0
REM ===================== helper :new_probe =====================
REM The pre-flight must run BEFORE create-project: the hook's retry loop is an
REM unbounded while(true), and an unreachable address fed into it never comes
REM back (a bare readline() is not covered by --no-interaction either). The check
REM is the framework's own: a MongoDB Manager plus listCollections, run by the php
REM container so it tests the route the project will actually take. The DSN goes in
REM as an argument because with php -r the argv[0] slot holds "Standard input code".
REM A timeout below the driver's 30s default keeps a dead mongo from stalling the
REM script. exit /b 1 means "definitely unreachable"; a broken php or driver in the
REM image only warns, because that is not the project's problem.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_probe
set "PROBE_AUTH="
if defined MONGO_USER set "PROBE_AUTH=!MONGO_USER!:!MONGO_PASS!@"
set "PROBE_DSN=mongodb://!PROBE_AUTH!!MONGO_IP!:!MONGO_PORT!/?serverSelectionTimeoutMS=800"
set "PROBE_OUT=%TEMP%\dnmmp-new-probe-%RANDOM%.txt"
docker exec xqkeji php -d display_errors=0 -r "try{$m=new MongoDB\Driver\Manager($argv[1]);$m->executeCommand('admin',new MongoDB\Driver\Command(['listCollections'=>1]));echo 'PROBE_OK';}catch(Throwable $e){echo 'PROBE_FAIL '.$e->getMessage();exit(1);}" "!PROBE_DSN!" > "!PROBE_OUT!" 2>&1
set "PROBE_RC=!ERRORLEVEL!"
findstr /m /c:"PROBE_OK" "!PROBE_OUT!" >nul 2>&1
if not errorlevel 1 goto :new_probe_done
type "!PROBE_OUT!"
del "!PROBE_OUT!" >nul 2>&1
if not "!PROBE_RC!"=="1" goto :new_probe_warn
set "MSG=[错误] 容器里连不上 mongo（!MONGO_IP!:!MONGO_PORT!）：骨架的安装钩子会卡在重试循环里出不来，所以这里先拦住。请确认 mongo 容器在跑（win.bat start、docker logs mongo），mongo 不在本环境就用 set MONGO_HOST=<地址> 后重跑"
echo !MSG!
exit /b 1
:new_probe_warn
set "MSG=[警告] mongo 预检没能执行（容器里的 php 或 mongodb 扩展有问题？），继续创建项目"
echo !MSG!
del "!PROBE_OUT!" >nul 2>&1
exit /b 0
:new_probe_done
del "!PROBE_OUT!" >nul 2>&1
exit /b 0
REM ===================== helper :new_verify =====================
REM Checks the host-side files: config\container.php is what the app reads, and
REM the answers only land there if the hook's question order is still the one this
REM script feeds. Failures are warnings -- a project with a wrong config is still
REM a project, and fixing one line is cheaper than re-running a download.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_verify
if not exist "%PROJ%\www\index.php" exit /b 1
if not exist "%PROJ%\config\container.php" goto :new_verify_skip
findstr /m /c:"!MONGO_IP!" "%PROJ%\config\container.php" >nul 2>&1
if errorlevel 1 (
  set "MSG=[警告] config\container.php 里没有 !MONGO_IP!：mongo 地址可能没喂进去，请核对项目里 app\composer\Install.php 的提问顺序"
  echo !MSG!
)
findstr /m /c:"!DB_NAME!" "%PROJ%\config\container.php" >nul 2>&1
if errorlevel 1 (
  set "MSG=[警告] config\container.php 的 database 不是 !DB_NAME!：库名参数可能没喂进去，手工核对 !PROJ!\config\container.php"
  echo !MSG!
)
:new_verify_skip
exit /b 0
REM ===================== new usage / errors =====================
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_dry_run
echo NEW_DRY_RUN：只打印将要执行的命令，不创建任何东西
echo docker exec -i xqkeji composer create-project !PACKAGE! !CONTAINER_DIR!
echo 依次喂给安装钩子的五个答案：
echo   !NEW_A1!
echo   !NEW_A2!
echo   !NEW_A3!
echo   !NEW_A4!
echo   !NEW_A5!
if "!BACKEND!"=="rr" echo docker exec xqkeji composer install -d !CONTAINER_DIR! --no-interaction
REM The backend is already decided above, so the printed command pins it: running
REM it verbatim must not ask the question a second time.
echo set ADD_SITE_BACKEND=!BACKEND! ^& win.bat site !NAME! "!PROJ!"
del "!NEW_ANS!" >nul 2>&1
exit /b 0
:new_usage
set "MSG=用法：win.bat new <name> [project-dir]"
echo !MSG!
set "MSG=      在 php 容器里创建 xqkeji 项目（mongo 参数自动喂给安装钩子），建完调用 win.bat site 登记站点"
echo !MSG!
set "MSG=      project-dir 默认 %BASE%\www\<name>，必须放在 www\ 下（容器只挂载了 www）"
echo !MSG!
set "MSG=      例：win.bat new app1"
echo !MSG!
set "MSG=      PHP 后端交互选择（回车 fpm），set ADD_SITE_BACKEND=rr 直接指定本站点独立的 RoadRunner 容器；NEW_DB 改库名（默认 <name>_db）；NEW_DRY_RUN=1 只看命令"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_no_www
set "MSG=[错误] 缺少 %BASE%\www，请先运行 win.bat 部署环境"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_not_empty
set "MSG=[错误] %PROJ% 不是空目录：composer create-project 只接受空目录，已建好的站点用 win.bat site %NAME%"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_no_docker
set "MSG=[错误] Docker 未运行，请先启动 Docker Desktop 再创建项目"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_no_php
set "MSG=[错误] 容器 xqkeji 没有在运行：先执行 win.bat start 或 win.bat"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_no_mongo
set "MSG=[错误] 取不到 mongo 容器的地址（没部署 mongo 容器？）：先用 win.bat 部署环境，或用 set MONGO_HOST=<地址> 指定"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_create_failed
set "MSG=[错误] composer create-project 失败，原因见上面的输出；半成品目录不会自动删：del /q /s %PROJ%"
echo !MSG!
del "!NEW_ANS!" >nul 2>&1
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_deps_failed
set "MSG=[错误] 依赖安装失败：docker exec xqkeji composer install -d !CONTAINER_DIR!"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_no_index
set "MSG=[错误] 创建后找不到站点入口 %PROJ%\www\index.php：进容器看产物 docker exec xqkeji ls -l !CONTAINER_DIR!"
echo !MSG!
exit /b 1
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:new_failed
exit /b 1

REM ===================== start / stop installed containers =====================
REM win.bat start / win.bat stop -- operate on whichever of the four containers
REM exist (no state file); a missing mysql is normal when it was not installed.
REM start also ensures xqkeji-net exists. data\ is never touched.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:start_env
call :check_docker || goto :fail
call :ensure_network || goto :fail
set "FOUND=0"
for %%c in (nginx mysql mongo xqkeji) do (
  docker container inspect %%c >nul 2>&1
  if not errorlevel 1 (
    set "FOUND=1"
    docker start %%c >nul
    if errorlevel 1 (
      set "MSG=[错误] 启动 %%c 失败（常见原因：端口被占用），详见 docker logs %%c"
      echo !MSG!
      goto :fail
    )
    set "MSG=[√] 已启动 %%c"
    echo !MSG!
  ) else (
    set "MSG=跳过 %%c（容器不存在；MySQL 未安装属正常，其余请先运行 win.bat 部署）"
    echo !MSG!
  )
)
REM Site-level RoadRunner containers (one per site, named rr-<site>) are created
REM by "win.bat site" and are not in the fixed list above; enumerate them from the
REM network instead of keeping a second registry.
for /f "delims=" %%c in ('docker ps -a --filter "network=xqkeji-net" --format "{{.Names}}" 2^>nul ^| findstr /r /b "rr-"') do (
  set "FOUND=1"
  docker start %%c >nul
  if errorlevel 1 (
    set "MSG=[错误] 启动 %%c 失败（常见原因：端口被占用），详见 docker logs %%c"
    echo !MSG!
    goto :fail
  )
  set "MSG=[√] 已启动 %%c"
  echo !MSG!
)
if "!FOUND!"=="0" (
  set "MSG=[错误] 未找到任何 dnmmp 容器，请先运行 win.bat 部署。"
  echo !MSG!
  goto :fail
)
docker ps --filter "network=xqkeji-net" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
set "MSG=访问地址：https://127.0.0.1/（http://127.0.0.1/ 自动跳转 https）"
echo !MSG!
pause
exit /b 0

REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:stop_env
call :check_docker || goto :fail
set "FOUND=0"
for %%c in (nginx mysql mongo xqkeji) do (
  docker container inspect %%c >nul 2>&1
  if not errorlevel 1 (
    set "FOUND=1"
    docker stop %%c >nul
    if errorlevel 1 (
      set "MSG=[错误] 停止 %%c 失败，请手动执行：docker stop %%c"
      echo !MSG!
      goto :fail
    )
    set "MSG=[√] 已停止 %%c"
    echo !MSG!
  ) else (
    set "MSG=跳过 %%c（容器不存在）"
    echo !MSG!
  )
)
REM See :start_env: rr-<site> containers are enumerated from the network.
for /f "delims=" %%c in ('docker ps -a --filter "network=xqkeji-net" --format "{{.Names}}" 2^>nul ^| findstr /r /b "rr-"') do (
  set "FOUND=1"
  docker stop %%c >nul
  if errorlevel 1 (
    set "MSG=[错误] 停止 %%c 失败，请手动执行：docker stop %%c"
    echo !MSG!
    goto :fail
  )
  set "MSG=[√] 已停止 %%c"
  echo !MSG!
)
if "!FOUND!"=="0" (
  set "MSG=[错误] 未找到任何 dnmmp 容器，请先运行 win.bat 部署。"
  echo !MSG!
  goto :fail
)
docker ps -a --filter "network=xqkeji-net" --format "table {{.Names}}\t{{.Status}}"
set "MSG=数据保留在 %BASE%\data，重新启动执行 win.bat start"
echo !MSG!
pause
exit /b 0

REM ===================== database backup / import =====================
REM win.bat backup          dump mysql (if installed) + mongo, compressed
REM win.bat import <file>   restore one backup file (type read from filename)
REM Compression/decompression happens INSIDE the containers (mysqldump|gzip,
REM mongodump --archive --gzip; both official images ship these tools), so the
REM Windows host needs no gzip. Files: backup\YYYY-MM\YYYY-MM-DD-HHMMSS-*.gz.
REM Restore overwrites same-named data (mongo --drop; mysql dump has DROP TABLE).
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:db_backup
call :check_docker || goto :fail
set "DBFOUND=0"
call :db_backup_one mysql || goto :fail
call :db_backup_one mongo || goto :fail
if "!DBFOUND!"=="0" (
  set "MSG=[错误] 未找到任何数据库容器，请先运行 win.bat 部署。"
  echo !MSG!
  goto :fail
)
set "MSG=[√] 备份目录：%BASE%\backup（导入：win.bat import 备份文件）"
echo !MSG!
pause
exit /b 0

REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:db_backup_one
docker container inspect %~1 >nul 2>&1
if errorlevel 1 (
  set "MSG=跳过 %~1（容器不存在；MySQL 未安装属正常）"
  echo !MSG!
  exit /b 0
)
set "RUN="
for /f "delims=" %%r in ('docker inspect -f "{{.State.Running}}" %~1 2^>nul') do set "RUN=%%r"
if not "!RUN!"=="true" (
  set "MSG=[错误] %~1 容器未在运行，请先执行 win.bat start"
  echo !MSG!
  exit /b 1
)
set "STAMP="
for /f "delims=" %%t in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd-HHmmss"') do set "STAMP=%%t"
set "YM=!STAMP:~0,7!"
if not exist "%BASE%\backup\!YM!" md "%BASE%\backup\!YM!"
set "DBFOUND=1"
if /i "%~1"=="mysql" (
  set "FILE=%BASE%\backup\!YM!\!STAMP!-mysql.sql.gz"
  set "MSG=备份 MySQL（全部库）到 !FILE!"
  echo !MSG!
  docker exec mysql bash -c "set -o pipefail; mysqldump -uroot -p\"$MYSQL_ROOT_PASSWORD\" --all-databases --single-transaction --routines --triggers --events | gzip" > "!FILE!"
) else (
  set "FILE=%BASE%\backup\!YM!\!STAMP!-mongo.archive.gz"
  set "MSG=备份 MongoDB（整实例 archive）到 !FILE!"
  echo !MSG!
  docker exec mongo bash -c "set -o pipefail; mongodump --username \"$MONGO_INITDB_ROOT_USERNAME\" --password \"$MONGO_INITDB_ROOT_PASSWORD\" --authenticationDatabase admin --archive --gzip" > "!FILE!"
)
if errorlevel 1 (
  del /q "!FILE!" >nul 2>&1
  set "MSG=[错误] %~1 备份失败（详见上方输出），可用 docker logs %~1 排查"
  echo !MSG!
  exit /b 1
)
set "FSIZE="
for %%A in ("!FILE!") do set "FSIZE=%%~zA"
if "!FSIZE!"=="0" (
  del /q "!FILE!" >nul 2>&1
  set "MSG=[错误] %~1 备份产出为空，已删除半成品"
  echo !MSG!
  exit /b 1
)
set "MSG=[√] %~1 备份完成：!FILE!（!FSIZE! 字节）"
echo !MSG!
exit /b 0

REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:db_import
call :check_docker || goto :fail
if "%~2"=="" goto :db_import_usage
set "FILE=%~2"
if not exist "!FILE!" (
  set "MSG=[错误] 找不到备份文件：!FILE!"
  echo !MSG!
  goto :fail
)
set "FSIZE="
for %%A in ("!FILE!") do set "FSIZE=%%~zA"
if "!FSIZE!"=="0" (
  set "MSG=[错误] 备份文件为空：!FILE!"
  echo !MSG!
  goto :fail
)
set "BN=%~nx2"
set "DB="
if not "!BN:mysql=!"=="!BN!" set "DB=mysql"
if not defined DB if not "!BN:mongo=!"=="!BN!" set "DB=mongo"
if not defined DB if /i "!BN:~-4!"==".sql" set "DB=mysql"
if not defined DB if /i "!BN:~-7!"==".sql.gz" set "DB=mysql"
if not defined DB if /i "!BN:~-8!"==".archive" set "DB=mongo"
if not defined DB if /i "!BN:~-11!"==".archive.gz" set "DB=mongo"
if not defined DB (
  set "MSG=[错误] 无法识别备份类型：!BN!（文件名需含 mysql/mongo，或以 .sql/.sql.gz/.archive/.archive.gz 结尾）"
  echo !MSG!
  goto :fail
)
set "GZ="
if /i "!BN:~-3!"==".gz" set "GZ=1"
docker container inspect !DB! >nul 2>&1
if errorlevel 1 (
  set "MSG=[错误] !DB! 容器不存在（MySQL 未安装属正常），请先运行 win.bat 部署"
  echo !MSG!
  goto :fail
)
set "RUN="
for /f "delims=" %%r in ('docker inspect -f "{{.State.Running}}" !DB! 2^>nul') do set "RUN=%%r"
if not "!RUN!"=="true" (
  set "MSG=[错误] !DB! 容器未在运行，请先执行 win.bat start"
  echo !MSG!
  goto :fail
)
set "MSG=导入 !DB!：!FILE!（整库还原，同名数据会被覆盖）"
echo !MSG!
if "!DB!"=="mysql" (
  if defined GZ (
    docker exec -i mysql bash -c "set -o pipefail; gunzip -c | mysql -uroot -p\"$MYSQL_ROOT_PASSWORD\"" < "!FILE!"
  ) else (
    docker exec -i mysql bash -c "exec mysql -uroot -p\"$MYSQL_ROOT_PASSWORD\"" < "!FILE!"
  )
) else (
  if defined GZ (
    docker exec -i mongo bash -c "mongorestore --username \"$MONGO_INITDB_ROOT_USERNAME\" --password \"$MONGO_INITDB_ROOT_PASSWORD\" --authenticationDatabase admin --archive --gzip --drop" < "!FILE!"
  ) else (
    docker exec -i mongo bash -c "mongorestore --username \"$MONGO_INITDB_ROOT_USERNAME\" --password \"$MONGO_INITDB_ROOT_PASSWORD\" --authenticationDatabase admin --archive --drop" < "!FILE!"
  )
)
if errorlevel 1 (
  set "MSG=[错误] 导入失败（详见上方输出），可用 docker logs !DB! 排查"
  echo !MSG!
  goto :fail
)
set "MSG=[√] 导入完成：!FILE!"
echo !MSG!
pause
exit /b 0

REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:db_import_usage
set "MSG=用法：win.bat import 备份文件（文件名含 mysql/mongo，或以 .sql/.sql.gz/.archive/.archive.gz 结尾）"
echo !MSG!
goto :fail

REM ===================== upgrade: hand off to bin\upgrade.ps1 =====================
REM win.bat upgrade [force] [backup-data] [--local <zip>]
REM cmd.exe reads batch files by byte offset, so the handoff MUST stay on ONE
REM parsed line: upgrade.ps1 may overwrite win.bat itself while powershell is
REM running (powershell parses its whole script first, so that side is safe).
REM After powershell returns, exit /b runs from the same already-parsed line
REM and cmd never reads another byte of the replaced file.
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:upgrade_handoff
set "UP_ARGS="
set "UP_ZIP="
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:up_arg_loop
if "%~2"=="" goto :up_run
if /i "%~2"=="force" (
  set "UP_ARGS=!UP_ARGS! -Force"
  shift
  goto :up_arg_loop
)
if /i "%~2"=="--force" (
  set "UP_ARGS=!UP_ARGS! -Force"
  shift
  goto :up_arg_loop
)
if /i "%~2"=="backup-data" (
  set "UP_ARGS=!UP_ARGS! -BackupData"
  shift
  goto :up_arg_loop
)
if /i "%~2"=="--backup-data" (
  set "UP_ARGS=!UP_ARGS! -BackupData"
  shift
  goto :up_arg_loop
)
if /i "%~2"=="--local" (
  REM cmd splits unquoted paths at '=' and spaces, so the value is taken
  REM verbatim from the raw argument tail %* instead of the tokenized %3.
  REM Everything up to the next known flag belongs to the path.
  set "RAW_TAIL=%*"
  set "RAW_FLAG=--local"
  set "RAW_STOP=1"
  set "RAW_VALUE="
  call :raw_value
  set "UP_ZIP=!RAW_VALUE!"
  if not defined UP_ZIP (
    set "MSG=[错误] --local 需要参数：源码 zip 的路径"
    echo !MSG!
    goto :fail
  )
  shift
  goto :up_local_skip
)
set "MSG=[错误] 未知参数：%~2（可用：force / backup-data / --local <zip>）"
echo !MSG!
goto :fail
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:up_local_skip
if "%~2"=="" goto :up_arg_loop
if /i "%~2"=="force" goto :up_arg_loop
if /i "%~2"=="--force" goto :up_arg_loop
if /i "%~2"=="backup-data" goto :up_arg_loop
if /i "%~2"=="--backup-data" goto :up_arg_loop
if /i "%~2"=="--local" goto :up_arg_loop
shift
goto :up_local_skip
REM ---- keep the lines above this label 100% ASCII (see :add_site).
REM ----
REM ----
:up_run
if not exist "%BASE%\bin\upgrade.ps1" (
  set "MSG=[错误] 缺少 bin\upgrade.ps1，请在完整的 dnmmp 目录内运行 win.bat upgrade。"
  echo !MSG!
  goto :fail
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%BASE%\bin\upgrade.ps1" -Base "%BASE%" !UP_ARGS! & exit /b !errorlevel!

REM ===================== remote backup: hand off to remote-backup.sh =====================
REM 异地备份由 remote-backup.sh（bash + rclone）实现，Windows 需 Git Bash。
REM 把参数透传给脚本：win.bat backup-remote -> bash remote-backup.sh backup-push。
REM rclone 免预装：首次进入此处会自动下载 windows 版到 bin\rclone.exe（SHA256 校验）。
:rb_check_bash
where bash >nul 2>&1
if errorlevel 1 (
  set "MSG=[错误] 异地备份需要 Git Bash（bash 命令）。请安装 Git for Windows 并确保 bash 在 PATH 中。"
  echo !MSG!
  exit /b 1
)
if not exist "%BASE%\remote-backup.sh" (
  set "MSG=[错误] 缺少 remote-backup.sh，请在完整的 dnmmp 目录内运行。"
  echo !MSG!
  exit /b 1
)
call :ensure_rclone || exit /b 1
exit /b 0

REM ---- rclone bootstrap: fixed version, download + SHA256 verify + unzip ----
REM 版本与 remote-backup.sh / dnmmp 约定一致；下载失败提示手动放置 bin\rclone.exe。
:ensure_rclone
set "RCLONE_EXE=%BASE%\bin\rclone.exe"
if exist "%RCLONE_EXE%" (
  "%RCLONE_EXE%" version >nul 2>&1
  if not errorlevel 1 exit /b 0
  del "%RCLONE_EXE%" >nul 2>&1
)
set "RCLONE_VER=1.76.0"
set "ARCH=amd64"
if /i "%PROCESSOR_ARCHITECTURE%"=="ARM64" set "ARCH=arm64"
if /i "%PROCESSOR_ARCHITECTURE%"=="x86" set "ARCH=386"
set "RCLONE_ZIP=rclone-v!RCLONE_VER!-windows-!ARCH!.zip"
set "RCLONE_URL=https://downloads.rclone.org/v!RCLONE_VER!/!RCLONE_ZIP!"
set "RCLONE_SUMS=https://downloads.rclone.org/v!RCLONE_VER!/SHA256SUMS"
set "RCLONE_TMP=%TEMP%\dnmmp-rclone-!RCLONE_VER!-!ARCH!"
if not exist "%BASE%\bin" md "%BASE%\bin"
if not exist "!RCLONE_TMP!" md "!RCLONE_TMP!"
for /l %%i in (1,1,3) do (
  if not exist "%RCLONE_EXE%" (
    set "MSG=  下载 rclone v!RCLONE_VER!（windows-!ARCH!，第 %%i/3 次，SHA256 校验）..."
    echo !MSG!
    curl.exe -fsSL --retry 2 --max-time 300 -o "!RCLONE_TMP!\!RCLONE_ZIP!" "!RCLONE_URL!" >nul 2>&1
    if exist "!RCLONE_TMP!\!RCLONE_ZIP!" (
      curl.exe -fsSL --retry 2 --max-time 60 -o "!RCLONE_TMP!\SHA256SUMS" "!RCLONE_SUMS!" >nul 2>&1
      powershell -NoProfile -ExecutionPolicy Bypass -Command "$ErrorActionPreference='Stop'; $d='!RCLONE_TMP!\'; $z='!RCLONE_ZIP!'; $want=(Get-Content ($d+'SHA256SUMS') | Where-Object { $_ -match ('  '+$z+'$') } | Select-Object -First 1) -split '\s+' | Select-Object -First 1; if (-not $want) { exit 1 }; $got=(Get-FileHash ($d+$z) -Algorithm SHA256).Hash.ToLowerInvariant(); if ($want.ToLowerInvariant() -ne $got) { exit 1 }; $x=Join-Path $d 'x'; if (Test-Path $x) { Remove-Item -Recurse -Force $x }; Expand-Archive -LiteralPath ($d+$z) -DestinationPath $x -Force; $b=Get-ChildItem -Recurse -File $x | Where-Object { $_.Name -eq 'rclone.exe' } | Select-Object -First 1; if (-not $b) { exit 1 }; Copy-Item -LiteralPath $b.FullName -Destination '%RCLONE_EXE%' -Force"
    )
    if exist "%RCLONE_EXE%" (
      "%RCLONE_EXE%" version >nul 2>&1
      if errorlevel 1 del "%RCLONE_EXE%" >nul 2>&1
    )
    if not exist "%RCLONE_EXE%" timeout /t 3 >nul
  )
)
if not exist "%RCLONE_EXE%" (
  set "MSG=[错误] rclone 自动下载失败。请手动下载 rclone.exe 放到 bin\ 后重试（官网 https://rclone.org/downloads/）。"
  echo !MSG!
  exit /b 1
)
set "MSG=[√] rclone 已就位：bin\rclone.exe（异地备份可用）"
echo !MSG!
exit /b 0

:rb_backup_push
call :rb_check_bash || goto :fail
bash "%BASE%\remote-backup.sh" backup-push
exit /b !errorlevel!

:rb_restore
call :rb_check_bash || goto :fail
if "%~2"=="" (
  echo 用法：win.bat import-remote 远端路径（如 2026-11/lnmp-mongo_xxx-mongo.archive.gz）
  exit /b 1
)
bash "%BASE%\remote-backup.sh" restore %~2
exit /b !errorlevel!

:rb_init
call :rb_check_bash || goto :fail
bash "%BASE%\remote-backup.sh" init
exit /b !errorlevel!

:rb_list
call :rb_check_bash || goto :fail
bash "%BASE%\remote-backup.sh" list
exit /b !errorlevel!

:rb_verify
call :rb_check_bash || goto :fail
bash "%BASE%\remote-backup.sh" verify
exit /b !errorlevel!

:rb_prune
call :rb_check_bash || goto :fail
bash "%BASE%\remote-backup.sh" prune
exit /b !errorlevel!

REM ===================== upload directory backup: hand off to upload-backup.sh =====================
REM 上传目录备份由 upload-backup.sh（bash + tar）实现，Windows 需 Git Bash。
REM 自动扫描 www 下所有项目的 upload/asset 目录，不写死项目名。
:check_upload_bash
where bash >nul 2>&1
if errorlevel 1 (
  set "MSG=[错误] 上传目录备份需要 Git Bash（bash 命令）。请安装 Git for Windows 并确保 bash 在 PATH 中。"
  echo !MSG!
  exit /b 1
)
if not exist "%BASE%\upload-backup.sh" (
  set "MSG=[错误] 缺少 upload-backup.sh，请在完整的 dnmmp 目录内运行。"
  echo !MSG!
  exit /b 1
)
exit /b 0

:upload_backup
call :check_upload_bash || goto :fail
bash "%BASE%\upload-backup.sh" backup
exit /b !errorlevel!

:upload_restore
call :check_upload_bash || goto :fail
if "%~2"=="" (
  set "MSG=用法：win.bat restore-upload 归档文件 [--force] [目标目录]"
  echo !MSG!
  exit /b 1
)
bash "%BASE%\upload-backup.sh" restore "%~2" %~3 %~4
exit /b !errorlevel!
