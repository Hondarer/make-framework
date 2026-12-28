#!/usr/bin/env python3
"""リンカーが読むファイルの変化でリンクし直すことを、実際のテンプレートで確認する。

対象は、バージョン スクリプト (LINK_VERSION_SCRIPT)、.def (LINK_DEF_FILE)、マニフェスト (WIN32_MANIFEST)。
ワークスペースのパスには空白を含める。Windows の分岐は、Linux では偽のリンカー (leaf_fixture.py) で確かめる。
"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# 埋め込み版 Python (._pth) はスクリプトのディレクトリを sys.path に入れないため、明示的に追加する。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from leaf_fixture import PLATFORMS, WINDOWS, Leaf, Workspace

SOURCE = """#ifdef __GNUC__
#define PUBLIC __attribute__((visibility("default")))
#else
#define PUBLIC
#endif
PUBLIC int first(void);
PUBLIC int second(void);
PUBLIC int first(void) { return 1; }
PUBLIC int second(void) { return 2; }
"""
# 分岐ごとの、変数名、対象外の OS の変数名、ファイル名
VARIABLES = {"Linux": ("LINK_VERSION_SCRIPT", "LINK_DEF_FILE", "exports.map"),
             "Windows": ("LINK_DEF_FILE", "LINK_VERSION_SCRIPT", "exports.def")}
# 共有ライブラリが関数を公開しているかどうかを、終了コードで返す。
PROBE = "import ctypes, sys; sys.exit(0 if hasattr(ctypes.CDLL(sys.argv[1]), sys.argv[2]) else 3)"
MANIFEST = """<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <!-- {} -->
</assembly>
"""


def export_list(platform, *names):
    if platform == "Linux":
        return "{ global: " + " ".join(name + ";" for name in names) + " local: *; };\n"
    return "EXPORTS\n" + "".join(f"    {name}\n" for name in names)


class LinkerInputTest(unittest.TestCase):
    def workspace(self, platform):
        workspace = Workspace(platform)
        self.addCleanup(workspace.close)
        return workspace

    def artifact(self, leaf):
        """共有ライブラリか EXE。ほかの種類の成果物と副産物は含めない。"""
        directory = leaf.directory / ("bin" if "/src/" in leaf.relative else "lib")
        suffixes = (".so",) if leaf.workspace.platform == "Linux" else (".dll", ".exe")
        found = [path for path in directory.iterdir() if path.suffix in suffixes or path.name == "exe"]
        self.assertEqual(len(found), 1, found)
        return found[0]

    def linker_record(self, leaf):
        """偽のリンカーが成果物に書いた、引数と、リンカーが読んだファイルの内容。"""
        return json.loads(self.artifact(leaf).read_text(encoding="utf-8"))

    def exported(self, leaf, name):
        if leaf.workspace.fake:
            return any(name in content.split() for content in self.linker_record(leaf)["inputs"].values())
        library = self.artifact(leaf).as_posix()
        code = subprocess.run([sys.executable, "-c", PROBE, library, name], timeout=60).returncode
        self.assertIn(code, (0, 3))
        return code == 0

    def assert_relinked(self, leaf):
        """共有ライブラリか EXE だけを作り直す。コンパイルはせず、次の make では何も書き換えない。"""
        self.assertEqual(leaf.changes("-n"), [])
        changed = leaf.changes()
        self.assertIn(self.artifact(leaf).relative_to(leaf.directory).as_posix(), changed)
        self.assertEqual([name for name in changed if name.endswith((".o", ".obj", ".a", "_static.lib"))], [])
        self.assertEqual(leaf.changes(), [])

    def assert_missing_file(self, leaf, name):
        leaf.make(ok=False, env={"LC_ALL": "C"})
        self.assertRegex(leaf.output, rf"No rule to make target ['`]{name}', needed by ")

    def library(self, platform, lib_type="shared", settings=None):
        variable, _, name = VARIABLES[platform]
        leaf = Leaf(self.workspace(platform), "libsrc")
        leaf.write("sample.c", SOURCE)
        leaf.write(name, export_list(platform, "first", "second"))
        leaf.write("makepart.mk", f"LIB_TYPE := {lib_type}\n" + (settings or f"{variable} = {name}\n"))
        leaf.make()
        self.assertEqual(leaf.changes(), [])
        return leaf

    def test_export_list_content(self):
        for platform in PLATFORMS:
            name = VARIABLES[platform][2]
            for lib_type in ("shared", "both"):
                with self.subTest(platform=platform, lib_type=lib_type):
                    leaf = self.library(platform, lib_type)
                    self.assertTrue(self.exported(leaf, "first"))
                    self.assertTrue(self.exported(leaf, "second"))
                    leaf.write(name, export_list(platform, "first"))
                    self.assert_relinked(leaf)
                    self.assertTrue(self.exported(leaf, "first"))
                    self.assertFalse(self.exported(leaf, "second"))

    def test_export_list_setting(self):
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                variable, _, name = VARIABLES[platform]
                # 最初は指定せず、後から指定を加える。
                leaf = self.library(platform, settings="LDFLAGS +=\n")
                leaf.write("makepart.mk", f"LIB_TYPE := shared\n{variable} = {name}\n")
                self.assert_relinked(leaf)
                # 同じ内容の別のファイルに変える。
                other = leaf.write("other-" + name, export_list(platform, "first", "second"))
                old = self.artifact(leaf).stat().st_mtime - 100
                os.utime(other, (old, old))
                leaf.write("makepart.mk", f"LIB_TYPE := shared\n{variable} = other-{name}\n")
                self.assert_relinked(leaf)
                if leaf.workspace.fake:
                    self.assertIn(f"/DEF:other-{name}", self.linker_record(leaf)["args"])

    def test_missing_and_generated_export_list(self):
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                variable, _, _ = VARIABLES[platform]
                leaf = self.library(platform)
                settings = f"LIB_TYPE := shared\n{variable} = generated.txt\n"
                leaf.write("makepart.mk", settings)
                self.assert_missing_file(leaf, "generated.txt")
                # makepart.mk の規則で、リンクの前に生成する。
                leaf.write("names.txt", export_list(platform, "second"))
                leaf.write("makepart.mk", settings + "generated.txt: names.txt\n\tcp names.txt $@\n")
                leaf.make()
                self.assertFalse(self.exported(leaf, "first"))
                self.assertEqual(leaf.changes(), [])
                leaf.write("names.txt", export_list(platform, "first"))
                leaf.make()
                self.assertTrue(self.exported(leaf, "first"))

    def test_ignored_for_other_artifacts_and_platforms(self):
        """対象外の成果物と OS では、ないファイルを指定しても無視する。"""
        for platform in PLATFORMS:
            variable, other, _ = VARIABLES[platform]
            workspace = self.workspace(platform)
            both = f"{variable} = missing\n{other} = missing\n"
            for name, kind, settings in (
                    ("exe", "src", both),
                    ("static", "libsrc", f"LIB_TYPE := static\n{both}WIN32_MANIFEST = missing\n"),
                    ("shared", "libsrc", f"LIB_TYPE := shared\n{other} = missing\nWIN32_MANIFEST = missing\n")):
                with self.subTest(platform=platform, name=name):
                    leaf = Leaf(workspace, kind, name)
                    leaf.write("sample.c", SOURCE + ("int main(void) { return first(); }\n" if kind == "src" else ""))
                    leaf.write("makepart.mk", settings)
                    leaf.make()
                    self.assertNotIn("missing", leaf.output)
                    self.assertEqual(leaf.changes(), [])

    def test_setting_inherited_by_compile_only_directory(self):
        """上位の makepart.mk に書いた指定は、コンパイルだけを行う下位のディレクトリでは使わない。"""
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                variable, _, name = VARIABLES[platform]
                leaf = Leaf(self.workspace(platform), "libsrc")
                leaf.write("makelocal.mk", "MAKEFW_BUILD := 1\n")
                leaf.write("makepart.mk", f"LIB_TYPE := shared\n{variable} = {name}\n")
                leaf.write("makechild.mk", "NO_LINK = 1\n")
                leaf.write("part/makefile", leaf.workspace.template)
                leaf.write("part/sample.c", SOURCE)
                leaf.write(name, export_list(platform, "first", "second"))
                leaf.make()
                self.assertTrue(self.exported(leaf, "second"))
                self.assertEqual(leaf.changes(), [])
                leaf.write(name, export_list(platform, "first"))
                self.assert_relinked(leaf)
                self.assertFalse(self.exported(leaf, "second"))

    def test_make_from_leaf_and_parent_directory(self):
        """末端の make と、上位のディレクトリからの make を交互に行っても、リンクし直さない。"""
        for platform in PLATFORMS:
            for name, kind in (("exe", "src"), ("both", "libsrc")):
                with self.subTest(platform=platform, name=name):
                    leaf = Leaf(self.workspace(platform), kind, name)
                    leaf.write("sample.c", SOURCE + ("int main(void) { return first(); }\n" if kind == "src" else ""))
                    leaf.write("makepart.mk", "LIB_TYPE := both\n")
                    leaf.write("../makefile", leaf.workspace.template)
                    leaf.make()
                    self.assertEqual(leaf.changes("-C", ".."), [])
                    self.assertEqual(leaf.changes(), [])
                    # 上位のディレクトリからの make で作った成果物も、末端の make でリンクし直さない。
                    artifact = self.artifact(leaf)
                    artifact.unlink()
                    leaf.make("-C", "..")
                    self.assertTrue(artifact.is_file())
                    self.assertEqual(leaf.changes(), [])

    @unittest.skipUnless(WINDOWS, "[Windows] 実際の link.exe のパスを使うため")
    def test_linker_path_without_short_name(self):
        """8.3 形式の短縮名を取得できず、リンカーのパスが空白を含む場合も、リンクできる。"""
        compiler = shutil.which("cl")
        self.assertIn(" ", compiler)
        argument = "MAKEFW_LINK_PATH_SHORT=" + str(Path(compiler).with_name("link.exe"))
        leaf = Leaf(self.workspace("Windows"), "src", "exe")
        leaf.write("main.c", "int main(void) { return 0; }\n")
        leaf.write("../makefile", leaf.workspace.template)
        leaf.make(argument)
        subprocess.run([self.artifact(leaf)], check=True, timeout=60)
        self.assertEqual(leaf.changes("-C", "..", argument), [])
        self.assertEqual(leaf.changes(argument), [])
    def executable(self, setting):
        leaf = Leaf(self.workspace("Windows"), "src")
        leaf.write("main.c", "int main(void) { return 0; }\n")
        leaf.write("app.manifest", MANIFEST.format("manifest one"))
        leaf.write("makepart.mk", f"WIN32_MANIFEST = {setting}\n")
        leaf.make()
        self.assertEqual(leaf.changes(), [])
        return leaf

    def test_manifest_content_and_setting(self):
        leaf = self.executable("app.manifest")
        leaf.write("app.manifest", MANIFEST.format("manifest two"))
        self.assert_relinked(leaf)
        if leaf.workspace.fake:
            self.assertIn("manifest two", "".join(self.linker_record(leaf)["inputs"].values()))
        leaf.write("makepart.mk", "WIN32_MANIFEST = missing.manifest\n")
        self.assert_missing_file(leaf, "missing.manifest")
        leaf.write("makepart.mk", "WIN32_MANIFEST = standard\n")
        self.assert_relinked(leaf)

    def test_standard_manifest_in_directory_with_spaces(self):
        """付属の standard.manifest のパスは、ワークスペースのパスの空白を含む。"""
        leaf = self.executable("standard")
        standard = leaf.workspace.home / "makefiles/standard.manifest"
        self.assertIn(" ", standard.as_posix())
        standard.write_text(standard.read_text(encoding="utf-8").replace("</assembly>", "<!-- changed --></assembly>"),
                            encoding="utf-8", newline="\n")
        self.assert_relinked(leaf)


if __name__ == "__main__":
    unittest.main()
