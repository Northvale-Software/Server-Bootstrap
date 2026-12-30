#!/usr/bin/env bash
# 通过进程替换启动时，先下载同一版本的入口脚本和全部模块。
set -euo pipefail

if [[ ! -t 0 || ! -t 1 ]]; then
    printf '请在交互式 Bash 终端中运行启动命令。\n' >&2
    exit 1
fi

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
curl -qfsSL --proto '=https' --retry 2 --connect-timeout 15 --max-time 120 \
    -o "$work/main.tar.gz" https://codeload.github.com/Northvale-Software/Server-Bootstrap/tar.gz/refs/heads/main
tar -xzf "$work/main.tar.gz" --strip-components=1 --no-same-owner -C "$work"
bash "$work/install.sh"
