#!/usr/bin/env bash
# =====================================================================
#  v2ray-agent 精简版 —— 仅保留「一键无域名 Reality」
#  核心可选：Xray-core 或 sing-box / VLESS + Reality + uTLS + Vision
#  源项目：https://github.com/mack-a/v2ray-agent
#
#  已移除：Hysteria2、Tuic、端口跳跃、Nginx/TLS证书、订阅、
#          CDN、Warp、SOCKS5、分流工具、BT下载、域名黑名单、BBR、伪装站
# =====================================================================

export LANG=en_US.UTF-8

# -------------------------------------------------------------
# 输出
# -------------------------------------------------------------
echoContent() {
    case $1 in
    "red") ${echoType} "\033[31m${printN}$2 \033[0m" ;;
    "skyBlue") ${echoType} "\033[1;36m${printN}$2 \033[0m" ;;
    "green") ${echoType} "\033[32m${printN}$2 \033[0m" ;;
    "yellow") ${echoType} "\033[33m${printN}$2 \033[0m" ;;
    "gold") ${echoType} "\033[93m${printN}$2 \033[0m" ;;
    "white") ${echoType} "\033[37m${printN}$2 \033[0m" ;;
    esac
}

# -------------------------------------------------------------
# 环境检测
# -------------------------------------------------------------
checkSystem() {
    if [[ -n $(find /etc -maxdepth 1 -name "redhat-release" 2>/dev/null) ]] || grep </proc/version -q -i "centos"; then
        release="centos"
        installType='yum -y install'
        removeType='yum -y remove'
    elif { [[ -f "/etc/issue" ]] && grep -qi "Alpine" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "Alpine" /proc/version; }; then
        release="alpine"
        installType='apk add'
        removeType='apk del'
    elif { [[ -f "/etc/issue" ]] && grep -qi "debian" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "debian" /proc/version; } || { [[ -f "/etc/os-release" ]] && grep -qE '^ID="?debian"?$' /etc/os-release; }; then
        release="debian"
        installType='apt -y install'
        removeType='apt -y autoremove'
    elif { [[ -f "/etc/issue" ]] && grep -qi "ubuntu" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "ubuntu" /proc/version; }; then
        release="ubuntu"
        installType='apt -y install'
        removeType='apt -y autoremove'
        if grep </etc/issue -q -i "16."; then
            release=
        fi
    fi

    if [[ -z ${release} ]]; then
        echoContent red "\n本脚本不支持此系统，请将下方日志反馈给开发者\n"
        echoContent yellow "$(cat /etc/issue)"
        echoContent yellow "$(cat /proc/version)"
        exit 0
    fi
}

checkCPUVendor() {
    if [[ -n $(which uname) ]]; then
        if [[ "$(uname)" == "Linux" ]]; then
            case "$(uname -m)" in
            'amd64' | 'x86_64')
                xrayCoreCPUVendor="Xray-linux-64"
                singBoxCoreCPUVendor="-linux-amd64"
                ;;
            'armv8' | 'aarch64')
                xrayCoreCPUVendor="Xray-linux-arm64-v8a"
                singBoxCoreCPUVendor="-linux-arm64"
                ;;
            *)
                echo "  不支持此CPU架构--->"
                exit 1
                ;;
            esac
        fi
    else
        echoContent red "  无法识别此CPU架构，默认amd64、x86_64--->"
        xrayCoreCPUVendor="Xray-linux-64"
        singBoxCoreCPUVendor="-linux-amd64"
    fi
}

checkRoot() {
    if [ "$(id -u)" -ne 0 ]; then
        echoContent red " ---> 请使用 root 用户执行本脚本"
        exit 1
    fi
}

initVar() {
    installType='yum -y install'
    removeType='yum -y remove'
    echoType='echo -e'
    xrayCoreCPUVendor=""
    singBoxCoreCPUVendor=""
    coreInstallType=
    configPath=
    singBoxConfigPath=
    selectCoreType=
    totalProgress=1
    currentUUID=
    currentClients=
    lastInstallationConfig=
    cronName=$1

    # Reality
    realityPort=
    realityServerName=
    realityDomainPort=
    realityDestDomain=
    realityPrivateKey=
    realityPublicKey=
    realityMldsa65Seed=
    realityMldsa65Verify=

    # 读取到的已有配置
    currentRealityPublicKey=
    currentRealityPrivateKey=
    currentRealityMldsa65Seed=
    currentRealityMldsa65Verify=
    currentRealityServerName=
    currentRealityPort=

    # Reality 内网转发端口（仅 Xray 使用）
    realityLocalPort=45987
    # 固定 shortId
    realityShortId="6ba85179e30d4fc2"
    # 区域选择
    selectRegionType=
    realityDestDomainList=
    manualInputMode=false
}

# -------------------------------------------------------------
# 工具函数
# -------------------------------------------------------------
randomNum() {
    if [[ "${release}" == "alpine" ]]; then
        shuf -i "$1"-"$2" -n 1
    else
        echo $((RANDOM % $2 + $1))
    fi
}

