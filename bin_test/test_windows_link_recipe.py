#!/usr/bin/env python3
"""Windows のリンクのレシピが、引数と依存の一覧をファイルで受け渡すことを確かめる。

WSL や Linux では MSVC を動かせないため、makesrc_c_cpp.mk と makelibsrc_c_cpp.mk の Windows の
リンクのレシピをそのまま取り出し、Windows の形の変数と記録用の link.exe、PowerShell、sh で動かす。
"""

import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]
WORKSPACE = MAKEFW.parents[1]
# MSYS の sh.exe が切り詰める -c の文字列の長さ (約 8,191 文字) より十分に短いこと。
RECIPE_LIMIT = 8000
LIBRARY_COUNT = 40


def recipe_block(path, rule_line, last_line):
    """make ファイルから、規則の行から last_line で始まる行までを取り出す。"""
    lines = path.read_text(encoding="utf-8").splitlines()
    start = lines.index(rule_line)
    for end in range(start + 1, len(lines)):
        if lines[end].strip().startswith(last_line):
            return "\n".join(lines[start:end + 1])
    raise AssertionError(f"レシピの終わりが見つかりません: {rule_line}")


EXE_RULE = "$(OUTPUT_DIR)/$(TARGET): $(MAKEFW_ARTIFACT_DEPS) $(MAKEFW_ARTIFACT_MSVC_COMPILE) $(LINK_INPUTS) $(LIBSFILES) $(call _makefw_escape_path,$(_WIN32_MANIFEST_INPUT)) | $(OUTPUT_DIR) $(OBJDIR)"
DLL_RULE = "$(OUTPUT_DIR)/$(TARGET): $(MAKEFW_ARTIFACT_DEPS) $(MAKEFW_ARTIFACT_MSVC_COMPILE) $(STATIC_LIBS) $(LINK_INPUTS) $(_MAKEFW_SHARED_LINK_FILE) | $(OUTPUT_DIR) $(OBJDIR)"


