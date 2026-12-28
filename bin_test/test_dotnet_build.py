#!/usr/bin/env python3
""".NET のテンプレートが毎回 dotnet build を起動し、警告の記録 (.warn) を正しく残すことを確認する。

dotnet は、コンパイルの要否を入力の内容で判断する偽のコマンド (このファイル) で代行する。
"""

import os
from pathlib import Path
import shlex
import sys
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# 埋め込み版 Python (._pth) はスクリプトのディレクトリを sys.path に入れないため、明示的に追加する。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from leaf_fixture import WINDOWS, Leaf, Workspace, log_tool

WARNING = "Program.cs(1,1): warning CS0219: the variable is assigned but its value is never used"


def dotnet(args):
    """MSBuild と同じく、構成ごとの obj/ の DLL が古いときだけコンパイルし、出力先へ複製する。"""
    log_tool("dotnet", args)
    config, output = args[args.index("-c") + 1], Path(args[args.index("-o") + 1])
    sources = "".join(path.read_text(encoding="utf-8") for path in sorted(Path(".").glob("*.cs")))
    if "ERROR" in sources:
        print("Program.cs(1,1): error CS1002: ; expected")
        return 3
    compiled = Path("obj", config, "probe.dll")
    content = config + "\n" + sources
    if not compiled.is_file() or compiled.read_text(encoding="utf-8") != content:
        compiled.parent.mkdir(parents=True, exist_ok=True)
        compiled.write_text(content, encoding="utf-8")
        if "WARNING" in sources:
            print(WARNING)
    copied = output / "probe.dll"
    if not copied.is_file() or copied.read_text(encoding="utf-8") != content:
        output.mkdir(parents=True, exist_ok=True)
        copied.write_text(content, encoding="utf-8")
    return 0


class DotnetBuildTest(unittest.TestCase):
    def setUp(self):
        self.workspace = Workspace("Windows" if WINDOWS else "Linux")
        self.addCleanup(self.workspace.close)
        # コマンドのパスは引用符で囲んで使われるため、空白を含むワークスペースに置く。
        command = self.workspace.write("fake tools/dotnet", "#!/bin/bash\nexec " + shlex.join(
            [Path(sys.executable).as_posix(), Path(__file__).resolve().as_posix(), "dotnet"]) + ' "$@"\n')
        command.chmod(0o755)
        self.workspace.arguments += [f"DOTNET={command.as_posix()}", "CONFIG=RelWithDebInfo"]

    def leaves(self):
        """EXE とライブラリのテンプレートを、順に確かめる。"""
        for kind, directory in (("src", "bin"), ("libsrc", "lib")):
            with self.subTest(kind=kind):
                leaf = Leaf(self.workspace, kind)
                leaf.write("probe.csproj", "<Project />\n")
                leaf.write("Program.cs", "// first\n")
                leaf.write("Extra.cs", "// extra\n")
                self.build(leaf)
                self.library = leaf.directory / directory / "probe.dll"
                yield leaf

    def build(self, leaf, *arguments, **options):
        """make は、dotnet build を必ず 1 回起動する。"""
        changed = leaf.changes(*arguments, **options)
        self.assertEqual([entry[:2] for entry in leaf.tools], [["dotnet", "build"]], leaf.output)
        self.assertNotIn("--no-restore", leaf.tools[0])
        return changed

    def record(self, leaf):
        """警告の記録の内容と更新時刻。なければ None。"""
        found = list(leaf.directory.rglob("*.warn"))
        self.assertLessEqual(len(found), 1)
        return (found[0].read_text(encoding="utf-8"), found[0].stat().st_mtime_ns) if found else None

    def test_every_build_starts_dotnet(self):
        for leaf in self.leaves():
            self.assertEqual(self.build(leaf), [])
            self.assertIn("RelWithDebInfo", self.library.read_text(encoding="utf-8"))
            # ソースの更新時刻からは分からない変化も反映する。
            self.build(leaf, "CONFIG=Debug")
            self.assertIn("Debug", self.library.read_text(encoding="utf-8"))
            self.build(leaf)
            self.assertIn("RelWithDebInfo", self.library.read_text(encoding="utf-8"))
            (leaf.directory / "Extra.cs").unlink()
            self.build(leaf)
            self.assertNotIn("extra", self.library.read_text(encoding="utf-8"))
            self.assertEqual(self.build(leaf), [])
            # make -n は起動しない。
            self.assertEqual(leaf.changes("-n"), [])
            self.assertEqual(leaf.tools, [])

    def test_warning_record(self):
        for leaf in self.leaves():
            self.assertIsNone(self.record(leaf))
            leaf.write("Program.cs", "// WARNING\n")
            self.build(leaf)
            self.assertIn(WARNING, leaf.output)
            record = self.record(leaf)
            self.assertEqual(record[0], WARNING + "\n")

            # コンパイルをしなかったビルドでは残す。
            self.assertEqual(self.build(leaf), [])
            self.assertEqual(self.record(leaf), record)

            # 警告を直すと消す。
            leaf.write("Program.cs", "// fixed\n")
            self.build(leaf)
            self.assertIsNone(self.record(leaf))
            self.assertEqual(self.build(leaf), [])

            # 元の構成に戻したビルドは、obj/ に残る DLL を複製するだけなので、直前の構成の記録を残す。
            leaf.write("Program.cs", "// WARNING\n")
            self.build(leaf)
            self.build(leaf, "CONFIG=Debug")
            record = self.record(leaf)
            self.build(leaf)
            self.assertEqual(self.record(leaf), record)

    def test_missing_compiled_library(self):
        """obj/ を消した後のビルドはコンパイルをするため、前回の記録を残さない。"""
        for leaf in self.leaves():
            leaf.write("Program.cs", "// WARNING\n")
            self.build(leaf)
            for path in (leaf.directory / "obj").rglob("*.dll"):
                path.unlink()
            leaf.write("Program.cs", "// fixed\n")
            self.build(leaf)
            self.assertIsNone(self.record(leaf))

    def test_failure(self):
        for leaf in self.leaves():
            leaf.write("Program.cs", "// WARNING\n")
            self.build(leaf)
            leaf.write("Program.cs", "// ERROR\n")
            self.build(leaf, ok=False)
            self.assertIn("error CS1002", leaf.output)
            self.assertRegex(leaf.output, r"\b3\b")
            self.assertIsNone(self.record(leaf))
            self.build(leaf, ok=False)
            leaf.write("Program.cs", "// WARNING\n")
            self.build(leaf)


if __name__ == "__main__":
    if sys.argv[1:2] == ["dotnet"]:
        sys.exit(dotnet(sys.argv[2:]))
    unittest.main()
