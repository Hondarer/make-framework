#!/usr/bin/env python3
"""Windows の長いパスへの対応 (絶対パスでの受け渡し、ソースの長さの停止、上限の検査) を確かめる。"""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]
MAKESRC = MAKEFW / "makefiles/makesrc_c_cpp.mk"
BUDGET_SCRIPT = MAKEFW / "bin/check_windows_path_budget.py"


def include_override_lines():
    """makesrc_c_cpp.mk の include_override の定義の行を、そのまま返す。"""
    lines = MAKESRC.read_text(encoding="utf-8").splitlines()
    found = [line.strip() for line in lines
             if line.strip().startswith(("TESTFW_INCLUDE_OVERRIDE :=", "MYAPP_INCLUDE_OVERRIDE :="))]
    if len(found) != 2:
        raise AssertionError(f"include_override の定義が見つかりません: {found}")
    return "\n".join(found)


def make_text(makefile_text, cwd):
    """makefile を書いて make を実行し、終了コードと出力を返す。"""
    (cwd / "makefile").write_text(makefile_text, encoding="utf-8")
    result = subprocess.run(
        ["make", "--no-print-directory", "-s"], cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        encoding="utf-8", timeout=120,
    )
    return result.returncode, result.stdout


class BuildPathFormTest(unittest.TestCase):
    """Windows で、ワークスペースのパスが空白を含まない場合だけ、ビルドのパスを絶対パスで保持する。"""

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="makefw-long-path-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def normalize(self, platform, workspace):
        # Windows のパス (D:/...) を文字列として扱う。CURDIR も同じ形に置き換える。
        curdir = workspace + "/app/sample/test/src/leafTest"
        text = f"""include {MAKEFW.as_posix()}/makefiles/_path_functions.mk
{platform}
WORKSPACE_DIR := {workspace}
CURDIR := {curdir}
$(info INCDIR=$(call _makefw_normalize_path,$(call _makefw_escape_path,{workspace})/app/other/../sample/prod/include,INCDIR,build))
$(info SRC=$(call _makefw_normalize_path,$(call _makefw_escape_path,{workspace})/app/sample/prod/libsrc/./x.c,TEST_SRCS,build))
$(info OUTPUT_DIR=$(call _makefw_normalize_path,$(call _makefw_escape_path,{workspace})/app/sample/test/bin,OUTPUT_DIR))
$(info OUTSIDE=$(call _makefw_normalize_path,E:/sdk/../sdk2/include,INCDIR,build))
# include_override は makesrc_c_cpp.mk の定義をそのまま評価する。
# D:/ の形のパスは Linux に存在しないため、存在の確認だけを置き換える。
TESTFW_HOME := $(call _makefw_escape_path,{workspace})/framework/testfw
MAKEFW_AUTO_TEST_INCLUDE_OVERRIDE := $(call _makefw_encode_path,{workspace})/app/sample/test/include_override
_makefw_path_exists = 1
{include_override_lines()}
$(info TESTFW_INCLUDE_OVERRIDE=$(TESTFW_INCLUDE_OVERRIDE))
$(info MYAPP_INCLUDE_OVERRIDE=$(MYAPP_INCLUDE_OVERRIDE))
all: ;
"""
        returncode, output = make_text(text, self.root)
        self.assertEqual(0, returncode, output)
        return dict(line.split("=", 1) for line in output.splitlines())

    def test_windows_keeps_collapsed_absolute_paths(self):
        values = self.normalize("PLATFORM_WINDOWS := 1", "D:/ws/root")
        self.assertEqual("D:/ws/root/app/sample/prod/include", values["INCDIR"])
        self.assertEqual("D:/ws/root/app/sample/prod/libsrc/x.c", values["SRC"])
        # 出力先などのほかのパスは、相対パスのまま。
        self.assertEqual("../../bin", values["OUTPUT_DIR"])
        self.assertEqual("E:/sdk2/include", values["OUTSIDE"])
        self.assertEqual("-ID:/ws/root/framework/testfw/include_override", values["TESTFW_INCLUDE_OVERRIDE"])
        self.assertEqual("-ID:/ws/root/app/sample/test/include_override", values["MYAPP_INCLUDE_OVERRIDE"])

    def test_windows_workspace_with_spaces_keeps_relative_paths(self):
        values = self.normalize("PLATFORM_WINDOWS := 1", "D:/ws root/x")
        self.assertEqual("../../../prod/include", values["INCDIR"])
        self.assertEqual("../../../prod/libsrc/x.c", values["SRC"])
        self.assertEqual("../../bin", values["OUTPUT_DIR"])
        self.assertEqual("-I../../../../../framework/testfw/include_override", values["TESTFW_INCLUDE_OVERRIDE"])
        self.assertEqual("-I../../include_override", values["MYAPP_INCLUDE_OVERRIDE"])

    def test_linux_keeps_relative_paths(self):
        values = self.normalize("PLATFORM_LINUX := 1", "D:/ws/root")
        self.assertEqual("../../../prod/include", values["INCDIR"])
        self.assertEqual("../../../prod/libsrc/x.c", values["SRC"])
        self.assertEqual("-I../../../../../framework/testfw/include_override", values["TESTFW_INCLUDE_OVERRIDE"])
        self.assertEqual("-I../../include_override", values["MYAPP_INCLUDE_OVERRIDE"])


