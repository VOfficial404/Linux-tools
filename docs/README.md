# Linux-tools 使用说明

[← 返回首页](../README.md)

**目录**：[运行方式的区别](#三种运行方式的区别) · [菜单预览](#菜单预览) · [操作方式](#操作方式) · [功能一览](#功能一览) · [功能说明](#功能说明) · [环境变量](#环境变量) · [常见问题](#常见问题) · [目录结构与构建](#目录结构) · [兼容性](#兼容性)

> 下面单独运行子脚本的命令都在仓库根目录执行；不想克隆仓库时，直接用首页的[运行方式](../README.md#运行方式)打开菜单即可。

## 三种运行方式的区别

整合版和在线版都能在 root 的 Bash 终端里直接运行。下面两条命令任选一条，入口脚本通过进程替换传给 Bash，当前目录不会留下脚本文件。

```bash
# 整合版
bash <(curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/linux-tools.sh)

# 在线版
bash <(curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/menu.sh)
```

`<(...)` 需要 Bash，不能在 Debian 的 `sh` 中使用。普通用户可先用 `sudo -i` 进入 root 的 Bash，直接在 `bash <(...)` 前加 `sudo` 可能使文件描述符失效。直接运行会边下载边执行，下载中断时 Bash 的退出码也不能代表 curl 成功。请先确认来源可信。需要完整下载后启动或克隆仓库时，见[首页的运行方式](../README.md#运行方式)。

| 方式 | 适合 | 说明 |
|---|---|---|
| **整合版** `linux-tools.sh` | 大多数情况；访问 GitHub 不稳定的机器 | 所有子脚本都打包在这一个文件里，运行时不再联网拉取本仓库的其他文件 |
| **在线版** `menu.sh` | 想每次都用最新版 | 只有菜单本身。选中某个功能时才从仓库下载对应的子脚本到临时目录，退出时自动删除 |
| **克隆仓库** | 想先读代码、或者自己修改 | 在仓库目录里运行时直接用本地文件，不联网 |

`linux-tools.sh` 只使用内置的项目脚本，即使旁边有同名文件也不会加载。开发时运行 `menu.sh`，它先查找同目录的本地脚本，缺少时才通过 HTTPS 下载。请从可信目录运行。第三方脚本和软件安装仍需要联网。

## 菜单预览

```text
 ◆ Linux-tools 工具箱 · Debian 12 / 13
──────────────────────────────────────────────────────────────────────────────
 系统  Debian GNU/Linux 13 (trixie)         主机  vps-tokyo-01 · kvm
 内核  6.12.113+deb13-cloud-amd64 · x86_64  运行  14 天 6 小时 · 负载 0.08
 内存  ████░░░░░░ 41% 809M/1.9G             磁盘  ████░░░░░░ 38% 7.5G/19.5G
 脚本  在线下载 raw.githubusercontent.com/VOfficial404/Linux-tools/main
──────────────────────────────────────────────────────────────────────────────
 系统维护 ────────────────────────────────────────────────────────────────────
     1  系统清理                     旧内核、日志、缓存、Docker
     2  Swap 管理                  ● 1.0G · swappiness 10
 ▸   3  XanMod 内核 + 网络优化     ● 正在使用 XanMod
     4  SSH 漏洞检查                 CVE-2024-6387 regreSSHion
     5  SSH 禁止密码登录           ▲ 允许密码登录
     6  修改主机名                   当前 vps-tokyo-01
     7  内核漏洞 CVE-2026-98432      9.8 分 · 检测 / 修复 / 缓解
     8  内核漏洞 CVE-2026-99288      NoisyTCP · 检测 / 修复 / 缓解

 软件与界面 ──────────────────────────────────────────────────────────────────
     9  sing-box 节点              ● 1.12.8 运行中
    10  q（DNS 查询工具）          ○ 未安装
    11  Go 语言                    ● go1.25.3
    12  Docker + Compose           ▲ 28.5.1 未运行
    13  SSH 登录面板（motd）       ● logo 20-DSH-32 系统信息面板

 第三方脚本 运行时从上游下载，原样执行 ───────────────────────────────────────
    14  TcpQuality 网络质量          ibsgss/TcpQuality
    15  NodeQuality 综合测试       ▲ 结果会上传
    16  流媒体解锁检测               1-stream/RegionRestrictionCheck
    17  DD 重装：InstallNET        ▲ 清空系统盘
    18  DD 重装：reinstall         ▲ 清空系统盘

     0  退出
──────────────────────────────────────────────────────────────────────────────
 › 按 CPU 级别安装 XanMod 内核，开启 BBR 等网络参数，需要重启
 ↑↓ 选择 · Enter 执行 · 输入编号直达 · q 退出
```

右侧的状态在终端里是彩色的：<b>●</b> 绿色表示已安装 / 正常，<b>▲</b> 黄色表示需要注意、红色表示危险操作，<b>○</b> 灰色表示未安装。顶部的内存、磁盘占用条超过 70% 变黄，超过 90% 变红。底部 `›` 一行是高亮项的完整说明。

## 操作方式

| 按键 | 作用 |
|---|---|
| `↑` `↓` 或 `k` `j` | 移动高亮，到头后从另一端继续 |
| `Enter` | 执行高亮的项目 |
| 数字 | 输入编号后按 `Enter` 确认，`退格` 修改。`08` 和 `8` 选择同一项 |
| `c` 或 `C` | 在带有「自定义参数」的菜单中选中此项，按 `Enter` 确认 |
| `Home` `End` / `PgUp` `PgDn` | 跳到第一项、最后一项 / 一次移动 5 项 |
| `Esc`、`←`、`q` | 子菜单里返回上一级；主菜单里按 `q` 退出 |
| `Ctrl-C` | 结束当前功能（包括它运行的子脚本），回到主菜单；在主菜单里则直接退出 |

需要输入文字时（端口、主机名、参数等），可以用 `←` `→` `Home` `End` 移动光标修改，`Ctrl-U` 删除光标前的内容。直接回车取默认值（显示在 `[]` 里）。

终端太矮时列表会自动滚动，底部横线会提示「↑ 上面还有 / ↓ 下面还有」；终端太窄时系统信息改成单列，过长的文字用省略号截断。

## 功能一览

每个子脚本也可以不经过菜单单独运行，用法写在各自文件的开头和下面的[功能说明](#功能说明)里。

**系统维护**

| 编号 | 功能 | 脚本 | 做什么 |
|:-:|---|---|---|
| 1 | 系统清理 | `Debian/clear.sh` | 扫描并列出每一项能释放多少空间，逐项勾选，确认后才删除。可以预演 |
| 2 | Swap 管理 | `Debian/swap.sh` | 添加、调整、删除 `/swapfile`，设置 swappiness |
| 3 | XanMod 内核 + 网络优化 | `Debian/xanmod-kernel.sh` | 按 CPU 指令集级别安装 XanMod 内核，开启 BBR 等网络参数。仅 x86_64 |
| 4 | SSH 漏洞检查 | `ssh-check.sh` | 检查 sshd 是否受 regreSSHion（CVE-2024-6387）影响。只检查，不修改 |
| 5 | SSH 禁止密码登录 | `Debian/ssh-keyonly.sh` | 只允许密钥登录，可以直接粘贴公钥添加，一键恢复 |
| 6 | 修改主机名 | `Debian/hostname.sh` | 同步 `/etc/hosts`，防止 cloud-init 重启后改回 |
| 7 | 内核漏洞 CVE-2026-98432 | `Debian/cve-2026-98432.sh` | 检测内核是否受这个 9.8 分的远程漏洞影响，升级修复，或先用 nftables 临时缓解 |
| 8 | 内核漏洞 CVE-2026-99288 | `Debian/cve-2026-99288.sh` | NoisyTCP：检测内核和网卡是否满足远程宕机的条件，升级修复，或先关 SYN cookie / 改单接收队列临时缓解 |

**软件与界面**

| 编号 | 功能 | 脚本 | 做什么 |
|:-:|---|---|---|
| 9 | sing-box | `Debian/singbox.sh` | 从官方 apt 源安装，配置 AnyTLS / AnyReality 节点并生成链接 |
| 10 | q | `Debian/q.sh` | 添加官方 apt 源，安装 DNS 查询工具 [q](https://github.com/natesales/q) |
| 11 | Go 语言 | `Debian/golong.sh` | 安装官方最新版或指定版本，带 sha256 校验 |
| 12 | Docker + Compose | `Debian/docker.sh` | 从 Docker 官方源（或国内镜像）安装 Docker 和 Compose 插件 |
| 13 | SSH 登录面板（motd） | `update-motd/` | SSH 登录时显示的 logo 和系统信息面板 |

**第三方脚本**（不是本仓库的脚本，每次从上游下载最新版原样运行，详见 [14–18](#14-18-第三方脚本)）

| 编号 | 功能 | 上游项目 | 注意 |
|:-:|---|---|---|
| 14 | TcpQuality | [ibsgss/TcpQuality](https://github.com/ibsgss/TcpQuality) | TCP 网络质量测试 |
| 15 | NodeQuality | [LloydAsp/NodeQuality](https://github.com/LloydAsp/NodeQuality) | 硬件、IP 质量、网络、回程路由综合测试，**结果会上传** |
| 16 | 流媒体解锁检测 | [1-stream/RegionRestrictionCheck](https://github.com/1-stream/RegionRestrictionCheck) | Netflix、Disney+、ChatGPT 等平台的地区解锁检测 |
| 17 | DD 重装：InstallNET | [leitbogioro/Tools](https://github.com/leitbogioro/Tools) | 网络重装 Debian 等系统，**清空系统盘** |
| 18 | DD 重装：reinstall | [bin456789/reinstall](https://github.com/bin456789/reinstall) | 重装为各种 Linux / Windows 或 dd 镜像，**清空系统盘** |

## 功能说明

点开查看每一项的细节和单独运行的方法。

<details>
<summary><b>1. 系统清理</b>：清什么、默认选哪些</summary>

<br>

| 项目 | 默认 | 说明 |
|---|:-:|---|
| 旧内核 | ✓ | 始终保留正在运行的内核和已安装的最新内核。删除前先让 apt 模拟一遍，会连带删除别的包时再问一次 |
| 不再需要的依赖包 | ✓ | `apt-get autoremove --purge` |
| APT 下载缓存 | ✓ | `apt-get clean` |
| systemd 日志 | ✓ | 默认保留 7 天，大小上限 500M。纯数字按 M，K、M、G 不区分大小写，可加 B。`100`、`100m`、`100 MB` 都会显示为 `100M`。单独的 `100B` 无效 |
| 已轮转的旧日志 | ✓ | `/var/log` 下的 `*.gz`、`*.1` 等，当前日志不受影响 |
| 清空当前日志文件 | | 把 `*.log`、`syslog` 等清零 |
| 临时文件 | ✓ | 只删 `/tmp`、`/var/tmp` 里超过 N 天没用过的文件，跳过服务正在使用的目录 |
| 用户缓存 `~/.cache` | | |
| Docker | | 分 3 档，第 3 档会删除未使用的数据卷，需要再次确认 |

日志保留天数和大小上限分别设为 `0` 时，会取消相应限制。两项都填 `0` 会跳过日志清理。

扫描完会出现一个勾选列表：`↑` `↓` 移动，`空格` 或数字键勾选，`a` 全选，`n` 全不选，`回车` 进入下一步，`q` 不做任何修改直接退出。顶部会显示当前项目的说明，下一步还会列出将要执行的内容，确认后才开始删除。

```bash
sudo bash Debian/clear.sh             # 交互式清理
sudo bash Debian/clear.sh --dry-run   # 照常选择，只显示将执行的命令
sudo bash Debian/clear.sh --yes       # 不提问，按默认选中项清理（适合 cron）
```

</details>

<details>
<summary><b>2. Swap 管理</b>：建议大小、支持的文件系统</summary>

<br>

功能参考 [spiritLHLS/addswap](https://github.com/spiritLHLS/addswap)，针对 Debian 12/13 重写：

- 内存 ≤2G 时建议取 2 倍，≤8G 时取 1 倍，更大取 4G。自行填写时至少 64M，纯数字按 MB 计算。`1g`、`1 GB` 和 `1024` 等效，`512mb` 也可以。单独写 `100B` 会被拒绝，避免把字节误读成 MB。
- 已有 `/swapfile` 时可以直接改成新的大小。创建前会检查磁盘空间，创建后至少给系统留 1G。
- 删除时只关闭 `/swapfile`，swap 分区和 zram 不受影响；swap 里的数据比可用内存多时会先提醒。
- 修改 `/etc/fstab` 前先备份，只删除 `/swapfile` 对应的 swap 条目。无法确认文件用途时拒绝删除。调整大小会先移除旧 Swap，新建失败时需手动重新创建。
- swappiness 保存在 `/etc/sysctl.d/99-zz-swappiness.conf`。
- 支持 ext4、xfs、btrfs（自动关闭写时复制）。不支持 zfs，也不能在 OpenVZ / LXC 等容器里添加 swap。

```bash
sudo bash Debian/swap.sh                  # 交互式菜单
sudo bash Debian/swap.sh --add 2G         # 添加 2G（已有时改为 2G）
sudo bash Debian/swap.sh --remove         # 删除 /swapfile
sudo bash Debian/swap.sh --swappiness 10  # 设置 swappiness
```

在线单独运行：

```bash
bash <(wget -qO- https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/Debian/swap.sh)
```

</details>

<details>
<summary><b>3. XanMod 内核 + 网络优化</b>：会改动哪些东西</summary>

<br>

- 先选好分支再开始改动系统，在选择界面退出不会做任何修改。
- 会执行一次完整的系统升级（`dist-upgrade`），没有交换空间时创建 1G 的 `/swapfile`。
- 按 CPU 支持的指令集自动选择 x64v1 到 x64v4，可以选择 LTS / MAIN / RT 分支。所选的包在软件源里不存在时，自动退到更低的级别或 LTS。
- 网络参数写在 `/etc/sysctl.d/99-xanmod-optimizations.conf`，已有文件会保留并跳过加载。
- 装完需要重启才会使用新内核。在容器里和非 x86_64 架构上菜单会直接提示不可用。

</details>

<details>
<summary><b>4. SSH 漏洞检查</b>：结果的含义</summary>

<br>

检查本机 OpenSSH 是否受 regreSSHion（CVE-2024-6387）影响，只读取版本信息，不做任何修改。

| 退出码 | 菜单显示 |
|:-:|---|
| 0 | 不受影响 |
| 1 | 受影响，请升级：`apt update && apt install openssh-server` |
| 2 | 未找到 sshd，不能从客户端版本判断服务端状态 |
| 3 | 无法确认版本，请检查 `openssh-server` 软件包和 `sshd -V` 输出 |

```bash
sudo bash ssh-check.sh
```

</details>

<details>
<summary><b>5. SSH 禁止密码登录</b>：写入的配置、登不上时怎么恢复</summary>

<br>

- 登录策略写入 `/etc/ssh/sshd_config.d/00-linux-tools-keyonly.conf`。主配置缺少加载该目录的 `Include` 时，脚本也会备份并修改 `/etc/ssh/sshd_config`。独立配置的内容如下。

  ```
  PubkeyAuthentication yes
  PasswordAuthentication no
  KbdInteractiveAuthentication no
  PermitEmptyPasswords no
  PermitRootLogin prohibit-password   # 也可禁止 root 登录，或写入当前生效值
  ```

  文件名用 `00` 开头，是因为 sshd 只认同一选项第一次出现的值，这样能排在云服务器上 cloud-init 写的 `50-cloud-init.conf`（里面常有 `PasswordAuthentication yes`）前面。
- **不会**设置 `UsePAM no`：Debian 上关掉 PAM，登录面板（motd）、资源限制、systemd 登录会话都会失效。关掉 `KbdInteractiveAuthentication` 就足以让 PAM 不再询问密码。网上教程里的 `ChallengeResponseAuthentication` 是它的旧名字。
- 应用前会列出每个用户有几把公钥。没有任何公钥时拒绝执行；当前使用的用户没有公钥时会警告并再确认一次。
- 写入后先用 `sshd -t` 检查语法，再用 `sshd -T` 核对全局配置，随后尝试重载服务。校验或重载失败时尝试还原磁盘文件。`Match` 规则可能改变特定用户或来源的实际结果。
- 菜单里可以直接粘贴公钥添加到某个用户的 `authorized_keys`，权限会自动设好。

> [!IMPORTANT]
> 应用后**先不要关闭当前的 SSH 窗口**，另开一个终端确认密钥能登录。如需撤销，在原窗口或服务商控制台进入仓库，运行下方的 `--restore`。它会尝试移除工具的独立配置并重载服务。新增的 `Include` 会保留，请核对主配置备份和其他登录规则，确认新连接可用。

```bash
sudo bash Debian/ssh-keyonly.sh            # 交互式菜单
sudo bash Debian/ssh-keyonly.sh --status   # 查看当前生效的登录设置
sudo bash Debian/ssh-keyonly.sh --restore  # 移除工具的独立配置并尝试重载
```

</details>

<details>
<summary><b>6. 修改主机名</b></summary>

<br>

- 用 `hostnamectl set-hostname` 修改；没有 systemd 的环境改写 `/etc/hostname`。
- 脚本先改主机名，再备份 `/etc/hosts` 并更新 `127.0.1.1` 映射。如果文件是符号链接或挂载点，替换可能失败。此时主机名可能已生效，请手动核对映射，避免 `sudo` 提示 `unable to resolve host`。
- cloud-init 可能在重启时还原主机名。脚本会询问是否写入 `preserve_hostname: true`，保留已有的 `99-linux-tools-hostname.cfg`。如提示保留手工配置，请核实重启后的主机名。
- 主机名只能包含字母、数字、`-` 和 `.`，大写会自动转成小写。总长最多 64 字节，每段最多 63 字节。

```bash
sudo bash Debian/hostname.sh           # 交互式输入
sudo bash Debian/hostname.sh web01     # 直接修改
```

</details>

<details>
<summary><b>7. 内核漏洞 CVE-2026-98432</b>：修复版本、临时缓解的原理</summary>

<br>

[CVE-2026-98432](https://www.cve.org/CVERecord?id=CVE-2026-98432)：Linux 内核 IPv4 TCP 握手时的 use-after-free，CVSS 9.8。远程未认证的对端在 SYN 里带上 IP 选项就能触发，可能泄露或写坏内核内存、让内核崩溃。影响 4.4 以来的内核。

| 系统 / 分支 | 修复版本 |
|---|---|
| Debian 12（linux） | 6.1.190-1（DLA-4841-1） |
| Debian 12（linux-6.12） | 6.12.113-1~deb12u1（DLA-4850-1） |
| Debian 13 | 6.12.113-1（DSA-6568-1） |
| 上游 / XanMod | 5.10.272、5.15.223、6.1.190、6.6.159、6.12.113、6.18.56、7.2.10，7.3 及以上 |

- **检测**：Debian 内核按 `uname -v` 里的真实包版本（如 `6.1.176-1`）对照 Debian 安全公告；XanMod 等内核按上游版本号判断。宿主机上同时列出已安装的内核。返回 2 时，当前运行内核仍受影响，请核对启动项并在重启后复查。容器内不依据本地软件包推断宿主机的待重启状态。
- **修复**：升级已安装的内核元包（`linux-image-amd64`、`linux-image-cloud-amd64`、`linux-xanmod-*` 等），然后重启。没配 Debian 安全更新源时会给出要加的那一行。
- **临时缓解**（不用重启）：用 nftables 在 prerouting 最早阶段丢弃带 IP 选项的 IPv4 TCP 包，漏洞需要的选项就到不了 TCP 握手。正常流量几乎不带 IP 选项。开机自动加载（`lt-cve-2026-98432.service`）；`net.ipv4.tcp_migrate_req` 为 1 时会建议改成 0。升级并重启后可在菜单里移除。
- 容器（LXC / OpenVZ）用的是宿主机内核，只能检测，修复要在宿主机上做。Ubuntu 会把补丁移植到旧版本号，脚本无法判断，请看 Ubuntu 安全公告。

```bash
sudo bash Debian/cve-2026-98432.sh           # 交互式菜单
sudo bash Debian/cve-2026-98432.sh --check   # 只检测：0 不受影响，1 受影响，2 已装修复版，确认启动项后切换，3 无法判断
sudo bash Debian/cve-2026-98432.sh --fix     # 不提问，升级内核（不自动重启）
```

</details>

<details>
<summary><b>8. 内核漏洞 CVE-2026-99288（NoisyTCP）</b>：检测依据、两种临时缓解的取舍</summary>

<br>

[CVE-2026-99288](https://www.cve.org/CVERecord?id=CVE-2026-99288)（[NoisyTCP](https://github.com/V4bel/NoisyTCP)）：Linux 内核 TCP established 无锁查找的竞态。一个 CPU 的查找拿着旧 socket 的地址时，另一个 CPU 释放它，又在同一地址分配出同元组的 SYN cookie request，查找拿到新对象后解引用 NULL listener，内核 panic。只要在监听 TCP 端口（Nginx、Apache、SSH 默认配置都算），远程未认证就能让整台主机宕机，容器跟着一起宕。影响 4.4 以来的内核。它和 CVE-2026-98432 是两个不同的漏洞，修好那个不代表修好这个。

| 系统 / 分支 | 修复版本 |
|---|---|
| Debian 12 | 6.1.192-1（DLA-4906-1，Debian 自己移植的补丁） |
| Debian 13 | 6.12.117-1（DSA-6628-1） |
| Debian sid | 7.3.4-1 |
| 上游 / XanMod | 6.12.117、6.18.63、7.3.4，7.4 及以上；5.10 ~ 6.6、7.2 分支上游还没有修复版 |

- **检测**：Debian 根据 `uname -v` 中的运行构建判断，仅当本机已安装包与该构建版本一致时，才采信该包的 changelog。XanMod 等按上游版本号判断。宿主机上同时列出已安装的内核。返回 2 时，当前运行内核仍受影响，请核对启动项并在重启后复查。容器内不依据本地软件包推断宿主机的待重启状态。
- **触发条件**：竞态需要两个 CPU 同时处理收包。脚本会检查 CPU 数、每块网卡的接收队列数和 RPS。单 CPU，或者网卡全是单接收队列、没开 RPS 时，本机不满足触发条件（仍建议升级）。
- **修复**：升级已安装的内核元包，然后重启。没配 Debian 安全更新源时会给出要加的那一行；backports 内核目前没有修复版。
- **临时缓解**（不用重启，二选一或都用）：
  - **关闭 SYN cookie**：`net.ipv4.tcp_syncookies = 0`，写入 `/etc/sysctl.d/99-linux-tools-cve-2026-99288.conf`。挡住已公开的触发路径，但 SYN flood 时不再有 SYN cookie 兜底，漏洞本身还在。这个设置按网络命名空间生效，Docker、LXC 容器要各自设置：脚本会顺带改正在运行的容器（重启后恢复），长期要写进容器配置（如 `docker run --sysctl net.ipv4.tcp_syncookies=0`）。
  - **单接收队列**：用 `ethtool -L` 把网卡减到 1 个接收队列，并关掉 RPS / RFS，竞态无从发生，覆盖所有触发路径。代价是所有收包都在一个 CPU 上，流量大的机器会损失吞吐；部分网卡驱动改队列数时会重置网卡，SSH 可能断开几秒。开机由 `lt-cve-2026-99288-rxq.service` 重新应用，原来的设置记在 `/etc/linux-tools/`，移除时恢复。
- 对 arm64 等非 x86 架构，如果只能确认主补丁，检测返回 3。请核对发行版是否包含所需的额外补丁。
- 容器（LXC / OpenVZ）用的是宿主机内核，只能检测，修复要在宿主机上做。Ubuntu 会把补丁移植到旧版本号，当前脚本无法确认运行构建的修复状态，请看 Ubuntu 安全公告或执行 `pro fix CVE-2026-99288`。

```bash
sudo bash Debian/cve-2026-99288.sh           # 交互式菜单
sudo bash Debian/cve-2026-99288.sh --check   # 只检测：0 不受影响，1 受影响，2 已装修复版，确认启动项后切换，3 无法判断
sudo bash Debian/cve-2026-99288.sh --fix     # 不提问，升级内核（不自动重启）
```

</details>

<details>
<summary><b>9. sing-box（AnyTLS / AnyReality）</b></summary>

<br>

- 从 sing-box 官方 apt 源安装稳定版（会校验签名密钥），AnyTLS 需要 1.12.0 以上。
- 可配置三种模式：仅 AnyReality、仅 AnyTLS（自签证书）、两者都开。端口、密码、SNI 都可以自己填，回车用默认值，密码默认随机生成。
- 写入前备份原配置到 `/etc/sing-box/config.json.bak`，写入后先用 `sing-box check` 检查，不通过就恢复原配置、不重启服务。
- 配置完成后输出 `anytls://` 链接，以后也可以在菜单里再次查看。节点信息保存在 `/root/.sb_info.json`，只有 root 能读。
- ufw 防火墙开着时，会询问是否放行端口。

```bash
sudo bash Debian/singbox.sh             # 交互式菜单
sudo bash Debian/singbox.sh --install   # 只安装 / 升级 sing-box 程序
sudo bash Debian/singbox.sh --link      # 显示节点链接
```

</details>

<details>
<summary><b>10. q（DNS 查询工具）</b></summary>

<br>

添加 [q](https://github.com/natesales/q) 的官方 apt 软件源和签名密钥，然后用 apt 安装；已安装时会升级到最新版。

```bash
sudo bash Debian/q.sh
```

</details>

<details>
<summary><b>11. Go 语言</b></summary>

<br>

校验 SHA-256、解压并试运行成功后才替换 `/usr/local/go`。仅在 `/etc/profile.d/go.sh` 不存在时写入 PATH，已有文件请自行核对。菜单里直接回车会选择官方最新稳定版。菜单和 `GO_VERSION` 都支持 `latest`、`LATEST`、`1.23.4` 或 `go1.23.4`。

```bash
sudo bash Debian/golong.sh                    # 最新稳定版
sudo GO_VERSION=1.23.4 bash Debian/golong.sh  # 指定版本
```

</details>

<details>
<summary><b>12. Docker + Docker Compose</b></summary>

<br>

- 按 Docker 官方文档添加 apt 源，安装 `docker-ce`、`docker-buildx-plugin`、`docker-compose-plugin` 等。Compose 是 v2 插件，命令是 `docker compose`；可选装一个 `docker-compose` 兼容命令。
- 软件源可选 Docker 官方、阿里云、清华。软件源里没有当前系统代号时，会询问是否改用 bookworm 的包。
- 装过系统自带的 `docker.io`、`podman-docker` 等冲突包时，会列出来确认后再卸载，`/var/lib/docker` 里的数据保留。
- 可选配置容器日志轮转（每个容器最多 3 个 10M 文件），避免日志写满磁盘。
- 可选把当前 sudo 用户加入 docker 组（会提醒这等同于 root 权限）。
- 卸载时删除镜像、容器和数据卷之前会单独确认，默认保留。
- 注意：`docker run -p` 发布的端口会绕过 ufw 直接对外开放，只想本机访问时写成 `-p 127.0.0.1:8080:80`。

```bash
sudo bash Debian/docker.sh                                  # 交互式菜单
sudo bash Debian/docker.sh --install                        # 不提问，按默认选项安装 / 升级
sudo DOCKER_MIRROR=aliyun bash Debian/docker.sh --install   # 用阿里云镜像（也可以是 tuna）
sudo bash Debian/docker.sh --uninstall                      # 卸载
```

</details>

<details>
<summary><b>13. SSH 登录面板（motd）</b></summary>

<br>

装好后，每次 SSH 登录会显示：

- **logo**：4 种可选，彩色或黑白、40×20 或 32×16。安装前会先预览。彩色版需要终端支持 256 色。新文件安装成功后再清理其他标准 logo，包括对应的小写名称。自定义后缀的文件会保留。
- **系统信息面板**（`25-sysinfo`）：系统版本、开机时长、负载、内存、交换、磁盘占用条、TCP 连接、网卡流量、最近 5 次 SSH 登录。在容器里会按 cgroup 限额显示内存和 CPU。

隐藏默认内容时，先检查 `/etc/motd` 与独立备份 `/etc/motd.bak-linux-tools` 的内容一致。备份失败或冲突会中止。卸载时若已有新的非空登录信息，脚本会保留两个文件并提示手动核对。

Debian 13 默认没有 `last` 命令，面板里的登录记录需要先安装：

```bash
apt install wtmpdb libpam-wtmpdb
```

</details>

<a id="14-18-第三方脚本"></a>
<details>
<summary><b>14–18. 第三方脚本</b>：菜单为它们做了什么</summary>

<br>

这 5 项**不是本仓库的脚本**，菜单只是快捷入口：每次选中时从上游下载最新版到临时目录，**原样运行，不做任何修改**，也不会打包进整合版（所以整合版用这几项时同样需要联网）。脚本内容由各自作者负责，使用前请先看上游项目的说明。

菜单为它们做的事只有这些：

- 常用参数做成菜单选项，选中即可；需要别的参数时选「自定义参数」原样输入。
- 下载成真实文件再用 `bash 文件 参数` 运行，不用 `bash <(curl ...)`。InstallNET.sh 出错时会执行 `bash $0`，reinstall.sh 会用 `$0` 读取自身，在 `/dev/fd/63` 上运行会出问题。
- 把标准输入接到终端。这几个脚本用普通的 `read` 提问，用 `curl ... | bash` 打开菜单时 stdin 是管道，不接的话会读不到输入。
- 运行后按各脚本的实际行为解释结果（它们的退出码含义不同，见下表）。
- Ctrl-C 只中断第三方脚本，然后回到菜单。

| 编号 | 上游运行方式 | 菜单的处理 |
|---|---|---|
| 14 TcpQuality | `bash <(curl -fsSL https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh)` | 选项：默认、只测 IPv4（`-v4`）、国际线路（`--intl`）、全部（`--all`）、在本机运行（`--no-rootfs`）。默认在临时 Debian rootfs 里测试，不往本机装软件 |
| 15 NodeQuality | `bash <(curl -sL https://run.NodeQuality.com)` | 选项：默认、只测 IPv4 / IPv6（`-4` / `-6`）、英文输出（`-E`）。菜单顶部提醒结果会上传到 nodequality.com（包含本机 IP）；它会挂载 `/proc` `/sys` `/dev` 并 chroot 到临时系统。它默认把工作目录建在**当前目录**，菜单固定加 `-d /root`。它无论成功失败都返回 1，菜单不按退出码判断，结束后检查有没有残留的工作目录 |
| 16 流媒体解锁检测 | `bash <(curl -L -s https://raw.githubusercontent.com/1-stream/RegionRestrictionCheck/main/check.sh)` | 选项：默认、只测 IPv4 / IPv6（`-M 4` / `-M 6`）、英文输出（`-E`）。脚本自己会让你选检测地区（直接回车 = 全部）。本机缺 python3 或 jq 时它会用 apt 自动安装；结果只显示在屏幕上，不上传 |
| 17 InstallNET.sh | `bash InstallNET.sh -debian 13 -pwd <密码> -port 22 -setdisk vda` | 见下面的重装向导。成功和失败都返回 1，菜单看输出里有没有 `[Finish]` 判断是否准备好 |
| 18 reinstall.sh | `bash reinstall.sh debian 13 --username root --password <密码>` | 见下面的重装向导。GitHub 下载失败时改用 cnb.cool 镜像。回答 N 放弃时它也可能返回 0，菜单看输出里有没有 `Reboot will start` 判断是否准备好 |

**两个 DD 重装的向导**，每一步都可以按 Esc 返回或 Ctrl-C 回到主菜单，最后确认之前不会改动系统：

1. **选系统**。reinstall：Debian 13 / 12、Ubuntu 24.04 / 22.04、Alpine、Rocky、AlmaLinux、Fedora、Arch、Windows（11 / 10 / Server 2022，自动下载官方 ISO）、DD 镜像、netboot.xyz（不清空硬盘）。InstallNET：Debian 13 / 12、Ubuntu 24.04 / 22.04、Rocky 9、AlmaLinux 9、Kali、Windows 11、DD 镜像。都可以选「自定义参数」原样输入。
2. **登录方式**：随机密码（推荐，16 位字母数字，重装前显示）、自己设置密码（不回显，输两次）、SSH 公钥（只有 reinstall 支持，可以填公钥、`github:用户名`、`gitlab:用户名` 或网址）。不再用 InstallNET 内置的公开默认密码；InstallNET 装 Ubuntu、Windows，或内存 2.2G 以下装 Rocky / AlmaLinux 时它不支持改密码，菜单会标出公开的默认密码，提醒装好后立刻修改。
3. **SSH 端口**（Linux 才问）。
4. **确认页**：列出要装的系统、登录方式、端口，**会被清空的硬盘**和**不动的硬盘**（带容量和挂载点），以及完整命令（密码打码），要求输入本机主机名才执行。系统分区跨了多块硬盘（LVM / RAID）时先让你选目标盘。
5. **准备好之后**：可以立即重启、取消这次重装、查看刚才的输出，或稍后自己重启。取消 reinstall 用 `reinstall.sh reset`；取消 InstallNET 会重新生成 GRUB 配置（`update-grub`）并删除它放进来的安装器。

> [!CAUTION]
> InstallNET 装 Debian / Kali 时，如果机器有 2 块以上硬盘并且有 LVM，**不加 `-setdisk` 会清空所有硬盘**（包括数据盘）。向导总会加上 `-setdisk <系统盘>`；用「自定义参数」时请自己加上。两个 DD 重装脚本都会**清空整块系统盘**；在容器里直接拒绝。请先备份，并确认自己会用服务商的 VNC / 控制台。

</details>

## 环境变量

| 变量 | 作用 |
|---|---|
| `LT_REPO_RAW` | 仅支持 HTTPS 的在线子脚本地址，可以改成自己的 fork 或镜像，如 `https://raw.githubusercontent.com/<用户>/<仓库>/<分支>` |
| `LT_ASCII=1` | 只用 ASCII 字符画线条、圆点和占用条（主菜单和各子脚本都生效） |
| `LT_PLAIN=1` | 不用方向键菜单，改为列出全部条目、输入编号（主菜单和各子脚本都生效） |

例如：

```bash
sudo LT_ASCII=1 bash linux-tools.sh
```

`bash linux-tools.sh --help` 可以查看按键和这些变量的说明。

## 常见问题

<details>
<summary><b>线条、圆点显示成方块或问号，或者中文错位</b></summary>

<br>

终端或字体不支持这些字符，或者 SSH 客户端没有用 UTF-8。先把客户端的字符编码改成 UTF-8；还不行就用 `LT_ASCII=1` 运行。脚本发现系统 locale 不是 UTF-8 时，会自己改用 `C.UTF-8`（只对脚本自身生效，不影响它调用的其他程序）。

</details>

<details>
<summary><b>方向键没反应、屏幕上出现 <code>^[[A</code> 之类的字符</b></summary>

<br>

终端不支持光标控制（例如某些网页控制台）。用 `LT_PLAIN=1` 运行，改为输入编号。`TERM=dumb` 或输出不是终端时会自动这样做。

</details>

<details>
<summary><b>下载子脚本失败</b></summary>

<br>

在线版要从 `raw.githubusercontent.com` 下载子脚本，访问 GitHub 困难时：

- 改用[整合版](../README.md#运行方式)，除第三方脚本外不需要再联网；
- 或者用 `LT_REPO_RAW` 指向能访问的镜像。

登录面板的文件在 GitHub 下载失败时会自动改用备用短链接；reinstall.sh 会自动改用 cnb.cool 镜像。

</details>

<details>
<summary><b>退出菜单后终端光标不见了</b></summary>

<br>

正常退出和 Ctrl-C 时菜单都会恢复光标；如果 SSH 连接中途断开等原因没能恢复，执行 `reset` 或 `tput cnorm` 即可。

</details>

## 目录结构

```
.
├── linux-tools.sh        # 整合版，由 build.sh 生成，请勿直接修改
├── menu.sh               # 在线版主菜单
├── build.sh              # 同步公共代码、生成 linux-tools.sh
├── ssh-check.sh
├── tests/                # 离线回归测试，入口为 check.sh
├── agent.md              # 维护交接与复验流程
├── docs/
│   ├── REVIEW.md         # 审查记录与待验证事项
│   └── README.md         # 使用说明（本文件）
├── lib/
│   ├── ui.sh             # 公共的颜色、提问、排版函数
│   └── menu.sh           # 公共的方向键菜单
├── Debian/
│   ├── clear.sh
│   ├── cve-2026-98432.sh
│   ├── cve-2026-99288.sh
│   ├── docker.sh
│   ├── golong.sh
│   ├── hostname.sh
│   ├── q.sh
│   ├── singbox.sh
│   ├── ssh-keyonly.sh
│   ├── swap.sh
│   └── xanmod-kernel.sh
└── update-motd/
    ├── 20-DSH            # 彩色 40×20
    ├── 20-DSH-32         # 彩色 32×16
    ├── 20-DSH-mono       # 黑白 40×20
    ├── 20-DSH-mono-32    # 黑白 32×16
    └── 25-sysinfo        # 系统信息面板
```

每个脚本都要能单独下载运行，所以 `lib/` 里的公共代码在每个脚本里各有一份，夹在 `# >>> lib/ui.sh >>>` 和 `# <<< lib/ui.sh <<<` 这样的标记行之间。要改公共代码请改 `lib/` 下的文件，不要直接改脚本里的那一段。

修改了 `lib/`、`menu.sh` 或任何子脚本后，运行：

```bash
bash build.sh
```

构建在临时目录同步公共代码并检查语法，通过后才更新源文件和整合版。新增子脚本时也要更新 `build.sh` 中的 `files` 清单。

运行 `bash tests/check.sh` 可离线检查脚本语法、错误处理、打包内容和构建一致性。构建和测试都无需 root。测试使用模拟命令与临时文件，生产使用前仍需在可恢复的 Debian 环境验证。

菜单检查下载内容的文件头和 Bash 语法，无法据此证明发布者身份。APT 安装会严格检查索引更新结果，其他软件源异常也可能导致中止。

## 兼容性

- 为 Debian 12 和 Debian 13 编写，Ubuntu 等其他 apt 系发行版可能部分可用，但没有针对性处理。
- 需要 Bash 4 或更高版本。菜单下载优先使用 `curl`，只允许 HTTPS 跳转。只有 GNU Wget 时，菜单仅接受不跳转的 HTTPS 直链。使用短链接或其他需要跳转的地址时，请先安装 `curl`。
- 菜单需要在交互式终端里运行。终端宽度至少 40 列，推荐 80 列以上。
- 14–18 的第三方脚本运行时总是需要联网下载。
