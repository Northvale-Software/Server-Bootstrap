#!/usr/bin/env bash

install_allowlist() {
    local name=server-bootstrap-allowlist units=/etc/systemd/system
    local program=/usr/local/lib/server-bootstrap/allowlist.py cache=/etc/server-bootstrap/allowlist.nft
    local systemd=0
    if [[ -d /run/systemd/system ]]; then
        systemd=1
    elif [[ ! -x /sbin/ifup || ! -d /etc/network/if-pre-up.d || ! -d /etc/cron.d ]] ||
        ! as_root service cron status >/dev/null 2>&1; then
        printf '白名单需要 systemd 或 ifupdown 和运行中的 cron，未更改防火墙。\n' >&2
        return 1
    fi

    as_root install -d -o root -g root -m 0755 "${program%/*}" "${cache%/*}"
    as_root install -o root -g root -m 0644 "${base_dir:?}/lib/allowlist.py" "$program"
    as_root /usr/bin/python3 -I "$program"

    if ((!systemd)); then
        # cron 启动可能晚于网络，因此由 ifupdown 负责联网前恢复缓存。
        as_root install -m 0755 /dev/stdin "/etc/network/if-pre-up.d/$name" <<EOF
#!/bin/sh
exec /usr/sbin/nft -f $cache
EOF
        as_root install -m 0644 /dev/stdin "/etc/cron.d/$name" <<EOF
15 3 * * * root /usr/bin/python3 -I $program
EOF
        printf '已配置 ifupdown 联网前恢复白名单，cron 每天 03:15 更新。\n'
        return
    fi

    as_root install -m 0644 /dev/stdin "$units/$name.service" <<EOF
[Unit]
Description=Restore Server Bootstrap IP allowlist
DefaultDependencies=no
After=local-fs.target nftables.service
Wants=network-pre.target
Before=network-pre.target shutdown.target
Conflicts=shutdown.target

[Service]
Type=oneshot
ExecStart=/usr/sbin/nft -f $cache
RemainAfterExit=yes
Restart=on-failure
RestartSec=30s

[Install]
WantedBy=sysinit.target
EOF
    as_root install -m 0644 /dev/stdin "$units/$name-refresh.service" <<EOF
[Unit]
Description=Refresh Server Bootstrap IP allowlist
Wants=network-online.target
After=network-online.target $name.service

[Service]
Type=oneshot
ExecStart=/usr/bin/python3 -I $program
EOF
    as_root install -m 0644 /dev/stdin "$units/$name-refresh.timer" <<EOF
[Unit]
Description=Refresh Server Bootstrap IP allowlist daily

[Timer]
OnCalendar=*-*-* 03:15:00
Persistent=true

[Install]
WantedBy=timers.target
EOF
    as_root systemctl daemon-reload
    as_root systemctl enable "$name.service"
    as_root systemctl enable --now "$name-refresh.timer"
    as_root systemctl is-active --quiet "$name-refresh.timer"
    printf '已启用联网前恢复白名单及每日 03:15 的更新定时器。\n'
}