getPublicIP() {
    local type=${1:-4}
    local currentIP=
    currentIP=$(curl -s "-${type}" http://www.cloudflare.com/cdn-cgi/trace | grep "ip" | awk -F "[=]" '{print $2}')
    if [[ -z "${currentIP}" && -z "$1" ]]; then
        currentIP=$(curl -s "-6" http://www.cloudflare.com/cdn-cgi/trace | grep "ip" | awk -F "[=]" '{print $2}')
    fi
    echo "${currentIP}"
}

checkPort() {
    local port=$1
    if command -v lsof >/dev/null 2>&1; then
        if lsof -i "tcp:${port}" 2>/dev/null | grep -q LISTEN; then
            echoContent red "\n ---> ${port}端口被占用，请手动关闭后安装\n"
            lsof -i "tcp:${port}" | grep LISTEN
            return 1
        fi
    elif command -v ss >/dev/null 2>&1; then
        if ss -lnt 2>/dev/null | awk '{print $4}' | grep -qE ":${port}\$"; then
            echoContent red "\n ---> ${port}端口被占用，请手动关闭后安装\n"
            return 1
        fi
    fi
    return 0
}

checkUFWAllowPort() {
    if ufw status | grep -q "$1"; then
        echoContent green " ---> $1端口开放成功"
    else
        echoContent red " ---> $1端口开放失败"
    fi
}

checkFirewalldAllowPort() {
    if firewall-cmd --list-ports --permanent | grep -q "$1"; then
        echoContent green " ---> $1端口开放成功"
    else
        echoContent red " ---> $1端口开放失败"
    fi
}

# 放行防火墙端口
allowPort() {
    local port=$1
    local type=${2:-tcp}
    if command -v dpkg >/dev/null 2>&1 && dpkg -l 2>/dev/null | grep -q "^[[:space:]]*ii[[:space:]]\+ufw"; then
        if ufw status | grep -q "Status: active"; then
            if ! ufw status | grep -q "${port}/${type}"; then
                ufw allow "${port}/${type}" >/dev/null 2>&1
                checkUFWAllowPort "${port}"
            fi
        fi
    elif systemctl status firewalld 2>/dev/null | grep -q "active (running)"; then
        if ! firewall-cmd --list-ports --permanent | grep -qw "${port}/${type}"; then
            firewall-cmd --zone=public --add-port="${port}/${type}" --permanent >/dev/null 2>&1
            checkFirewalldAllowPort "${port}"
            firewall-cmd --reload >/dev/null 2>&1
        fi
    fi
}

# -------------------------------------------------------------
# 目录
# -------------------------------------------------------------
mkdirTools() {
    mkdir -p /etc/v2ray-agent/xray/conf
    mkdir -p /etc/v2ray-agent/xray/tmp
    mkdir -p /etc/v2ray-agent/sing-box/conf/config
    mkdir -p /etc/v2ray-agent/sing-box/tmp
    mkdir -p /etc/systemd/system/
}

# -------------------------------------------------------------
# 安装依赖（仅保留 Reality 所需）
# -------------------------------------------------------------
installTools() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 安装工具"
    mkdir -p /etc/v2ray-agent
    touch /etc/v2ray-agent/install.log

    if [[ "${release}" == "ubuntu" ]]; then
        dpkg --configure -a >/dev/null 2>&1
    fi

    local needInstall=()
    command -v curl >/dev/null 2>&1 || needInstall+=("curl")
    command -v wget >/dev/null 2>&1 || needInstall+=("wget")
    command -v unzip >/dev/null 2>&1 || needInstall+=("unzip")
    command -v jq >/dev/null 2>&1 || needInstall+=("jq")
    command -v tar >/dev/null 2>&1 || needInstall+=("tar")

    if [[ ${#needInstall[@]} -gt 0 ]]; then
        echoContent green " ---> 安装 ${needInstall[*]}"
        if [[ "${release}" == "centos" ]]; then
            ${installType} epel-release >/dev/null 2>&1
        fi
        ${installType} "${needInstall[@]}" >/dev/null 2>&1
    fi

    for cmd in curl wget unzip jq tar; do
        if ! command -v "${cmd}" >/dev/null 2>&1; then
            echoContent red " ---> ${cmd} 安装失败，请检查网络或软件源后重试"
            return 1
        fi
    done

    if ! command -v lsof >/dev/null 2>&1 && ! command -v ss >/dev/null 2>&1; then
        echoContent yellow " ---> 未检测到 lsof/ss，端口占用检测将被跳过"
    fi
}

# -------------------------------------------------------------
# 读取已安装状态
# -------------------------------------------------------------
readInstallType() {
    coreInstallType=
    configPath=
    singBoxConfigPath=

    if [[ -f "/etc/v2ray-agent/xray/xray" ]] && [[ -f "/etc/v2ray-agent/xray/conf/07_VLESS_vision_reality_inbounds.json" ]]; then
        configPath=/etc/v2ray-agent/xray/conf/
        coreInstallType=1
    elif [[ -x "/etc/v2ray-agent/sing-box/sing-box" ]] && [[ -f "/etc/v2ray-agent/sing-box/conf/config/07_VLESS_vision_reality_inbounds.json" ]]; then
        singBoxConfigPath=/etc/v2ray-agent/sing-box/conf/config/
        coreInstallType=2
    fi
}

# 读取已安装的 Reality 配置
readRealityConfig() {
    currentRealityPublicKey=
    currentRealityPrivateKey=
    currentRealityMldsa65Seed=
    currentRealityMldsa65Verify=
    currentRealityServerName=
    currentRealityPort=

    if [[ "${coreInstallType}" == "1" ]]; then
        local file=${configPath}07_VLESS_vision_reality_inbounds.json
        [[ -f "${file}" ]] || return 0

        currentRealityPort=$(jq -r '.inbounds[0].port // empty' "${file}")
        currentRealityServerName=$(jq -r '.inbounds[1].streamSettings.realitySettings.serverNames[0] // empty' "${file}")
        currentRealityPrivateKey=$(jq -r '.inbounds[1].streamSettings.realitySettings.privateKey // empty' "${file}")
        currentRealityPublicKey=$(jq -r '.inbounds[1].streamSettings.realitySettings.publicKey // empty' "${file}")
        currentRealityMldsa65Seed=$(jq -r '.inbounds[1].streamSettings.realitySettings.mldsa65Seed // empty' "${file}")
        currentRealityMldsa65Verify=$(jq -r '.inbounds[1].streamSettings.realitySettings.mldsa65Verify // empty' "${file}")
        realityDomainPort=$(jq -r '.inbounds[1].streamSettings.realitySettings.target // empty' "${file}" | awk -F '[:]' '{print $2}')
    elif [[ "${coreInstallType}" == "2" ]]; then
        local file=${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json
        [[ -f "${file}" ]] || return 0

        currentRealityPort=$(jq -r '.inbounds[0].listen_port // empty' "${file}")
        currentRealityServerName=$(jq -r '.inbounds[0].tls.server_name // empty' "${file}")
        currentRealityPrivateKey=$(jq -r '.inbounds[0].tls.reality.private_key // empty' "${file}")
        realityDomainPort=$(jq -r '.inbounds[0].tls.reality.handshake.server_port // empty' "${file}")
        # sing-box 入站配置不含公钥，公钥单独存放
        if [[ -f "${singBoxConfigPath}reality_key" ]]; then
            currentRealityPublicKey=$(grep "publicKey" <"${singBoxConfigPath}reality_key" | awk -F "[:]" '{print $2}')
        fi
    fi
}

readLastInstallationConfig() {
    if [[ -n "${coreInstallType}" ]]; then
        read -r -p "读取到上次安装的配置，是否使用 ？[y/n]:" lastInstallationConfigStatus
        if [[ "${lastInstallationConfigStatus}" == "y" ]]; then
            lastInstallationConfig=true
        fi
    fi
}

# -------------------------------------------------------------
# 核心安装
# -------------------------------------------------------------
installCoreRelease() (
    local core=$1 version=$2 coreDir archive binary tmpDir
    [[ "${version}" =~ ^v[0-9][A-Za-z0-9._-]*$ ]] || {
        echoContent red " ---> 无法读取有效的核心版本，保留当前程序"
        return 1
    }
    coreDir="/etc/v2ray-agent/${core}"
    mkdir -p "${coreDir}" || return 1
    tmpDir=$(mktemp -d "${coreDir}/.release.XXXXXX") || return 1
    trap 'rm -rf "${tmpDir}"' EXIT

    if [[ "${core}" == "sing-box" ]]; then
        archive="sing-box-${version#v}${singBoxCoreCPUVendor}"
        wget -q -O "${tmpDir}/archive.tar.gz" \
            "https://github.com/SagerNet/sing-box/releases/download/${version}/${archive}.tar.gz" || return 1
        tar -xzf "${tmpDir}/archive.tar.gz" -C "${tmpDir}" || return 1
        binary="${tmpDir}/${archive}/sing-box"
        [[ -s "${binary}" ]] || return 1
        chmod 755 "${binary}"
        "${binary}" version >/dev/null 2>&1 || return 1
    elif [[ "${core}" == "xray" ]]; then
        wget -q -O "${tmpDir}/archive.zip" \
            "https://github.com/XTLS/Xray-core/releases/download/${version}/${xrayCoreCPUVendor}.zip" || return 1
        unzip -oq "${tmpDir}/archive.zip" -d "${tmpDir}" || return 1
        binary="${tmpDir}/xray"
        [[ -s "${binary}" ]] || return 1
        chmod 755 "${binary}"
        "${binary}" --version >/dev/null 2>&1 || return 1
    else
        return 1
    fi

    mv -f "${binary}" "${coreDir}/${core}"
)

installXray() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 安装Xray"

    if [[ ! -f "/etc/v2ray-agent/xray/xray" ]]; then
        local version
        version=$(curl -s https://api.github.com/repos/XTLS/Xray-core/releases/latest | jq -r .tag_name)
        if [[ -z "${version}" || "${version}" == "null" ]]; then
            echoContent red " ---> 获取 Xray-core 版本失败，请检查网络"
            return 1
        fi
        echoContent green " ---> Xray-core版本:${version}"
        installCoreRelease xray "${version}" || return 1
    elif [[ -z "${lastInstallationConfig}" ]]; then
        echoContent green " ---> Xray-core版本:$(/etc/v2ray-agent/xray/xray --version | awk '{print $2}' | head -1)"
        read -r -p "是否更新、升级？[y/n]:" reInstallXrayStatus
        if [[ "${reInstallXrayStatus}" == "y" ]]; then
            updateXrayCore || return 1
        fi
    fi
}

installSingBox() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 安装sing-box"

    if [[ ! -f "/etc/v2ray-agent/sing-box/sing-box" ]]; then
        local version
        version=$(curl -s https://api.github.com/repos/SagerNet/sing-box/releases/latest | jq -r .tag_name)
        if [[ -z "${version}" || "${version}" == "null" ]]; then
            echoContent red " ---> 获取 sing-box 版本失败，请检查网络"
            return 1
        fi
        echoContent green " ---> sing-box版本:${version}"
        installCoreRelease sing-box "${version}" || return 1
    elif [[ -z "${lastInstallationConfig}" ]]; then
        echoContent green " ---> sing-box版本:v$(/etc/v2ray-agent/sing-box/sing-box version | grep "sing-box version" | awk '{print $3}')"
        read -r -p "是否更新、升级？[y/n]:" reInstallSingBoxStatus
        if [[ "${reInstallSingBoxStatus}" == "y" ]]; then
            updateSingBoxCore || return 1
        fi
    fi
}

updateXrayCore() {
    local version
    version=$(curl -s https://api.github.com/repos/XTLS/Xray-core/releases/latest | jq -r .tag_name)
    if [[ -z "${version}" || "${version}" == "null" ]]; then
        echoContent red " ---> 获取 Xray-core 版本失败，请检查网络"
        return 1
    fi
    echoContent green " ---> Xray-core版本:${version}"
    installCoreRelease xray "${version}" || return 1
    echoContent green " ---> 更新完成"
}

updateSingBoxCore() {
    local version
    version=$(curl -s https://api.github.com/repos/SagerNet/sing-box/releases/latest | jq -r .tag_name)
    if [[ -z "${version}" || "${version}" == "null" ]]; then
        echoContent red " ---> 获取 sing-box 版本失败，请检查网络"
        return 1
    fi
    echoContent green " ---> sing-box版本:${version}"
    installCoreRelease sing-box "${version}" || return 1
    echoContent green " ---> 更新完成"
}

# -------------------------------------------------------------
# 服务管理
# -------------------------------------------------------------
bootStartup() {
    local serviceName=$1
    if [[ "${release}" == "alpine" ]]; then
        rc-update add "${serviceName}" default
    else
        systemctl daemon-reload
        systemctl enable "${serviceName}"
    fi
}

installAlpineStartup() {
    local serviceName=$1
    if [[ "${serviceName}" == "sing-box" ]]; then
        cat <<EOF >"/etc/init.d/sing-box"
#!/sbin/openrc-run

description="sing-box service"
command="/etc/v2ray-agent/sing-box/sing-box"
command_args="run -c /etc/v2ray-agent/sing-box/conf/config.json"
command_background=true
pidfile="/var/run/sing-box.pid"
EOF
    else
        cat <<EOF >"/etc/init.d/xray"
#!/sbin/openrc-run

description="xray service"
command="/etc/v2ray-agent/xray/xray"
command_args="run -confdir /etc/v2ray-agent/xray/conf"
command_background=true
pidfile="/var/run/xray.pid"
EOF
    fi
    chmod +x "/etc/init.d/${serviceName}"
}

# 合并 sing-box 配置目录为单文件并校验
singBoxMergeConfig() (
    local configDir=/etc/v2ray-agent/sing-box/conf
    local tmpDir
    tmpDir=$(mktemp -d "${configDir}/.merge.XXXXXX") || return 1
    trap 'rm -rf "${tmpDir}"' EXIT
    /etc/v2ray-agent/sing-box/sing-box merge "${tmpDir}/config.json" \
        -C "${configDir}/config/" -D "${configDir}/" >/dev/null 2>&1 &&
        /etc/v2ray-agent/sing-box/sing-box check -c "${tmpDir}/config.json" -D "${configDir}/" >/dev/null 2>&1 &&
        chmod 600 "${tmpDir}/config.json" && mv -f "${tmpDir}/config.json" "${configDir}/config.json"
    local result=$?
    rm -rf "${tmpDir}"
    return "${result}"
)

installXrayService() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 配置Xray开机自启"
    local execStart='/etc/v2ray-agent/xray/xray run -confdir /etc/v2ray-agent/xray/conf'
    if [[ -n $(find /bin /usr/bin -name "systemctl" 2>/dev/null) ]]; then
        rm -f /etc/systemd/system/xray.service
        cat <<EOF >/etc/systemd/system/xray.service
[Unit]
Description=Xray Service
Documentation=https://github.com/xtls
After=network.target nss-lookup.target
[Service]
User=root
ExecStart=${execStart}
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=infinity
LimitNOFILE=infinity
[Install]
WantedBy=multi-user.target
EOF
        bootStartup "xray.service"
        echoContent green " ---> 配置Xray开机自启成功"
    elif [[ "${release}" == "alpine" ]]; then
        installAlpineStartup xray
        bootStartup "xray"
    fi
}

installSingBoxService() {
    echoContent skyBlue "\n进度  $1/${totalProgress} : 配置sing-box开机自启"
    local execStart='/etc/v2ray-agent/sing-box/sing-box run -c /etc/v2ray-agent/sing-box/conf/config.json'

    if [[ -n $(find /bin /usr/bin -name "systemctl" 2>/dev/null) ]] && [[ "${release}" != "alpine" ]]; then
        rm -f /etc/systemd/system/sing-box.service
        cat <<EOF >/etc/systemd/system/sing-box.service
[Unit]
Description=Sing-Box Service
Documentation=https://sing-box.sagernet.org
After=network.target nss-lookup.target

[Service]
User=root
WorkingDirectory=/root
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_BIND_SERVICE CAP_NET_RAW CAP_SYS_PTRACE CAP_DAC_READ_SEARCH
ExecStart=${execStart}
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
LimitNPROC=infinity
LimitNOFILE=infinity

[Install]
WantedBy=multi-user.target
EOF
        bootStartup "sing-box.service"
        echoContent green " ---> 配置sing-box开机启动完毕"
    elif [[ "${release}" == "alpine" ]]; then
        installAlpineStartup sing-box || return 1
        bootStartup "sing-box"
        echoContent green " ---> 配置sing-box开机启动完毕"
    else
        echoContent red " ---> 无法配置 sing-box 服务"
        return 1
    fi
}

handleSingBox() {
    if [[ -f "/etc/systemd/system/sing-box.service" ]]; then
        if [[ -z $(pgrep -f "sing-box") ]] && [[ "$1" == "start" ]]; then
            singBoxMergeConfig || return 1
            systemctl start sing-box.service
        elif [[ -n $(pgrep -f "sing-box") ]] && [[ "$1" == "stop" ]]; then
            systemctl stop sing-box.service
        fi
    elif [[ -f "/etc/init.d/sing-box" ]]; then
        if [[ -z $(pgrep -f "sing-box") ]] && [[ "$1" == "start" ]]; then
            singBoxMergeConfig || return 1
            rc-service sing-box start
        elif [[ -n $(pgrep -f "sing-box") ]] && [[ "$1" == "stop" ]]; then
            rc-service sing-box stop
        fi
    fi

    sleep 1

    if [[ "$1" == "start" ]]; then
        if [[ -n $(pgrep -f "sing-box") ]]; then
            echoContent green " ---> sing-box启动成功"
        else
            echoContent red "sing-box启动失败"
            echoContent yellow "请手动执行【 /etc/v2ray-agent/sing-box/sing-box merge config.json -C /etc/v2ray-agent/sing-box/conf/config/ -D /etc/v2ray-agent/sing-box/conf/ 】，查看错误日志"
            echo
            echoContent yellow "如上面命令没有错误，请手动执行【 /etc/v2ray-agent/sing-box/sing-box run -c /etc/v2ray-agent/sing-box/conf/config.json 】，查看错误日志"
            return 1
        fi
    elif [[ "$1" == "stop" ]]; then
        if [[ -z $(pgrep -f "sing-box") ]]; then
            echoContent green " ---> sing-box关闭成功"
        else
            echoContent red " ---> sing-box关闭失败"
            echoContent red "请手动执行【ps -ef|grep -v grep|grep sing-box|awk '{print \$2}'|xargs kill -9】"
            return 1
        fi
    fi
}

handleXray() {
    if [[ -n $(find /bin /usr/bin -name "systemctl" 2>/dev/null) ]] && [[ -f /etc/systemd/system/xray.service ]]; then
        if [[ -z $(pgrep -f "xray/xray") ]] && [[ "$1" == "start" ]]; then
            systemctl start xray.service
        elif [[ -n $(pgrep -f "xray/xray") ]] && [[ "$1" == "stop" ]]; then
            systemctl stop xray.service
        fi
    elif [[ -f "/etc/init.d/xray" ]]; then
        if [[ -z $(pgrep -f "xray/xray") ]] && [[ "$1" == "start" ]]; then
            rc-service xray start
        elif [[ -n $(pgrep -f "xray/xray") ]] && [[ "$1" == "stop" ]]; then
            rc-service xray stop
        fi
    fi

    sleep 0.8

    if [[ "$1" == "start" ]]; then
        if [[ -n $(pgrep -f "xray/xray") ]]; then
            echoContent green " ---> Xray启动成功"
        else
            echoContent red "Xray启动失败"
            echoContent red "请手动执行以下命令查看错误日志："
            echoContent yellow "/etc/v2ray-agent/xray/xray run -confdir /etc/v2ray-agent/xray/conf"
            return 1
        fi
    elif [[ "$1" == "stop" ]]; then
        if [[ -z $(pgrep -f "xray/xray") ]]; then
            echoContent green " ---> Xray关闭成功"
        else
            echoContent red "xray关闭失败"
            echoContent red "请手动执行【ps -ef|grep -v grep|grep xray|awk '{print \$2}'|xargs kill -9】"
            return 1
        fi
    fi
}

reloadCore() {
    if [[ "${coreInstallType}" == "2" ]]; then
        handleSingBox stop || return 1
        handleSingBox start || return 1
    else
        handleXray stop || return 1
        handleXray start || return 1
    fi
}

checkGFWStatue() {
    readInstallType
    echoContent skyBlue "\n进度 $1/${totalProgress} : 验证服务启动状态"
    if [[ "${coreInstallType}" == "1" ]] && [[ -n $(pgrep -f "xray/xray") ]]; then
        echoContent green " ---> 服务启动成功"
    elif [[ "${coreInstallType}" == "2" ]] && [[ -n $(pgrep -f "sing-box") ]]; then
        echoContent green " ---> 服务启动成功"
    else
        echoContent red " ---> 服务启动失败，请检查终端是否有日志打印"
        return 1
    fi
}

# -------------------------------------------------------------
# Reality 参数初始化
# -------------------------------------------------------------

# 初始化端口
initXrayRealityPort() {
    if [[ -n "${currentRealityPort}" && -z "${lastInstallationConfig}" ]]; then
        read -r -p "读取到上次安装记录，是否使用上次安装时的端口 ？[y/n]:" historyRealityPortStatus
        if [[ "${historyRealityPortStatus}" == "y" ]]; then
            realityPort=${currentRealityPort}
        fi
    elif [[ -n "${currentRealityPort}" && -n "${lastInstallationConfig}" ]]; then
        realityPort=${currentRealityPort}
    fi

    while [[ -z "${realityPort}" ]]; do
        echoContent yellow "请输入端口[回车随机10000-30000]"
        read -r -p "端口:" realityPort
        if [[ -z "${realityPort}" ]]; then
            realityPort=$((RANDOM % 20001 + 10000))
        fi
        if ! [[ "${realityPort}" =~ ^[0-9]+$ ]] || ((realityPort < 1 || realityPort > 65535)); then
            echoContent red " ---> 端口不合法，请重新输入"
            realityPort=
            continue
        fi
        if [[ "${realityPort}" == "${currentRealityPort}" ]]; then
            # 沿用旧端口，需先停服务释放占用
            if [[ "${selectCoreType}" == "2" ]]; then
                handleSingBox stop
            else
                handleXray stop
            fi
        elif ! checkPort "${realityPort}"; then
            realityPort=
            continue
        fi
    done

    allowPort "${realityPort}"
    if [[ "${selectCoreType}" == "2" ]]; then
        allowPort "${realityPort}" "udp"
    fi
    echoContent yellow "\n ---> 端口: ${realityPort}"
}

# 各洲 Reality 目标域名（格式：域名|国家）
# 均已剔除：Cloudflare 代理域名、中国大陆 GFW 屏蔽域名
# 亚洲
realityDomainListAsia="www.lovelive-anime.jp|日本,zh-hk.vuejs.org|中国香港,www.samsung.com|韩国,www.acer.com|中国台湾"
# 欧洲
realityDomainListEU="www.ubuntu.com|英国,www.orange.fr|法国,www.booking.com|荷兰,www.spotify.com|瑞典,www.bahn.de|德国,www.yandex.ru|俄罗斯"
# 北美洲
realityDomainListNA="d1.awsstatic.com|美国,www.python.org|美国,github.io|美国,www.cisco.com|美国"
# 南美洲
realityDomainListSA="www.mercadolivre.com.br|巴西,www.uol.com.br|巴西,www.claro.com.br|巴西,www.banco.bradesco|巴西"
# 大洋洲
realityDomainListOC="www.telstra.com.au|澳大利亚,www.nbnco.com.au|澳大利亚,www.gov.au|澳大利亚,www.auckland.ac.nz|新西兰"
# 非洲
realityDomainListAF="www.safaricom.co.ke|肯尼亚,www.mtn.com|南非"
# 中东
realityDomainListME="www.stc.com.sa|沙特阿拉伯,www.omantel.om|阿曼"

# 从"域名|国家"条目中取出域名
getDomainFromEntry() {
    printf '%s\n' "${1%%|*}"
}

# 从"域名|国家"条目中取出国家
getCountryFromEntry() {
    local entry=$1
    if [[ "${entry}" == *"|"* ]]; then
        printf '%s\n' "${entry#*|}"
    else
        printf '%s\n' ""
    fi
}

# 选择机房所在大洲
selectRealityRegion() {
    echoContent skyBlue "\n================ 选择 VPS 机房所在大洲 ================\n"
    echoContent yellow "# 目标域名应选择与 VPS 机房同洲，延迟更低"
    echoContent green "1.亚洲      (日本、韩国、台湾、香港、新加坡等)"
    echoContent green "2.欧洲      (英国、德国、法国、荷兰、俄罗斯等)"
    echoContent green "3.北美洲    (美国、加拿大)"
    echoContent green "4.南美洲    (巴西、阿根廷等)"
    echoContent green "5.大洋洲    (澳大利亚、新西兰)"
    echoContent green "6.非洲      (南非、肯尼亚等)"
    echoContent green "7.中东      (阿联酋、沙特等)"
    echoContent green "8.手动输入  (自行指定目标域名)"
    read -r -p "请选择[默认1]:" selectRegionType

    local regionName
    manualInputMode=false
    case ${selectRegionType} in
    1 | "")
        selectRegionType=1
        realityDestDomainList="${realityDomainListAsia}"
        regionName="亚洲"
        ;;
    2)
        realityDestDomainList="${realityDomainListEU}"
        regionName="欧洲"
        ;;
    3)
        realityDestDomainList="${realityDomainListNA}"
        regionName="北美洲"
        ;;
    4)
        realityDestDomainList="${realityDomainListSA}"
        regionName="南美洲"
        ;;
    5)
        realityDestDomainList="${realityDomainListOC}"
        regionName="大洋洲"
        ;;
    6)
        realityDestDomainList="${realityDomainListAF}"
        regionName="非洲"
        ;;
    7)
        realityDestDomainList="${realityDomainListME}"
        regionName="中东"
        ;;
    8)
        manualInputMode=true
        realityDestDomainList=
        regionName="手动输入"
        ;;
    *)
        echoContent red " ---> 选择错误，请重新选择"
        selectRealityRegion
        return 0
        ;;
    esac

    if [[ "${manualInputMode}" == true ]]; then
        echoContent yellow "\n ---> 已选择：${regionName}\n"
    else
        echoContent yellow "\n ---> 已选择：${regionName}，候选域名 $(echo "${realityDestDomainList}" | awk -F',' '{print NF}') 个\n"
    fi
}