@unittest.skipIf(os.name == "nt", "[Linux] 記録用の sh と link.exe を /bin/bash と Python で置き換えるため")
class WindowsLinkRecipeTest(unittest.TestCase):
    def setUp(self):
        tools = tempfile.TemporaryDirectory(prefix="makefw-link-tools-")
        self.addCleanup(tools.cleanup)
        self.tools = Path(tools.name)
        # レシピのシェルに渡される -c の長さを、作業ディレクトリの shell-lengths へ記録する。
        shell = self.tools / "record-shell"
        shell.write_text(
            '#!/bin/bash\n'
            'if [ "$1" = "-c" ]; then printf \'%s\\n\' "${#2}" >> shell-lengths; fi\n'
            'exec /bin/bash "$@"\n', encoding="utf-8")
        shell.chmod(0o755)
        # link.exe の代わりに、引数と応答ファイルの内容を linked.json へ記録し、/OUT を作る。
        linker = self.tools / "fake-link"
        linker.write_text(
            f"#!{sys.executable}\n"
            "import json, shlex, sys\n"
            "args = []\n"
            "for arg in sys.argv[1:]:\n"
            "    if arg.startswith('@'):\n"
            "        # link.exe と同じく、各行を空白で区切り、引用符で囲んだ空白は区切らない (引用符は除く)。\n"
            "        with open(arg[1:], encoding='utf-8') as handle:\n"
            "            for line in handle:\n"
            "                args += shlex.split(line)\n"
            "    else:\n"
            "        args.append(arg)\n"
            "with open('linked.json', 'w', encoding='utf-8') as handle:\n"
            "    json.dump({'argv': sys.argv[1:], 'args': args}, handle)\n"
            "out = [a[5:] for a in args if a.startswith('/OUT:')][0]\n"
            "open(out, 'w', encoding='utf-8').close()\n", encoding="utf-8")
        linker.chmod(0o755)
        # PowerShell の代わりに、表示 (msvc_format_cmd.ps1) の入力を shown へ記録し、ほかは素通しする。
        powershell = self.tools / "fake-powershell.py"
        powershell.write_text(
            "import sys\n"
            "data = sys.stdin.read()\n"
            "if sys.argv[-1].endswith('msvc_format_cmd.ps1'):\n"
            "    with open('shown', 'a', encoding='utf-8') as handle:\n"
            "        handle.write(data)\n"
            "else:\n"
            "    sys.stdout.write(data)\n", encoding="utf-8")
        self.shell = shell
        self.linker = linker
        self.powershell = powershell

    def prepare(self, root_padding, block, kind):
        """ルートの長さを root_padding で変えたワークスペースに、リンクする末端を作る。"""
        temp = tempfile.TemporaryDirectory(prefix="makefw-link-")
        self.addCleanup(temp.cleanup)
        root = Path(temp.name) / ("r" * root_padding)
        leaf = root / "app/sample/test/src/sampleTest"
        (leaf / "obj/md").mkdir(parents=True)
        (leaf / "main.c").write_text("int main(void) { return 0; }\n", encoding="utf-8")
        (leaf / "obj/md/main.obj").write_text("", encoding="utf-8")
        libdirs = []
        libfiles = []
        for index in range(LIBRARY_COUNT):
            libdir = root / f"app/library{index:02d}/prod/lib/windows_x64/md"
            libdir.mkdir(parents=True)
            library = libdir / f"library{index:02d}.lib"
            library.write_text("", encoding="utf-8")
            libdirs.append(libdir.as_posix())
            libfiles.append(library.as_posix())
        ldflags = " ".join(["/NOLOGO", "/DEBUG", "/MANIFESTINPUT:\"" + (root / "app manifest" / "utf8.manifest").as_posix() + "\""]
                           + ["/LIBPATH:" + d for d in libdirs])
        libs = " ".join(f"library{index:02d}.lib" for index in range(LIBRARY_COUNT))
        if kind == "exe":
            target = "TARGET := sampleTest.exe\nMAKEFW_LINK_KIND := executable\n"
            libraries = f"LIBS := {libs}\nLIBSFILES := {' '.join(libfiles)}\n"
        else:
            target = "TARGET := sample.dll\nLIB_TYPE := shared\nMAKEFW_LINK_KIND := shared\n_DLL_SIDE_CHECK := false\n"
            libraries = f"STATIC_LIBS := {' '.join(libfiles)}\nDYNAMIC_LIBS :=\n"
        powershell = f"{shlex.quote(Path(sys.executable).as_posix())} {shlex.quote(self.powershell.as_posix())}"
        (leaf / "makefile").write_text(f"""SHELL := {self.shell.as_posix()}
WORKSPACE_DIR := {WORKSPACE.as_posix()}
MAKEFW_HOME := {MAKEFW.as_posix()}
include $(MAKEFW_HOME)/makefiles/_path_functions.mk
PLATFORM_WINDOWS := 1
MSVC_CRT_SUBDIR := md
OBJDIR := obj/md
OUTPUT_DIR := bin
{target}LD := {self.linker.as_posix()}
LDFLAGS := {ldflags}
{libraries}MAKEFW_EXTRA_OBJS := obj/md/extra.obj
LINK_INPUTS :=
OBJS := obj/md/main.obj
MAKEFW_POWERSHELL_COMMAND := {powershell}
CAPTURE_WARNINGS := "$(SHELL)" "$(MAKEFW_HOME)/bin_internal/capture_warnings.sh"
_makefw_pack_path_roots = $(subst $(CURDIR),$(call _makefw_encode_path,$(CURDIR)),$(1))
_relpath = $(call _makefw_decode_path,$(patsubst $(call _makefw_encode_path,$(CURDIR))/%,%,$(call _makefw_pack_path_roots,$(1))))
_MAKEFW_RECORD_BUILD_INPUT := :
.DEFAULT_GOAL := $(OUTPUT_DIR)/$(TARGET)
include $(MAKEFW_HOME)/makefiles/_link_objects.mk
$(OUTPUT_DIR) $(OBJDIR):
\tmkdir -p $@
{block}
""", encoding="utf-8")
        (leaf / "obj/md/extra.obj").write_text("", encoding="utf-8")
        return root, leaf, libdirs, libfiles

    def make(self, leaf, *arguments):
        result = subprocess.run(
            ["make", "--no-print-directory", *arguments], cwd=leaf, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, encoding="utf-8", timeout=120)
        self.assertEqual(0, result.returncode, result.stdout[-3000:])
        return result.stdout

    def recipe_lengths(self, leaf):
        return [int(line) for line in (leaf / "shell-lengths").read_text(encoding="utf-8").split()]

    def linked(self, leaf):
        with open(leaf / "linked.json", encoding="utf-8") as handle:
            return json.load(handle)

    def check_recipe_length(self, block, kind):
        lengths = {}
        for padding in (1, 150):
            _, leaf, _, _ = self.prepare(padding, block, kind)
            self.make(leaf)
            lengths[padding] = max(self.recipe_lengths(leaf))
        # 引数はファイルで受け渡すため、ルートが 149 文字長くても、レシピの長さは変わらない。
        self.assertEqual(lengths[1], lengths[150])
        self.assertLess(lengths[150], RECIPE_LIMIT)

    def test_executable_recipe_length_does_not_depend_on_root(self):
        self.check_recipe_length(recipe_block(MAKEFW / "makefiles/makesrc_c_cpp.mk", EXE_RULE, "exit $$_rc"), "exe")

    def test_shared_library_recipe_length_does_not_depend_on_root(self):
        self.check_recipe_length(recipe_block(MAKEFW / "makefiles/makelibsrc_c_cpp.mk", DLL_RULE, "exit $$_rc"), "dll")

    def test_executable_arguments_and_display(self):
        block = recipe_block(MAKEFW / "makefiles/makesrc_c_cpp.mk", EXE_RULE, "exit $$_rc")
        root, leaf, libdirs, libfiles = self.prepare(150, block, "exe")
        self.make(leaf)
        linked = self.linked(leaf)
        # link.exe には応答ファイルだけを渡す。
        self.assertEqual(1, len(linked["argv"]))
        self.assertTrue(linked["argv"][0].startswith("@obj/md/link_"), linked["argv"])
        manifest = "/MANIFESTINPUT:\"" + (root / "app manifest" / "utf8.manifest").as_posix() + "\""
        # 空白を含む /MANIFESTINPUT の値は、引用符で囲んだまま 1 つの引数として link.exe へ渡る。
        head = ["/NOLOGO", "/DEBUG", manifest.replace('"', "")] + ["/LIBPATH:" + d for d in libdirs] + [
            "/PDB:bin/sampleTest.pdb", "/ILK:obj/md/bin/sampleTest.ilk", "/OUT:bin/sampleTest.exe"]
        tail = ["obj/md/extra.obj"] + [f"library{index:02d}.lib" for index in range(LIBRARY_COUNT)]
        self.assertEqual(head + ["./obj/md/main.obj"] + tail, linked["args"])
        # 表示には「リンカー @応答ファイル」だけを渡す。msvc_format_cmd.ps1 が応答ファイルの中身を展開して表示するため、
        # 引数を表示にも並べると 2 重に表示される。
        shown = (leaf / "shown").read_text(encoding="utf-8")
        expected = "fake-link @obj/md/link_$.rsp"
        self.assertEqual(expected + "\n", shown)
        # 依存の一覧はファイルに 1 行に 1 つ書き出す。
        deps = (leaf / "obj/md/sampleTest.exe.link-deps").read_text(encoding="utf-8").splitlines()
        self.assertEqual(["obj/md/extra.obj"] + libfiles, deps)

    def test_dependency_update_relinks(self):
        block = recipe_block(MAKEFW / "makefiles/makesrc_c_cpp.mk", EXE_RULE, "exit $$_rc")
        _, leaf, _, libfiles = self.prepare(1, block, "exe")
        self.make(leaf)
        (leaf / "linked.json").unlink()
        self.make(leaf)
        self.assertFalse((leaf / "linked.json").exists(), "更新のない再実行でリンクした")
        stamp = (leaf / "bin/sampleTest.exe").stat().st_mtime_ns
        os.utime(libfiles[-1], ns=(stamp + 10_000_000_000, stamp + 10_000_000_000))
        self.make(leaf)
        self.assertTrue((leaf / "linked.json").exists(), "依存の更新でリンクしなかった")

    def test_shared_library_arguments(self):
        block = recipe_block(MAKEFW / "makefiles/makelibsrc_c_cpp.mk", DLL_RULE, "exit $$_rc")
        root, leaf, libdirs, libfiles = self.prepare(150, block, "dll")
        self.make(leaf)
        linked = self.linked(leaf)
        self.assertEqual(1, len(linked["argv"]))
        manifest = "/MANIFESTINPUT:\"" + (root / "app manifest" / "utf8.manifest").as_posix() + "\""
        ldflags = ["/NOLOGO", "/DEBUG", manifest] + ["/LIBPATH:" + d for d in libdirs]
        self.assertEqual(["/DLL", "/OUT:bin/sample.dll", "./obj/md/main.obj", "obj/md/extra.obj"] + libfiles
                         + [flag.replace('"', "") for flag in ldflags],
                         linked["args"])
        shown = (leaf / "shown").read_text(encoding="utf-8")
        expected = "fake-link @obj/md/link_$.rsp"
        self.assertEqual(expected + "\n", shown)

    def test_dry_run_writes_nothing(self):
        block = recipe_block(MAKEFW / "makefiles/makesrc_c_cpp.mk", EXE_RULE, "exit $$_rc")
        _, leaf, _, _ = self.prepare(1, block, "exe")
        self.make(leaf, "-n")
        self.assertEqual([], sorted(path.name for path in (leaf / "obj/md").glob("*.link-*")))
        self.assertFalse((leaf / "linked.json").exists())


