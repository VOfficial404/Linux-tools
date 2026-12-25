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

在 Debian 上用普通用户运行 `bash linux-tools.sh --preview` 或 `bash menu.sh --preview`。预览读取本机状态，回车只显示功能详情，不会安装、清理或下载第三方脚本。没有权限读取的服务状态可能显示为待确认。输出重定向时直接打印一次列表。

下面两段来自菜单的真实输出，使用同一组演示数据。80×24 窗口可以看到全部 16 项工具。彩色终端使用青色整行反显，关闭颜色时仍有方向标记。

```text
 Linux-tools   demo                                         Debian 12   整合版
 内存 23%     磁盘 18%     负载 0.08
 系统维护
 ▸  1 系统清理
    2 Swap 管理                   ● 2.0G · swappiness 10
    3 XanMod 内核与网络优化       ○ 未安装
    4 OpenSSH 安全检查              只读
    5 SSH 登录方式                ▲ 键盘交互已开启
    6 修改主机名
    7 TCP 握手安全检查
    8 NoisyTCP 安全检查
 软件与工具
    9 sing-box 节点               ○ 未安装
   10 DNS 查询工具 q              ○ 未安装
   11 Go 语言环境                 ○ 未安装
   12 Docker + Compose            ○ 未安装
   13 SSH 登录面板                ○ 未安装
 网络测试   第三方脚本
   14 TCP 线路测试
   15 节点综合测试                ▲ 上传 IP 和结果
   16 流媒体解锁检测              ▲ 可能安装依赖

 › 先扫描空间，再勾选清理项。可预演，确认后才删除。
 ↑↓ 选择   Tab 换组   数字直达   Enter 打开   ? 详情   r 刷新   0/q 退出
```

缩到 36×10，选中第 15 项时显示如下。

```text
 demo                        15/16
   11 Go 语言环境       ○ 未安装
   12 Docker + Compose  ○ 未安装
   13 SSH 登录面板      ○ 未安装
 网络测试   第三方脚本
   14 TCP 线路测试
 ▸ 15 节点综合测试
   16 流媒体解锁        ▲
 ▲ 上传 IP 和结果  默认取消
 ↑↓ 选  回车打开  ? 详情  0/q 退出
```

右上角的 `15/16` 只统计工具。`●` 表示启用或正常，`○` 表示未启用或不可用，`▲` 表示需要留意的状态或风险。空间不足时，选中项的警告移到底部。按 `?` 查看完整说明，按回车回到刚才的位置。

较高的窗口会多显示内核、运行时长、内存和磁盘用量及脚本来源。按 `r` 重新读取状态。

## 操作方式

| 按键 | 作用 |
|---|---|
| `↑` `↓` 或 `k` `j` | 移动高亮，到头后从另一端继续 |
| `Enter` | 打开高亮项目。只读预览中仅查看说明 |
| `?` | 查看当前项的状态和说明，不执行操作。按回车返回 |
| `Tab` / `Shift+Tab` | 跳到下一组 / 上一组 |
| `r` | 刷新主机与工具状态，不执行当前功能 |
| `?编号` | 在普通模式查看说明，例如 `?15` |
| 数字 | 输入编号后按 `Enter` 确认，`退格` 修改。`08` 和 `8` 选择同一项 |
| `c` 或 `C` | 在带有「自定义参数」的菜单中选中此项，按 `Enter` 确认 |
| `Home` `End` / `PgUp` `PgDn` | 跳到第一项、最后一项 / 一次移动 5 项 |
| `Esc`、`←`、`q` | 子菜单里返回上一级。输入编号时 `Esc` 先取消输入。主菜单用 `q` 或 `0` 加回车退出 |
| `Ctrl-C` | 结束当前功能（包括它运行的子脚本），回到主菜单；在主菜单里则直接退出 |

普通提问回车采用方括号中的默认值。Ctrl-D 表示中断输入，不能代替回车同意。支持行编辑的终端可用方向键修改输入。

编号最多 12 位，前导零也计入长度。超长输入整串作废，按 `Esc` 清除或用方向键重新选择。连续按回车不会执行误输的首位或末尾编号。进入菜单时若终端不足 24 列或 6 行，会自动使用编号输入模式。

打开预览详情后返回会沿用当前这份状态。需要最新读数时按 `r`，正式操作返回主菜单后也会重新采集。部分版本和服务查询超过 2 秒会请求停止，工具状态无法确认时会显示提示。