# 校验手动输入的域名格式
validateRealityDomainFormat() {
    local input=$1
    local host="${input%%:*}"
    local port="${input#*:}"

    [[ -n "${host}" ]] || return 1
    # 仅允许字母、数字、连字符、点
    [[ "${host}" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || return 1
    # 必须是多级域名
    [[ "${host}" == *.* ]] || return 1
    # 禁止连续点
    [[ "${host}" != *..* ]] || return 1

    # 端口校验（可选）
    if [[ "${input}" == *:* ]]; then
        [[ "${port}" =~ ^[0-9]+$ ]] || return 1
        ((port >= 1 && port <= 65535)) || return 1
    fi
    return 0
}

# 手动输入域名（含格式校验与可用性预检）
inputRealityDomainManual() {
    local input
    while :; do
        echoContent skyBlue "\n================ 手动输入目标域名 ================\n"
        echoContent yellow "#注意事项"
        echoContent green "1.目标域名需支持 TLS 1.3"
        echoContent green "2.禁止使用已启用 Cloudflare 代理的域名"
        echoContent green "3.建议选择与 VPS 机房同洲的知名站点"
        echoContent green "Reality目标可用域名列表：https://www.v2ray-agent.com/archives/1689439383686#heading-3\n"
        echoContent yellow "录入示例:www.python.org  或  www.python.org:443\n"
        read -r -p "请输入目标域名[不可为空]:" input

        if [[ -z "${input}" ]]; then
            echoContent red " ---> 域名不能为空，请重新输入"
            continue
        fi

        if ! validateRealityDomainFormat "${input}"; then
            echoContent red " ---> 域名格式不合法，请重新输入"
            continue
        fi

        # 可用性预检（仅提示，不阻断）
        local host="${input%%:*}"
        local port=443
        [[ "${input}" == *:* ]] && port="${input#*:}"

        if [[ -x "/etc/v2ray-agent/xray/xray" ]]; then
            local pingResult
            pingResult=$(/etc/v2ray-agent/xray/xray tls ping "${host}:${port}" 2>/dev/null)
            if [[ -z "${pingResult}" ]]; then
                echoContent red " ---> 无法连接 ${host}:${port}，该域名可能不可用"
                read -r -p "是否仍然使用？[y/n]:" forceUseStatus
                [[ "${forceUseStatus}" == "y" ]] || continue
            elif echo "${pingResult}" | grep -q "X25519MLKEM768"; then
                echoContent green " ---> 域名可用，且支持 X25519MLKEM768"
            else
                echoContent yellow " ---> 域名可用，但不支持 X25519MLKEM768（不影响使用）"
            fi
        fi

        realityServerName="${input}"
        return 0
    done
}

# 初始化客户端可用的 serverName
initRealityClientServersName() {
    if [[ -n "${currentRealityServerName}" && -z "${lastInstallationConfig}" ]]; then
        read -r -p "读取到上次安装设置的Reality域名，是否使用？[y/n]:" realityServerNameStatus
        if [[ "${realityServerNameStatus}" == "y" ]]; then
            realityServerName=${currentRealityServerName}
            realityDomainPort=${realityDomainPort:-443}
        fi
    elif [[ -n "${currentRealityServerName}" && -n "${lastInstallationConfig}" ]]; then
        realityServerName=${currentRealityServerName}
        realityDomainPort=${realityDomainPort:-443}
    fi

    if [[ -z "${realityServerName}" ]]; then
        realityDomainPort=443
        selectRealityRegion

        if [[ "${manualInputMode}" == true ]]; then
            inputRealityDomainManual || return 1
        else
            echoContent skyBlue "\n================ 配置客户端可用的serverNames ===============\n"
            echoContent yellow "#注意事项"
            echoContent green "Reality目标可用域名列表：https://www.v2ray-agent.com/archives/1689439383686#heading-3\n"
            echoContent yellow "当前区域候选域名："
            local entry idx=0
            while IFS= read -r entry; do
                [[ -n "${entry}" ]] || continue
                idx=$((idx + 1))
                local entryDomain entryCountry
                entryDomain=$(getDomainFromEntry "${entry}")
                entryCountry=$(getCountryFromEntry "${entry}")
                if [[ -n "${entryCountry}" ]]; then
                    printf "  %2d. %-26s [%s]\n" "${idx}" "${entryDomain}" "${entryCountry}"
                else
                    printf "  %2d. %s\n" "${idx}" "${entryDomain}"
                fi
            done < <(echo "${realityDestDomainList}" | tr ',' '\n')

            echoContent yellow "\n录入示例:www.python.org:443\n"
            read -r -p "请输入序号或域名，[回车]随机域名，默认端口443:" realityServerName
            if [[ -z "${realityServerName}" ]]; then
                local count
                count=$(echo "${realityDestDomainList}" | awk -F',' '{print NF}')
                local picked
                picked=$(echo "${realityDestDomainList}" | awk -F ',' -v randomNum="$(randomNum 1 "${count}")" '{print $randomNum}')
                realityServerName=$(getDomainFromEntry "${picked}")
            elif [[ "${realityServerName}" =~ ^[0-9]+$ ]]; then
                # 按序号选择
                local count
                count=$(echo "${realityDestDomainList}" | awk -F',' '{print NF}')
                if ((realityServerName >= 1 && realityServerName <= count)); then
                    local picked
                    picked=$(echo "${realityDestDomainList}" | awk -F ',' -v n="${realityServerName}" '{print $n}')
                    realityServerName=$(getDomainFromEntry "${picked}")
                else
                    echoContent red " ---> 序号超出范围，请重新输入"
                    realityServerName=
                    initRealityClientServersName
                    return 0
                fi
            elif ! validateRealityDomainFormat "${realityServerName}"; then
                echoContent red " ---> 域名格式不合法，请重新输入"
                realityServerName=
                initRealityClientServersName
                return 0
            fi
        fi

        if echo "${realityServerName}" | grep -q ":"; then
            realityDomainPort=$(echo "${realityServerName}" | awk -F "[:]" '{print $2}')
            realityServerName=$(echo "${realityServerName}" | awk -F "[:]" '{print $1}')
        fi
    fi

    if ! [[ "${realityDomainPort}" =~ ^[0-9]+$ ]]; then
        realityDomainPort=443
    fi

    realityDestDomain="${realityServerName}:${realityDomainPort}"
    echoContent yellow "\n ---> 客户端可用域名: ${realityServerName}:${realityDomainPort}\n"
}

# 生成 Reality 密钥
initRealityKey() {
    echoContent skyBlue "\n生成Reality key\n"
    if [[ -n "${currentRealityPublicKey}" && -z "${lastInstallationConfig}" ]]; then
        read -r -p "读取到上次安装记录，是否使用上次安装时的PublicKey/PrivateKey ？[y/n]:" historyKeyStatus
        echo
        if [[ "${historyKeyStatus}" == "y" ]]; then
            realityPrivateKey=${currentRealityPrivateKey}
            realityPublicKey=${currentRealityPublicKey}
        fi
    elif [[ -n "${currentRealityPublicKey}" && -n "${lastInstallationConfig}" ]]; then
        realityPrivateKey=${currentRealityPrivateKey}
        realityPublicKey=${currentRealityPublicKey}
    fi

    if [[ -z "${realityPrivateKey}" ]]; then
        if [[ "${selectCoreType}" == "2" ]]; then
            # sing-box：直接生成密钥对，不支持由私钥反推公钥
            local realityX25519Key
            realityX25519Key=$(/etc/v2ray-agent/sing-box/sing-box generate reality-keypair)
            realityPrivateKey=$(echo "${realityX25519Key}" | grep -i "PrivateKey" | head -1 | sed 's/.*:[[:space:]]*//')
            realityPublicKey=$(echo "${realityX25519Key}" | grep -i "PublicKey" | head -1 | sed 's/.*:[[:space:]]*//')
        else
            read -r -p "请输入Private Key[回车自动生成]:" historyPrivateKey
            local realityX25519Key
            if [[ -n "${historyPrivateKey}" ]]; then
                realityX25519Key=$(/etc/v2ray-agent/xray/xray x25519 -i "${historyPrivateKey}")
            else
                realityX25519Key=$(/etc/v2ray-agent/xray/xray x25519)
            fi
            realityPrivateKey=$(echo "${realityX25519Key}" | grep -i "PrivateKey" | head -1 | sed 's/.*:[[:space:]]*//')
            realityPublicKey=$(echo "${realityX25519Key}" | grep -iE "Password|PublicKey" | head -1 | sed 's/.*:[[:space:]]*//')
        fi

        if [[ -z "${realityPrivateKey}" || -z "${realityPublicKey}" ]]; then
            echoContent red " ---> 密钥生成失败"
            return 1
        fi
        echoContent green "\n privateKey:${realityPrivateKey}"
        echoContent green "\n publicKey:${realityPublicKey}"
    fi

    # sing-box 入站配置不含公钥，需单独落盘供分享链接读取
    if [[ "${selectCoreType}" == "2" ]]; then
        mkdir -p /etc/v2ray-agent/sing-box/conf/config
        echo "publicKey:${realityPublicKey}" >/etc/v2ray-agent/sing-box/conf/config/reality_key
    fi
}

# 初始化 mldsa65Seed（目标域名支持时启用，仅 Xray-core 支持）
initRealityMldsa65() {
    if [[ "${selectCoreType}" == "2" ]]; then
        echoContent skyBlue "\n检测到 sing-box 核心，跳过 ML-DSA-65（该特性仅 Xray-core 支持）\n"
        realityMldsa65Seed=
        realityMldsa65Verify=
        return 0
    fi

    echoContent skyBlue "\n生成Reality mldsa65\n"
    if [[ -n "${currentRealityMldsa65Seed}" && -z "${lastInstallationConfig}" ]]; then
        read -r -p "读取到上次安装记录，是否使用上次安装时的Seed/Verify ？[y/n]:" historyMldsa65Status
        echo
        if [[ "${historyMldsa65Status}" == "y" ]]; then
            realityMldsa65Seed=${currentRealityMldsa65Seed}
            realityMldsa65Verify=${currentRealityMldsa65Verify}
        fi
    elif [[ -n "${currentRealityMldsa65Seed}" && -n "${lastInstallationConfig}" ]]; then
        realityMldsa65Seed=${currentRealityMldsa65Seed}
        realityMldsa65Verify=${currentRealityMldsa65Verify}
    fi

    if [[ -n "${realityMldsa65Seed}" ]]; then
        return 0
    fi

    local pingResult
    pingResult=$(/etc/v2ray-agent/xray/xray tls ping "${realityServerName}:${realityDomainPort}" 2>/dev/null)
    if ! echo "${pingResult}" | grep -q "X25519MLKEM768"; then
        echoContent green " 目标域名不支持X25519MLKEM768，忽略ML-DSA-65。"
        return 0
    fi

    local length
    length=$(echo "${pingResult}" | grep "Certificate chain's total length:" | awk '{print $5}' | head -1)
    if [[ -z "${length}" ]] || ! [[ "${length}" =~ ^[0-9]+$ ]] || ((length <= 3500)); then
        echoContent green " 目标域名支持X25519MLKEM768，但是证书的长度不足，忽略ML-DSA-65。"
        echo
        return 0
    fi

    local realityMldsa65
    realityMldsa65=$(/etc/v2ray-agent/xray/xray mldsa65 2>/dev/null)
    if [[ -z "${realityMldsa65}" ]]; then
        echoContent yellow " ---> 当前 Xray-core 不支持 mldsa65，已忽略"
        return 0
    fi
    realityMldsa65Seed=$(echo "${realityMldsa65}" | grep -i "Seed" | head -1 | sed 's/.*:[[:space:]]*//')
    realityMldsa65Verify=$(echo "${realityMldsa65}" | grep -i "Verify" | head -1 | sed 's/.*:[[:space:]]*//')
}

# -------------------------------------------------------------
# 配置生成
# -------------------------------------------------------------
initXrayClients() {
    local file=${configPath}07_VLESS_vision_reality_inbounds.json
    if [[ -f "${file}" ]]; then
        jq -c '[.inbounds[1].settings.clients[]? | {id,flow,email}]' "${file}"
    else
        echo "[]"
    fi
}

initSingBoxClients() {
    local file=${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json
    if [[ -f "${file}" ]]; then
        jq -c '[.inbounds[0].users[]? | {uuid,flow,name}]' "${file}"
    else
        echo "[]"
    fi
}

initXrayConfig() {
    coreInstallType=1
    configPath=/etc/v2ray-agent/xray/conf/
    mkdir -p "${configPath}"
    echoContent skyBlue "\n进度 $1/${totalProgress} : 初始化Xray配置"
    echo

    local uuid= customEmail=
    if [[ -n "${currentUUID}" && -z "${lastInstallationConfig}" ]]; then
        read -r -p "读取到上次用户配置，是否使用上次安装的配置 ？[y/n]:" historyUUIDStatus
        if [[ "${historyUUIDStatus}" == "y" ]]; then
            uuid=${currentUUID}
        fi
    elif [[ -n "${currentUUID}" && -n "${lastInstallationConfig}" ]]; then
        uuid=${currentUUID}
    fi

    local clients
    if [[ -z "${uuid}" ]]; then
        echoContent yellow "请输入自定义UUID[需合法]，[回车]随机UUID"
        read -r -p 'UUID:' uuid
        if [[ -z "${uuid}" ]]; then
            uuid=$(/etc/v2ray-agent/xray/xray uuid)
        fi
        echoContent yellow "\n请输入自定义用户名[需合法]，[回车]随机用户名"
        read -r -p '用户名:' customEmail
        if [[ -z "${customEmail}" ]]; then
            customEmail="$(echo "${uuid}" | cut -d "-" -f 1)-vless_reality_vision"
        fi
        clients="[{\"id\":\"${uuid}\",\"flow\":\"xtls-rprx-vision\",\"email\":\"${customEmail}\"}]"
        echoContent green "\n ${customEmail}:${uuid}"
        echo
    else
        clients=$(initXrayClients)
    fi

    # log
    cat <<EOF >"${configPath}00_log.json"
{
  "log": {
    "error": "/etc/v2ray-agent/xray/error.log",
    "loglevel": "warning",
    "dnsLog": false
  }
}
EOF

    # policy
    cat <<EOF >"${configPath}12_policy.json"
{
  "policy": {
      "levels": {
          "0": {
              "handshake": $((1 + RANDOM % 4)),
              "connIdle": $((250 + RANDOM % 51))
          }
      }
  }
}
EOF

    # dns
    cat <<EOF >"${configPath}11_dns.json"
{
    "dns": {
        "servers": [
          "localhost"
        ]
  }
}
EOF

    # outbounds
    cat <<EOF >"${configPath}z_direct_outbound.json"
{
    "outbounds":[
        {
            "protocol":"freedom",
            "tag":"z_direct_outbound"
        }
    ]
}
EOF

    cat <<EOF >"${configPath}blackhole_out.json"
{
    "outbounds":[
        {
            "protocol":"blackhole",
            "tag":"blackhole_out"
        }
    ]
}
EOF

    # Reality 入站
    echoContent skyBlue "\n===================== 配置VLESS+Reality =====================\n"
    initXrayRealityPort || return 1
    initRealityClientServersName || return 1
    initRealityKey || return 1
    initRealityMldsa65 || return 1

    local realitySettings
    realitySettings=$(jq -n \
        --arg target "${realityServerName}:${realityDomainPort}" \
        --arg serverName "${realityServerName}" \
        --arg privateKey "${realityPrivateKey}" \
        --arg publicKey "${realityPublicKey}" \
        --arg shortId "${realityShortId}" \
        --arg seed "${realityMldsa65Seed}" \
        --arg verify "${realityMldsa65Verify}" \
        '{
            show: false,
            target: $target,
            xver: 0,
            serverNames: [$serverName],
            privateKey: $privateKey,
            publicKey: $publicKey,
            minClientVer: "1.8.2",
            maxTimeDiff: 70000,
            shortIds: ["", $shortId]
        }
        + (if $seed != "" then {mldsa65Seed: $seed} else {} end)
        + (if $verify != "" then {mldsa65Verify: $verify} else {} end)') || return 1

    jq -n \
        --argjson port "${realityPort}" \
        --argjson localPort "${realityLocalPort}" \
        --argjson clients "${clients}" \
        --argjson realitySettings "${realitySettings}" \
        '{
          "inbounds": [
            {
              "tag": "dokodemo-in-VLESSReality",
              "port": $port,
              "protocol": "dokodemo-door",
              "settings": {
                "address": "127.0.0.1",
                "port": $localPort,
                "network": "tcp"
              },
              "sniffing": {
                "enabled": true,
                "destOverride": ["tls"],
                "routeOnly": true
              }
            },
            {
              "listen": "127.0.0.1",
              "port": $localPort,
              "protocol": "vless",
              "settings": {
                "clients": $clients,
                "decryption": "none",
                "fallbacks": []
              },
              "streamSettings": {
                "network": "tcp",
                "security": "reality",
                "realitySettings": $realitySettings
              },
              "sniffing": {
                "enabled": true,
                "destOverride": ["http","tls","quic"],
                "routeOnly": true
              }
            }
          ]
        }' >"${configPath}07_VLESS_vision_reality_inbounds.json" || return 1

    # routing：保留 Reality SNI 白名单防护，防止被当作开放代理滥用
    jq -n --arg sni "full:$(echo "${realityServerName}" | tr '[:upper:]' '[:lower:]')" '{
      "routing": {
        "rules": [
          {
            "ruleTag": "agent_guard_reality_sni_allow",
            "type": "field",
            "inboundTag": ["dokodemo-in-VLESSReality"],
            "domain": [$sni],
            "outboundTag": "z_direct_outbound"
          },
          {
            "ruleTag": "agent_guard_reality_sni_deny",
            "type": "field",
            "inboundTag": ["dokodemo-in-VLESSReality"],
            "outboundTag": "blackhole_out"
          },
          {
            "ruleTag": "agent_default",
            "type": "field",
            "network": "tcp,udp",
            "outboundTag": "z_direct_outbound"
          }
        ]
      }
    }' >"${configPath}09_routing.json" || return 1

    # 校验配置
    if ! /etc/v2ray-agent/xray/xray run -test -confdir "${configPath}" >/etc/v2ray-agent/xray/tmp/check.log 2>&1; then
        echoContent red " ---> 配置校验失败"
        cat /etc/v2ray-agent/xray/tmp/check.log
        return 1
    fi
    echoContent green " ---> 配置校验通过"
}

initSingBoxConfig() {
    coreInstallType=2
    singBoxConfigPath=/etc/v2ray-agent/sing-box/conf/config/
    mkdir -p "${singBoxConfigPath}"
    mkdir -p /etc/v2ray-agent/sing-box/tmp
    echoContent skyBlue "\n进度 $1/${totalProgress} : 初始化sing-box配置"
    echo

    local uuid= customEmail=
    if [[ -n "${currentUUID}" && -z "${lastInstallationConfig}" ]]; then
        read -r -p "读取到上次用户配置，是否使用上次安装的配置 ？[y/n]:" historyUUIDStatus
        if [[ "${historyUUIDStatus}" == "y" ]]; then
            uuid=${currentUUID}
        fi
    elif [[ -n "${currentUUID}" && -n "${lastInstallationConfig}" ]]; then
        uuid=${currentUUID}
    fi

    local users
    if [[ -z "${uuid}" ]]; then
        echoContent yellow "请输入自定义UUID[需合法]，[回车]随机UUID"
        read -r -p 'UUID:' uuid
        if [[ -z "${uuid}" ]]; then
            uuid=$(/etc/v2ray-agent/sing-box/sing-box generate uuid)
        fi
        echoContent yellow "\n请输入自定义用户名[需合法]，[回车]随机用户名"
        read -r -p '用户名:' customEmail
        if [[ -z "${customEmail}" ]]; then
            customEmail="$(echo "${uuid}" | cut -d "-" -f 1)-VLESS_Reality_Vision"
        fi
        users="[{\"uuid\":\"${uuid}\",\"flow\":\"xtls-rprx-vision\",\"name\":\"${customEmail}\"}]"
        echoContent green "\n ${customEmail}:${uuid}"
        echo
    else
        users=$(initSingBoxClients)
    fi

    # log
    cat <<EOF >"${singBoxConfigPath}00_log.json"
{
  "log": {
    "level": "warn",
    "timestamp": true
  }
}
EOF

    echoContent skyBlue "\n===================== 配置VLESS+Reality =====================\n"
    initXrayRealityPort || return 1
    initRealityClientServersName || return 1
    initRealityKey || return 1
    initRealityMldsa65 || return 1

    jq -n \
        --argjson port "${realityPort}" \
        --argjson users "${users}" \
        --arg serverName "${realityServerName}" \
        --argjson serverPort "${realityDomainPort}" \
        --arg privateKey "${realityPrivateKey}" \
        --arg shortId "${realityShortId}" \
        '{
          "inbounds": [
            {
              "type": "vless",
              "listen": "::",
              "listen_port": $port,
              "tag": "VLESSReality",
              "users": $users,
              "tls": {
                "enabled": true,
                "server_name": $serverName,
                "reality": {
                  "enabled": true,
                  "handshake": {
                    "server": $serverName,
                    "server_port": $serverPort
                  },
                  "private_key": $privateKey,
                  "short_id": ["", $shortId]
                }
              }
            }
          ]
        }' >"${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json" || return 1

    # 合并并校验配置
    if ! singBoxMergeConfig; then
        echoContent red " ---> 配置校验失败"
        echoContent yellow "请手动执行【 /etc/v2ray-agent/sing-box/sing-box merge config.json -C /etc/v2ray-agent/sing-box/conf/config/ -D /etc/v2ray-agent/sing-box/conf/ 】查看错误"
        return 1
    fi
    echoContent green " ---> 配置校验通过"
}

