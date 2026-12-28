"""Python の版の確認 (_python_check.mk) が、決めた場合だけ make を止めることを確かめる。

一時ディレクトリに断片と app のテンプレートを複製し、版を偽る python3 と python を PATH の先頭に置く。
偽のコマンドは、受け取った確認のコードを、版だけを差し替えた実際の Python で実行する。
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]
WINDOWS = os.name == "nt"
LINUX_GUIDE = (
    "Oracle Linux 9 では、python3.12 か python3.14 を導入し、"
    "python3 と python で起動するようにしてください。"
)
WINDOWS_GUIDE = "Windows では、devbin-win の Python を導入してください。"
GUIDE = WINDOWS_GUIDE if WINDOWS else LINUX_GUIDE
# 目標とオプションの組。どの組でも、同じように確かめて止める。
INVOCATIONS = ((), ("clean",), ("test",), ("-n",), ("-n", "clean"), ("-n", "test"))
OLD_BOTH = [
    "ERROR: Python 3.12 以降が必要です (python3 は 3.9.23 です)。",
    "ERROR: Python 3.12 以降が必要です (python は 3.9.23 です)。",
    GUIDE,
]


class PythonCheckTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="makefw python check ")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.commands = self.root / "commands"
        self.commands.mkdir()
        self.log = self.root / "python.log"
        self.makefw = self.root / "framework" / "makefw"
        shutil.copytree(MAKEFW / "makefiles", self.makefw / "makefiles")
        (self.root / ".workspaceRoot").touch()
        self.make_command = shutil.which("make")
        self.assertIsNotNone(self.make_command, "必要なツールがありません: make")
        # 親の make の確認済みの印 (MAKEFW_PYTHON_CHECKED) などを引き継がない。
        self.env = {
            key: value for key, value in os.environ.items()
            if not key.startswith("MAKEFW_")
            and key not in ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "WORKSPACE_DIR")
        }
        self.env["PATH"] = str(self.commands) + os.pathsep + self.env["PATH"]
        self.env["MAKEFW_HOME"] = self.makefw.as_posix()

    def write(self, relative, content):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8", newline="\n")
        return path

    def fake_python(self, name, version):
        """版を version と偽るコマンドを作る。None の場合は、何も出力せずに失敗する。"""
        script = f"#!/bin/sh\necho {name} >> '{self.log.as_posix()}'\n"
        if version is None:
            script += "exit 127\n"
        else:
            script += (
                f"exec '{Path(sys.executable).as_posix()}' -ES -c "
                f"'import sys; sys.version_info = {version}; exec(sys.argv[1])' \"$3\"\n"
            )
        self.write(f"commands/{name}", script).chmod(0o755)

    def fake_pythons(self, python3, python):
        self.fake_python("python3", python3)
        self.fake_python("python", python)

    def checked_names(self):
        """確認のために起動された名前を、起動した順に返す。"""
        return self.log.read_text(encoding="utf-8").split() if self.log.exists() else []

    def write_plain_makefile(self, directory=".", child=None):
        """断片を読み込み、実行した場所を表示する makefile を作る。child があれば、その make を続けて呼び出す。"""
        fragment = (self.makefw / "makefiles/_python_check.mk").as_posix().replace(" ", "\\ ")
        recurse = f"\t@$(MAKE) --no-print-directory -C {child} $@\n" if child else ""
        self.write(
            f"{directory}/makefile",
            f"include {fragment}\n"
            ".DEFAULT_GOAL := default\n.PHONY: default clean test\n"
            f"default clean test:\n\t@echo ran {directory}\n{recurse}",
        )

    def make(self, *args, directory="."):
        return subprocess.run(
            [self.make_command, "--no-print-directory", *args],
            cwd=self.root / directory, env=self.env,
            capture_output=True, encoding="utf-8", timeout=120,
        )

    def assert_stopped(self, result, lines):
        detail = f"{result.stdout}\n{result.stderr}"
        self.assertEqual(result.returncode, 2, detail)
        # 決めた文言だけを表示し、レシピは 1 つも動かない。
        self.assertEqual(result.stdout.splitlines(), lines, detail)
        self.assertIn("Aborted.", result.stderr)

    def assert_continued(self, result, lines=("ran .",)):
        detail = f"{result.stdout}\n{result.stderr}"
        self.assertEqual(result.returncode, 0, detail)
        self.assertEqual(result.stdout.splitlines(), list(lines), detail)
        self.assertEqual(result.stderr, "")

    def test_required_version_continues_silently(self):
        self.write_plain_makefile()
        for version in ((3, 12, 0), (3, 14, 2), (4, 0, 0)):
            with self.subTest(version=version):
                self.fake_pythons(version, version)
                self.assert_continued(self.make())

    def test_old_version_stops_for_each_name(self):
        self.write_plain_makefile()
        new, old = (3, 12, 0), (3, 11, 15)
        python3 = "ERROR: Python 3.12 以降が必要です (python3 は 3.11.15 です)。"
        python = "ERROR: Python 3.12 以降が必要です (python は 3.11.15 です)。"
        for versions, lines in (
            ((old, new), [python3]),
            ((new, old), [python]),
            ((old, old), [python3, python]),
        ):
            with self.subTest(versions=versions):
                self.fake_pythons(*versions)
                self.assert_stopped(self.make(), [*lines, GUIDE])

    def test_command_that_does_not_start_python_stops(self):
        # Microsoft Store の案内用のコマンドと同じく、版を出力せずに失敗する。
        self.write_plain_makefile()
        self.fake_pythons((3, 12, 0), None)
        self.assert_stopped(
            self.make(), ["ERROR: Python 3.12 以降が必要です (python を起動できません)。", GUIDE],
        )

    @unittest.skipIf(WINDOWS, "[Linux] python の名前がない PATH で確認する")
    def test_missing_name_stops(self):
        self.write_plain_makefile()
        self.fake_python("python3", (3, 12, 0))
        self.env["PATH"] = str(self.commands)
        self.assert_stopped(
            self.make(), ["ERROR: Python 3.12 以降が必要です (python を起動できません)。", GUIDE],
        )

    def test_goals_and_dry_run_stop(self):
        self.write_plain_makefile()
        self.fake_pythons((3, 9, 23), (3, 9, 23))
        for args in INVOCATIONS:
            with self.subTest(args=args):
                self.assert_stopped(self.make(*args), OLD_BOTH)

    def test_templates_stop(self):
        directories = {
            "__app_template.mk": "app",
            "__each_app_template.mk": "app/sample",
            "__template.mk": "app/sample/prod/libsrc/sample",
        }
        self.fake_pythons((3, 9, 23), (3, 9, 23))
        for template, directory in directories.items():
            (self.root / directory).mkdir(parents=True, exist_ok=True)
            shutil.copyfile(MAKEFW / "makefiles" / template, self.root / directory / "makefile")
            for args in INVOCATIONS:
                with self.subTest(template=template, args=args):
                    self.assert_stopped(self.make(*args, directory=directory), OLD_BOTH)

    def test_nested_make_checks_once(self):
        self.write_plain_makefile(".", "first")
        self.write_plain_makefile("first", "second")
        self.write_plain_makefile("first/second")
        self.fake_pythons((3, 12, 0), (3, 12, 0))
        self.assert_continued(self.make(), ("ran .", "ran first", "ran first/second"))
        self.assertEqual(self.checked_names(), ["python3", "python"])

    def test_sync_evaluation_does_not_check(self):
        self.write_plain_makefile()
        self.fake_pythons((3, 9, 23), None)
        self.assert_continued(self.make("MAKEFW_SYNC_EVAL=1"))
        self.assertEqual(self.checked_names(), [])

    def test_windows_guide(self):
        self.write_plain_makefile()
        self.fake_pythons((3, 9, 23), (3, 12, 0))
        self.assert_stopped(
            self.make("OS=Windows_NT"),
            ["ERROR: Python 3.12 以降が必要です (python3 は 3.9.23 です)。", WINDOWS_GUIDE],
        )

    @unittest.skipIf(WINDOWS, "[Linux] Windows の make は、指定した SHELL を PATH で見つけたパスに置き換えることがある")
    def test_windows_without_bash_does_not_check(self):
        # Windows で bash が PATH にない場合、SHELL は "/" を含まない値のままになる。
        self.write_plain_makefile()
        self.fake_pythons((3, 9, 23), (3, 9, 23))
        self.assert_continued(self.make("OS=Windows_NT", "SHELL=sh"))
        self.assertEqual(self.checked_names(), [])


if __name__ == "__main__":
    unittest.main()
