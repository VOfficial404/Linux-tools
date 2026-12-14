# Linux-tools 维护交接

本次审查从 `622e8d8` 开始。面向 Debian 12 和 13，交付物包括可单独运行的脚本、在线菜单和单文件整合版。运行说明见 [使用手册](docs/README.md)，改动、验证结果和未解决风险见 [审查记录](docs/REVIEW.md)。

## 改动入口

| 需求 | 修改位置 | 注意事项 |
|---|---|---|
| 菜单、脚本来源、第三方入口、登录面板安装 | `menu.sh` | `# @@LT_PAYLOADS@@` 是打包插入点。在线版优先使用同目录文件，整合版的自有脚本仅从内置副本提取。 |
| 显示、提问、按键与菜单导航 | `lib/ui.sh`、`lib/menu.sh` | `# >>> lib/… >>>` 到 `# <<< lib/… <<<` 之间由构建同步。修改库文件，保留各脚本的标记。 |
| 系统维护和安装功能 | `Debian/*.sh`、`ssh-check.sh` | 保留独立运行方式、退出码、交互取消语义和失败提示。部分脚本没有 `set -e`，关键写入要显式检查结果。 |
| 登录面板内容 | `update-motd/` | 目标解释器为 `/bin/sh`，用 Debian 的 `dash` 校验。 |
| 打包和回归 | `build.sh`、`tests/` | 新增功能时同步打包清单、所需公共库、菜单分派和测试。`linux-tools.sh` 始终由构建生成。 |

## 本地复验

在仓库根目录以普通用户运行。需要 Bash、GNU 常用命令及 awk。在 Linux 上还需要 `timeout` 和可写的临时目录。文件保留 LF。

```bash
bash build.sh
bash tests/check.sh
git diff --check
git status --short
```

`tests/check.sh` 会在临时副本里重建、逐个比对内置文件，并注入错误验证构建拒绝发布。只想验证现有提交时，先直接运行 `bash tests/check.sh`，避免先重建掩盖漏提交的整合版。正式提交前检查 `git diff --cached --check` 和 `git diff --cached --stat`，将源码、回归和对应的整合版一起提交。

| 测试文件 | 定位失败时先看这里 |
|---|---|
| `tests/clear-input.sh` | 日志容量、清理编号与模拟的 journalctl 参数 |
| `tests/navigation.sh` | 方向键菜单和普通模式的编号、字母快捷键 |
| `tests/maintenance.sh` | Swap 容量与签名、挂载表写入和备份、SSH 配置撤销、清理范围 |
| `tests/hostname.sh` | hosts 替换和权限、部分失败提示、cloud-init 已有文件 |
| `tests/installers.sh` | 下载摘要、替换失败恢复、软件源和配置写入 |
| `tests/detection.sh` | 模拟服务端包状态、内核运行构建和容器场景 |
| `tests/menu.sh` | 下载失败、整合版来源、登录面板和输入边界 |

部分测试按函数名或注释边界抽取源码。重命名时同步调整，并确认故障用例真的执行了目标分支。Windows 可能模拟符号链接，Linux 普通用户才运行帮助页和权限检查。

## 在已授权的 Debian 测试机复验

先确认目标主机和登录身份。只传待测 Git 快照中的脚本、库和测试，不传 `.git`、本机 SSH 配置或真实服务数据。以普通用户在独立临时目录解包后运行以下命令。

```bash
id -u
bash --version | head -1
command -v dash
timeout 90 bash tests/check.sh
sha256sum linux-tools.sh
```

核对退出码、跳过项、实际内置文件数和本地摘要。清理本次创建的目录并确认已删除。若构建不一致，检查源码和整合版是否来自同一个 Git 树，重新构建后再生成快照。不在共享主机上直接运行安装、重装、清理、换内核或 SSH 配置命令来验证回归。部分安装脚本不接受 `--help`，入口测试使用明确清单。

## 发布与恢复

1. 复审暂存内容，排除测试主机信息、凭据、日志和临时目录。核实远端分支基线，无意外变更后普通推送，随后对比 `git rev-parse HEAD` 和 `git ls-remote origin refs/heads/main`。
2. 若已发布代码需撤销，使用 `git revert <提交号>` 生成反向提交，重新验证整合版后再发布。仓库回退不会还原已运行脚本的服务器状态。
3. 已变更的主机应先核查实际配置、备份和服务状态。SSH 变更保持原会话及控制台可用，另开会话确认登录。Swap 调整前确认可用内存和磁盘。主机名与 hosts、cloud-init 可能只完成部分修改，需要分别核对。
4. 下一轮优先在有快照的 Debian 13 和 Debian 12 环境验证真实安装及恢复，核实上游公告和第三方发布物的可信来源。详见 [待核实事项](docs/REVIEW.md#部署前仍需核实)。
