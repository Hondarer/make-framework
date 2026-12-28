#!/usr/bin/env python3
"""flex、bison、mc.exe の指定を変えたとき、該当する出力だけを生成し直すことを、実際のテンプレートで確認する。

flex と bison は、起動を記録する偽のコマンド (このファイル) で代行し、コンパイルまで行う。
mc.exe は、Windows では実際のツール、Linux では偽のツール (leaf_fixture.py) を使う。
"""

import os
from pathlib import Path
import shlex
import shutil
import sys
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# 埋め込み版 Python (._pth) はスクリプトのディレクトリを sys.path に入れないため、明示的に追加する。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from leaf_fixture import PLATFORMS, WINDOWS, Leaf, Workspace, log_tool

FUNCTION = "int {0}(void);\nint {0}(void) {{ return 1; }}\n"
MESSAGES = """MessageIdTypedef=DWORD
LanguageNames=(English=0x409:MSG00001)
MessageId=1
SymbolicName=MSG_HELLO
Language=English
Hello.
.
"""


def generate(tool, args):
    """flex と bison の代わりに、入力の内容を含む C ソースを書く。"""
    log_tool(tool, args)
    output, source = Path(args[args.index("-o") + 1]), Path(args[-1])
    text = source.read_text(encoding="utf-8")
    output.write_text(text, encoding="utf-8")
    if "FAILURE" in text:
        print(f"{source}: FAILURE", file=sys.stderr)
        return 1
    if tool == "bison":
        output.with_suffix(".h").write_text("#define TOKEN 1\n", encoding="utf-8")
    return 0


def generator(tool, script=__file__):
    return " ".join(shlex.quote(Path(part).as_posix()) for part in (sys.executable, script)) + " " + tool


