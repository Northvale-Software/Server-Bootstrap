# Server-Bootstrap

用于 Ubuntu 和 Debian 服务器的中文终端配置工具。

## 一行启动

在 Ubuntu 或 Debian 的 Bash 终端中复制并执行下面这一行。系统需已安装 `curl`、`tar` 和 `ca-certificates`。

```bash
(set -o pipefail && d=$(mktemp -d) && trap 'rm -rf -- "$d"' EXIT && curl -fsSL https://codeload.github.com/Northvale-Software/Server-Bootstrap/tar.gz/refs/heads/main | tar -xzC "$d" --strip-components=1 && bash "$d/install.sh")
```

命令会下载 `main` 分支的最新代码并打开菜单。选好任务后按 Enter 查看清单，按 Y 确认执行。按 Q 退出，临时下载的文件会自动清理。

## 在 Ubuntu 或 Debian 上使用

保留项目的 `lib/` 目录，在项目目录的交互式终端中运行 `./install.sh`。建议用自己的账号启动，系统级操作需要 root 或相应的 sudo 权限。

1. 主菜单依次为「1. 软件包安装」「2. 安全加固」「3. 更新系统」「4. 重启系统」。数字键可直接打开子菜单或切换勾选。添加扩展模块后，重启始终排在最后。
2. 用 ↑ / ↓ 移动，空格勾选或取消。→ 或 Enter 打开子菜单，← 返回并保留选择。
3. 按 A 全选或清空常规任务。安全加固和重启必须手动勾选。
4. 在具体选项上按 Enter 查看清单，再按 Enter 返回修改，Q 退出。按 Y 确认后，安全加固还需输入对应的确认词。
5. 执行顺序为系统更新、基础工具、软件安装、扩展模块、SSH 配置、IP 白名单和手动重启。任务失败后停止后续操作，已完成的任务不会自动撤销。

确认执行任务时，脚本会自动安装或更新 curl、Git 和 htop，无需勾选。取消、退出或仅选择重启时不会安装软件包。

## 更新系统

脚本刷新 APT 索引并检查当前发行版的安全更新源，然后运行 `apt-get dist-upgrade`。它使用现有软件源，遵守 APT 的软件包锁定规则。完整升级可能移除有依赖冲突的软件包，请在终端核对 APT 的变更清单。

升级后，脚本安装 `unattended-upgrades` 并写入 `/etc/apt/apt.conf.d/zz-server-bootstrap`。此配置指定每天刷新索引、安装发行版安全更新、关闭自动重启，并覆盖先前的自动更新来源和星期限制。它会保留发行版提供的原始配置文件。

脚本启用并检查 `apt-daily.timer` 和 `apt-daily-upgrade.timer`。非 systemd 系统需要已运行的 cron 和 `/etc/cron.daily/apt-compat`。如果系统提示需要重启，请自行安排维护时间。

