#!/usr/bin/env bash

# 入口已要求用户在另一个会话中实测公钥登录。此处不创建或更换密钥。
install_ssh() {
    as_root /bin/bash -s -- "${SUDO_USER:-$(id -un)}" "${SSH_CONNECTION:-}" <<'SSH'
set -euo pipefail
config=/etc/ssh/sshd_config
policy=/etc/ssh/server-bootstrap-key-only.conf
include="Include $policy"
sshd=/usr/sbin/sshd
if [[ ! -x $sshd || ! -f $config || -L $config || -L $policy ]]; then
    printf '需要已安装的 OpenSSH 服务和常规配置文件，未更改 SSH。\n' >&2
    exit 1
fi
exec 9</etc/ssh
flock -n 9 || { printf '另一个进程正在配置 SSH。\n' >&2; exit 1; }
if [[ -d /run/systemd/system ]]; then
    reload=(systemctl reload ssh.service)
else
    reload=(service ssh reload)
fi
"$sshd" -t
work=$(mktemp -d /etc/ssh/.server-bootstrap.XXXXXXXX)
new_policy=0
changed=0
reloading=0
cleanup() {
    local status=$?
    trap - EXIT HUP INT TERM
    if ((status != 0)); then
        printf '配置 SSH 失败，正在恢复原配置。\n' >&2
        if ((changed)); then mv -fT "$work/sshd_config" "$config"; fi
        if ((new_policy)); then rm -f "$policy"; fi
        if ((reloading)); then
            "${reload[@]}" || printf '无法重新加载原配置，请保留当前会话并检查 SSH 服务。\n' >&2
        fi
    fi
    rm -f "$work/policy" "$work/candidate"
    if [[ ! -f $work/sshd_config ]]; then rmdir "$work"; fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

# 全局选项取首次赋值。首个 Match all 防止后续 Match 重新开放密码认证。
# 独立 Include 返回后恢复全局作用域，旧版的 ChallengeResponse 只能写在全局。
auth_policy() {
    printf '%s\n' 'PubkeyAuthentication yes' 'AuthenticationMethods publickey' \
        'PasswordAuthentication no' 'KbdInteractiveAuthentication no'
}
{
    printf '%s\n' '# Managed by Server Bootstrap' 'ChallengeResponseAuthentication no'
    auth_policy
    printf 'Match all\n'
    auth_policy
} > "$work/policy"
if [[ -e $policy ]]; then
    if ! cmp -s "$policy" "$work/policy"; then
        printf '已有不同的配置 %s，拒绝覆盖。\n' "$policy" >&2
        exit 1
    fi
else
    new_policy=1
    mv -T "$work/policy" "$policy"
fi

if [[ $(head -n 1 "$config") != "$include" ]]; then
    cp -a "$config" "$work/candidate"
    { printf '%s\n' "$include"; cat "$config"; } > "$work/candidate"
    "$sshd" -t -f "$work/candidate"
    cp -a "$config" "$work/sshd_config"
    changed=1
    mv -fT "$work/candidate" "$config"
fi

check_policy() {
    local effective expected
    effective=$("$sshd" -T "$@")
    for expected in 'pubkeyauthentication yes' 'authenticationmethods publickey' \
        'passwordauthentication no' 'kbdinteractiveauthentication no'; do
        if ! grep -Fxq "$expected" <<< "$effective"; then
            printf 'SSH 配置未生效，缺少 %s。\n' "$expected" >&2
            exit 1
        fi
    done
}
"$sshd" -t
check_policy
read -r remote _ local_addr port <<< "${2:-127.0.0.1 0 127.0.0.1 22}"
check_policy -C "user=$1,host=$remote,addr=$remote,laddr=$local_addr,lport=$port"
reloading=1
"${reload[@]}"
if ((changed)); then printf 'SSH 原配置已备份至 %s/sshd_config。\n' "$work"; fi
printf 'SSH 已仅允许公钥认证。请保留当前会话，在新终端再次验证登录。\n'
SSH
}
