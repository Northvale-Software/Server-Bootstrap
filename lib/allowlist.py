#!/usr/bin/python3
"""从两家官方 API 生成双栈入站规则，并原子替换本工具管理的 nftables 表。"""

import fcntl
import ipaddress
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


CACHE = Path("/etc/server-bootstrap/allowlist.nft")
NFT = "/usr/sbin/nft"


def fetch(url):
    data = subprocess.check_output([
        "/usr/bin/curl", "-q", "-fsS", "--proto", "=https", "--retry", "2",
        "--connect-timeout", "10", "--max-time", "60", url,
    ])
    return json.loads(data)


def networks(items, version=None):
    if not isinstance(items, list) or not items:
        raise ValueError("缺少有效的 IP 网段列表")
    for item in items:
        if not isinstance(item, str) or "%" in item:
            raise ValueError("公网网段必须为不含接口标识的地址字符串")
        net = ipaddress.ip_network(item)
        if version and net.version != version:
            raise ValueError("地址族不符")
        if not net.is_global or net.is_multicast or net.prefixlen < (8 if net.version == 4 else 16):
            raise ValueError(f"拒绝非公网或范围异常的网段 {net}")
        yield net


def compact_ranges(ranges):
    """合并重叠和相邻网段，保留两段之间的每一个空隙。"""
    merged = []
    for net in sorted(ranges):
        start, end = net.network_address, net.broadcast_address
        if merged and int(start) <= int(merged[-1][1]) + 1:
            merged[-1][1] = max(end, merged[-1][1])
        else:
            merged.append([start, end])
    return [str(a) if a == b else f"{a}-{b}" for a, b in merged]


def render_rules(cloudflare, github):
    if cloudflare["success"] is not True:
        raise ValueError("Cloudflare 查询失败")
    result = cloudflare["result"]
    v4 = list(networks(result["ipv4_cidrs"], 4))
    v6 = list(networks(result["ipv6_cidrs"], 6))
    for field in ("actions", "actions_macos"):
        for net in networks(github[field]):
            (v4 if net.version == 4 else v6).append(net)

    # add 对已经存在的表无副作用。整份文件由 nft 在同一个事务中执行。
    return f"""add table inet server_bootstrap
delete table inet server_bootstrap
table inet server_bootstrap {{
    set allowed4 {{
        type ipv4_addr
        flags interval
        elements = {{ {", ".join(compact_ranges(v4))} }}
    }}
    set allowed6 {{
        type ipv6_addr
        flags interval
        elements = {{ {", ".join(compact_ranges(v6))} }}
    }}
    set ports {{
        type inet_service
        elements = {{ 22, 80, 443 }}
    }}
    chain check_source {{
        meta l4proto tcp ct original proto-dst @ports ip saddr @allowed4 accept
        meta l4proto tcp ct original proto-dst @ports ip6 saddr @allowed6 accept
        counter drop
    }}
    chain inbound {{
        type filter hook input priority -10; policy drop;
        iifname "lo" accept
        ct state established,related accept
        # 仅保留地址获取和 IPv6 邻居发现所需的控制报文。
        meta nfproto ipv4 udp sport 67 udp dport 68 accept
        ip6 saddr fe80::/10 udp sport 547 udp dport 546 accept
        ip6 hoplimit 255 icmpv6 type {{ nd-neighbor-solicit, nd-neighbor-advert }} accept
        ip6 hoplimit 255 ip6 saddr fe80::/10 icmpv6 type nd-router-advert accept
        jump check_source
    }}
    chain published_ports {{
        type filter hook forward priority -10; policy accept;
        ct state established,related accept
        ct status dnat jump check_source
    }}
}}
"""


def refresh():
    CACHE.parent.mkdir(mode=0o755, parents=True, exist_ok=True)
    with (CACHE.parent / "refresh.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        rules = render_rules(
            fetch("https://api.cloudflare.com/client/v4/ips"),
            fetch("https://api.github.com/meta"),
        )
        with tempfile.TemporaryDirectory(dir=CACHE.parent) as stage:
            candidate = Path(stage) / "rules.nft"
            candidate.write_text(rules, encoding="utf-8")
            subprocess.run([NFT, "-c", "-f", candidate], check=True)
            subprocess.run([NFT, "-f", candidate], check=True)
            os.replace(candidate, CACHE)
    print("Cloudflare 和 GitHub Actions 的 IPv4、IPv6 白名单已更新。")


if __name__ == "__main__":
    try:
        refresh()
    except (ValueError, KeyError, TypeError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"白名单更新失败，请检查网络和 nftables。{error}")