可以用 `sudo unattended-upgrade --dry-run --debug` 检查更新策略。配置说明见 [Ubuntu 自动更新文档](https://ubuntu.com/server/docs/how-to/software/automatic-updates/) 和 [Debian 周期更新文档](https://wiki.debian.org/PeriodicUpdates)。

## 软件包安装

| 选项 | 首次安装与再次执行 |
| --- | --- |
| Codex CLI | 运行 [OpenAI 官方安装器](https://developers.openai.com/codex/cli/) 获取最新稳定版。已有 npm 全局安装时使用 `@openai/codex@latest`。 |
| Docker | 使用 [Ubuntu](https://docs.docker.com/engine/install/ubuntu/) 或 [Debian](https://docs.docker.com/engine/install/debian/) 的 Docker 官方稳定源安装或升级 Engine、CLI、containerd、Buildx 和 Compose。更换冲突包需核对 APT 清单，升级可能中断容器。 |
| 百度网盘 Skill | 自动安装或更新 Codex CLI，从[百度的仓库](https://github.com/baidu-netdisk/bdpan-storage)提取 `baidu-drive`，再安装或更新配套的 `bdpan`。同时选择 Codex CLI 时只处理一次。 |

Codex CLI 和 Skill 默认安装到发起操作的用户账号。新 Skill 位于 `~/.agents/skills/baidu-drive`，若旧版仅存在于 Codex 的旧目录，则原地更新。替换旧版前会备份。脚本不自动登录百度网盘。如果配套工具下载失败，已部署的 Skill 会保留，可稍后再次勾选。使用前请查看上游关于授权和命令参数的说明。

## 安全加固

**先保留一个管理会话，确认可以使用服务器控制台恢复。** 两个选项可独立启用。同时使用时，密钥正确也需要满足来源地址和端口限制。

### 设置 IP 白名单

输入 `ALLOWLIST` 后，脚本通过 nftables 限制主机和 DNAT 映射端口。仅 [Cloudflare 官方网段](https://www.cloudflare.com/ips/) 和 [GitHub 官方接口](https://docs.github.com/en/rest/meta/meta) 的 `actions`、`actions_macos` 来源可新建 TCP 22、80、443 连接。检查的是映射前的端口。其他入站服务连接一律丢弃，包括 UDP 443。保留本机回环、已建立连接和相关回复，以及 DHCP 和 IPv6 邻居发现所需的控制报文。原有防火墙的限制仍然有效。

**普通公网来源将无法直接重新连接 SSH。** [GitHub 明确说明](https://docs.github.com/en/actions/reference/runners/github-hosted-runners#ip-addresses)这些网段也供其他云客户使用。仍须验证访问者身份，不能用网段判定某个工作流是否可信。

首次启用立即获取两家的 IPv4 和 IPv6 网段，之后每天按服务器本地时间 03:15 刷新。下载或校验失败保留上次成功的规则。开机从 `/etc/server-bootstrap/allowlist.nft` 恢复。systemd 使用持久化定时器，其他系统需要 ifupdown 和运行中的 cron。

本策略覆盖主机和端口映射。如果启用了[容器 IP 直接路由](https://docs.docker.com/engine/network/port-publishing/#gateway-modes)，需要另行保护直接路由的容器网络。其他防火墙重载或启动失败时请用 `sudo nft list table inet server_bootstrap` 检查规则。systemd 下可执行 `sudo systemctl restart server-bootstrap-allowlist.service` 重新载入缓存。

若需通过本机控制台撤销，在 systemd 服务器上执行以下命令。

```bash
sudo systemctl disable --now server-bootstrap-allowlist-refresh.timer server-bootstrap-allowlist.service
sudo systemctl stop server-bootstrap-allowlist-refresh.service
sudo nft delete table inet server_bootstrap
```

使用 cron 时，先移走 `/etc/cron.d/server-bootstrap-allowlist` 和 `/etc/network/if-pre-up.d/server-bootstrap-allowlist`，再删除上述专用表。

### 设置 SSH 登录

请先在另一个终端用 `ssh -o PreferredAuthentications=publickey 用户名@主机` 验证密钥登录成功，再输入 `SSH` 确认。此项要求已有 OpenSSH 服务。它对所有用户仅允许公钥认证，关闭密码和键盘交互认证，覆盖原有需要密码或交互式验证码的组合认证。现有 root 登录限制和 SSH 端口保持不变。

脚本在 `/etc/ssh/sshd_config` 首行引入独立策略，检查配置和生效值并重载服务。验证或重载失败时尝试恢复。首次变更会打印备份路径。需要撤销时，通过控制台将备份恢复到 `/etc/ssh/sshd_config`，再执行 `sudo /usr/sbin/sshd -t && sudo service ssh reload`。参见 [OpenSSH 认证配置](https://man.openbsd.org/sshd_config#AuthenticationMethods)。

## 重启系统

单独勾选“重启系统”后，脚本会在其他所选任务成功完成后再次询问。只有输入大写 `REBOOT` 并按回车才会立即重启，其他输入均取消重启。重启会断开 SSH 连接。

## 添加模块

把可信的 Bash 脚本放入项目的 `modules/` 目录，例如 `modules/nginx.sh` 会显示为 `nginx`。菜单只读取文件名。确认后，脚本按菜单顺序用当前用户的权限运行选中的模块。