class LongSourceStopTest(unittest.TestCase):
    """Windows で、開くパスが 260 文字以上になる TEST_SRCS と ADD_SRCS を、パスと長さを示して止める。"""

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="makefw-long-src-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.work = self.root / "work"
        self.work.mkdir()

    def run_collect(self, platform, test_srcs="", add_srcs=""):
        # 配置の記録の照合 (placement_scan.sh) は bash で動かす。Windows では既定の sh.exe (bash) を使う。
        shell = "" if os.name == "nt" else "SHELL := /bin/bash"
        text = f"""{shell}
MAKEFW_HOME := {MAKEFW.as_posix()}
include $(MAKEFW_HOME)/makefiles/_path_functions.mk
{platform}
TEST_SRCS := {test_srcs}
ADD_SRCS := {add_srcs}
include $(MAKEFW_HOME)/makefiles/_collect_srcs.mk
all:
\t@echo collected $(notdir $(CP_SRCS) $(LINK_SRCS))
"""
        return make_text(text, self.work)

    def source_of_length(self, length, absolute=True):
        """開くパスの長さが length 文字になるソースの、指定に使うパスを返す。

        Windows では、作れる長さ (259 文字まで) のソースだけを作る。260 文字以上は解析の時点で止まる。
        """
        base = self.root.as_posix() + "/" if absolute else self.work.as_posix() + "/../"
        name = "s" * (length - len(base) - len(".c")) + ".c"
        if length < 260 or os.name != "nt":
            (self.root / name).write_text("int x;\n", encoding="utf-8")
        return (base if absolute else "../") + name

    def test_absolute_source_of_260_characters_stops(self):
        ok = self.source_of_length(259)
        long = self.source_of_length(260)
        returncode, output = self.run_collect("PLATFORM_WINDOWS := 1", test_srcs=ok, add_srcs=long)
        self.assertNotEqual(0, returncode, output)
        self.assertIn(f"{long} (260 characters)", output)
        self.assertNotIn(f"{ok} (", output)

    def test_relative_source_counts_the_working_directory(self):
        # 相対パスは、作業ディレクトリと連結した長さ (.. を畳む前) で判定する。
        long = self.source_of_length(260, absolute=False)
        returncode, output = self.run_collect("PLATFORM_WINDOWS := 1", test_srcs=long)
        self.assertNotEqual(0, returncode, output)
        self.assertIn(f"{self.work.as_posix()}/{long} (260 characters)", output)

    def test_source_of_259_characters_passes(self):
        ok = self.source_of_length(259)
        returncode, output = self.run_collect("PLATFORM_WINDOWS := 1", add_srcs=ok)
        self.assertEqual(0, returncode, output)
        self.assertIn("collected " + Path(ok).name, output)

    # Windows では 260 文字以上のソースを作れない (長いパスを宣言しない Python では作成に失敗する) ため、Linux だけで確かめる。
    @unittest.skipIf(os.name == "nt", "[Linux] 260 文字以上のソースは Windows で作れない")
    def test_linux_does_not_stop(self):
        long = self.source_of_length(260)
        returncode, output = self.run_collect("PLATFORM_LINUX := 1", add_srcs=long)
        self.assertEqual(0, returncode, output)


