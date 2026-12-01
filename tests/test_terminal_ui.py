"""PTY regression checks. Build bin/nife, then run this file with Python 3."""

import fcntl
import os
from pathlib import Path
import pty
import re
import select
import signal
import struct
import sys
import tempfile
import termios
import time
import unittest


BINARY = Path(__file__).resolve().parents[1] / "bin" / "nife"
ANSI = re.compile(rb"\x1b\[[0-9;?]*[A-Za-z]")


class TerminalApp:
    def __init__(self, filename="notes.txt", width=100, viewer=False):
        self.temp = tempfile.TemporaryDirectory(prefix="nife-ui-")
        self.root = Path(self.temp.name)
        self.width, self.height = width, 24
        self.filename = filename
        (self.root / filename).write_text("file contents")
        launchers = self.root / ".launchers"
        launchers.mkdir()
        self.log = self.root / "opened"
        opener = launchers / ("open" if sys.platform == "darwin" else "xdg-open")
        opener.write_text(
            f"#!{sys.executable}\n"
            "import os, termios\n"
            "from pathlib import Path\n"
            f"Path({str(self.log)!r}).write_text(str(os.isatty(0) and os.isatty(1)))\n"
            + (
                "print('VIEWER_ACTIVE', flush=True)\n"
                "mode = termios.tcgetattr(0)\n"
                "mode[3] &= ~(termios.ICANON | termios.ECHO)\n"
                "termios.tcsetattr(0, termios.TCSANOW, mode)\n"
                "while os.read(0, 1) != b'z': pass\n"
                if viewer else ""
            )
        )
        opener.chmod(0o755)
        self.master, self.slave = pty.openpty()
        self.original_mode = termios.tcgetattr(self.slave)
        fcntl.ioctl(self.slave, termios.TIOCSWINSZ,
                    struct.pack("HHHH", self.height, self.width, 0, 0))
        self.pid = os.fork()
        if self.pid == 0:
            os.setsid()
            fcntl.ioctl(self.slave, termios.TIOCSCTTY, 0)
            for descriptor in (0, 1, 2):
                os.dup2(self.slave, descriptor)
            os.close(self.master)
            os.chdir(self.root)
            env = dict(os.environ, TERM="xterm-256color",
                       PATH=str(launchers) + os.pathsep + os.environ["PATH"])
            env.pop("COLUMNS", None)
            env.pop("LINES", None)
            os.execve(BINARY, [str(BINARY)], env)

    def read_until(self, predicate):
        output = b""
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline:
            if select.select([self.master], [], [], 0.05)[0]:
                output += os.read(self.master, 65536)
                if predicate(output):
                    return output
        raise AssertionError(f"Terminal timed out: {ANSI.sub(b'', output)[-300:]!r}")

    def frame(self):
        marker = f"\x1b[{self.height};1f".encode()
        return self.read_until(lambda data: marker in data and
                               b"\x1b[0m" in data.split(marker)[-1])

    def key(self, key):
        os.write(self.master, key.encode())

    def select_file(self):
        self.frame()
        self.key("G")
        self.frame()

    def prompt(self, key="l"):
        self.key(key)
        return self.read_until(lambda data: b"(y/n):" in data)

    def close(self):
        try:
            if self.pid:
                os.killpg(self.pid, signal.SIGKILL)
                os.waitpid(self.pid, 0)
        finally:
            os.close(self.master)
            os.close(self.slave)
            self.temp.cleanup()


class ConfirmationUiTests(unittest.TestCase):
    def app(self, **options):
        app = TerminalApp(**options)
        self.addCleanup(app.close)
        return app

    def test_confirmation_keeps_panels_and_cancellation_redraws(self):
        app = self.app()
        app.select_file()
        output = app.prompt()
        self.assertNotIn(b"\x1b[2J", output, "Confirmation erased both panels")
        self.assertIn(b"\x1b[24;1f", output)
        self.assertIn(b"Do you want to open this file: notes.txt?", output)
        app.key("n")
        self.assertIn(b"notes.txt", app.frame())
        self.assertFalse(app.log.exists())
        app.prompt("\r")
        app.key("\x1b")
        app.frame()
        self.assertFalse(app.log.exists())
        app.prompt("\x1b[C")
        app.key("n")
        app.frame()
        self.assertFalse(app.log.exists())

    def test_long_prompt_stays_on_one_row_and_keeps_choices(self):
        app = self.app(filename="a" * 140 + ".txt")
        app.select_file()
        output = app.prompt()
        prompt = ANSI.sub(b"", output)
        self.assertLess(len(prompt), app.width)
        self.assertTrue(prompt.endswith(b" (y/n): "))
        self.assertNotIn(b"\n", prompt)
        app.key("n")
        app.frame()

    def test_response_queued_with_open_key_is_not_discarded(self):
        app = self.app()
        app.select_file()
        app.key("ln")
        marker = f"\x1b[{app.height};1f".encode()
        app.read_until(lambda data: b"(y/n):" in data and
                       marker in data.split(b"(y/n):", 1)[1])
        self.assertFalse(app.log.exists())

    def test_confirmation_and_redraw_in_a_narrow_terminal(self):
        app = self.app(width=40)
        app.select_file()
        output = app.prompt()
        self.assertNotIn(b"\x1b[2J", output)
        self.assertLess(len(ANSI.sub(b"", output)), app.width)
        app.key("n")
        self.assertIn(b"notes.txt", app.frame())

    def test_delete_and_overwrite_use_the_same_inline_confirmation(self):
        app = self.app()
        app.select_file()
        output = app.prompt("d")
        self.assertNotIn(b"\x1b[2J", output)
        self.assertIn(b"Permanently delete", output)
        app.key("n")
        app.frame()
        self.assertTrue((app.root / app.filename).exists())
        (app.root / ".launchers" / app.filename).write_text("existing")
        for key in "cgl":
            app.key(key)
            app.frame()
        output = app.prompt("v")
        self.assertNotIn(b"\x1b[2J", output)
        self.assertIn(b"Replace", output)
        app.key("n")
        app.frame()
        self.assertEqual((app.root / ".launchers" / app.filename).read_text(), "existing")

    def test_external_viewer_owns_terminal_until_exit_and_modes_restore(self):
        app = self.app(viewer=True)
        app.select_file()
        app.prompt()
        app.key("y")
        output = app.read_until(lambda data: b"VIEWER_ACTIVE" in data)
        self.assertEqual(app.log.read_text(), "True")
        self.assertNotIn(b"\x1b[24;1f", output,
                         "NiFE redrew while the external viewer was active")
        app.width, app.height = 70, 18
        fcntl.ioctl(app.slave, termios.TIOCSWINSZ,
                    struct.pack("HHHH", app.height, app.width, 0, 0))
        app.key("z")
        self.assertIn(b"notes.txt", app.frame())
        app.key("q")
        app.read_until(lambda data: b"Exited NiFE" in data)
        _, status = os.waitpid(app.pid, 0)
        app.pid = None
        self.assertEqual(os.waitstatus_to_exitcode(status), 0)
        self.assertEqual(termios.tcgetattr(app.slave), app.original_mode)


if __name__ == "__main__":
    unittest.main()