# -------------------------------------------------------------
# 账号输出
# -------------------------------------------------------------
showAccounts() {
    readInstallType
    readRealityConfig

    if [[ -z "${coreInstallType}" ]]; then
        echoContent red " ---> 没有检测到安装目录，请先执行安装"
        return 1
    fi

    local file port serverName publicKey mldsa65Verify shortId usersFilter
    if [[ "${coreInstallType}" == "1" ]]; then
        file=${configPath}07_VLESS_vision_reality_inbounds.json
        port=$(jq -r '.inbounds[0].port' "${file}")
        serverName=$(jq -r '.inbounds[1].streamSettings.realitySettings.serverNames[0]' "${file}")
        publicKey=$(jq -r '.inbounds[1].streamSettings.realitySettings.publicKey // empty' "${file}")
        mldsa65Verify=$(jq -r '.inbounds[1].streamSettings.realitySettings.mldsa65Verify // empty' "${file}")
        shortId=$(jq -r '.inbounds[1].streamSettings.realitySettings.shortIds | map(select(. != "")) | .[0] // empty' "${file}")
        usersFilter='.inbounds[1].settings.clients[]?'
    else
        file=${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json
        port=$(jq -r '.inbounds[0].listen_port' "${file}")
        serverName=$(jq -r '.inbounds[0].tls.server_name' "${file}")
        publicKey=${currentRealityPublicKey}
        mldsa65Verify=
        shortId=$(jq -r '.inbounds[0].tls.reality.short_id | map(select(. != "")) | .[0] // empty' "${file}")
        usersFilter='.inbounds[0].users[]?'
    fi

    if [[ -z "${publicKey}" || "${publicKey}" == "null" ]]; then
        echoContent red " ---> 未读取到 publicKey，无法生成可用链接"
        return 1
    fi

    local mldsa65Param=
    if [[ -n "${mldsa65Verify}" && "${mldsa65Verify}" != "null" ]]; then
        mldsa65Param="&pqv=${mldsa65Verify}"
    fi

    local publicIP
    publicIP=$(getPublicIP)

    echoContent skyBlue "============================= VLESS reality_vision [推荐]  ==============================\n"

    while IFS= read -r user; do
        [[ -n "${user}" ]] || continue
        local email id
        email=$(echo "${user}" | jq -r '.email // .name')
        id=$(echo "${user}" | jq -r '.id // .uuid')

        echoContent skyBlue "\n ---> 账号:${email}"
        echo
        echoContent yellow " ---> 通用格式(VLESS+reality+uTLS+Vision)"
        echoContent green "    vless://${id}@${publicIP}:${port}?encryption=none&security=reality${mldsa65Param}&type=tcp&sni=${serverName}&fp=chrome&pbk=${publicKey}&sid=${shortId}&flow=xtls-rprx-vision#${email}\n"

        echoContent yellow " ---> 格式化明文(VLESS+reality+uTLS+Vision)"
        echoContent green "协议类型:VLESS reality，地址:${publicIP}，publicKey:${publicKey}，shortId: ${shortId}${mldsa65Param:+，pqv=${mldsa65Verify}}，serverNames：${serverName}，端口:${port}，用户ID:${id}，传输方式:tcp，账户名:${email}\n"

        echoContent yellow " ---> 二维码 VLESS(VLESS+reality+uTLS+Vision)"
        echoContent green "    https://api.qrserver.com/v1/create-qr-code/?size=400x400&data=vless%3A%2F%2F${id}%40${publicIP}%3A${port}%3Fencryption%3Dnone%26security%3Dreality%26type%3Dtcp%26sni%3D${serverName}%26fp%3Dchrome%26pbk%3D${publicKey}%26sid%3D${shortId}%26flow%3Dxtls-rprx-vision%23${email}\n"
    done < <(jq -c "${usersFilter}" "${file}")
}

# -------------------------------------------------------------
# 用户管理
# -------------------------------------------------------------

# 校验当前核心配置
validateCoreConfig() {
    if [[ "${coreInstallType}" == "2" ]]; then
        singBoxMergeConfig
    else
        /etc/v2ray-agent/xray/xray run -test -confdir "${configPath}" >/dev/null 2>&1
    fi
}

addUser() {
    readInstallType
    if [[ -z "${coreInstallType}" ]]; then
        echoContent red " ---> 没有检测到安装目录，请先执行安装"
        return 1
    fi

    local file uuid customEmail result
    if [[ "${coreInstallType}" == "1" ]]; then
        file=${configPath}07_VLESS_vision_reality_inbounds.json
    else
        file=${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json
    fi

    echoContent yellow "请输入自定义UUID[需合法]，[回车]随机UUID"
    read -r -p 'UUID:' uuid
    if [[ -z "${uuid}" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            uuid=$(/etc/v2ray-agent/xray/xray uuid)
        else
            uuid=$(/etc/v2ray-agent/sing-box/sing-box generate uuid)
        fi
    fi

    echoContent yellow "\n请输入自定义用户名[需合法]，[回车]随机用户名"
    read -r -p '用户名:' customEmail
    if [[ -z "${customEmail}" ]]; then
        if [[ "${coreInstallType}" == "1" ]]; then
            customEmail="$(echo "${uuid}" | cut -d "-" -f 1)-vless_reality_vision"
        else
            customEmail="$(echo "${uuid}" | cut -d "-" -f 1)-VLESS_Reality_Vision"
        fi
    fi

    # 先备份，校验失败时回滚
    cp -f "${file}" "${file}.bak" || return 1

    if [[ "${coreInstallType}" == "1" ]]; then
        result=$(jq --arg id "${uuid}" --arg email "${customEmail}" \
            '.inbounds[1].settings.clients += [{"id":$id,"flow":"xtls-rprx-vision","email":$email}]' "${file}") || return 1
    else
        result=$(jq --arg uuid "${uuid}" --arg name "${customEmail}" \
            '.inbounds[0].users += [{"uuid":$uuid,"flow":"xtls-rprx-vision","name":$name}]' "${file}") || return 1
    fi
    echo "${result}" | jq . >"${file}" || return 1

    if ! validateCoreConfig; then
        echoContent red " ---> 配置校验失败，已回滚"
        mv -f "${file}.bak" "${file}"
        return 1
    fi
    rm -f "${file}.bak"

    reloadCore || return 1
    echoContent green " ---> 添加用户成功: ${customEmail}"
    showAccounts 1
}

removeUser() {
    readInstallType
    if [[ -z "${coreInstallType}" ]]; then
        echoContent red " ---> 没有检测到安装目录，请先执行安装"
        return 1
    fi

    local file users count nameFilter result
    if [[ "${coreInstallType}" == "1" ]]; then
        file=${configPath}07_VLESS_vision_reality_inbounds.json
        nameFilter='.inbounds[1].settings.clients[]?.email'
        users=$(jq -r "${nameFilter}" "${file}")
        count=$(jq '.inbounds[1].settings.clients | length' "${file}")
    else
        file=${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json
        nameFilter='.inbounds[0].users[]?.name'
        users=$(jq -r "${nameFilter}" "${file}")
        count=$(jq '.inbounds[0].users | length' "${file}")
    fi

    if ((count == 0)); then
        echoContent red " ---> 没有可删除的用户"
        return 1
    fi

    echoContent skyBlue "\n请选择要删除的用户:"
    echo "${users}" | awk '{print ""NR""":"$0}'
    read -r -p "请输入:" delUserIndex

    if ! [[ "${delUserIndex}" =~ ^[0-9]+$ ]] || ((delUserIndex < 1 || delUserIndex > count)); then
        echoContent red " ---> 输入有误"
        return 1
    fi

    cp -f "${file}" "${file}.bak" || return 1

    if [[ "${coreInstallType}" == "1" ]]; then
        result=$(jq --argjson index "$((delUserIndex - 1))" 'del(.inbounds[1].settings.clients[$index])' "${file}") || return 1
    else
        result=$(jq --argjson index "$((delUserIndex - 1))" 'del(.inbounds[0].users[$index])' "${file}") || return 1
    fi
    echo "${result}" | jq . >"${file}" || return 1

    if ! validateCoreConfig; then
        echoContent red " ---> 配置校验失败，已回滚"
        mv -f "${file}.bak" "${file}"
        return 1
    fi
    rm -f "${file}.bak"

    reloadCore || return 1
    echoContent green " ---> 删除用户成功"
}

# -------------------------------------------------------------
# 日志
# -------------------------------------------------------------
checkLog() {
    readInstallType
    if [[ -z "${coreInstallType}" ]]; then
        echoContent red " ---> 没有检测到安装目录，请先执行安装"
        return 1
    fi

    echoContent skyBlue "\n功能 1/1 : 查看日志"
    echoContent red "\n=============================================================="

    if [[ "${coreInstallType}" == "2" ]]; then
        # sing-box 日志输出到 stdout，由服务管理器接管
        echoContent yellow "1.查看 sing-box 服务日志"
        echoContent red "=============================================================="
        read -r -p "请选择:" selectLogType
        if [[ "${selectLogType}" == "1" ]]; then
            if [[ -n $(find /bin /usr/bin -name "systemctl" 2>/dev/null) ]]; then
                journalctl -u sing-box.service -f
            else
                tail -f /var/log/messages
            fi
        fi
        return 0
    fi

    local configPathLog=${configPath//conf\//}
    echoContent yellow "1.监听access日志"
    echoContent yellow "2.监听error日志"
    echoContent yellow "3.清空日志"
    echoContent red "=============================================================="
    read -r -p "请选择:" selectLogType

    case ${selectLogType} in
    1) tail -f "${configPathLog}access.log" ;;
    2) tail -f "${configPathLog}error.log" ;;
    3)
        echo >"${configPathLog}access.log"
        echo >"${configPathLog}error.log"
        echoContent green " ---> 日志已清空"
        ;;
    esac
}

# -------------------------------------------------------------
# 卸载
# -------------------------------------------------------------
unInstall() {
    read -r -p "是否确认卸载安装内容？[y/n]:" unInstallStatus
    if [[ "${unInstallStatus}" != "y" ]]; then
        echoContent green " ---> 放弃卸载"
        return 0
    fi

    handleXray stop >/dev/null 2>&1
    handleSingBox stop >/dev/null 2>&1

    if [[ -n $(find /bin /usr/bin -name "systemctl" 2>/dev/null) ]]; then
        systemctl disable xray.service >/dev/null 2>&1
        systemctl disable sing-box.service >/dev/null 2>&1
        rm -f /etc/systemd/system/xray.service /etc/systemd/system/sing-box.service
        systemctl daemon-reload >/dev/null 2>&1
    else
        rc-update del xray default >/dev/null 2>&1
        rc-update del sing-box default >/dev/null 2>&1
        rm -f /etc/init.d/xray /etc/init.d/sing-box
    fi

    rm -rf /etc/v2ray-agent
    rm -f /usr/bin/reality /usr/sbin/reality /usr/bin/sb /usr/sbin/sb /usr/bin/vasma /usr/sbin/vasma
    echoContent green " ---> 卸载完成"
}

# -------------------------------------------------------------
# 快捷方式
# -------------------------------------------------------------
aliasInstall() {
    local scriptPath installPath=/etc/v2ray-agent/install.sh
    local linkPath=/usr/bin/reality

    # 定位脚本自身
    scriptPath=$(readlink -f "$0" 2>/dev/null)

    # 通过管道或进程替换运行时 $0 不是真实文件，需重新下载脚本到固定路径
    if [[ -z "${scriptPath}" || ! -f "${scriptPath}" ]]; then
        echoContent yellow " ---> 检测到脚本非本地文件运行，正在下载到 ${installPath}"
        mkdir -p /etc/v2ray-agent
        if ! curl -sL --max-time 60 -o "${installPath}" \
            "https://raw.githubusercontent.com/qqgtr/qqgtr-reality/main/install.sh" 2>/dev/null; then
            echoContent red " ---> 脚本下载失败，无法创建快捷方式"
            echoContent yellow "     请下载脚本到本地后重新执行：bash install.sh"
            return 0
        fi
        # 校验下载内容是否为有效脚本
        if ! bash -n "${installPath}" 2>/dev/null || ! grep -q "realityDomainListAsia" "${installPath}" 2>/dev/null; then
            echoContent red " ---> 下载的脚本校验失败，已清理"
            rm -f "${installPath}"
            echoContent yellow "     请下载脚本到本地后重新执行：bash install.sh"
            return 0
        fi
        chmod +x "${installPath}" 2>/dev/null
        scriptPath="${installPath}"
    elif [[ "${scriptPath}" != "${installPath}" ]]; then
        # 本地文件运行：复制到固定路径，避免原文件被删除后链接失效
        mkdir -p /etc/v2ray-agent
        if cp -f "${scriptPath}" "${installPath}" 2>/dev/null; then
            chmod +x "${installPath}" 2>/dev/null
            scriptPath="${installPath}"
        fi
    fi

    # 清理旧版快捷方式（vasma、sb 均为历史命名，sb 与 lrzsz 包冲突）
    rm -f /usr/bin/vasma /usr/sbin/vasma /usr/bin/sb /usr/sbin/sb 2>/dev/null

    # 若 reality 已被其他程序占用，则不覆盖
    if [[ -e "${linkPath}" && ! -L "${linkPath}" ]]; then
        echoContent yellow " ---> 检测到 ${linkPath} 已被其他程序占用，跳过创建快捷方式"
        echoContent yellow "     可直接执行 ${scriptPath} 运行本脚本"
        return 0
    fi
    if [[ -L "${linkPath}" ]]; then
        local linkTarget
        linkTarget=$(readlink -f "${linkPath}" 2>/dev/null)
        if [[ -n "${linkTarget}" && "${linkTarget}" != "${scriptPath}" ]]; then
            echoContent yellow " ---> 检测到 reality 已指向其他程序(${linkTarget})，跳过创建快捷方式"
            echoContent yellow "     可直接执行 ${scriptPath} 运行本脚本"
            return 0
        fi
    fi

    # 校验 PATH 中是否存在更优先的同名命令
    local existing
    existing=$(command -v reality 2>/dev/null)
    if [[ -n "${existing}" && "${existing}" != "${linkPath}" ]]; then
        echoContent yellow " ---> 检测到 ${existing} 已占用 reality 命令，跳过创建快捷方式"
        echoContent yellow "     可直接执行 ${scriptPath} 运行本脚本"
        return 0
    fi

    rm -f "${linkPath}" 2>/dev/null
    if ln -sf "${scriptPath}" "${linkPath}" 2>/dev/null; then
        echoContent green " ---> 快捷方式已创建，可执行 reality 运行本脚本"
    else
        echoContent yellow " ---> 快捷方式创建失败，可直接执行 ${scriptPath}"
    fi
}

# -------------------------------------------------------------
# 主流程：一键无域名 Reality
# -------------------------------------------------------------

# 选择核心
selectCoreInstall() {
    echoContent skyBlue "\n功能 : 选择核心"
    echoContent red "\n=============================================================="
    echoContent yellow "1.Xray-core"
    echoContent yellow "2.sing-box"
    echoContent red "=============================================================="
    read -r -p "请选择[默认1]:" selectCoreType
    case ${selectCoreType} in
    1 | "") selectCoreType=1 ;;
    2) selectCoreType=2 ;;
    *)
        echoContent red ' ---> 选择错误，重新选择'
        selectCoreInstall
        ;;
    esac
}

