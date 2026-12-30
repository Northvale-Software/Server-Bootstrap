"""在隔离的伪终端中测试菜单，只记录安装和重启请求。"""

import os
from pathlib import Path
import pty
import select
import shutil
import subprocess
import tempfile
import time
import tty
import unittest


ENTRY = Path(__file__).resolve().parents[1] / "install.sh"
UP, DOWN, RIGHT, LEFT = ("\x1b[" + key for key in "ABCD")


class MenuTest(unittest.TestCase):
    def play(self, keys):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        shutil.copyfile(ENTRY, root / "install.sh")
        # PATH 只包含两个必要的命令和测试替身，不继承宿主的 sudo 或包管理器。
        (root / "bash").symlink_to("/bin/bash")
        (root / "dirname").symlink_to("/usr/bin/dirname")
        for name in ("sudo", "apt-get", "systemctl", "reboot"):
            command = root / name
            command.write_text(
                '#!/bin/bash\n[[ ${0##*/} == sudo ]] || set -- "${0##*/}" "$@"\n'
                'echo "$*" >> "$HOME/calls"\n'
            )
            command.chmod(0o700)
        (root / "lib").mkdir()
        (root / "lib/codex.sh").write_text('echo codex "$@" >> "$HOME/calls"\n')
        (root / "calls").touch()

        master, slave = pty.openpty()
        self.addCleanup(os.close, master)
        self.addCleanup(os.close, slave)
        tty.setraw(slave)
        output = bytearray()
        with subprocess.Popen(
            ["/bin/bash", "install.sh"], cwd=root, stdin=slave, stdout=slave, stderr=slave,
            env={"HOME": str(root), "PATH": str(root), "LANG": "C.UTF-8"},
        ) as process:
            os.write(master, keys.encode())
            deadline = time.monotonic() + 4
            while time.monotonic() < deadline:
                if select.select([master], [], [], 0.03)[0]:
                    output.extend(os.read(master, 8192))
                elif process.poll() is not None:
                    break
            else:
                process.kill()
                self.fail("菜单没有退出\n" + output.decode())
        screen = output.decode()
        self.assertEqual(process.returncode, 0, screen)
        self.assertIn("\x1b[?25h\x1b[?1049l", screen)
        self.assertNotRegex(screen, r"(?i)\b(curl|git|htop)\b")
        return screen, (root / "calls").read_text().splitlines()

    def test_main_menu_and_arrows(self):
        screen, calls = self.play(RIGHT + DOWN + " " + LEFT + UP + "q")
        first = screen.split("Q 退出", 1)[0]
        for n, label in enumerate(("软件包安装", "安全加固", "更新系统", "重启系统"), 1):
            self.assertRegex(first, rf"{n}\. .*{label}")
        self.assertIn("2. [x] 安装 Docker", screen)
        self.assertIn("已选 1/3", screen)
        self.assertIn("> 4. [ ] 重启系统", screen)
        self.assertEqual(calls, [])

    def test_select_all_skips_hardening_and_reboot(self):
        # 全选后按两次 3 取消再选中系统更新，光标停在可确认的位置。
        screen, calls = self.play("A33\nq")
        self.assertIn("共选 3 项", screen)
        summary = screen.split("确认操作")[-1]
        self.assertIn("共 4 项", summary)
        self.assertIn("+ 更新系统", summary)
        self.assertNotRegex(summary, r"设置 IP|设置 SSH|\+ 重启系统")
        self.assertEqual(calls, [])

    def test_baidu_installs_codex_once(self):
        for keys in ("13", "113"):
            with self.subTest(keys=keys):
                _, calls = self.play(keys + "\ny")
                self.assertEqual(len(calls), 3)
                self.assertEqual(calls[0], "apt-get -o APT::Update::Error-Mode=any update")
                self.assertRegex(calls[1], r"^apt-get install -y --no-remove -- curl git htop( ca-certificates)?$")
                self.assertEqual(calls[2], "codex --baidu-drive")

    def test_cancel_hardening_before_any_changes(self):
        for reply, prompt in (("no\n", "输入 SSH"), ("SSH\nno\n", "输入 ALLOWLIST")):
            with self.subTest(prompt=prompt):
                screen, calls = self.play("212\ny" + reply)
                self.assertIn(prompt, screen)
                self.assertIn("已取消，未执行任何任务", screen)
                self.assertEqual(calls, [])

    def test_reboot_only_skips_apt(self):
        _, calls = self.play("4\ny\n")
        self.assertEqual(calls, [])
        _, calls = self.play("4\nyREBOOT\n")
        self.assertIn(calls, (["reboot"], ["systemctl reboot"]))