class WindowsPathBudgetTest(unittest.TestCase):
    """check_windows_path_budget.py が、ルートの長さと相対パスの最大長から上限の内外を判定する。"""

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="makefw-path-budget-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def add(self, directory, length, suffix):
        """ワークスペースからの相対パスが length 文字になるファイルを作る。

        一時ディレクトリのパスを加えた長さが 260 文字以上になると、Windows の長いパスの設定
        (LongPathsEnabled) が無効な環境では作れない。length は 160 文字までにする。
        """
        self.assertLessEqual(length, 160)
        prefix = directory + "/"
        relative = prefix + "f" * (length - len(prefix) - len(suffix)) + suffix
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("", encoding="utf-8")
        return relative

    def check(self, *arguments):
        result = subprocess.run(
            [sys.executable, str(BUDGET_SCRIPT), "--workspace", str(self.root), *arguments],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", timeout=120,
        )
        return result.returncode, result.stdout

    def test_source_within_budget_passes(self):
        # 100 + 1 + 158 = 259
        self.add("app/sample/prod/include", 158, ".h")
        self.add("app/sample/prod/libsrc", 100, ".c")
        returncode, output = self.check()
        self.assertEqual(0, returncode, output)
        self.assertIn("相対パスの最大長: 158 文字", output)
        self.assertIn("通るルートの長さの上限: 100 文字", output)

    def test_source_over_budget_fails(self):
        over = self.add("app/sample/prod/include", 159, ".hpp")
        returncode, output = self.check()
        self.assertEqual(1, returncode, output)
        self.assertIn(f"159 文字 (通るルートの長さの上限: 99 文字): {over}", output)

    def test_root_length_argument(self):
        # 98 + 1 + 160 = 259
        self.add("app/sample/prod/libsrc", 160, ".cc")
        self.assertEqual(1, self.check()[0])
        returncode, output = self.check("--root-length", "98")
        self.assertEqual(0, returncode, output)
        self.assertEqual(1, self.check("--root-length", "99")[0])

    def test_object_counts_windows_layout(self):
        # obj/ の配下は、Windows のランタイム別の階層 (mdd/) の 4 文字と、.o が .obj になる 2 文字を加える。
        self.add("app/sample/test/leafTest/obj", 152, ".o")
        returncode, output = self.check()
        self.assertEqual(0, returncode, output)
        self.assertIn("相対パスの最大長: 158 文字", output)
        over = self.add("app/sample/test/leafTest/obj", 153, ".o")
        returncode, output = self.check()
        self.assertEqual(1, returncode, output)
        self.assertIn(f"159 文字 (通るルートの長さの上限: 99 文字): {over}", output)

    def test_other_files_under_obj_count_runtime_directory(self):
        # .o 以外の成果物は、ランタイム別の階層の 4 文字だけを加える。
        self.add("app/sample/test/leafTest/obj", 154, ".d")
        returncode, output = self.check()
        self.assertEqual(0, returncode, output)
        self.assertIn("相対パスの最大長: 158 文字", output)
        self.add("app/sample/test/leafTest/obj", 155, ".d")
        self.assertEqual(1, self.check()[0])

    def test_link_state_counts_windows_artifact_name(self):
        # obj/ の配下の *.link.mk は、ランタイム別の階層の 4 文字に加えて、成果物の名前の差分の 11 文字
        # (.exe と .output) を一律に加える。
        self.add("app/sample/test/leafTest/obj", 143, ".link.mk")
        returncode, output = self.check()
        self.assertEqual(0, returncode, output)
        self.assertIn("相対パスの最大長: 158 文字", output)
        over = self.add("app/sample/test/leafTest/obj", 144, ".link.mk")
        returncode, output = self.check()
        self.assertEqual(1, returncode, output)
        self.assertIn(f"159 文字 (通るルートの長さの上限: 99 文字): {over}", output)

    def test_link_state_outside_obj_is_not_extended(self):
        # obj/ の配下にない *.link.mk は、対象のファイルではない。
        self.add("app/sample/prod/libsrc", 100, ".c")
        self.add("app/sample/test/leafTest", 160, ".link.mk")
        returncode, output = self.check()
        self.assertEqual(0, returncode, output)
        self.assertIn("相対パスの最大長: 100 文字", output)

    def test_unrelated_files_and_directories_are_ignored(self):
        self.add("app/sample/prod/libsrc", 100, ".c")
        self.add("app/sample/docs", 160, ".md")
        self.add(".git/modules/sample", 160, ".h")
        self.add("node_modules/sample", 160, ".h")
        returncode, output = self.check()
        self.assertEqual(0, returncode, output)
        self.assertIn("相対パスの最大長: 100 文字", output)

    def test_empty_workspace_fails(self):
        self.assertEqual(1, self.check()[0])


if __name__ == "__main__":
    unittest.main()
