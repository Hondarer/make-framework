#!/usr/bin/env python3
"""_makefw_link_flags の署名に、EXE だけマニフェスト フラグが含まれることを確かめる。

Windows で、マニフェストを埋め込んだ DLL を 251 文字以上のパスに置くと、
依存する実行ファイルがローダーのアクティベーション コンテキスト作成時に
0xC0000106 で失敗する。makefw は DLL へのマニフェストの埋め込みを止め、
EXE のリンクだけに /MANIFEST:EMBED /MANIFESTINPUT を付ける。

このテストは、_link_objects.mk の _makefw_link_flags 関数の署名 (展開結果) を確かめる。
実際のリンク レシピの引数は test_windows_link_recipe.py の ManifestEmbedRecipeTest で確かめる。
Linux でも実行できる。
"""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]


def make_text(makefile_text, cwd):
    """makefile を書いて make を dry-run で実行し、終了コードと出力を返す。"""
    (cwd / "makefile").write_text(makefile_text, encoding="utf-8")
    result = subprocess.run(
        ["make", "--no-print-directory", "-n"],
        cwd=cwd,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        encoding="utf-8",
        timeout=120,
    )
    return result.returncode, result.stdout


class ManifestEmbedLinkFlagsSignatureTest(unittest.TestCase):
    """_makefw_link_flags の署名に、EXE だけマニフェスト フラグが含まれることを確かめる。"""

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="makefw-manifest-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def get_link_flags(self, link_kind, lib_type=""):
        """_makefw_link_flags の展開結果を得る。"""
        lib_type_line = f"LIB_TYPE := {lib_type}" if lib_type else ""
        text = f"""SHELL := /bin/bash
MAKEFW_HOME := {MAKEFW.as_posix()}
include $(MAKEFW_HOME)/makefiles/_path_functions.mk
PLATFORM_WINDOWS := 1
MSVC_CRT := shared
CONFIG := Debug
LDFLAGS := /NOLOGO /DEBUG
WIN32_MANIFEST := standard
include $(MAKEFW_HOME)/makefiles/_flags.mk
{lib_type_line}
MAKEFW_LINK_KIND := {link_kind}
MAKEFW_STATIC_TARGETS :=
MAKEFW_EXTRA_OBJS :=
RESOURCE_OBJS :=
LINK_INPUTS :=
LIB_LTCG :=
include $(MAKEFW_HOME)/makefiles/_link_objects.mk
# _makefw_link_flags はターゲットの引数を取るため、ダミーのターゲット名を渡す
$(info FLAGS=$(call _makefw_link_flags,dummy.exe))
all: ;
"""
        returncode, output = make_text(text, self.root)
        self.assertEqual(0, returncode, output)
        for line in output.splitlines():
            if line.startswith("FLAGS="):
                return line[6:]
        self.fail(f"FLAGS が見つかりません: {output}")

    def test_exe_has_manifest_flags(self):
        """EXE のリンクには /MANIFEST:EMBED と /MANIFESTINPUT が付く。"""
        flags = self.get_link_flags("executable")
        self.assertIn("/MANIFEST:EMBED", flags)
        self.assertIn("/MANIFESTINPUT:", flags)
        self.assertIn("standard.manifest", flags)

    def test_dll_does_not_have_manifest_flags(self):
        """DLL のリンクには /MANIFEST:EMBED と /MANIFESTINPUT が付かない。"""
        flags = self.get_link_flags("shared", "shared")
        self.assertNotIn("/MANIFEST:EMBED", flags)
        self.assertNotIn("/MANIFESTINPUT:", flags)
        # 通常の LDFLAGS は付く
        self.assertIn("/NOLOGO", flags)

    def test_dll_both_does_not_have_manifest_flags(self):
        """LIB_TYPE=both の DLL のリンクにも /MANIFEST:EMBED が付かない。"""
        flags = self.get_link_flags("shared", "both")
        self.assertNotIn("/MANIFEST:EMBED", flags)
        self.assertNotIn("/MANIFESTINPUT:", flags)

    def test_static_dll_link_kind_does_not_have_manifest_flags(self):
        """LIB_TYPE=static の場合でも MAKEFW_LINK_KIND=shared なら DLL の扱い。"""
        # LIB_TYPE=static かつ MAKEFW_LINK_KIND=shared は
        # makelibsrc_c_cpp.mk の通常の経路では起きないが、
        # _makefw_link_flags は MAKEFW_LINK_KIND を見て判定するため、
        # shared の場合はマニフェストが付かない
        flags = self.get_link_flags("shared", "static")
        self.assertNotIn("/MANIFEST:EMBED", flags)
        self.assertNotIn("/MANIFESTINPUT:", flags)
        # 通常の LDFLAGS は付く
        self.assertIn("/NOLOGO", flags)


class ManifestWithoutSettingLinkFlagsSignatureTest(unittest.TestCase):
    """WIN32_MANIFEST を設定しない場合の _makefw_link_flags の署名のテスト。"""

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="makefw-manifest-none-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def test_exe_without_manifest_setting(self):
        """WIN32_MANIFEST を設定しない場合、EXE にもマニフェストは付かない。"""
        text = f"""SHELL := /bin/bash
MAKEFW_HOME := {MAKEFW.as_posix()}
include $(MAKEFW_HOME)/makefiles/_path_functions.mk
PLATFORM_WINDOWS := 1
MSVC_CRT := shared
CONFIG := Debug
LDFLAGS := /NOLOGO /DEBUG
# WIN32_MANIFEST は設定しない
include $(MAKEFW_HOME)/makefiles/_flags.mk
MAKEFW_LINK_KIND := executable
MAKEFW_STATIC_TARGETS :=
MAKEFW_EXTRA_OBJS :=
RESOURCE_OBJS :=
LINK_INPUTS :=
LIB_LTCG :=
include $(MAKEFW_HOME)/makefiles/_link_objects.mk
$(info FLAGS=$(call _makefw_link_flags,dummy.exe))
all: ;
"""
        (self.root / "makefile").write_text(text, encoding="utf-8")
        result = subprocess.run(
            ["make", "--no-print-directory", "-n"],
            cwd=self.root,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            encoding="utf-8",
            timeout=120,
        )
        self.assertEqual(0, result.returncode, result.stdout)
        for line in result.stdout.splitlines():
            if line.startswith("FLAGS="):
                flags = line[6:]
                self.assertNotIn("/MANIFEST:EMBED", flags)
                self.assertIn("/NOLOGO", flags)
                return
        self.fail(f"FLAGS が見つかりません: {result.stdout}")


if __name__ == "__main__":
    unittest.main()