class GeneratedConditionsTest(unittest.TestCase):
    def for_each_platform(self, check):
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                workspace = Workspace(platform)
                try:
                    check(workspace)
                finally:
                    workspace.close()

    def parser_leaf(self, workspace, kind="libsrc"):
        """.y を 2 つ、.l を 1 つ持つ末端を作り、ビルドする。"""
        leaf = Leaf(workspace, kind)
        leaf.write("first.y", FUNCTION.format("first"))
        leaf.write("second.y", FUNCTION.format("second"))
        leaf.write("lexer.l", FUNCTION.format("lexer"))
        # テンプレートは、.c があるディレクトリを自動で選ぶ。
        leaf.write("main.c", FUNCTION.format("main" if kind == "src" else "entry"))
        self.settings(leaf)
        leaf.make()
        self.assertEqual(self.generated(leaf), ["first.y", "lexer.l", "second.y"])
        self.settled(leaf)
        return leaf

    def settings(self, leaf, flex=None, bison=None, flexflags="-i", bisonflags="-t", extra=""):
        leaf.write("makepart.mk", f"FLEX := {flex or generator('flex')}\nBISON := {bison or generator('bison')}\n"
                                  f"FLEXFLAGS = {flexflags}\nBISONFLAGS = {bisonflags}\n{extra}")

    def generated(self, leaf):
        """直前の make で生成した入力の名前。"""
        return sorted(entry[-1] for entry in leaf.tools if entry[0] in ("flex", "bison"))

    def settled(self, leaf, calls=((), ("-n",))):
        """変化がなければ、何も実行せず、何も書き換えない。"""
        for arguments in calls:
            with self.subTest(arguments=arguments):
                self.assertEqual(leaf.changes(*arguments, jobs=()), [])
                self.assertEqual(self.generated(leaf), [])
                self.assertNotIn("test -f", leaf.output)

    def assert_regenerated(self, leaf, *names):
        """該当する出力だけを生成し直し、コンパイルし直し、次の make では何もしない。"""
        # make -n は、生成のコマンドを表示し、何も変えない。
        self.assertEqual(leaf.changes("-n"), [])
        for name in names:
            self.assertRegex(leaf.output, r"-o gen/\S+ " + name)
        changed = leaf.changes()
        self.assertEqual(self.generated(leaf), sorted(names))
        suffix = {".y": ".tab", ".l": ".lex"}
        extension = ".o" if leaf.workspace.platform == "Linux" else ".obj"
        compiled = {Path(name).name for name in changed if name.endswith(extension)}
        expected = {Path(name).stem + suffix[Path(name).suffix] + extension for name in names}
        self.assertLessEqual(expected, compiled)
        if names == ("lexer.l",):
            # Linux では、すべての生成したソースがすべての .tab.h に依存する。.y を生成し直すと、ほかもコンパイルする。
            self.assertEqual(compiled, expected)
        self.settled(leaf)

    def test_flags_and_commands(self):
        def check(workspace):
            leaf = self.parser_leaf(workspace)
            self.settled(leaf, (("-j4",), ("-Oline",), ("-kn",), ("-I", "include")))
            self.settings(leaf, flexflags="-i --yylineno")
            self.assert_regenerated(leaf, "lexer.l")
            self.settings(leaf, flexflags="-i --yylineno", bisonflags="-t -v")
            self.assert_regenerated(leaf, "first.y", "second.y")
            # 同じ内容の別のコマンドに変える。
            command = generator("flex", shutil.copy2(__file__, workspace.root / "other_generator.py"))
            shutil.copy2(Path(__file__).with_name("leaf_fixture.py"), workspace.root)
            self.settings(leaf, flex=command, flexflags="-i --yylineno", bisonflags="-t -v")
            self.assert_regenerated(leaf, "lexer.l")

        self.for_each_platform(check)

    def test_flags_of_one_output(self):
        def check(workspace):
            leaf = self.parser_leaf(workspace, "src")
            self.settings(leaf, extra="gen/first.tab.c: BISONFLAGS += -v\n")
            self.assert_regenerated(leaf, "first.y")
            self.settings(leaf)
            self.assert_regenerated(leaf, "first.y")

        self.for_each_platform(check)

    def test_special_characters_in_flags(self):
        def check(workspace):
            leaf = self.parser_leaf(workspace)
            for flags in ("'-Dname=a  b'", "'-Dname=a b'", "'-Dname=$$x,|%\\#'"):
                with self.subTest(flags=flags):
                    self.settings(leaf, flexflags=flags)
                    leaf.make()
                    self.assertEqual(self.generated(leaf), ["lexer.l"])
                    self.settled(leaf)

        self.for_each_platform(check)

    def test_missing_outputs_and_records(self):
        def check(workspace):
            leaf = self.parser_leaf(workspace)
            for missing, source in (("first.tab.c", "first.y"), ("first.tab.h", "first.y"), ("lexer.lex.c", "lexer.l"),
                                    ("second.tab.c.condition.mk", "second.y"), ("lexer.lex.c.condition.mk", "lexer.l")):
                with self.subTest(missing=missing):
                    (leaf.directory / "gen" / missing).unlink()
                    leaf.make()
                    self.assertEqual(self.generated(leaf), [source])
                    self.settled(leaf)

        self.for_each_platform(check)

    def test_failed_generation_is_retried(self):
        def check(workspace):
            leaf = self.parser_leaf(workspace)
            for name in ("first.y", "lexer.l"):
                with self.subTest(name=name):
                    source = leaf.directory / name
                    stamp = source.stat()
                    original = source.read_text(encoding="utf-8")
                    leaf.write(name, "FAILURE\n")
                    leaf.make(ok=False)
                    self.assertIn(name, self.generated(leaf))
                    # 失敗した出力より古い時刻で、入力を元に戻す。
                    leaf.write(name, original)
                    os.utime(source, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
                    leaf.make()
                    self.assertEqual(self.generated(leaf), [name])
                    output = "first.tab.c" if name == "first.y" else "lexer.lex.c"
                    self.assertEqual((leaf.directory / "gen" / output).read_text(encoding="utf-8"), original)
                    self.settled(leaf)

        self.for_each_platform(check)

    def test_generation_goal_and_record_location(self):
        def check(workspace):
            leaf = Leaf(workspace, "libsrc")
            leaf.write("first.y", FUNCTION.format("first"))
            leaf.write("entry.c", FUNCTION.format("entry"))
            self.settings(leaf)
            self.assertEqual(leaf.changes("-n"), [])
            leaf.make("_gen")
            self.assertEqual(self.generated(leaf), ["first.y"])
            self.assertEqual(sorted(path.name for path in (leaf.directory / "gen").iterdir()),
                             ["first.tab.c", "first.tab.c.condition.mk", "first.tab.h"])
            leaf.make("_gen")
            self.assertEqual(self.generated(leaf), [])
            # 記録はビルドの入力ではないため、MAKEFILE_LIST に残さない。
            leaf.write("makelocal.mk", ".PHONY: inspect\ninspect:\n\t@printf '%s\\n' '$(MAKEFILE_LIST)'\n")
            self.assertNotIn("condition.mk", leaf.make("inspect"))
            leaf.make("clean")
            self.assertFalse((leaf.directory / "gen").exists())

        self.for_each_platform(check)


class MessageCompilerConditionsTest(unittest.TestCase):
    """Windows の分岐だけにある mc.exe の規則。"""

    def setUp(self):
        self.workspace = Workspace("Windows")
        self.addCleanup(self.workspace.close)
        self.leaf = Leaf(self.workspace, "libsrc")
        self.leaf.write("messages.mc", MESSAGES)
        self.leaf.write("makepart.mk", "LIB_TYPE := shared\nLDFLAGS += /NOENTRY\n")

    def assert_generated(self, expected, **options):
        self.leaf.make(**options)
        self.assertEqual("mc.exe " in self.leaf.output, expected, self.leaf.output)

    def assert_settled(self, **options):
        self.assertEqual(self.leaf.changes(**options), [])
        self.assertNotIn("mc.exe ", self.leaf.output)

    def test_flags_and_missing_outputs(self):
        self.assert_generated(True)
        self.assert_settled()
        self.leaf.write("makepart.mk", "LIB_TYPE := shared\nLDFLAGS += /NOENTRY\nMCFLAGS = -U -c -cp utf-8\n")
        self.assertEqual(self.leaf.changes("-n"), [])
        self.assertIn("mc.exe -U -c -cp utf-8 messages.mc", self.leaf.output)
        self.assert_generated(True)
        self.assert_settled()
        for name in ("messages.rc", "messages.h", "messages.rc.condition.mk"):
            with self.subTest(missing=name):
                (self.leaf.directory / "gen" / name).unlink()
                self.assert_generated(True)
                self.assertTrue((self.leaf.directory / "gen" / name).is_file())
                self.assert_settled()

    @unittest.skipIf(WINDOWS, "[Linux] 失敗と、途中まで書かれた出力を、偽の mc.exe で作るため")
    def test_failed_generation_is_retried(self):
        self.assert_generated(True)
        source = self.leaf.directory / "messages.mc"
        stamp = source.stat()
        self.leaf.write("messages.mc", MESSAGES + "MC_FAILURE\n")
        self.leaf.make(ok=False)
        self.leaf.write("messages.mc", MESSAGES)
        os.utime(source, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
        self.assert_generated(True)
        self.assertNotIn("MC_FAILURE", (self.leaf.directory / "gen/messages.h").read_text(encoding="utf-8"))
        self.assert_settled()

    def test_path_of_message_compiler(self):
        """条件に使う mc.exe のパスが、PATH から実際に起動するものと一致する。"""
        self.leaf.write("makelocal.mk", ".PHONY: inspect\ninspect:\n\t@printf '%s\\n' '$(MAKEFW_MC_PATH)'\n")
        found = self.leaf.make("inspect").splitlines()[-1]
        self.assertTrue(os.path.samefile(found, shutil.which("mc.exe", path=self.workspace.env.get("PATH"))), found)

    @unittest.skipIf(WINDOWS, "[Linux] 別の版の Windows SDK を、偽の mc.exe の配置で作るため")
    def test_sdk_version_change(self):
        """Windows SDK の版ごとのディレクトリ (空白と括弧を含む) が変わると、生成し直す。"""
        self.assert_generated(True)
        for version in ("10.0.22621.0", "10.0.26100.0"):
            with self.subTest(version=version):
                directory = self.workspace.root / f"Program Files (x86)/Windows Kits/10/bin/{version}/x64"
                self.workspace.fake_tool(directory, "mc.exe")
                env = {"PATH": directory.as_posix() + os.pathsep + self.workspace.env["PATH"]}
                self.assert_generated(True, env=env)
                record = (self.leaf.directory / "gen/messages.rc.condition.mk").read_text(encoding="utf-8")
                self.assertIn(f"Program%20Files%20(x86)/Windows%20Kits/10/bin/{version}/x64/mc.exe", record)
                self.assert_settled(env=env)


if __name__ == "__main__":
    if sys.argv[1:2] in (["flex"], ["bison"]):
        sys.exit(generate(sys.argv[1], sys.argv[2:]))
    unittest.main()
