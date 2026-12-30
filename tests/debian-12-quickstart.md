# Debian 12 一键启动和首次安装测试记录

在 Debian 12.15 amd64 虚拟机上，README 中的一行命令成功打开了交互菜单。仅勾选 Codex CLI 后，脚本自动补装了 Git 和 htop，安装结束后返回 `0`。

## 测试环境

测试时 `main` 指向 [`2a46cd2`](https://github.com/Northvale-Software/Server-Bootstrap/commit/2a46cd28c1be3c5a2cbb500a4cc955d6bd4baf72)。下方命令会跟随 `main` 更新，表中的版本号仅代表本次实测结果。

核对 Debian 云镜像的 SHA-512 后，用它作为 QEMU 的只读基础镜像，新建 16 GiB 差分盘。虚拟机通过串口登录，使用测试环境的网络代理和 CA 证书。系统自带 curl、tar、gzip 和 ca-certificates，没有预置项目源码、Git、htop、Codex CLI、Docker 或 bdpan，也没有上次测试写入的 SSH、APT 和白名单策略。

## 操作与结果

在虚拟机的交互式 Bash 中以 root 身份运行 [README 中的原命令](https://github.com/Northvale-Software/Server-Bootstrap/blob/2a46cd28c1be3c5a2cbb500a4cc955d6bd4baf72/README.md)。

```bash
bash <(curl -fsSL https://github.com/Northvale-Software/Server-Bootstrap/raw/main/run.sh)
```

| 操作 | 实测结果 |
| --- | --- |
| 打开主菜单并进入两个子菜单 | 主菜单依次显示软件包安装、安全加固、更新系统、重启系统。默认没有勾选任务。 |
| 跨菜单选择 Codex CLI 和 SSH 登录，在确认页按 Q | 清单显示两项。取消后退出码为 `0`，临时压缩包和入口脚本已清理。 |
| 重新执行命令，仅选择 Codex CLI 并确认 | Git 和 htop 自动安装，Codex CLI 安装成功，退出码为 `0`。 |
| 分别运行 `codex --version`、`git --version`、`htop --version` 和 `curl --version` | Codex CLI 0.180.0、Git 2.39.5、htop 3.2.2、curl 7.88.1。 |
| 安装后检查 `/tmp` 和 `/root` | 未发现启动器或 Codex 安装器遗留的临时目录。 |
| 再次从原始镜像新建差分盘，运行同一命令并取消 | 菜单正常打开。退出后确认 Git、htop、Codex CLI、Docker 和 bdpan 均未安装。 |

本次没有登录 Codex 或调用模型，也没有执行 Docker 和百度网盘安装、SSH 加固、IP 白名单、系统更新或菜单重启。
