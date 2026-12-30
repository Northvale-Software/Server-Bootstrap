#!/usr/bin/env bash
# 由 install.sh 以实际使用 Codex 的用户身份运行。
set -euo pipefail

work=$(mktemp -d "$HOME/.server-bootstrap.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
cd "$work"

download() {
    curl -fsSL --proto '=https' --retry 2 --connect-timeout 15 -o "$2" "$1"
}

install_codex() {
    local current npm_root prefix bin_dir=${CODEX_INSTALL_DIR:-$HOME/.local/bin}
    current=$(command -v codex || true)
    if [[ -z $current && -x $bin_dir/codex ]]; then current=$bin_dir/codex; fi
    if [[ -n $current ]]; then
        printf '正在更新 Codex CLI 至最新稳定版。\n'
    else
        printf '正在安装最新版 Codex CLI。\n'
    fi

    # 保留已有 npm 安装方式，避免 PATH 中出现两个相互遮蔽的版本。
    if [[ -n $current ]] && command -v npm >/dev/null &&
        npm_root=$(npm root -g) && [[ $current -ef $npm_root/@openai/codex/bin/codex.js ]]; then
        prefix=$(npm prefix -g)
        if [[ ! -w $npm_root/@openai && $EUID != 0 && ( $prefix == /usr || $prefix == /usr/local ) ]]; then
            sudo npm install --global --prefix "$prefix" --include=optional @openai/codex@latest
        else
            npm install --global --include=optional @openai/codex@latest
        fi
        "$current" --version
    else
        download https://chatgpt.com/codex/install.sh "$work/codex-install.sh"
        CODEX_NON_INTERACTIVE=1 sh "$work/codex-install.sh" --release latest
        "$bin_dir/codex" --version
    fi
}

install_baidu_drive() {
    local skills=$HOME/.agents/skills legacy=${CODEX_HOME:-$HOME/.codex}/skills
    local target backup
    if [[ ! -e $skills/baidu-drive && -d $legacy/baidu-drive ]]; then skills=$legacy; fi
    target=$skills/baidu-drive
    if [[ -L $target ]] || { [[ -e $target ]] && ! grep -qx 'name: baidu-drive' "$target/SKILL.md"; }; then
        printf '无法安全替换 %s，请先检查已有目录或符号链接。\n' "$target" >&2
        return 1
    fi

    printf '正在获取百度网盘 Skill。\n'
    download https://codeload.github.com/baidu-netdisk/bdpan-storage/tar.gz/refs/heads/main "$work/skills.tar.gz"
    tar -xzf "$work/skills.tar.gz" --strip-components=2 --no-same-owner \
        bdpan-storage-main/skills/baidu-drive
    if [[ ! -s baidu-drive/VERSION || ! -f baidu-drive/scripts/install.sh ]] ||
        ! grep -qx 'name: baidu-drive' baidu-drive/SKILL.md; then
        printf '百度网盘 Skill 文件不完整，已停止安装。\n' >&2
        return 1
    fi

    # 仅在下载和校验成功后替换旧版。备份放在 Skill 搜索目录之外。
    mkdir -p "$skills"
    if [[ -d $target ]] && diff -qr "$target" baidu-drive >/dev/null; then
        printf '百度网盘 Skill 已是最新版本。\n'
    else
        if [[ -d $target ]]; then
            backup=$(mktemp -d "${skills%/*}/baidu-drive-backup.XXXXXXXX")
            mv -T -- "$target" "$backup"
            printf '旧版 Skill 已备份至 %s\n' "$backup"
        fi
        if ! mv -T -- baidu-drive "$target"; then
            if [[ -n ${backup:-} ]]; then mv -T -- "$backup" "$target"; fi
            return 1
        fi
        printf '已安装百度网盘 Skill %s，目录为 %s。\n' "$(<"$target/VERSION")" "$target"
    fi

    # 先完成 Skill 部署，百度 CLI 下载站不可用时也能保留 Skill 供后续重试。
    export PATH="$HOME/.local/bin:$PATH"
    if command -v bdpan >/dev/null; then
        bdpan update && BDPAN_BIN=$(command -v bdpan) bash "$target/scripts/install.sh" --skip-download
    else
        bash "$target/scripts/install.sh" --yes
    fi
}

install_codex
if [[ ${1:-} == --baidu-drive ]]; then
    install_baidu_drive
fi
