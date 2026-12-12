#!/bin/bash

# NapCat Shell 安装脚本 —— 懒大猫服务器专用版
# 用法：bash ldm_napcat_install.sh [-y] [-p <安装目录>]
#       curl -fsSL 'http://39.106.102.162:9800/napcat%E8%B5%84%E6%BA%90/ldm_napcat_install.sh' | bash -s -- -y
#   -y, --yes           检测到已安装时不再询问(重装确认/root 警告), 直接继续
#                       注意：安装完成后"是否立即启动"在任何模式下都会询问
#   -p, --path <目录>   指定安装目录(绝对路径), 默认 $HOME/NapCat

set -uo pipefail

# 颜色变量
MAGENTA='\033[0;1;35;95m'
RED='\033[0;1;31;91m'
YELLOW='\033[0;1;33;93m'
GREEN='\033[0;1;32;92m'
CYAN='\033[0;1;36;96m'
BLUE='\033[0;1;34;94m'
NC='\033[0m'

function log() {
    time=$(date +"%Y-%m-%d %H:%M:%S")
    message="[${time}]：$1 "
    case "$1" in
    *"失败"* | *"错误"* | *"sudo不存在"* | *"当前用户不是root用户"* | *"无法连接"* | *"终止"*)
        echo -e "${RED}${message}${NC}"
        ;;
    *"成功"* | *"完成"* )
        echo -e "${GREEN}${message}${NC}"
        ;;
    *"忽略"* | *"跳过"* | *"默认"* | *"警告"* | *"提示"*)
        echo -e "${YELLOW}${message}${NC}"
        ;;
    *)
        echo -e "${BLUE}${message}${NC}"
        ;;
    esac
}

function die() {
    log "错误：$1"
    log "安装已终止。"
    exit 1
}

function tip_no_vpn() {
    log "${YELLOW}[提示] 下载期间请勿开启 VPN${NC}"
}

function usage() {
    echo "用法：bash ldm_napcat_install.sh [-y] [-p <安装目录>]"
    echo "  -y, --yes           检测到已安装(napcat 目录)时不再询问, 直接删除重装"
    echo "                      (安装完成后是否立即启动仍会询问)"
    echo "  -p, --path <目录>   指定安装目录(绝对路径), 默认 \$HOME/NapCat"
    echo "  -h, --help          显示本帮助"
    echo "管道方式：curl -fsSL <脚本URL> | bash -s -- -y -p \$HOME/NapCat"
}

# ---------------- 参数解析 ----------------
if [ -z "${HOME:-}" ]; then
    log "错误：无法获取\$HOME环境变量，请用正常用户环境运行。"
    exit 1
fi
INSTALL_DIR="${HOME}/NapCat"
ASSUME_YES=0

while [ $# -gt 0 ]; do
    case "$1" in
    -p | --path)
        if [ $# -lt 2 ]; then
            log "错误：参数 $1 后面需要跟一个安装目录。"
            exit 1
        fi
        INSTALL_DIR="$2"
        shift 2
        ;;
    -y | --yes)
        ASSUME_YES=1
        shift
        ;;
    -h | --help)
        usage
        exit 0
        ;;
    *)
        log "错误：未知参数：$1"
        usage
        exit 1
        ;;
    esac
done

# 去掉末尾斜杠并校验路径合法性
INSTALL_DIR="${INSTALL_DIR%/}"
if [ -z "${INSTALL_DIR}" ]; then
    # 原路径是 "/" 时会变成空串
    INSTALL_DIR="/"
fi
if [ "${INSTALL_DIR}" = "/" ] || [ "${INSTALL_DIR}" = "/root" ] || [ "${INSTALL_DIR}" = "/NapCat" ]; then
    log "错误：安装目录不合法：${INSTALL_DIR}，请指定一个专用目录(如 \$HOME/NapCat)。"
    exit 1
