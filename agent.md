# Linux-tools 维护交接

本轮修复和性能优化以 `ba7227b` 为基线。面向 Debian 12 和 13，正式运行入口是仓库根目录的 `menu.sh`、`linux-tools.sh`、`ssh-check.sh` 以及 `Debian/*.sh`。用法见[使用手册](docs/README.md)，已验证范围和剩余注意事项见[审查记录](docs/REVIEW.md)。

## 改动入口

| 要修改的行为 | 源文件 | 维护要点 |
|---|---|---|
| 主菜单、只读预览、下载、登录面板安装 | `src/menu.sh` | 保留编号 1–16 和退出键 0。17、18 已移除。只读预览在分派前返回，不调用业务脚本。在线菜单优先读同目录脚本，整合版只用内置副本。 |
| 终端排版和操作 | `lib/ui.sh`、`lib/input.sh`、`lib/menu.sh` | 按中文显示宽度计算。单独区分空行和 EOF。检查窄屏、纯文本、无色、Ctrl-D、刷新及返回。 |
| 操作日志 | `lib/log.sh`、`src/` | 交互操作用 `lt_run`，单次安装在确认后用 `lt_log_begin` 并由原有 EXIT 处理器先执行 `lt_log_finish "$?"`。操作名取源码常量，禁止传入原始命令、参数或错误文本。预演和只读入口不落盘，测试须隔离日志目录。 |
| 系统维护、软件安装 | `src/` 下同名模板 | 关键写入和服务变更显式检查结果。保留独立帮助与非交互用法，失败后只清理本次创建的文件。 |
| Swap 与 XanMod | `lib/swap.sh`、`src/swap.sh`、`src/xanmod-kernel.sh` | 只有 Swap 管理入口可调整已有文件。`activate_swap` 返回 3 表示新文件已经启用但持久化失败，不能当作普通临时文件删除。 |
| 软件卸载 | `lib/service.sh`、`src/docker.sh`、`src/singbox.sh` | 查询、停服、卸包和复查均成功才进入删除确认。数据和配置默认保留。残留清理需先排除仍有服务或其他安装来源的情况。 |
| 内核维护与恢复 | `lib/kernel.sh`、`src/cve-*.sh` | 版本判断保留各自规则。恢复失败保留状态文件，提示用户核查。 |
| 登录面板 | `src/menu.sh`、`update-motd/` | 面板脚本由 `/bin/sh` 运行，用 dash 检查。面板文件按 `/var/lib/linux-tools-motd/` 下的记录核验，禁止只凭文件名删除。测试时把状态、文件、目录和备份四个路径都指向私有临时目录。 |
| 构建与测试 | `build.sh`、`tests/`、`.github/workflows/check.yml` | 发布文件由模板生成。新增功能时同步清单、依赖顺序、菜单编号和回归。 |

## 界面维护

主菜单的 `0` 加回车和 `q` 为退出键，退出不占工具行。子菜单保留 `0` 返回。改动编号时同时核对 `menu_find`、`run_feature` 和普通输入模式。选中行的反色必须连续，风险符号在关闭颜色后仍需可读。

`menu_item` 依次接收快捷键、名称、状态、说明、短名称和短说明。状态使用 `级别|内容`，留空时传空串。短名称为空时沿用名称。窄屏下方优先说明风险，完整内容通过 `?` 查看。更新说明时请保持风险、确认默认值和实际动作一致。

用 `SHOW_MENU=1 bash tests/ui.sh` 和 `SHOW_MENU=compact bash tests/ui.sh` 获取两段演示，去掉 PASS 行后同步到使用手册。Linux 的真实终端回归只调用两个入口的 `--preview`。不要通过主菜单执行真实操作来验证排版。

## 构建与复验

`src/` 模板第 2 行为 `exit 2 # @template`，防止未展开时直接执行。构建用 `# @include lib/名称.sh` 引入公共库。保留 `# @@LT_PAYLOADS@@`，它是整合版内置文件的插入位置。不要手工维护生成文件里的库副本。

先验证现有发布文件是否同步时，直接执行 `bash tests/check.sh`。修改源码后在仓库根目录以普通用户执行以下命令。

```bash
bash build.sh
bash tests/check.sh
LT_ASCII=1 LT_PLAIN=1 bash tests/check.sh
bash linux-tools.sh --preview
git diff --check
git status --short
```

