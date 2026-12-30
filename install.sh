#!/usr/bin/env bash
# Server Bootstrap 安装入口，使用 Bash 直接绘制多选菜单。
set -euo pipefail

if [[ ! -r /etc/os-release ]]; then
    printf '无法读取 /etc/os-release，请在 Ubuntu 或 Debian 上运行。\n' >&2
    exit 1
fi
# shellcheck source=/dev/null
source /etc/os-release
case ${ID:-} in
    ubuntu|debian) ;;
    *) printf '仅支持 Ubuntu 和 Debian，当前系统为 %s。\n' "${PRETTY_NAME:-未知}" >&2; exit 1 ;;
esac

if [[ ! -t 0 || ! -t 1 ]]; then
    printf '请在交互式终端中运行 ./install.sh。\n' >&2
    exit 1
fi

base_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
labels=()
targets=()
selected=()
main=()
software=()
security=()

add_item() {
    local -n section=${3:-main}
    section+=("${#labels[@]}")
    labels+=("$1")
    targets+=("$2")
    selected+=(0)
}

main+=(software security)
add_item '安装 Codex CLI' '@codex' software
add_item '安装 Docker' '@docker' software
add_item '安装百度网盘 Skill（需要 Codex CLI）' '@baidu' software
add_item '设置 IP 白名单（仅 Cloudflare 和 GitHub Actions）' '@allowlist' security
add_item '设置 SSH 登录（仅允许 SSH 密钥）' '@ssh' security
add_item '更新系统    升级软件包，开启每日安全更新，关闭自动重启' '@update'

# 仅从文件名生成菜单，避免加载菜单时运行模块代码。
for file in "$base_dir"/modules/*.sh; do
    [[ -f $file ]] || continue
    name=${file##*/}
    [[ $name != *[[:cntrl:]]* ]] || continue
    add_item "模块        ${name%.sh}" "$file"
done
add_item '重启系统    在其他任务完成后单独确认' '@reboot'

count_selected() {
    local i
    count=0 software_count=0 security_count=0
    for i in "${!selected[@]}"; do count=$((count + selected[i])); done
    for i in "${software[@]}"; do software_count=$((software_count + selected[i])); done
    for i in "${security[@]}"; do security_count=$((security_count + selected[i])); done
}

draw_menu() {
    local i row line mark title
    local -n rows=$menu
    printf '\033[H\033[J\033[1;36m  Server Bootstrap\033[0m  ·  %s\n\n' "${PRETTY_NAME:-$ID}"
    case $menu in
        main) title='选择操作' ;;
        software) title='软件包安装' ;;
        security) title='安全加固' ;;
    esac
    printf '  %s    共选 %d 项\n\n' "$title" "$count"
    for i in "${!rows[@]}"; do
        row=${rows[i]}
        case $row in
            software) line=" ▸  软件包安装  已选 $software_count/${#software[@]}" ;;
            security) line=" ▸  安全加固    已选 $security_count/${#security[@]}" ;;
            *)
                mark=' '
                if ((selected[row])); then mark=x; fi
                line="[$mark] ${labels[row]}"
                ;;
        esac
        line="$((i + 1)). $line"
        if ((i == cursor)); then
            printf '  \033[1;36m> %s\033[0m\n' "$line"
        else
            printf '    %s\n' "$line"
        fi
    done
    case $menu in
        main)
            printf '\n  ↑/↓ 移动    空格或数字 选择    → 进入子菜单\n'
            printf '  A 全选/清空（不含安全加固和重启）\n'
            ;;
        software)
            printf '\n  已安装的软件会更新。选择网盘会同时处理 Codex CLI 和 bdpan。\n'
            printf '  ↑/↓ 移动    空格或数字 勾选    A 全选/清空    ← 返回\n'
            ;;
        security)
            printf '\n  白名单每天刷新，仅允许所列来源访问 TCP 22、80、443。\n'
            printf '  SSH 密钥模式将禁止密码登录。请先验证密钥和备用管理入口。\n'
            printf '  ↑/↓ 移动    空格或数字 勾选    ← 返回\n'
            ;;
    esac
    printf '  Enter 展开或查看清单    Q 退出\n\n  %s' "$notice"
}

read_key() {
    local tail
    IFS= read -rsn1 key || exit 1
    if [[ $key == $'\e' ]]; then
        IFS= read -rsn2 -t 0.2 tail || true
        key+=$tail
    fi
}

confirm_selection() {
    local i
    printf '\033[H\033[J\033[1;36m  确认操作\033[0m  ·  共 %d 项\n\n' "$count"
    for i in "${!targets[@]}"; do
        ((selected[i])) || continue
        printf '    + %s\n' "${labels[i]}"
        case ${targets[i]} in
            @update)
                printf '      完整升级可能移除冲突包，请核对 APT 提示。\n'
                printf '      后续自动安装的更新将限定为发行版安全更新。\n' ;;
            @docker) printf '      安装或升级 Docker Engine 可能中断正在运行的容器。\n' ;;
            @baidu) printf '      自动安装或更新 Codex CLI 和配套 bdpan 工具。\n' ;;
            @allowlist) printf '      仅放行 TCP 22、80、443。普通 SSH 来源将无法重新连接。\n' ;;
            @ssh) printf '      禁止密码和键盘交互认证，登录必须使用有效的 SSH 密钥。\n' ;;
        esac
    done
    printf '\n  Y 开始执行    Enter 返回修改    Q 退出\n'
    while true; do
        read_key
        case $key in
            y|Y) return 0 ;;
            ''|n|N|$'\e') return 1 ;;
            q|Q) exit 0 ;;
        esac
    done
}