## 操作日志

菜单、整合版和独立脚本共用 `/var/log/linux-tools/operations.log`。首次记录时自动创建目录和文件，权限分别为 `700`、`600`。用下面的命令查看最近 20 条。

```bash
sudo tail -n 20 /var/log/linux-tools/operations.log
```

每行记录 UTC 时间、固定操作名 `action`、结果 `result`、退出码 `rc` 和耗时秒数 `elapsed_s`。例如 `action=ssh.add-key result=failed rc=1` 表示添加公钥失败。排查具体原因请看执行时的终端提示。日志不保存命令参数、密钥、密码、节点链接、地址或原始输出。

- 系统变更按操作记录，清理按项目记录。帮助、纯状态查询、只读预览和清理预演不写日志。进入子菜单再直接返回也不会产生成功记录。
- `success` 和 `failed` 表示成功或失败。`skipped`、`cancelled` 和 `interrupted` 分别表示跳过、主动取消和中断。恢复临时缓解时，如果只同意恢复其中一部分，已确认的项目执行成功后记为 `partial`。任一恢复步骤失败都会记为 `failed`。日志保留原退出码，判断是否取消请看 `result`。NodeQuality 正常结束也可能返回 1，记作 `finished`，结果以屏幕提示为准。
- 日志路径为链接、权限不安全或写入失败时会提示，原操作的退出码不变。工具自己的清理功能会保留此目录。日志按行追加，不自动轮转。

本项目仅系统清理支持 `--dry-run`。运行独立脚本前可用 `--help` 查看合法选项。多余参数会被拒绝，安装与恢复命令不会把 `--dry-run` 当作预演。

## 功能一览

