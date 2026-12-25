# Linux-tools

![Debian 12 | 13](https://img.shields.io/badge/Debian-12%20%7C%2013-A81D33?logo=debian&logoColor=white)
![bash 4+](https://img.shields.io/badge/bash-4%2B-4EAA25?logo=gnubash&logoColor=white)
![AI generated](https://img.shields.io/badge/AI%20generated-Claude%20%26%20GPT-8A63D2)

面向 **Debian 12 / 13** 服务器的中文运维工具箱。16 项工具按系统维护、软件与界面、网络测试分组。

> [!WARNING]
> **本仓库的脚本和文档由 AI（Claude 和 GPT）生成，非人工编写，可能存在错误。**
> 脚本会以 root 权限修改系统（删除内核和文件、添加软件源、升级系统、写入内核参数等）。使用前请先自己读一遍代码，先在测试机或有快照的 VPS 上试用，确认没问题再用到重要的服务器上。作者不对使用后果负责。

## 运行方式

### 只读预览

在 Debian 的 Bash 终端里用普通用户即可预览全部 16 个工具。下面的命令会联网读取并执行菜单脚本，请先确认来源可信。预览时按回车只显示说明。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/menu.sh) --preview
```

已有本地文件时运行 `bash linux-tools.sh --preview` 或 `bash menu.sh --preview`。80×24 窗口可以一屏显示全部选项。按 `Tab` 换组，`r` 刷新，`q` 退出。参见[菜单实景与按键](docs/README.md#菜单预览)。

### 直接运行，不在当前目录保存入口脚本

在 **root 的 Bash 终端**中任选一条。普通用户可先执行 `sudo -i`，确认当前 shell 是 Bash。命令会联网获取并立即执行 `main` 上的代码，仅在信任来源时使用。

**整合版**内置全部项目脚本，下载一次即可打开菜单。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/linux-tools.sh)
```

**在线版**只获取菜单，选中功能后再下载对应脚本。

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/menu.sh)
```

这两种方式都会使用临时目录。网络不稳定或想先审阅代码时，建议先完整下载再运行。

### 下载到本地运行

在可信目录里保存整合版，下载成功后再启动。

```bash
curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/linux-tools.sh -o linux-tools.sh && sudo bash linux-tools.sh
```

在线版在可信的空目录中下载菜单，选中功能时再获取对应脚本。`menu.sh` 会优先读取同目录中的项目文件。要避免本地同名文件影响，请使用上面的整合版。

```bash
curl -fsSL https://raw.githubusercontent.com/VOfficial404/Linux-tools/main/menu.sh -o menu.sh && sudo bash menu.sh
```

克隆仓库（先看代码或自己修改，运行时直接用本地文件）：

```bash
git clone https://github.com/VOfficial404/Linux-tools.git && cd Linux-tools && sudo bash menu.sh
```

菜单里用 `↑` `↓` 选择，也可以直接输入编号再按 `Enter`。终端不支持方向键时加 `LT_PLAIN=1`，线条显示成乱码时加 `LT_ASCII=1`。用 `NO_COLOR=1` 关闭颜色并保留方向键。

## 功能

- **系统维护**：系统清理、Swap 管理、XanMod 内核 + 网络优化、SSH 漏洞检查、SSH 禁止密码登录、修改主机名、内核漏洞 CVE-2026-98432 检测与修复、内核漏洞 CVE-2026-99288（NoisyTCP）检测与修复
- **软件与界面**：sing-box 节点、q（DNS 查询工具）、Go 语言、Docker + Compose、SSH 登录面板（motd）
- **第三方脚本**（每次从上游下载原样运行）：TcpQuality、NodeQuality、流媒体解锁检测

每一项的细节、单独运行子脚本的方法、常见问题和构建说明见 **[使用说明](docs/README.md)**。

## 开发与检查

业务源码在 `src/`，公共库在 `lib/`。模板不能直接运行。修改后，执行 `bash build.sh` 生成 13 个独立入口和单文件整合版，再执行 `bash tests/check.sh` 验证。两步都不需要 root。请勿直接修改生成文件。

维护者可以从[交接文档](agent.md)查找源码入口、复验和回退步骤。部署前请阅读[项目审查记录](docs/REVIEW.md)，特别留意第三方脚本来源、Swap 调整和远程 SSH 配置变更。

## 声明

本仓库的全部脚本和文档由 AI（Claude 和 GPT）生成，非人工编写。请在充分理解代码、并在测试环境验证之后再使用。
