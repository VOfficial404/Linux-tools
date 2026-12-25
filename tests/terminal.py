"""Linux 普通用户在伪终端里验证两个只读入口。绝不分派真实运维操作。"""
import fcntl
import os
import pty
import re
import select
import signal
import struct
import termios
import time
import unicodedata


CSI = re.compile(r"\x1b\[[?0-9;]*[A-Za-z]")


def window(fd, rows, cols):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0))


def receive(fd, end, stage):
    data = b""
    until = time.monotonic() + 6
    while end not in data:
        ready, _, _ = select.select([fd], [], [], max(0, until - time.monotonic()))
        if not ready:
            raise RuntimeError(f"{stage} 没有等到预期输出")
        chunk = os.read(fd, 65536)
        if not chunk or len(data) > 262144:
            raise RuntimeError(f"{stage} 终端意外关闭或输出过量")
        data += chunk
    return data.decode("utf-8")


def columns(s):
    return sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in s)


def screen(fd, rows, cols, expected, key=b"", color=True):
    if key:
        os.write(fd, key)
    raw = receive(fd, b"\033[J", expected).rsplit("\033[H", 1)[-1]
    lines = CSI.sub("", raw).splitlines()
    assert len(lines) <= rows and any(expected in s for s in lines), (expected, lines)
    for line in lines:
        assert columns(line) < cols, f"{expected} 窗口 {cols} 列，实际 {columns(line)} 列"
    if color:
        # 检查真实控制序列，整条反色行内不能穿插样式重置。
        bars = re.findall(r"\x1b\[36m\x1b\[7m\x1b\[1m([^\x1b\r\n]+)\x1b\[0m", raw)
        assert len(bars) == 1 and columns(bars[0]) == cols - 1 and "▸" in bars[0], bars
    else:
        assert not re.search(r"\x1b\[[0-9;]*m", raw), "NO_COLOR 泄漏样式"
    return lines


def exercise(script, mode):
    plain = mode == "plain"
    pid, fd = pty.fork()
    if not pid:
        window(1, 24, 80)
        os.environ.update(TERM="xterm-256color", LT_PLAIN=str(int(plain)), LT_ASCII="0")
        os.environ.pop("NO_COLOR", None)
        if mode == "ascii":
            os.environ.update(NO_COLOR="1", LT_ASCII="1")
        os.execlp("bash", "bash", script, "--preview")
    try:
        if mode == "ascii":
            screen(fd, 24, 80, ">  1 系统清理", color=False)
            screen(fd, 24, 80, "> 16 流媒体解锁检测", b"\033[F", color=False)
            screen(fd, 24, 80, "Enter 退出", b"0", color=False)
            os.write(fd, b"\r")
        elif plain:
            prompt = "q 退出: ".encode()
            out = receive(fd, prompt, "普通模式")
            assert "只读预览" in out and "\033" not in out
            os.write(fd, b"?15\n")
            assert "nodequality.com" in receive(fd, prompt, "查看说明")
            os.write(fd, b"17\n")
            assert "编号无效" in receive(fd, prompt, "旧编号")
            os.write(fd, b"12345678901239\n")
            assert "编号无效" in receive(fd, prompt, "超长编号")
            os.write(fd, b"q\n")
        else:
            lines = screen(fd, 24, 80, "▸  1 系统清理")
            assert len(lines) == 24 and "只读预览" in lines[0]
            screen(fd, 24, 80, "▸  9 sing-box", b"\t")
            screen(fd, 24, 80, "▸  9 sing-box", b"r")
            screen(fd, 24, 80, "▸ 14 TCP 线路测试", b"\t")
            window(fd, 10, 36)
            lines = screen(fd, 10, 36, "上传 IP 和结果", b"\033[B")
            assert "15/16" in lines[0] and "默认取消" in "".join(lines)
            window(fd, 7, 24)
            lines = screen(fd, 7, 24, "16/16", b"j")
            assert "可能安装依赖" in "".join(lines)
            lines = screen(fd, 7, 24, "上传 IP 和结果", b"k")
            assert "只读预览" in lines[0] and "15/16" in lines[0]
            os.write(fd, b"?")
            assert "nodequality.com" in receive(fd, "按回车返回".encode(), "快捷详情")
            window(fd, 24, 80)
            screen(fd, 24, 80, "▸ 15 节点综合测试", b"\r")
            os.write(fd, b"\r")
            details = receive(fd, "按回车返回".encode(), "预览详情")
            assert "nodequality.com" in details and "只读预览" in details
            screen(fd, 24, 80, "▸ 15 节点综合测试", b"\r")
            screen(fd, 24, 80, "编号 1", b"1")
            screen(fd, 24, 80, "编号 17", b"7")
            screen(fd, 24, 80, "编号无效", b"?")
            screen(fd, 24, 80, "编号无效", b"\r")
            for pos, digit in enumerate(b"123456789012315", 1):
                screen(fd, 24, 80, "编号" if pos <= 12 else "编号过长", bytes([digit]))
            screen(fd, 24, 80, "编号无效", b"\r")
            screen(fd, 24, 80, "编号无效", b"\r")
            os.write(fd, b"q")
        receive(fd, "再见。".encode(), "退出")
        _, status = os.waitpid(pid, 0)
        pid = 0
        assert status == 0, script
    finally:
        os.close(fd)
        if pid:
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            os.waitpid(pid, 0)


if __name__ == "__main__":
    if os.geteuid() == 0:
        raise SystemExit("请使用普通用户进行伪终端测试")
    os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    for entry in ("menu.sh", "linux-tools.sh"):
        for mode in ("color", "plain", "ascii"):
            exercise(entry, mode)
    print("PASS 伪终端 · 双入口三种模式、连续高亮、换组、刷新、缩放、说明与防误选")