installReality() {
    selectCoreInstall

    # 切换核心时清理另一方的残留配置
    if [[ "${selectCoreType}" == "1" ]]; then
        cleanUpSingBox
    else
        cleanUpXray
    fi

    readInstallType
    readRealityConfig
    readLastInstallationConfig

    totalProgress=6
    installTools 1 || return 1

    if [[ "${selectCoreType}" == "1" ]]; then
        installXray 2 || return 1
        installXrayService 3 || return 1
        initXrayConfig 4 || return 1
        handleXray stop
        handleXray start || return 1
    else
        installSingBox 2 || return 1
        installSingBoxService 3 || return 1
        initSingBoxConfig 4 || return 1
        handleSingBox stop
        handleSingBox start || return 1
    fi

    checkGFWStatue 5 || return 1
    showAccounts 6
}

# 清理 sing-box 残留（切换到 Xray 时）
cleanUpSingBox() {
    if [[ -f "/etc/systemd/system/sing-box.service" ]] || [[ -f "/etc/init.d/sing-box" ]]; then
        handleSingBox stop >/dev/null 2>&1
        if [[ -n $(find /bin /usr/bin -name "systemctl" 2>/dev/null) ]]; then
            systemctl disable sing-box.service >/dev/null 2>&1
            rm -f /etc/systemd/system/sing-box.service
            systemctl daemon-reload >/dev/null 2>&1
        else
            rc-update del sing-box default >/dev/null 2>&1
            rm -f /etc/init.d/sing-box
        fi
        rm -rf /etc/v2ray-agent/sing-box/conf/config.json
        rm -rf /etc/v2ray-agent/sing-box/conf/config/
        echoContent yellow " ---> 已清理 sing-box 配置"
    fi
}

