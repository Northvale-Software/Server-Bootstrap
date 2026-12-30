#!/usr/bin/env bash

install_docker() {
    local repo="https://download.docker.com/linux/$ID" suite=${VERSION_CODENAME:-}
    local source=/etc/apt/sources.list.d/docker.sources key=/etc/apt/keyrings/docker.asc
    local arch indexes index configured=0 pubkey package
    local -a remove=() options=(-y --no-remove)
    if [[ $ID == ubuntu ]]; then suite=${UBUNTU_CODENAME:-$suite}; fi
    if [[ -z $suite ]]; then
        printf '无法确定系统发行代号，无法配置 Docker 软件源。\n' >&2
        return 1
    fi
    arch=$(dpkg --print-architecture)

    # 让 APT 统一解析已启用的 .list 和 .sources，避免重复添加或冲突的签名密钥。
    indexes=$(apt-get indextargets --no-release-info --format "\$(URI)" \
        'Created-By: Packages' "Architecture: $arch")
    while IFS= read -r index; do
        case $index in
            "$repo/dists/$suite/stable/binary-$arch/Packages") configured=1 ;;
            *://download.docker.com/linux/*)
                printf '检测到其他 Docker 发行版或通道，请先检查 APT 软件源。\n' >&2
                return 1 ;;
        esac
    done <<< "$indexes"
    if ((!configured)); then
        if [[ -e $source || -L $source ]]; then
            printf '现有 %s 未启用匹配的 Docker 稳定版软件源，请先检查。\n' "$source" >&2
            return 1
        fi
        printf '正在配置 Docker 官方稳定版软件源。\n'
        pubkey=$(curl -fsSL --proto '=https' --retry 2 --connect-timeout 15 "$repo/gpg")
        if [[ -e $key || -L $key ]] && ! cmp -s "$key" - <<< "$pubkey"; then
            printf '现有 %s 与官方密钥不一致，请先检查。\n' "$key" >&2
            return 1
        fi
        as_root install -d -m 0755 /etc/apt/keyrings
        as_root install -m 0644 /dev/stdin "$key" <<< "$pubkey"
        as_root install -m 0644 /dev/stdin "$source" <<EOF
Types: deb
URIs: $repo
Suites: $suite
Components: stable
Architectures: $arch
Signed-By: $key
EOF
        if ! as_root apt-get -o APT::Update::Error-Mode=any update; then
            as_root unlink "$source"
            printf '刷新索引失败，已撤回本次新增的 Docker 软件源。\n' >&2
            return 1
        fi
    fi

    # 在同一笔 APT 事务中替换冲突包，确保能解析新版本后才移除旧包。
    for package in docker.io docker-cli docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc; do
        if [[ $(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null) == installed ]]; then
            remove+=("$package-")
        fi
    done
    if ((${#remove[@]})); then
        printf '替换冲突的软件包可能中断正在运行的容器，请核对 APT 的移除清单后确认。\n'
        options=(-o APT::Get::Assume-Yes=false)
    fi
    printf '正在安装或更新 Docker Engine、CLI、containerd、Buildx 和 Compose。\n'
    as_root apt-get install "${options[@]}" -- docker-ce docker-ce-cli containerd.io \
        docker-buildx-plugin docker-compose-plugin "${remove[@]}"
}