toggle_all() {
    local i value=0
    local -a eligible=() candidates=("${!targets[@]}")
    if [[ $menu == software ]]; then candidates=("${software[@]}"); fi
    for i in "${candidates[@]}"; do
        case ${targets[i]} in @allowlist|@ssh|@reboot) continue ;; esac
        eligible+=("$i")
        if ((!selected[i])); then value=1; fi
    done
    for i in "${eligible[@]}"; do selected[i]=$value; done
}

choose_items() {
    local menu=main cursor=0 parent=0 row notice='' key
    local -n rows=main
    while true; do
        count_selected
        draw_menu
        read_key
        notice=''
        case $key in
            $'\e[A'|$'\eOA'|k|K) cursor=$(((cursor + ${#rows[@]} - 1) % ${#rows[@]})); continue ;;
            $'\e[B'|$'\eOB'|j|J) cursor=$(((cursor + 1) % ${#rows[@]})); continue ;;
            $'\e[D'|$'\eOD'|$'\e'|b|B)
                if [[ $menu != main ]]; then
                    menu=main
                    local -n rows=main
                    cursor=$parent
                fi
                continue ;;
            q|Q) exit 0 ;;
            a|A) if [[ $menu != security ]]; then toggle_all; fi; continue ;;
            [1-9])
                if ((key > ${#rows[@]})); then continue; fi
                cursor=$((key - 1))
                key=' ' ;;
            ' '|''|$'\e[C'|$'\eOC') ;;
            *) continue ;;
        esac
        row=${rows[cursor]}
        if [[ $row == software || $row == security ]]; then
            parent=$cursor
            menu=$row
            local -n rows=$menu
            cursor=0
        elif [[ $key == ' ' ]]; then
            selected[row]=$((1 - selected[row]))
        elif [[ -z $key ]]; then
            if ((count == 0)); then
                notice='请先按空格选择至少一项。'
            elif confirm_selection; then
                return
            fi
        fi
    done
}

as_root() {
    if ((EUID == 0)); then
        "$@"
    elif command -v sudo >/dev/null; then
        sudo "$@"
    else
        printf '此操作需要管理员权限。请使用 root 运行或安装 sudo。\n' >&2
        return 1
    fi
}

security_policy() {
    # APT 会合并列表，先清空旧来源和每周日期限制，再指定本发行版的安全源。
    cat <<'APT'
// Managed by Server Bootstrap
APT::Periodic::Enable "1";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Automatic-Reboot-WithUsers "false";
Unattended-Upgrade::InstallOnShutdown "false";
#clear Unattended-Upgrade::Update-Days;
#clear Unattended-Upgrade::Allowed-Origins;
#clear Unattended-Upgrade::Origins-Pattern;
APT
    if [[ $ID == ubuntu ]]; then
        cat <<'APT'
Unattended-Upgrade::Allowed-Origins {
    "Ubuntu:${distro_codename}-security";
    "UbuntuESMApps:${distro_codename}-apps-security";
    "UbuntuESM:${distro_codename}-infra-security";
};
APT
    else
        cat <<'APT'
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian,codename=${distro_codename},label=Debian-Security";
    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
};
APT
    fi
}

enable_security_updates() {
    local config=/etc/apt/apt.conf.d/zz-server-bootstrap settings timer
    security_policy | as_root install -m 0644 /dev/stdin "$config"

    # 检查实际生效的设置，防止其他 APT 配置覆盖本脚本的设置。
    settings=$(as_root apt-config shell enabled APT::Periodic::Enable \
        refresh APT::Periodic::Update-Package-Lists \
        upgrade APT::Periodic::Unattended-Upgrade \
        reboot Unattended-Upgrade::Automatic-Reboot/b)
    if [[ $settings != "enabled='1'
refresh='1'
upgrade='1'
reboot='false'" ]]; then
        printf '每日更新或禁止自动重启的配置未生效，请检查 APT 配置。\n' >&2
        return 1
    fi

    if [[ -d /run/systemd/system ]]; then
        as_root systemctl enable --now apt-daily.timer apt-daily-upgrade.timer
        for timer in apt-daily.timer apt-daily-upgrade.timer; do
            as_root systemctl is-active --quiet "$timer" || {
                printf '定时器 %s 未启动。\n' "$timer" >&2
                return 1
            }
        done
    elif [[ ! -x /etc/cron.daily/apt-compat ]] || ! as_root service cron status >/dev/null 2>&1; then
        printf '无法调度每日更新。请检查 systemd 或 cron 是否正在运行。\n' >&2
        return 1
    fi
    printf '已启用每日自动安全更新，已关闭自动重启。\n'
}

update_system() {
    local pattern
    case $ID in
        ubuntu) pattern="o=Ubuntu,.*a=${VERSION_CODENAME}-security," ;;
        debian) pattern="o=Debian,.*n=${VERSION_CODENAME}(-security)?,.*l=Debian-Security," ;;
    esac
    if ! LC_ALL=C apt-cache policy | grep -E "$pattern" >/dev/null; then
        printf '未检测到当前系统的安全更新源，请检查 APT 软件源。\n' >&2
        return 1
    fi

    printf '正在升级系统和软件包，请核对 APT 列出的变更。\n'
    as_root apt-get dist-upgrade
    as_root apt-get install -y -- unattended-upgrades
    enable_security_updates
    if [[ -f /run/reboot-required ]]; then
        printf '本次更新需要重启才能完全生效，请安排手动重启。\n'
    fi
}

confirm_reboot() {
    local answer
    printf '\n立即重启将断开当前连接，并中断正在运行的任务。\n'
    printf '输入 REBOOT 并按回车确认重启，直接回车取消。\n> '
    if ! IFS= read -r answer || [[ $answer != REBOOT ]]; then
        printf '已取消重启。\n'
        return 0
    fi
    if [[ -d /run/systemd/system ]]; then
        as_root systemctl reboot
    else
        as_root reboot
    fi
}

confirm_hardening() {
    local answer
    if ((ssh_keys)); then
        printf '\n请先在另一终端验证密钥登录，并保留当前连接。\n'
        printf '确认已有可用的 SSH 密钥，输入 SSH 继续，其他输入取消全部操作。\n> '
        if ! IFS= read -r answer || [[ $answer != SSH ]]; then return 1; fi
    fi
    if ((allowlist)); then
        printf '\n白名单将阻止其他来源连接，包括你的下一次 SSH 登录。\n'
        printf 'GitHub Actions 使用共享网段。白名单无法验证具体仓库或工作流。\n'
        printf '确认有备用控制台，输入 ALLOWLIST 继续，其他输入取消全部操作。\n> '
        if ! IFS= read -r answer || [[ $answer != ALLOWLIST ]]; then return 1; fi
    fi
}

run_selected() {
    local i file update=0 reboot=0 codex=0 docker=0 ssh_keys=0 allowlist=0
    local -a packages=(curl git htop) modules=() codex_options=() user_cmd=()
    for i in "${!targets[@]}"; do
        ((selected[i])) || continue
        case ${targets[i]} in
            @update) update=1 ;;
            @codex) codex=1 ;;
            @baidu) codex=1; codex_options=(--baidu-drive) ;;
            @docker) docker=1 ;;
            @allowlist) allowlist=1 ;;
            @ssh) ssh_keys=1 ;;
            @reboot) reboot=1 ;;
            /*) modules+=("${targets[i]}") ;;
            *)  packages+=("${targets[i]}") ;;
        esac
    done
    if ! confirm_hardening; then
        printf '已取消，未执行任何任务。\n'
        return 0
    fi
    # 基础工具随任务自动安装或升级。仅重启时不依赖网络或 APT。
    if ((count > reboot)); then
        if ((allowlist)); then packages+=(nftables python3); fi
        if [[ ! -s /etc/ssl/certs/ca-certificates.crt ]]; then packages+=(ca-certificates); fi
        printf '正在刷新 APT 软件包索引。\n'
        as_root apt-get -o APT::Update::Error-Mode=any update
        if ((update)); then update_system; fi
        printf '正在安装或更新基础工具和依赖。\n'
        as_root apt-get install -y --no-remove -- "${packages[@]}"
    fi
    if ((codex)); then
        if ((EUID == 0)) && [[ -n ${SUDO_USER:-} && $SUDO_USER != root ]]; then
            user_cmd=(sudo -H -u "$SUDO_USER" --)
        fi
        "${user_cmd[@]}" bash "$base_dir/lib/codex.sh" "${codex_options[@]}"
    fi
    if ((docker)); then
        # shellcheck source=lib/docker.sh
        source "$base_dir/lib/docker.sh"
        install_docker
    fi
    for file in "${modules[@]}"; do
        printf '正在执行模块 %s\n' "${file##*/}"
        bash "$file" || {
            local status=$?
            printf '模块 %s 执行失败，已停止后续安装。\n' "${file##*/}" >&2
            return "$status"
        }
    done
    # 先验证 SSH 配置，最后再收紧网络访问。
    if ((ssh_keys)); then
        # shellcheck source=lib/ssh.sh
        source "$base_dir/lib/ssh.sh"
        install_ssh
    fi
    if ((allowlist)); then
        # shellcheck source=lib/allowlist.sh
        source "$base_dir/lib/allowlist.sh"
        install_allowlist
    fi
    if ((count > reboot)); then printf '已完成所选任务。\n'; fi
    if ((reboot)); then confirm_reboot; fi
}

restore_terminal() {
    printf '\033[0m\033[?25h\033[?1049l'
}

trap restore_terminal EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
printf '\033[?1049h\033[?25l'
choose_items
restore_terminal
trap - EXIT INT TERM HUP
run_selected