# 清理 Xray 残留（切换到 sing-box 时）
cleanUpXray() {
    if [[ -f "/etc/systemd/system/xray.service" ]] || [[ -f "/etc/init.d/xray" ]]; then
        handleXray stop >/dev/null 2>&1
        if [[ -n $(find /bin /usr/bin -name "systemctl" 2>/dev/null) ]]; then
            systemctl disable xray.service >/dev/null 2>&1
            rm -f /etc/systemd/system/xray.service
            systemctl daemon-reload >/dev/null 2>&1
        else
            rc-update del xray default >/dev/null 2>&1
            rm -f /etc/init.d/xray
        fi
        rm -rf /etc/v2ray-agent/xray/conf
        echoContent yellow " ---> 已清理 Xray 配置"
    fi
}

showInstallStatus() {
    readInstallType
    if [[ "${coreInstallType}" == "1" ]]; then
        if [[ -n $(pgrep -f "xray/xray") ]]; then
            echoContent green "当前核心：Xray-core（运行中）"
        else
            echoContent red "当前核心：Xray-core（未运行）"
        fi
    elif [[ "${coreInstallType}" == "2" ]]; then
        if [[ -n $(pgrep -f "sing-box") ]]; then
            echoContent green "当前核心：sing-box（运行中）"
        else
            echoContent red "当前核心：sing-box（未运行）"
        fi
    else
        echoContent yellow "当前核心：未安装"
    fi
}