fi
case "${INSTALL_DIR}" in
/*) ;;
*)
    log "错误：安装目录请使用绝对路径，例如 /opt/NapCat。"
    exit 1
    ;;
esac
case "${INSTALL_DIR}" in
/ | /root | /usr | /etc | /var | /opt | /home | /boot | /dev | /proc | /sys | /tmp | /lib | /lib64 | /bin | /sbin | /mnt | /media | /srv | /run)
    log "错误：不能使用系统关键目录作为安装目录：${INSTALL_DIR}"
    exit 1
    ;;
esac

# ---------------- 运行环境判定 ----------------
# ldmbot 的提示符前缀只是装饰, 实际就是以 root 运行, $HOME 即 /root
KERNEL_RELEASE="$(uname -r 2>/dev/null || echo unknown)"
IS_LDMBOT=0
case "${KERNEL_RELEASE}" in
*ldmbot*) IS_LDMBOT=1 ;;
esac

log "NapCat Shell 安装脚本"
log "[提示] 学会求助AI"
log "将安装到 ${INSTALL_DIR}"
if [ "${IS_LDMBOT}" -eq 1 ]; then
    log "检测到 ldmbot环境 (内核：${KERNEL_RELEASE})。"
else
    log "当前内核：${KERNEL_RELEASE}。"
fi

# ---------------- 权限处理(不强制 root) ----------------
# root 下直接执行; 普通用户执行时, 装依赖/装 QQ 才通过 sudo 提权
SUDO=""
if [ "$EUID" -ne 0 ]; then
    if command -v sudo >/dev/null 2>&1; then
        SUDO="sudo"
    fi
    log "当前用户：$(id -un 2>/dev/null || echo unknown)"
else
    log "[提示] 脚本正在以 root 权限运行"
fi

# 需要提权的操作前调用; 非 root 且没有 sudo 时给出明确错误
function require_privilege() {
    if [ "$EUID" -eq 0 ]; then
        return 0
    fi
    if [ -z "${SUDO}" ]; then
        die "该步骤需要 root 权限，请安装 sudo 或用 root 执行：$1"
    fi
    return 0
}

# ---------------- 已安装则删除重装(先确认) ----------------
# 只检测/删除 napcat 子目录; QQ.deb、NapCat 压缩包等已下载资源保留复用
if [ -d "${INSTALL_DIR}/napcat" ] && [ -n "$(ls -A "${INSTALL_DIR}/napcat" 2>/dev/null)" ]; then
    log "警告：检测到 ${INSTALL_DIR}/napcat 已存在(可能已安装)，将删除 napcat 目录后重新安装，已下载的安装包资源会保留。"
    if [ "${ASSUME_YES}" -ne 1 ]; then
        answer=""
        while [ "${answer}" != "y" ] && [ "${answer}" != "n" ]; do
            printf "是否继续？[输入y/n回车]："
            if ! read -r answer < /dev/tty; then
                log "错误：无法读取输入(非交互环境)，请加 -y 参数直接继续。"
                exit 1
            fi
            answer="$(printf '%s' "${answer}" | tr '[:upper:]' '[:lower:]')"
            case "${answer}" in
            y | yes) answer="y" ;;
            n | no) answer="n" ;;
            *) answer="" ;;
            esac
        done
        if [ "${answer}" = "n" ]; then
            log "已取消安装。"
            exit 0
        fi
    fi
    if ! rm -rf "${INSTALL_DIR}/napcat" 2>/dev/null; then
        die "无法删除 ${INSTALL_DIR}/napcat (可能属于其他用户，例如之前用 root 装过)，请先执行：${SUDO:-sudo} rm -rf ${INSTALL_DIR}/napcat"
    fi
    log "已删除 ${INSTALL_DIR}/napcat，开始重新安装。"
fi

# 固定资源地址(唯一下载源)
INTERNAL_BASE="http://39.106.102.162:9800/napcat%E8%B5%84%E6%BA%90"

mkdir -p "${INSTALL_DIR}" || die "创建安装目录 ${INSTALL_DIR} 失败。"
cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"
rm -rf "${INSTALL_DIR}/napcat" >/dev/null 2>&1

# 下载工具：优先 wget, 其次 curl; 两者都没有才去碰软件源(只装 wget)
DOWNLOADER=""
function prepare_downloader() {
    if command -v wget >/dev/null 2>&1; then
        DOWNLOADER="wget"
        log "下载工具：wget"
        return 0
    fi
    if command -v curl >/dev/null 2>&1; then
        DOWNLOADER="curl"
        log "下载工具：curl"
        return 0
    fi

    log "警告：未找到 wget/curl，需先安装下载工具(只有这一步会访问软件源)。"
    echo -e "${YELLOW}[提示] 安装下载工具需要 sudo 权限${NC}"
    detect_package_manager
    require_privilege "安装 wget"
    export DEBIAN_FRONTEND=noninteractive
    ${SUDO} apt-get update -y || log "警告：apt-get update 失败，继续尝试安装 wget。"
    ${SUDO} apt-get install -y wget || die "安装 wget 失败，无法下载安装包。"
    DOWNLOADER="wget"
}

# 通用下载函数：失败时删除残留的半截文件并返回非0
function fetch() {
    local out="$1"
    local url="$2"
    rm -f "$out"
    if [ "${DOWNLOADER}" = "curl" ]; then
        curl -fL --connect-timeout 20 --retry 2 -o "$out" "$url" || {
            rm -f "$out"
            return 1
        }
    else
        wget -q --show-progress -T 60 -t 3 -O "$out" "$url" || {
            rm -f "$out"
            return 1
        }
    fi
    if [ -s "$out" ]; then
        return 0
    fi
    rm -f "$out"
    return 1
}

function detect_package_manager() {
    if command -v apt-get &> /dev/null; then
        package_manager="apt-get"
        package_installer="dpkg"
    elif command -v dnf &> /dev/null; then
        die "本脚本仅支持 apt/deb 系统(Ubuntu/Debian)。"
    else
        die "高级包管理器检查失败, 目前仅支持apt-get。"
    fi
    log "当前高级包管理器：${package_manager}"
    log "当前基础包管理器：${package_installer}"
}

function install_dependency() {
    # 先看缺什么, 齐全就完全不动软件源、不用 sudo
    local -a missing_pkgs=()
    local cmd pkg
    while read -r cmd pkg; do
        [ -n "${cmd}" ] || continue
        if ! command -v "${cmd}" >/dev/null 2>&1; then
            missing_pkgs+=("${pkg}")
        fi
    done <<'MAP'
wget wget
unzip unzip
zip zip
jq jq
screen screen
Xvfb xvfb
xauth xauth
ps procps
MAP

    if [ "${IS_LDMBOT}" -eq 0 ] && ! command -v g++ >/dev/null 2>&1; then
        missing_pkgs+=("g++")
    fi

    if [ "${#missing_pkgs[@]}" -eq 0 ]; then
        log "系统依赖已齐全，跳过安装。"
        return 0
    fi

    log "缺少依赖包：${missing_pkgs[*]}"
    detect_package_manager
    require_privilege "安装系统依赖"
    echo -e "${YELLOW}[提示] 安装系统依赖走系统软件源, 此过程需要几分钟，若超过十分钟请求助AI或使用VPN${NC}"

    export DEBIAN_FRONTEND=noninteractive

    if ! ${SUDO} apt-get update -y; then
        log "警告：apt-get update 失败，将继续尝试安装依赖(可能使用本地缓存的软件源索引)。"
    fi
    ${SUDO} apt-get install -y "${missing_pkgs[@]}" \
        || die "依赖安装失败(apt-get)，请检查软件源是否可用或网络是否畅通。"

    # 逐项校验关键命令确实可用，防止包管理器返回0但实际没装上
    local cmds="wget unzip zip screen Xvfb"
    if [ "${IS_LDMBOT}" -eq 0 ]; then
        cmds="${cmds} g++"
    fi
    for cmd in ${cmds}; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            die "依赖校验失败：未找到命令 ${cmd}，依赖安装未成功。"
        fi
    done
    log "依赖安装成功。"
}

function get_system_arch() {
    local raw
    raw="$(arch 2>/dev/null || uname -m)"
    system_arch="$(echo "$raw" | sed s/aarch64/arm64/ | sed s/x86_64/amd64/)"
    if [ "${system_arch}" != "amd64" ] && [ "${system_arch}" != "arm64" ]; then
        die "无法识别或不支持的系统架构：${raw}，仅支持 amd64/arm64。"
    fi
    log "当前系统架构：${system_arch}"
}

# 文件完整性校验
# 下载阶段可能还没装 unzip：有 unzip 用它, 否则用 python3, 再没有就按大小兜底
function verify_zip() {
    [ -s "$1" ] || return 1
    if command -v unzip >/dev/null 2>&1; then
        unzip -t "$1" >/dev/null 2>&1
        return $?
    fi
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$1" >/dev/null 2>&1 <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    sys.exit(0 if z.testzip() is None else 1)
PY
        return $?
    fi
    [ "$(wc -c < "$1" 2>/dev/null || echo 0)" -gt 1048576 ]
}

function verify_deb() {
    [ -s "$1" ] || return 1
    if command -v dpkg-deb >/dev/null 2>&1; then
        dpkg-deb --info "$1" >/dev/null 2>&1
    else
        return 0
    fi
}

function deb_arch_ok() {
    # deb 的 Architecture 字段必须与系统架构一致(或为 all)
    if ! command -v dpkg-deb >/dev/null 2>&1; then
        # 没有 dpkg-deb 时无法判断, 交给后面的 apt 安装阶段兜底
        return 0
    fi
    local deb_arch
    deb_arch="$(dpkg-deb -f "$1" Architecture 2>/dev/null | tr -d '[:space:]')"
    if [ "${deb_arch}" != "${system_arch}" ] && [ "${deb_arch}" != "all" ]; then
        log "警告：$1 的包架构为 ${deb_arch:-未知}，与系统架构 ${system_arch} 不匹配。"
        return 1
    fi
    return 0
}

# ---------------- 阶段2：下载(全部前置, 失败即退) ----------------

# 标准 NapCat.Shell.zip
function download_napcat_shell_package() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"

    if [ -f "NapCat.Shell.zip" ] && verify_zip NapCat.Shell.zip; then
        log "检测到已下载且完整的 NapCat.Shell.zip，跳过下载。"
        return 0
    fi
    rm -f NapCat.Shell.zip

    log "开始从懒大猫服务器下载 NapCat.Shell.zip ..."
    tip_no_vpn
    fetch NapCat.Shell.zip "${INTERNAL_BASE}/NapCat.Shell.zip" \
        || die "NapCat.Shell.zip 下载失败, 请检查网络(勿开代理)后重试。"
    verify_zip NapCat.Shell.zip || {
        rm -f NapCat.Shell.zip
        die "NapCat.Shell.zip 校验失败(不是有效的zip文件)，请重新运行脚本。"
    }
    log "NapCat.Shell.zip 下载成功。"
}

# ldmbot 已打包好的 NapCat 包
function download_napcat_ldmbot_package() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"
    local zip_name="NapCat_ldmbot_apk.zip"

    if [ -f "${zip_name}" ] && verify_zip "${zip_name}"; then
        log "检测到已下载且完整的 ${zip_name}，跳过下载。"
        return 0
    fi
    rm -f "${zip_name}"

    log "开始从懒大猫服务器下载 ${zip_name} ..."
    tip_no_vpn
    fetch "${zip_name}" "${INTERNAL_BASE}/${zip_name}" \
        || die "${zip_name} 下载失败, 请检查网络(勿开代理)后重试。"
    verify_zip "${zip_name}" || {
        rm -f "${zip_name}"
        die "${zip_name} 校验失败(不是有效的zip文件)，请重新运行脚本。"
    }
    log "${zip_name} 下载成功。"
}

# launcher.cpp(仅标准流程需要)
function download_launcher_cpp() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"

    if [ -f launcher.cpp ] && [ -s launcher.cpp ]; then
        log "检测到已下载的 launcher.cpp，跳过下载。"
        return 0
    fi
    rm -f launcher.cpp

    log "开始从懒大猫服务器下载 launcher.cpp ..."
    tip_no_vpn
    fetch launcher.cpp "${INTERNAL_BASE}/launcher.cpp" \
        || die "launcher.cpp 下载失败, 请检查网络(勿开代理)后重试。"
    [ -s launcher.cpp ] || {
        rm -f launcher.cpp
        die "launcher.cpp 下载异常(文件为空)，请重新运行脚本。"
    }
    log "launcher.cpp 下载成功。"
}

# QQ 安装包, 按架构取懒大猫服务器的 arm/amd 包
function download_qq_package() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"
    get_system_arch

    local internal_qq_file
    case "${system_arch}" in
    arm64) internal_qq_file="QQ-arm.deb" ;;
    amd64) internal_qq_file="QQ-amd.deb" ;;
    *) die "无法确定 QQ.deb 下载地址：不支持的架构 ${system_arch}。" ;;
    esac

    if [ -f "QQ.deb" ] && verify_deb QQ.deb && deb_arch_ok QQ.deb; then
        log "检测到已下载且架构匹配的 QQ.deb，跳过下载。"
        return 0
    fi
    rm -f QQ.deb

    log "开始从懒大猫服务器下载 ${internal_qq_file} ..."
    tip_no_vpn
    fetch QQ.deb "${INTERNAL_BASE}/${internal_qq_file}" \
        || die "${internal_qq_file} 下载失败, 请检查网络(勿开代理)后重试。"
    verify_deb QQ.deb || {
        rm -f QQ.deb
        die "QQ.deb 校验失败(不是有效的deb包)，请重新运行脚本。"
    }
    deb_arch_ok QQ.deb || {
        rm -f QQ.deb
        die "QQ.deb 架构与系统不匹配(期望 ${system_arch})，请重新运行脚本。"
    }
    log "QQ.deb 下载成功。"
}

# ---------------- 阶段3：部署 NapCat ----------------

# 标准流程：解压 NapCat.Shell.zip
function unpack_napcat_shell() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"

    log "正在解压 NapCat.Shell.zip 到 ./napcat ..."
    rm -rf "${INSTALL_DIR}/napcat" >/dev/null 2>&1
    unzip -q -o -d ./napcat NapCat.Shell.zip || die "NapCat 解压失败, 请检查错误。"
    if [ -z "$(ls -A ./napcat 2>/dev/null)" ]; then
        die "NapCat 解压结果为空，安装无法继续。"
    fi
    log "NapCat 解压完成。"
}

# ldmbot 流程：解压已打包好的 NapCat_ldmbot_apk.zip, 内容平铺到安装目录
function unpack_napcat_ldmbot() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"
    local zip_name="NapCat_ldmbot_apk.zip"
    local tmp_dir
    tmp_dir="$(mktemp -d)" || die "创建临时目录失败。"

    log "正在解压 ${zip_name} ..."
    if ! unzip -q -o -d "${tmp_dir}" "${zip_name}"; then
        rm -rf "${tmp_dir}"
        die "${zip_name} 解压失败, 请检查错误。"
    fi

    local src="${tmp_dir}/NapCat"
    [ -d "${src}" ] || src="${tmp_dir}"

    rm -rf "${INSTALL_DIR}/napcat" >/dev/null 2>&1
    if ! cp -a "${src}/." "${INSTALL_DIR}/"; then
        rm -rf "${tmp_dir}"
        die "复制 ${zip_name} 内容到 ${INSTALL_DIR} 失败。"
    fi
    rm -rf "${tmp_dir}"

    [ -d "${INSTALL_DIR}/napcat" ] || die "ldmbot 包解压后缺少 napcat 目录。"
    [ -s "${INSTALL_DIR}/libnapcat_launcher.so" ] || die "ldmbot 包解压后缺少 libnapcat_launcher.so。"
    [ -f "${INSTALL_DIR}/launcher.cpp" ] || die "ldmbot 包解压后缺少 launcher.cpp。"
    log "ldmbot NapCat 解压完成。"
}

function build_launcher_so() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"

    log "正在编译 libnapcat_launcher.so ..."
    if ! g++ -shared -fPIC launcher.cpp -o libnapcat_launcher.so -ldl; then
        die "libnapcat_launcher.so 编译失败，请检查g++是否安装或源码是否有误。"
    fi
    [ -s libnapcat_launcher.so ] || die "libnapcat_launcher.so 编译异常(文件为空)。"
    log "libnapcat_launcher.so 编译成功。"
}

# ---------------- 阶段4：安装 QQ ----------------

# QQ 运行依赖(libnss3/libgbm1/libasound2)，Ubuntu 24.04 上 libasound2 被 libasound2t64 取代
function install_qq_runtime_deps() {
    local dep
    for dep in libnss3 libgbm1 libasound2; do
        if ${SUDO} apt-get install -y --allow-downgrades "$dep" >/dev/null 2>&1; then
            continue
        fi
        if [ "$dep" = "libasound2" ] && ${SUDO} apt-get install -y --allow-downgrades libasound2t64 >/dev/null 2>&1; then
            log "已使用 libasound2t64 替代 libasound2 安装成功。"
        else
            log "警告：运行依赖 ${dep} 安装失败，QQ 运行时可能异常。"
        fi
    done
}

function verify_qq_installed() {
    # 三个条件任一满足即认为安装成功：qq 命令存在 / 包状态为已安装 / 主程序文件存在
    if command -v qq >/dev/null 2>&1; then
        return 0
    fi
    if dpkg-query -W -f='${Status}' qq 2>/dev/null | grep -q "install ok installed"; then
        return 0
    fi
    if [ -x /opt/QQ/qq ]; then
        return 0
    fi
    return 1
}

function install_linuxqq() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"
    get_system_arch
    detect_package_manager

    if [ ! -f "QQ.deb" ]; then
        die "缺少 QQ.deb 安装包，请重新运行脚本。"
    fi

    echo -e "${YELLOW}[提示] 即将安装 LinuxQQ, 需要 sudo(root) 权限, 可能会要求输入密码${NC}"
    require_privilege "安装 LinuxQQ"

    log "正在安装 LinuxQQ ..."
    if ! ${SUDO} apt-get install -f -y --allow-downgrades "${INSTALL_DIR}/QQ.deb"; then
        log "警告：LinuxQQ 首次安装失败，尝试修复依赖后重试..."
        ${SUDO} apt-get -f install -y >/dev/null 2>&1 || true
        if ! ${SUDO} apt-get install -f -y --allow-downgrades "${INSTALL_DIR}/QQ.deb"; then
            log "错误：LinuxQQ 安装失败，依赖分析如下(不实际安装):"
            ${SUDO} apt-get install -y --allow-downgrades --simulate "${INSTALL_DIR}/QQ.deb" 2>&1 \
                | grep -v "^Reading\|^Building" | sed 's/^/    /'
            die "LinuxQQ 安装失败(apt-get)，请根据上方依赖分析检查系统软件源，或先手动安装缺失的依赖。"
        fi
        log "依赖修复后 LinuxQQ 安装成功。"
    fi
    install_qq_runtime_deps

    # 安装结果双重校验：即使包管理器返回成功，也要确认 qq 确实装上了
    if ! verify_qq_installed; then
        die "LinuxQQ 安装失败：未检测到 qq 可执行文件或已安装的软件包。"
    fi
    log "LinuxQQ 安装成功。"
}

# ---------------- 阶段5：启动脚本 ----------------

function generate_start_script() {
    cat > "${INSTALL_DIR}/start_napcat.sh" << 'EOF'
#!/bin/bash
cd "$(dirname "$0")"

# 先尝试清理可能残留的 Xvfb 进程
killall Xvfb 2>/dev/null
sleep 1

success=0
for i in {1..10}; do
    # 生成 10-99 的随机端口
    port=$((RANDOM % 90 + 10))

    # 清理该端口可能残留的锁文件
    rm -rf /tmp/.X${port}-lock /tmp/.X11-unix/X${port} 2>/dev/null

    # 尝试启动 Xvfb
    Xvfb :${port} -screen 0 1080x1920x24 > /dev/null 2>&1 &
    XVFB_PID=$!
    sleep 1

    # 检查 Xvfb 是否存活
    if kill -0 $XVFB_PID 2>/dev/null; then
        export DISPLAY=:${port}
        success=1
        echo "✅ Xvfb 启动成功，使用显示器端口 :${port} (PID：$XVFB_PID)"
        break
    fi
done

if [ $success -eq 0 ]; then
    echo "❌ 错误：尝试 10 次后，Xvfb 仍然无法启动。建议重启容器清理环境。"
    exit 1
fi

trap "" SIGPIPE
echo "正在启动 NapCat..."
LD_PRELOAD=./libnapcat_launcher.so qq --no-sandbox --disable-gpu --disable-dev-shm-usage
EOF
    [ -s "${INSTALL_DIR}/start_napcat.sh" ] || die "生成 start_napcat.sh 失败。"

    chmod +x "${INSTALL_DIR}/start_napcat.sh" || die "设置 start_napcat.sh 可执行权限失败。"
    cp "${INSTALL_DIR}/start_napcat.sh" "${INSTALL_DIR}/launcher.sh" || die "复制 launcher.sh 失败。"
    chmod +x "${INSTALL_DIR}/launcher.sh" || die "设置 launcher.sh 可执行权限失败。"
}

function prepare_start_script() {
    cd "${INSTALL_DIR}" || die "无法进入安装目录 ${INSTALL_DIR}。"

    if [ "${IS_LDMBOT}" -eq 1 ] && [ -s "${INSTALL_DIR}/start_napcat.sh" ]; then
        # ldmbot 包已自带启动脚本, 保留原文件只补权限
        chmod +x "${INSTALL_DIR}/start_napcat.sh" || log "设置 start_napcat.sh 可执行权限失败。"
        if [ -f "${INSTALL_DIR}/launcher.sh" ]; then
            chmod +x "${INSTALL_DIR}/launcher.sh" || log "设置 launcher.sh 可执行权限失败。"
        else
            cp "${INSTALL_DIR}/start_napcat.sh" "${INSTALL_DIR}/launcher.sh" || log "复制 launcher.sh 失败。"
            chmod +x "${INSTALL_DIR}/launcher.sh" || log "设置 launcher.sh 可执行权限失败。"
        fi
        return 0
    fi

    generate_start_script
}

# ---------------- 阶段6：整体校验 ----------------

function verify_installation() {
    local ok=1
    if [ ! -x "${INSTALL_DIR}/start_napcat.sh" ]; then
        log "错误：缺少启动脚本 ${INSTALL_DIR}/start_napcat.sh"
        ok=0
    fi
    if [ ! -s "${INSTALL_DIR}/libnapcat_launcher.so" ]; then
        log "错误：缺少 ${INSTALL_DIR}/libnapcat_launcher.so"
        ok=0
    fi
    if [ -z "$(ls -A "${INSTALL_DIR}/napcat" 2>/dev/null)" ]; then
        log "错误：缺少 ${INSTALL_DIR}/napcat 目录(或目录为空)"
        ok=0
    fi
    if ! verify_qq_installed; then
        log "错误：未检测到已安装的 LinuxQQ"
        ok=0
    fi
    if [ "$ok" -ne 1 ]; then
        die "安装结果校验失败，NapCat 未能成功安装。"
    fi
    log "安装成功：LinuxQQ / NapCat / libnapcat_launcher.so 均已就绪。"
}

# ---------------- 阶段7：询问是否立即启动 ----------------
# 注意：-y 只跳过重装确认, 这里的启动询问在任何模式下都会问
# 返回 0 = 立即启动, 返回 1 = 不启动
function ask_start_now() {
    local answer=""

    # 管道安装(curl ... | bash)时 stdin 是脚本内容, 必须从 /dev/tty 读取输入,
    # 否则会吃掉脚本后续内容; 无终端时直接跳过询问
    if [ ! -r /dev/tty ] || [ ! -w /dev/tty ]; then
        log "提示：当前没有可交互的终端，跳过启动询问。"
        return 1
    fi

    while :; do
        printf '是否立即启动 NapCat？[输入y/n回车]：' > /dev/tty
        if ! read -r answer < /dev/tty; then
            log "提示：读取输入失败，跳过启动询问。"
            return 1
        fi
        answer="$(printf '%s' "${answer}" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')"
        case "${answer}" in
        "" | y | yes) return 0 ;;
        n | no) return 1 ;;
        *) printf '请输入 y 或 n。\n' > /dev/tty ;;
        esac
    done
}

# ---------------- 主流程 ----------------
# 先下内网资源, 再碰软件源：apt 源慢或不通时也不会卡在第一步
prepare_downloader

if [ "${IS_LDMBOT}" -eq 1 ]; then
    download_napcat_ldmbot_package
else
    download_napcat_shell_package
    download_launcher_cpp
fi
download_qq_package

install_dependency

if [ "${IS_LDMBOT}" -eq 1 ]; then
    unpack_napcat_ldmbot
else
    unpack_napcat_shell
    build_launcher_so
fi

install_linuxqq
prepare_start_script
verify_installation

log "启动命令：cd ${INSTALL_DIR} && bash ${INSTALL_DIR}/start_napcat.sh"

# log "启动命令2：cd ${INSTALL_DIR} && bash ${INSTALL_DIR}/launcher.sh"

echo
log "大功告成！NapCat 安装成功！"
# 安装成功：先询问是否立即启动(前台运行, 会占用当前终端)
if ask_start_now; then
    log "正在启动 NapCat ..."
    cd "${INSTALL_DIR}" || die "无法进入目录 ${INSTALL_DIR}。"
    bash "${INSTALL_DIR}/start_napcat.sh"
    napcat_exit=$?
    case "$napcat_exit" in
        0|133) ;;
        *)
            log "退出码：${napcat_exit}，NapCat可能启动失败，请检查上方输出，若是你手动停止请忽略。"
            ;;
    esac
    exit "$napcat_exit"
fi

log "安装完成，已跳过启动 NapCat，需要时可执行上方启动命令。"

exit 0