@unittest.skipIf(os.name == "nt", "[Linux] 記録用の sh と link.exe を /bin/bash と Python で置き換えるため")
class ManifestEmbedRecipeTest(unittest.TestCase):
    """WIN32_MANIFEST 指定時に、EXE にはマニフェストが埋め込まれ、DLL には埋め込まれないことを実際のリンク引数で確かめる。"""

    def setUp(self):
        tools = tempfile.TemporaryDirectory(prefix="makefw-manifest-tools-")
        self.addCleanup(tools.cleanup)
        self.tools = Path(tools.name)
        # シェルの記録
        shell = self.tools / "record-shell"
        shell.write_text(
            '#!/bin/bash\n'
            'exec /bin/bash "$@"\n', encoding="utf-8")
        shell.chmod(0o755)
        # link.exe の代わりに、引数と応答ファイルの内容を linked.json へ記録し、/OUT を作る
        linker = self.tools / "fake-link"
        linker.write_text(
            f"#!{sys.executable}\n"
            "import json, shlex, sys\n"
            "args = []\n"
            "for arg in sys.argv[1:]:\n"
            "    if arg.startswith('@'):\n"
            "        with open(arg[1:], encoding='utf-8') as handle:\n"
            "            for line in handle:\n"
            "                args += shlex.split(line)\n"
            "    else:\n"
            "        args.append(arg)\n"
            "with open('linked.json', 'w', encoding='utf-8') as handle:\n"
            "    json.dump({'argv': sys.argv[1:], 'args': args}, handle)\n"
            "out = [a[5:] for a in args if a.startswith('/OUT:')][0]\n"
            "open(out, 'w', encoding='utf-8').close()\n", encoding="utf-8")
        linker.chmod(0o755)
        # PowerShell の代わり
        powershell = self.tools / "fake-powershell.py"
        powershell.write_text(
            "import sys\n"
            "data = sys.stdin.read()\n"
            "if sys.argv[-1].endswith('msvc_format_cmd.ps1'):\n"
            "    pass\n"
            "else:\n"
            "    sys.stdout.write(data)\n", encoding="utf-8")
        self.shell = shell
        self.linker = linker
        self.powershell = powershell

    def prepare(self, block, kind, with_manifest=True):
        """リンクのテスト用ワークスペースを作る。"""
        temp = tempfile.TemporaryDirectory(prefix="makefw-manifest-")
        self.addCleanup(temp.cleanup)
        root = Path(temp.name) / "root"
        leaf = root / "app/sample/test/src/sampleTest"
        (leaf / "obj/md").mkdir(parents=True)
        (leaf / "main.c").write_text("int main(void) { return 0; }\n", encoding="utf-8")
        (leaf / "obj/md/main.obj").write_text("", encoding="utf-8")
        # マニフェストの設定
        manifest_setting = ""
        if with_manifest:
            manifest_dir = root / "res/manifests"
            manifest_dir.mkdir(parents=True)
            manifest_file = manifest_dir / "standard.manifest"
            manifest_file.write_text('<?xml version="1.0"?>\n<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0"></assembly>\n', encoding="utf-8")
            manifest_setting = f"WIN32_MANIFEST := standard\nMAKEFW_MANIFEST_DIR := {manifest_dir.as_posix()}\n"
        ldflags = "/NOLOGO /DEBUG"
        if kind == "exe":
            target = "TARGET := sampleTest.exe\nMAKEFW_LINK_KIND := executable\n"
            libraries = "LIBS :=\nLIBSFILES :=\n"
        else:
            target = "TARGET := sample.dll\nLIB_TYPE := shared\nMAKEFW_LINK_KIND := shared\n_DLL_SIDE_CHECK := false\n"
            libraries = "STATIC_LIBS :=\nDYNAMIC_LIBS :=\n"
        powershell = f"{shlex.quote(Path(sys.executable).as_posix())} {shlex.quote(self.powershell.as_posix())}"
        (leaf / "makefile").write_text(f"""SHELL := {self.shell.as_posix()}
WORKSPACE_DIR := {WORKSPACE.as_posix()}
MAKEFW_HOME := {MAKEFW.as_posix()}
include $(MAKEFW_HOME)/makefiles/_path_functions.mk
PLATFORM_WINDOWS := 1
MSVC_CRT := shared
MSVC_CRT_SUBDIR := md
CONFIG := Debug
OBJDIR := obj/md
OUTPUT_DIR := bin
{target}LD := {self.linker.as_posix()}
LDFLAGS := {ldflags}
{manifest_setting}{libraries}MAKEFW_EXTRA_OBJS :=
LINK_INPUTS :=
OBJS := obj/md/main.obj
include $(MAKEFW_HOME)/makefiles/_flags.mk
MAKEFW_POWERSHELL_COMMAND := {powershell}
CAPTURE_WARNINGS := "$(SHELL)" "$(MAKEFW_HOME)/bin_internal/capture_warnings.sh"
_makefw_pack_path_roots = $(subst $(CURDIR),$(call _makefw_encode_path,$(CURDIR)),$(1))
_relpath = $(call _makefw_decode_path,$(patsubst $(call _makefw_encode_path,$(CURDIR))/%,%,$(call _makefw_pack_path_roots,$(1))))
_MAKEFW_RECORD_BUILD_INPUT := :
.DEFAULT_GOAL := $(OUTPUT_DIR)/$(TARGET)
include $(MAKEFW_HOME)/makefiles/_link_objects.mk
$(OUTPUT_DIR) $(OBJDIR):
\tmkdir -p $@
{block}
""", encoding="utf-8")
        return root, leaf

    def make(self, leaf):
        result = subprocess.run(
            ["make", "--no-print-directory"], cwd=leaf, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, encoding="utf-8", timeout=120)
        self.assertEqual(0, result.returncode, result.stdout[-3000:])
        return result.stdout

    def linked(self, leaf):
        with open(leaf / "linked.json", encoding="utf-8") as handle:
            return json.load(handle)

    def test_exe_link_has_manifest_flags(self):
        """WIN32_MANIFEST 指定時、EXE のリンク引数に /MANIFEST:EMBED と /MANIFESTINPUT が含まれる。"""
        block = recipe_block(MAKEFW / "makefiles/makesrc_c_cpp.mk", EXE_RULE, "exit $$_rc")
        root, leaf = self.prepare(block, "exe", with_manifest=True)
        self.make(leaf)
        linked = self.linked(leaf)
        args_str = " ".join(linked["args"])
        self.assertIn("/MANIFEST:EMBED", args_str, f"EXE のリンク引数に /MANIFEST:EMBED がない: {linked['args']}")
        self.assertIn("/MANIFESTINPUT:", args_str, f"EXE のリンク引数に /MANIFESTINPUT がない: {linked['args']}")
        self.assertIn("standard.manifest", args_str, f"EXE のリンク引数に standard.manifest がない: {linked['args']}")

    def test_dll_link_does_not_have_manifest_flags(self):
        """WIN32_MANIFEST 指定時でも、DLL のリンク引数には /MANIFEST:EMBED と /MANIFESTINPUT が含まれない。"""
        block = recipe_block(MAKEFW / "makefiles/makelibsrc_c_cpp.mk", DLL_RULE, "exit $$_rc")
        _, leaf = self.prepare(block, "dll", with_manifest=True)
        self.make(leaf)
        linked = self.linked(leaf)
        args_str = " ".join(linked["args"])
        self.assertNotIn("/MANIFEST:EMBED", args_str, f"DLL のリンク引数に /MANIFEST:EMBED がある: {linked['args']}")
        self.assertNotIn("/MANIFESTINPUT:", args_str, f"DLL のリンク引数に /MANIFESTINPUT がある: {linked['args']}")

    def test_exe_without_manifest_setting_has_no_manifest_flags(self):
        """WIN32_MANIFEST を指定しない場合、EXE のリンク引数にもマニフェストフラグが含まれない。"""
        block = recipe_block(MAKEFW / "makefiles/makesrc_c_cpp.mk", EXE_RULE, "exit $$_rc")
        _, leaf = self.prepare(block, "exe", with_manifest=False)
        self.make(leaf)
        linked = self.linked(leaf)
        args_str = " ".join(linked["args"])
        self.assertNotIn("/MANIFEST:EMBED", args_str, f"EXE のリンク引数に /MANIFEST:EMBED がある: {linked['args']}")


if __name__ == "__main__":
    unittest.main()