menu() {
    cd "$HOME" || exit
    echoContent red "\n=============================================================="
    echoContent green "v2ray-agent 精简版（仅无域名 Reality）"
    echoContent green "协议：VLESS+Reality+uTLS+Vision"
    echoContent red "=============================================================="
    showInstallStatus
    echoContent red "=============================================================="

    if [[ -n "${coreInstallType}" ]]; then
        echoContent yellow "1.重新安装 / 切换核心"
    else
        echoContent yellow "1.一键安装无域名Reality"
    fi
    echoContent yellow "2.查看账号"
    echoContent yellow "3.添加用户"
    echoContent yellow "4.删除用户"
    echoContent yellow "5.更新核心"
    echoContent yellow "6.查看日志"
    echoContent yellow "7.卸载"
    echoContent red "=============================================================="

    mkdirTools
    aliasInstall
    read -r -p "请选择:" selectInstallType
    case ${selectInstallType} in
    1) installReality ;;
    2) showAccounts 1 ;;
    3) addUser ;;
    4) removeUser ;;
    5)
        readInstallType
        if [[ -z "${coreInstallType}" ]]; then
            echoContent red " ---> 没有检测到安装目录，请先执行安装"
        elif [[ "${coreInstallType}" == "1" ]]; then
            updateXrayCore && reloadCore
        else
            updateSingBoxCore && reloadCore
        fi
        ;;
    6) checkLog ;;
    7) unInstall ;;
    *) echoContent red " ---> 选择错误" ;;
    esac
}

initVar "$1"
checkRoot
checkSystem
checkCPUVendor

readInstallType
readRealityConfig
if [[ "${coreInstallType}" == "1" ]]; then
    currentUUID=$(jq -r '.inbounds[1].settings.clients[0].id // empty' "${configPath}07_VLESS_vision_reality_inbounds.json")
elif [[ "${coreInstallType}" == "2" ]]; then
    currentUUID=$(jq -r '.inbounds[0].users[0].uuid // empty' "${singBoxConfigPath}07_VLESS_vision_reality_inbounds.json")
fi

menu
