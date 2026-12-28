#!/usr/bin/env python3
"""Windows のリソース (.rc) を毎回変換し、内容が変わったときだけリンクし直すことを、実際のテンプレートで確認する。

Windows では実際の rc.exe とリンカー、Linux では偽のツール (leaf_fixture.py) を使う。
"""

import os
from pathlib import Path
import sys
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# 埋め込み版 Python (._pth) はスクリプトのディレクトリを sys.path に入れないため、明示的に追加する。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from leaf_fixture import WINDOWS, Leaf, Workspace

RESOURCE = """#include "values.h"
1 RCDATA { VALUE }
2 RCDATA "payload.bin"
#ifdef EXTRA_RESOURCE
3 RCDATA { 3 }
#endif
"""
MESSAGES = """MessageIdTypedef=DWORD
LanguageNames=(English=0x409:MSG00001)
MessageId=1
SymbolicName=MSG_HELLO
Language=English
Hello.
.
"""
SHARED = "LIB_TYPE := shared\nLDFLAGS += /NOENTRY\n"
# 成果物の種類ごとの、末端の置き場所、makepart.mk、成果物の拡張子
KINDS = {"exe": ("src", "", (".exe",)),
         "shared": ("libsrc", SHARED, (".dll",)),
         "static": ("libsrc", "LIB_TYPE := static\n", (".lib",)),
         "both": ("libsrc", SHARED.replace("shared", "both"), (".dll", "_static.lib"))}


class ResourceCompileTest(unittest.TestCase):
    def setUp(self):
        self.workspace = Workspace("Windows")
        self.addCleanup(self.workspace.close)

    def leaf(self, kind="shared"):
        directory, self.settings, self.suffixes = KINDS[kind]
        leaf = Leaf(self.workspace, directory, kind)
        leaf.write("makepart.mk", self.settings)
        leaf.write("main.c", "int main(void) { return 0; }\n" if kind == "exe" else "int entry(void);\nint entry(void) { return 1; }\n")
        leaf.write("app.rc", RESOURCE)
        leaf.write("values.h", "#define VALUE 1\n")
        leaf.write("payload.bin", "payload one\n")
        leaf.make()
        self.assertEqual(leaf.output.count("rc.exe app.rc\n"), 1, leaf.output)
        self.assertTrue(self.path(leaf, "app.res").is_file())
        self.assert_untouched(leaf)
        return leaf

    def path(self, leaf, name):
        found = list((leaf.directory / "obj").glob("*/" + name))
        self.assertLessEqual(len(found), 1)
        return found[0] if found else leaf.directory / "obj" / name

    def artifacts(self, leaf):
        """直前の make で作り直されたファイルのうち、リンクの成果物の拡張子。"""
        return {suffix for suffix in self.suffixes
                if any(name.endswith(suffix) and not name.startswith("obj/") for name in self.changed)}

    def assert_untouched(self, leaf, *arguments):
        """rc.exe は 1 回実行するが、.res もリンクの成果物も書き換えない。"""
        self.changed = leaf.changes(*arguments)
        self.assertEqual(self.changed, [])
        self.assertEqual(leaf.output.count("rc.exe app.rc\n"), 1, leaf.output)
        # 表示がなければ、整形のための PowerShell を起動しない。
        self.assertEqual([entry for entry in leaf.tools if entry[0] == "powershell" and "msvc_output_filter.ps1" in " ".join(entry)], [])

    def assert_relinked(self, leaf):
        """.res を置き換え、すべての成果物を作り直し、次の make では書き換えない。"""
        # make -n は、何も変えない。
        self.assertEqual(leaf.changes("-n"), [])
        before = self.path(leaf, "app.res").read_bytes()
        self.changed = leaf.changes()
        self.assertNotEqual(self.path(leaf, "app.res").read_bytes(), before)
        self.assertEqual(self.artifacts(leaf), set(self.suffixes))
        self.assert_untouched(leaf)

    def test_inputs_of_each_artifact(self):
        for kind in KINDS:
            with self.subTest(kind=kind):
                leaf = self.leaf(kind)
                leaf.write("values.h", "#define VALUE 2\n")
                self.assert_relinked(leaf)
                self.path(leaf, "app.res").unlink()
                leaf.make()
                self.assertTrue(self.path(leaf, "app.res").is_file())
                self.assert_untouched(leaf)

    def test_referenced_file_and_flags(self):
        leaf = self.leaf()
        leaf.write("payload.bin", "payload two\n")
        self.assert_relinked(leaf)
        self.assertIn(b"payload two", self.path(leaf, "app.res").read_bytes())
        leaf.write("makepart.mk", self.settings + "RCFLAGS = /dEXTRA_RESOURCE\n")
        self.assert_relinked(leaf)

    def test_timestamp_of_resource_script(self):
        leaf = self.leaf()
        for name in ("app.rc", "values.h"):
            with self.subTest(name=name):
                source = leaf.directory / name
                later = source.stat().st_mtime + 10
                os.utime(source, (later, later))
                self.assert_untouched(leaf)

    def test_failure_keeps_previous_resource(self):
        leaf = self.leaf()
        resource = self.path(leaf, "app.res")
        before = (resource.read_bytes(), resource.stat().st_mtime_ns)
        # 実際の rc.exe は、#error の文言を表示しない。読めないファイルの名前は表示する。
        leaf.write("values.h", '#include "RC_FAILURE.h"\n')
        changed = leaf.changes(ok=False)
        self.assertIn("RC_FAILURE", leaf.output)
        self.assertEqual(changed, [])
        self.assertEqual((resource.read_bytes(), resource.stat().st_mtime_ns), before)
        # 2 回目も失敗する。
        leaf.make(ok=False)
        leaf.write("values.h", "#define VALUE 1\n")
        self.assert_untouched(leaf)

    def test_message_resource(self):
        """.mc から生成した .rc も、同じ形で変換する。"""
        leaf = Leaf(self.workspace, "libsrc", "messages")
        self.settings, self.suffixes = SHARED, (".dll",)
        leaf.write("makepart.mk", SHARED)
        leaf.write("messages.mc", MESSAGES)
        leaf.make()
        self.assertEqual(leaf.changes(), [])
        self.assertIn("rc.exe gen/messages.rc\n", leaf.output)
        self.assertNotIn("mc.exe -", leaf.output)
        # 生成した .bin の内容の変化は、.rc の更新時刻に出ない。
        binary = leaf.directory / "gen/MSG00001.bin"
        stamp = binary.stat()
        content = binary.read_bytes()
        binary.write_bytes(content.replace(b"H\0e\0", b"J\0e\0").replace(b"Hello", b"Jello"))
        self.assertNotEqual(binary.read_bytes(), content)
        os.utime(binary, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))
        self.changed = leaf.changes()
        self.assertEqual(self.artifacts(leaf), {".dll"})
        self.assertEqual(leaf.changes(), [])

    @unittest.skipIf(WINDOWS, "[Linux] 成功したときの表示を、偽の rc.exe で作るため")
    def test_message_of_successful_conversion_is_shown(self):
        leaf = self.leaf()
        leaf.write("app.rc", RESOURCE + "// RC_NOTICE\n")
        for _ in range(2):
            leaf.make()
            self.assertIn("app.rc : warning RC4005 : RC_NOTICE", leaf.output)
            self.assertEqual([path.name for path in Path(leaf.directory, "obj").rglob("*.rc.log")], [])


if __name__ == "__main__":
    unittest.main()