每个子脚本也可以不经过菜单单独运行，用法写在各自文件的开头和下面的[功能说明](#功能说明)里。

**系统维护**

| 编号 | 功能 | 脚本 | 做什么 |
|:-:|---|---|---|
| 1 | 系统清理 | `Debian/clear.sh` | 扫描并列出每一项能释放多少空间，逐项勾选，确认后才删除。可以预演 |
| 2 | Swap 管理 | `Debian/swap.sh` | 添加、调整、删除 `/swapfile`，设置 swappiness |
| 3 | XanMod 内核与网络优化 | `Debian/xanmod-kernel.sh` | 按 CPU 指令集级别安装 XanMod 内核，开启 BBR 等网络参数。仅 x86_64 |
| 4 | OpenSSH 安全检查 | `ssh-check.sh` | 检查 sshd 是否受 regreSSHion（CVE-2024-6387）影响。只检查，不修改 |
| 5 | SSH 登录方式 | `Debian/ssh-keyonly.sh` | 只允许密钥登录，可以直接粘贴公钥添加，一键恢复 |
| 6 | 修改主机名 | `Debian/hostname.sh` | 同步 `/etc/hosts`，防止 cloud-init 重启后改回 |
| 7 | TCP 握手安全检查 | `Debian/cve-2026-98432.sh` | 检查运行内核是否受 CVE-2026-98432 影响，升级修复，或先用 nftables 临时缓解 |
| 8 | NoisyTCP 安全检查 | `Debian/cve-2026-99288.sh` | 检查内核和网卡是否满足 CVE-2026-99288 的触发条件，升级修复，或先关 SYN cookie / 改单接收队列临时缓解 |

**软件与工具**

| 编号 | 功能 | 脚本 | 做什么 |
|:-:|---|---|---|
| 9 | sing-box 节点 | `Debian/singbox.sh` | 从官方 apt 源安装，配置 AnyTLS / AnyReality 节点并生成链接 |
| 10 | DNS 查询工具 q | `Debian/q.sh` | 添加官方 apt 源，安装 DNS 查询工具 [q](https://github.com/natesales/q) |
| 11 | Go 语言环境 | `Debian/golong.sh` | 安装官方最新版或指定版本，带 sha256 校验 |
| 12 | Docker + Compose | `Debian/docker.sh` | 从 Docker 官方源（或国内镜像）安装 Docker 和 Compose 插件 |
| 13 | SSH 登录面板 | `update-motd/` | SSH 登录时显示的 logo 和系统信息面板 |

**网络测试**（运行时下载第三方脚本，详见 [14–16](#14-16-第三方脚本)）

| 编号 | 功能 | 上游项目 | 注意 |
|:-:|---|---|---|
| 14 | TCP 线路测试 | [ibsgss/TcpQuality](https://github.com/ibsgss/TcpQuality) | TCP 网络质量测试 |
| 15 | 节点综合测试 | [LloydAsp/NodeQuality](https://github.com/LloydAsp/NodeQuality) | 硬件、IP 质量、网络、回程路由综合测试，**结果会上传** |
| 16 | 流媒体解锁检测 | [1-stream/RegionRestrictionCheck](https://github.com/1-stream/RegionRestrictionCheck) | Netflix、Disney+、ChatGPT 等平台的地区解锁检测 |

## 功能说明

点开查看每一项的细节和单独运行的方法。

<details>
<summary><b>1. 系统清理</b>：清什么、默认选哪些</summary>

<br>

| 项目 | 默认 | 说明 |
|---|:-:|---|
| 旧内核 | ✓ | 保留运行中、最新和已锁定的内核包。删除前模拟，普通连带删除需再次确认，自动模式拒绝连带删除 |
| 不再需要的依赖包 | ✓ | 扫描和执行前各模拟一次 `apt-get autoremove --purge`。复核仍含旧内核或内核头文件时跳过整次依赖清理，普通依赖也保留。只有「旧内核」步骤能删除旧内核。遇到受保护或无法确认安全的内核包、模拟失败或新增删除项时停止该项 |
| APT 下载缓存 | ✓ | `apt-get clean` |
| systemd 日志 | ✓ | 默认保留 7 天，大小上限 500M。纯数字按 M，K、M、G 不区分大小写，可加 B。`100`、`100m`、`100 MB` 都会显示为 `100M`。单独的 `100B` 无效 |
| 已轮转的旧日志 | ✓ | `/var/log` 下的 `*.gz`、`*.1` 等，当前日志不受影响 |
| 清空当前日志文件 | | 把 `*.log`、`syslog` 等清零 |
| 临时文件 | | 默认不选，`--yes` 也不清理。手动选择时优先用 `systemd-tmpfiles` 的本机策略，仅处理 `/tmp` 和 `/var/tmp`。没有该工具时只检查顶层旧文件，并用 `fuser` 排除占用，缺少两者时禁用。无法识别所有在用文件。 |
| 用户缓存 `~/.cache` | | |
| Docker | | 分 3 档，第 3 档会删除未使用的数据卷，需要再次确认 |

日志保留天数和大小上限分别设为 `0` 时，会取消相应限制。两项都填 `0` 会跳过日志清理。清理结束会汇总成功、跳过、失败的项目。部分项目失败时其他独立项目仍会继续，进程返回非零。

扫描完会出现一个勾选列表：`↑` `↓` 移动，`空格` 或数字键勾选，`a` 全选，`n` 全不选，`回车` 进入下一步，`q` 不做任何修改直接退出。`[x]` 表示已选，`[ ]` 表示未选，`[-]` 表示不可选。按 `?` 可查看选中项的说明。下一步会列出将要执行的内容，确认后才开始删除。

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
- 修改 `/etc/fstab` 前先备份，只删除 `/swapfile` 对应的 swap 条目。无法确认文件用途时拒绝删除。调整大小先准备新文件再切换，需要能同时容纳新旧两份。启用失败时尝试恢复旧文件，遇到冲突会保留原文件并提示路径。首次添加时如果只写挂载表失败，新 Swap 仍会临时启用，请按提示核对。查不到用量或可用内存时中止。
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
- 菜单安装默认跳过全系统升级。仅在明确运行 `sudo bash Debian/xanmod-kernel.sh --dist-upgrade` 时额外升级系统。没有活动交换空间时尝试创建 1G 的 `/swapfile`，查询失败或已有同名文件时停止。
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
- 禁止 root 交互登录时，脚本要求至少一名可登录的普通用户同时有公钥，并且 sudo 策略允许该用户以 root 身份运行 `/bin/sh`。只查询授权，不启动 shell。选择保留原有 `no` 或 `forced-commands-only` 设置时也做同样检查。找不到 sudo、无法查询授权，或只允许执行个别管理命令时会停止。
- 保留当前连接，在另一个终端用提示的管理员账号试一次密钥登录和 sudo，再确认修改。脚本无法核实你是否持有对应私钥、能否通过 sudo 认证，也无法代替真实的登录测试。
- 写入后先用 `sshd -t` 检查语法，再用 `sshd -T` 核对全局配置，随后尝试重载服务。校验或重载失败时尝试还原磁盘文件。`Match` 规则可能改变特定用户或来源的实际结果。
- 菜单中只粘贴单行公钥。工具通过 `setpriv` 切换到目标用户，用 `flock` 防止重复写入，在同目录暂存并校验 `~/.ssh/authorized_keys`。目录权限为 `700`，文件为 `600`。发现路径异常、文件有多个硬链接或缺少必要工具时会停止。替换后校验失败会尝试还原原文件。公钥写入成功后仍需另开会话验证，尤其是修改过 `AuthorizedKeysFile` 或配置了 `Match` 时。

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
- 提交前检查候选配置，原配置、证书和节点信息备份到 `/etc/sing-box/config.json.bak.XXXXXXXX/`。写入、重启或健康检查失败时尝试还原旧文件和原服务状态，保留备份供核查。
- 停服或卸载失败时中止。删除配置、证书、备份和节点信息需要另外确认，默认保留。卸载后可再次选「检查卸载残留」。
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

校验 SHA-256、解压并试运行成功后才替换 `/usr/local/go`。即使版本相同，也会补建缺失的 `/etc/profile.d/go.sh`，已有文件保留。菜单里直接回车会选择官方最新稳定版。菜单和 `GO_VERSION` 都支持 `latest`、`LATEST`、`1.23.4` 或 `go1.23.4`。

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
- 卸载前检查容器和服务状态，卸包失败时停止。默认保留数据、配置和软件源，保留可能共用的 containerd 服务、软件包和数据。卸载后可选「检查卸载残留」，如仍有相关服务单元或其他安装来源，会停止清理。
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

- **登录标志**有 4 种样式可选，彩色或黑白、40×20 或 32×16。安装前先预览，彩色版需要终端支持 256 色。更换和卸载时，只有能核实由本工具安装且未改动的标志才会被删除。单独选择「移除登录标志」后还需确认，直接按回车会取消。
- **系统信息面板**（`25-sysinfo`）：系统版本、开机时长、负载、内存、交换、磁盘占用条、TCP 连接、网卡流量、最近 5 次 SSH 登录。在容器里会按 cgroup 限额显示内存和 CPU。

安装记录保存在 `/var/lib/linux-tools-motd/`。脚本检查文件身份、内容摘要、属主和权限。没有记录的旧版面板、用户自行创建的同名文件、已经修改的文件和链接都会保留。遇到同名文件时，请先核对来源并自行备份，再决定是否移开原文件。

隐藏默认内容时，脚本先核实 `/etc/motd` 与独立备份 `/etc/motd.bak-linux-tools` 的内容一致。备份失败或冲突会中止。卸载时若已有新的非空登录信息，脚本会保留两个文件并提示手动核对。`10-uname` 只有被本工具停用且之后未被改动时才恢复原权限，原先未启用的文件保持原样。

Debian 13 默认没有 `last` 命令，面板里的登录记录需要先安装：

```bash
apt install wtmpdb libpam-wtmpdb
```

</details>

<a id="14-16-第三方脚本"></a>
<details>
<summary><b>14–16. 第三方脚本</b>：菜单为它们做了什么</summary>

<br>

这 3 个网络测试由第三方维护。打开工具后，菜单按所选参数下载并运行上游脚本，需要联网。NodeQuality 会上传本机 IP 和测试结果，下载前会再问一次，默认取消。

菜单按以下方式运行这三项测试。

- 常用参数可直接选择。「自定义参数」以空格分隔，不解析引号。
- 在临时目录下载并检查脚本，再将参数逐项传给 Bash。菜单退出时清理临时目录。
- 把标准输入接到终端。这几个脚本用普通的 `read` 提问，用 `curl ... | bash` 打开菜单时 stdin 是管道，不接的话会读不到输入。
- 运行后按各脚本的实际行为解释结果（它们的退出码含义不同，见下表）。
- Ctrl-C 只中断第三方脚本，然后回到菜单。

| 编号 | 上游运行方式 | 菜单的处理 |
|---|---|---|
| 14 TcpQuality | `bash <(curl -fsSL https://raw.githubusercontent.com/ibsgss/TcpQuality/main/runTcpQuality.sh)` | 选项：默认、只测 IPv4（`-v4`）、国际线路（`--intl`）、全部（`--all`）、在本机运行（`--no-rootfs`）。默认在临时 Debian rootfs 里测试，不往本机装软件 |
| 15 NodeQuality | `bash <(curl -sL https://run.NodeQuality.com)` | 选项：默认、只测 IPv4 / IPv6（`-4` / `-6`）、英文输出（`-E`）。运行前确认是否允许上传结果到 nodequality.com（包含本机 IP）；它会挂载 `/proc` `/sys` `/dev` 并 chroot 到临时系统。它默认把工作目录建在**当前目录**，菜单固定加 `-d /root`。它无论成功失败都返回 1，菜单不按退出码判断，结束后检查有没有残留的工作目录 |
| 16 流媒体解锁检测 | `bash <(curl -L -s https://raw.githubusercontent.com/1-stream/RegionRestrictionCheck/main/check.sh)` | 选项：默认、只测 IPv4 / IPv6（`-M 4` / `-M 6`）、英文输出（`-E`）。脚本自己会让你选检测地区（直接回车 = 全部）。本机缺 python3 或 jq 时它会用 apt 自动安装；结果只显示在屏幕上，不上传 |

</details>

## 环境变量

| 变量 | 作用 |
|---|---|
| `LT_REPO_RAW` | 仅支持 HTTPS 的在线子脚本地址，可以改成自己的 fork 或镜像，如 `https://raw.githubusercontent.com/<用户>/<仓库>/<分支>` |
| `LT_ASCII=1` | 只用 ASCII 字符画线条、圆点和占用条（主菜单和各子脚本都生效） |
| `LT_PLAIN=1` | 保留滚动记录，列出条目后输入编号 |
| `NO_COLOR=1` | 关闭工具箱的 ANSI 颜色，保留方向键和选中指示符 |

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

登录面板的文件在 GitHub 下载失败时会自动改用备用短链接。

</details>

<details>
<summary><b>退出菜单后终端光标不见了</b></summary>

<br>

正常退出和 Ctrl-C 时菜单都会恢复光标；如果 SSH 连接中途断开等原因没能恢复，执行 `reset` 或 `tput cnorm` 即可。

</details>

## 目录结构

| 路径 | 用途 |
|---|---|
| `src/*.sh` | 功能源码和菜单模板。模板直接运行会退出，避免误操作 |
| `lib/` | 终端排版、输入、菜单导航、操作日志、服务卸载、内核维护与 Swap 公共逻辑 |
| `build.sh` | 校验依赖、展开模板并生成发布文件 |
| `menu.sh`、`Debian/*.sh`、`ssh-check.sh` | 可独立运行的发布文件，下载地址不变 |
| `linux-tools.sh` | 内置 12 个独立 Bash 脚本和 5 个登录面板文件 |
| `update-motd/` | 可直接安装的登录面板脚本 |
| `tests/`、`agent.md`、`docs/REVIEW.md` | 回归、交接和审查记录 |

改动 `src/`、`lib/` 或 `update-motd/` 后，运行 `bash build.sh`。构建在临时目录里生成并检查所有独立脚本，通过后再逐个替换发生变化的发布文件。直接编辑生成文件的改动会在下次构建时被覆盖。

运行 `bash tests/check.sh` 可离线检查脚本语法、错误处理、打包内容和构建一致性。构建和测试都无需 root。测试使用模拟命令与临时文件，生产使用前仍需在可恢复的 Debian 环境验证。

菜单检查下载内容的文件头和 Bash 语法，无法据此证明发布者身份。APT 安装会严格检查索引更新结果，其他软件源异常也可能导致中止。

## 兼容性

- 为 Debian 12 和 Debian 13 编写，Ubuntu 等其他 apt 系发行版可能部分可用，但没有针对性处理。
- 需要 Bash 4 或更高版本。菜单下载优先使用 `curl`，只允许 HTTPS 跳转。只有 GNU Wget 时，菜单仅接受不跳转的 HTTPS 直链。使用短链接或其他需要跳转的地址时，请先安装 `curl`。
- 菜单需要在交互式终端里运行，推荐 80×24 或更大的窗口。
- 14–16 的第三方脚本运行时总是需要联网下载。