构建和回归需要 Bash、awk、GNU 常用命令以及可写的项目目录。使用 LF。检查会在临时目录只用源码从头生成，再次生成并逐文件比较，还会注入语法、依赖和打包分隔符错误。发布时将模板、公共库、测试、手册与全部生成文件一并提交。

| 测试 | 覆盖范围 |
|---|---|
| `tests/args-keys.sh`、`tests/orphans.sh` | 拒绝附加参数，公钥写入的权限、替换及回滚，APT 移除名单复核。依赖清理不得代替旧内核步骤，最终清单中仍有旧内核或头文件就跳过本次依赖清理。Linux 安装了 `ssh-keygen` 和 `flock` 时会在临时家目录增加真实文件测试。 |
| `tests/operations.sh`、`tests/metrics.sh` | 日志权限、脱敏、失败与退出码、预演零写入、清理排除目录，资源缺失、超时和刷新次数。 |
| `tests/ui.sh`、`tests/navigation.sh`、`tests/terminal.py` | 16 项在 9 种尺寸下的 144 帧、快捷键、无效编号、详情、上传确认与 Go 环境文件。Linux 伪终端覆盖两个入口的彩色、无色 ASCII 和普通模式。 |
| `tests/submenus.sh` | 从发布文件提取菜单函数，在 80、36、24 列检查子菜单、清理风险、取消删除登录标志、Swap 读数及回退。 |
| `tests/clear-input.sh`、`tests/cleanup-errors.sh` | 容量解析、传给日志工具的参数、预演、临时文件策略和部分失败汇总。 |
| `tests/maintenance.sh`、`tests/swap-failures.sh` | Swap 权限、签名、挂载表、激活与回滚、XanMod 取消、SSH 管理员资格与配置恢复。以模拟的 sudo 策略检查公钥和权限属于同一用户。 |
| `tests/hostname.sh`、`tests/recovery.sh` | 同名重试、hosts 和 cloud-init、SSH 服务和网卡状态恢复。日志另由 `tests/operations.sh` 同时核对实际恢复调用和写入结果。 |
| `tests/installers.sh`、`tests/services.sh` | 软件源、安装失败、卸载和残留处理、配置与服务失败恢复。 |
| `tests/detection.sh`、`tests/menu.sh` | 版本与容器判断、下载失败、17 个内置文件、登录面板和交互中断。 |

部分测试按函数名和标记抽取脚本片段。移动函数时同步调整，确认失败桩实际被调用。Windows 环境可能模拟符号链接。帮助页、权限提示、进程替换和预览验证需要 Linux 普通用户，伪终端测试还需 Python 3 和 `/dev/ptmx`。

## 在已授权的 Debian 测试机复验

只传同一 Git 树中的 `build.sh`、`src/`、`lib/`、`tests/`、`update-motd/`、`Debian/` 及三个根目录入口。不要上传 `.git`、凭据或服务数据。用普通用户在独立临时目录解包，设置私有的 `HOME` 和 `TMPDIR`，用退出清理程序删除工作目录并检查结果。

```bash
id -u
timeout 125 bash tests/check.sh
sha256sum linux-tools.sh
```

核对退出码、跳过项、内置文件数和摘要。在共享主机只使用模拟回归和只读预览。真实安装、清理、换内核、网络和 SSH 变更需要独立可恢复环境。CI 为 Debian 12、13 各设一个任务，安装测试依赖后以普通用户运行 ShellCheck 和回归。

## 发布与恢复

1. 核对 `git diff --cached --check` 和 `git diff --cached --stat`，排除主机信息、日志、密钥和临时文件。已获发布授权时核实分支并正常推送，随后对比本地及远端提交号。
2. 撤销已发布版本时优先使用 `git revert <提交号>` 并复测。回退仓库无法恢复已修改的服务器状态。
3. SSH 变更时保留控制台及原会话，另开会话确认密钥可用。调整 Swap 前核对内存和新旧文件同时占用的磁盘空间。卸载中途失败时复查服务的启用和运行状态。
4. 真实安装与恢复、第三方来源和安全公告需要独立核实，详见[部署前仍需核实](docs/REVIEW.md#部署前仍需核实)。
