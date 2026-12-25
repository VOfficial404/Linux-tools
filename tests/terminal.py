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


def screen(fd, rows, cols, expected, key=b""):
    if key:
        os.write(fd, key)
    data = receive(fd, b"\033[J", expected)
    lines = CSI.sub("", data.rsplit("\033[H", 1)[-1]).splitlines()
    assert len(lines) <= rows and any(expected in s for s in lines), expected
    for line in lines:
        width = sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in line)
        assert width < cols, f"{expected} 窗口 {cols} 列，实际 {width} 列"
    return lines


def exercise(script, plain):
    pid, fd = pty.fork()
    if not pid:
        window(1, 24, 80)
        os.environ.update(TERM="xterm-256color", LT_PLAIN=str(int(plain)), LT_ASCII="0")
        os.environ.pop("NO_COLOR", None)
        os.execlp("bash", "bash", script, "--preview")
    try:
        if plain:
            prompt = "q 退出: ".encode()
            out = receive(fd, prompt, "普通模式")
            assert "只读预览" in out and "\033" not in out
            os.write(fd, b"?15\n")
            assert "nodequality.com" in receive(fd, prompt, "查看说明")
            os.write(fd, b"17\n")
            assert "编号无效" in receive(fd, prompt, "旧编号")
            os.write(fd, b"q\n")
        else:
            lines = screen(fd, 24, 80, "▸  1 系统清理")
            assert len(lines) == 24 and "只读预览" in lines[0]
            screen(fd, 24, 80, "▸  9 sing-box", b"\t")
            screen(fd, 24, 80, "▸  9 sing-box", b"r")
            screen(fd, 24, 80, "▸ 14 TcpQuality", b"\t")
            window(fd, 9, 36)
            screen(fd, 9, 36, "会上传结果", b"\033[B")
            window(fd, 24, 80)
            os.write(fd, b"\r")
            details = receive(fd, "按回车返回".encode(), "预览详情")
            assert "nodequality.com" in details and "只读预览" in details
            os.write(fd, b"\r")
            screen(fd, 24, 80, "▸ 15 NodeQuality")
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
        for use_plain in (False, True):
            exercise(entry, use_plain)
    print("PASS 伪终端 · 两个入口的彩色与普通模式、换组、刷新、缩放、预览与退出")
