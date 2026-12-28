#!/usr/bin/env python3
"""引き込むソースの .gitignore を作り、更新し、削除することを、実際の C/C++ テンプレートで確認する。

makefile を変えずに、ワイルドカードで引き込むソースだけを増減させる。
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
# PATH 上の bash を明示し、Windows の System32 にある WSL 用 bash を避ける。
# see: https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw
BASH = shutil.which("bash") or "bash"
EXTERNAL = "app/sample/shared"
# 実行体 (makesrc_c_cpp.mk) とライブラリ (makelibsrc_c_cpp.mk) の両方で、同じ動作を確かめる。
LEAVES = ("app/sample/prod/src/probe", "app/sample/prod/libsrc/probe")
# makefw が作った .gitignore を見分ける行。先頭に書かれる。
SELF = "/.gitignore"


class GitignoreListTest(unittest.TestCase):
    def setUp(self):
        self.create_workspace("makefw gitignore ")

    def create_workspace(self, prefix):
        temp = tempfile.TemporaryDirectory(prefix=prefix)
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.home = self.root / "framework/makefw"
        for directory in ("makefiles", "bin_internal"):
            shutil.copytree(MAKEFW / directory, self.home / directory)
        self.write(".workspaceRoot", "")
        (self.root / "framework/testfw").mkdir()
        self.write("app/sample/appdeps.mk", "APP_DEPS :=\n")
        self.env = {
            key: value for key, value in os.environ.items()
            if not key.startswith("MAKEFW_")
            and key not in ("WORKSPACE_DIR", "MYAPP_DIR", "APP_DIR", "MAKEFLAGS", "MFLAGS", "MAKELEVEL")
        }
        self.env["MAKEFW_HOME"] = self.home.as_posix()
        self.env["TESTFW_HOME"] = (self.root / "framework/testfw").as_posix()

    def write(self, relative, content):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8", newline="\n")
        return path

    def source(self, name):
        return self.write(f"{EXTERNAL}/{name}.c", f"int {name}(void) {{ return 1; }}\n")

    def leaf(self, directory, external="../../../shared"):
        self.write(directory + "/makefile",
                   (self.home / "makefiles/__template.mk").read_text(encoding="utf-8"))
        # 一時ディレクトリの名前の空白で wildcard の引数が分かれないよう、相対パスで指定する。
        self.write(directory + "/makepart.mk", f"ADD_SRCS := $(wildcard {external}/*.c)\n")
        self.write(directory + "/main.c", "int main(void) { return 0; }\n")

    def run_make(self, directory, *args, jobs=("-j2",)):
        return subprocess.run(
            ["make", "--no-print-directory", *jobs, "IDENT=0", *args],
            cwd=self.root / directory, env=self.env,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", timeout=240,
        )

    def make(self, directory, *args, **options):
        result = self.run_make(directory, *args, **options)
        self.assertEqual(result.returncode, 0, result.stdout)
        return result.stdout

    def ignored(self, directory):
        return (self.root / directory / ".gitignore").read_text(encoding="utf-8").splitlines()

    def expected(self):
        return [SELF] + sorted("/" + path.name for path in (self.root / EXTERNAL).glob("*.c"))

    def saved_list(self, directory):
        path = self.root / directory / "obj/.gitignore_list.mk"
        self.assertTrue(path.is_file())
        return path

    def snapshot(self, directory):
        """ディレクトリの下の全ファイルの更新時刻。増えたファイルと消えたファイルも違いになる。"""
        return {path.relative_to(self.root).as_posix(): path.lstat().st_mtime_ns
                for path in (self.root / directory).rglob("*") if not path.is_dir()}

    def assert_unchanged(self, directory, *args):
        before = self.snapshot(directory)
        self.make(directory, *args)
        after = self.snapshot(directory)
        if os.name == "nt" and "-n" not in args:
            # Windows では、変更がなくても、スクリプトやリンカーへ渡す一覧のファイルを毎回書き出す
            # (_link_objects.mk の引数の一覧と、_msvc_compile.mk のソースの一覧)。更新時刻は判定に使われない。
            before, after = ({name: stamp for name, stamp in state.items()
                              if ".link-" not in name and not name.endswith((".link.mk.output", "/_find_dirty_srcs.list"))}
                             for state in (before, after))
        self.assertEqual(after, before)

    def remove_source(self, directory, name):
        """引き込み元と、ビルド ディレクトリに残る引き込んだソースを削除する。"""
        (self.root / EXTERNAL / f"{name}.c").unlink()
        (self.root / directory / f"{name}.c").unlink()

    def test_source_changes_update_gitignore(self):
        for directory in LEAVES:
            with self.subTest(directory=directory):
                shutil.rmtree(self.root / EXTERNAL, ignore_errors=True)
                self.leaf(directory)
                self.source("one")
                self.source("two")
                self.make(directory)
                self.assertEqual(self.ignored(directory), [SELF, "/one.c", "/two.c"])
                self.assert_unchanged(directory)

                changes = (
                    ("増やす", lambda: self.source("three")),
                    ("減らす", lambda: self.remove_source(directory, "two")),
                    ("名前を変える", lambda: (self.remove_source(directory, "one"), self.source("renamed"))),
                )
                for label, change in changes:
                    with self.subTest(change=label):
                        change()
                        self.assertNotEqual(self.ignored(directory), self.expected())
                        self.assert_unchanged(directory, "-n")
                        self.make(directory)
                        self.assertEqual(self.ignored(directory), self.expected())
                        self.assert_unchanged(directory)
                        self.assert_unchanged(directory, "-n")
                self.assertEqual(self.ignored(directory), [SELF, "/renamed.c", "/three.c"])

    def test_dry_run_before_first_build_creates_nothing(self):
        directory = LEAVES[0]
        self.leaf(directory)
        self.source("one")
        self.assert_unchanged(directory, "-n")

    def test_missing_gitignore_or_saved_list_is_rewritten(self):
        for directory in LEAVES:
            with self.subTest(directory=directory):
                self.leaf(directory)
                self.source("one")
                self.make(directory)
                saved = self.saved_list(directory)
                content = saved.read_text(encoding="utf-8")

                # 手で消した .gitignore は、一覧が前回と同じでも作り直す。
                (self.root / directory / ".gitignore").unlink()
                self.assert_unchanged(directory, "-n")
                self.make(directory)
                self.assertEqual(self.ignored(directory), [SELF, "/one.c"])
                self.assert_unchanged(directory)

                # 一覧を保存していない obj と、書き方の版が違う一覧からは、1 回だけ作り直す。
                for old in (None, "_MAKEFW_GITIGNORE_SAVED := one.c\n"):
                    with self.subTest(saved=old):
                        if old is None:
                            saved.unlink()
                        else:
                            saved.write_text(old, encoding="utf-8", newline="\n")
                        self.write(directory + "/.gitignore", "/one.c\n")
                        self.make(directory)
                        self.assertEqual(self.ignored(directory), [SELF, "/one.c"])
                        self.assertEqual(saved.read_text(encoding="utf-8"), content)
                        self.assert_unchanged(directory)

    def test_makefile_update_keeps_gitignore(self):
        # makefile を更新しても、一覧が同じなら書き換えない。
        directory = LEAVES[0]
        self.leaf(directory)
        self.source("one")
        self.make(directory)
        gitignore = self.root / directory / ".gitignore"
        before = gitignore.stat().st_mtime_ns
        later = gitignore.stat().st_mtime + 2
        os.utime(self.root / directory / "makepart.mk", (later, later))
        self.make(directory)
        self.assertEqual(gitignore.stat().st_mtime_ns, before)

    def test_git_status_shows_no_imported_sources(self):
        """.gitignore 自身と引き込んだソースが、git status に出ない。"""
        git = [shutil.which("git"), "-C", self.root.as_posix()]
        subprocess.run([*git, "init", "-q"], check=True)
        self.write(".gitignore", "/framework/\nobj/\nbin/\nlib/\n")
        for directory in LEAVES:
            self.leaf(directory)
        self.source("one")

        def status():
            return subprocess.run([*git, "status", "--porcelain", "--untracked-files=all"],
                                  check=True, stdout=subprocess.PIPE, encoding="utf-8").stdout

        before = status()
        for directory in LEAVES:
            self.make(directory)
            self.assertTrue((self.root / directory / "one.c").is_file())
        self.assertEqual(status(), before)

    def test_saved_list_is_not_a_build_input(self):
        # MAKEFILE_LIST に残ると、IDENT のソース一覧の前提条件になる。
        directory = LEAVES[0]
        self.leaf(directory)
        self.source("one")
        self.make(directory)
        self.write(directory + "/makelocal.mk",
                   ".PHONY: inspect\ninspect:\n\t@printf '%s\\n' '$(MAKEFILE_LIST)' '$(_MAKEFW_GITIGNORE_SAVED)'\n")
        output = self.make(directory, "inspect").splitlines()
        self.assertEqual(output[1], "v2 one.c")
        self.assertIn("_gitignore.mk", output[0])
        self.assertNotIn(self.saved_list(directory).name, output[0])

    def test_empty_list_removes_gitignore(self):
        for directory in LEAVES:
            for goal in ("build", "_test_build"):
                with self.subTest(directory=directory, goal=goal):
                    shutil.rmtree(self.root / directory, ignore_errors=True)
                    self.leaf(directory)
                    self.source("one")
                    self.make(directory)
                    self.assertEqual(self.ignored(directory), [SELF, "/one.c"])
                    self.remove_source(directory, "one")
                    self.assert_unchanged(directory, "-n", goal)
                    self.make(directory, goal)
                    self.assertFalse((self.root / directory / ".gitignore").exists())
                    self.assertFalse((self.root / directory / "obj/.gitignore_list.mk").exists())
                    self.assert_unchanged(directory, goal)

                    # 同じ名前を引き込み直すと、作り直す。
                    self.source("one")
                    self.make(directory, goal)
                    self.assertEqual(self.ignored(directory), [SELF, "/one.c"])

    def test_handwritten_gitignore(self):
        for directory in LEAVES:
            with self.subTest(directory=directory):
                shutil.rmtree(self.root / EXTERNAL, ignore_errors=True)
                self.leaf(directory)
                # 一部だけが一致する行は、makefw が作った印と見なさない。
                content = "*.log\n/.gitignore.bak\n#/.gitignore\n"
                gitignore = self.write(directory + "/.gitignore", content)
                self.make(directory)
                self.assert_unchanged(directory)
                self.make(directory, "clean")
                self.assertEqual(gitignore.read_text(encoding="utf-8"), content)

                # 引き込みを始めると、上書きする。
                self.source("one")
                self.make(directory)
                self.assertEqual(self.ignored(directory), [SELF, "/one.c"])

    def test_clean_removes_gitignore(self):
        for directory in LEAVES:
            with self.subTest(directory=directory):
                self.leaf(directory)
                self.source("one")
                self.make(directory)
                self.assert_unchanged(directory, "-n", "clean")
                self.make(directory, "clean")
                for name in (".gitignore", "one.c", "obj"):
                    self.assertFalse((self.root / directory / name).exists(), name)
                self.make(directory)
                self.assertEqual(self.ignored(directory), [SELF, "/one.c"])
                self.saved_list(directory)

                # clean を同じ make で実行すると、解析のときにある .gitignore が、ビルドの前に消える。
                self.make(directory, "clean", "build", jobs=())
                self.assertEqual(self.ignored(directory), [SELF, "/one.c"])
                self.assertTrue((self.root / directory / "one.c").is_file())
                self.assert_unchanged(directory)

                # 引き込みがなくなった後の clean でも、makefw が作った .gitignore を消す。
                self.remove_source(directory, "one")
                self.make(directory, "clean")
                self.assertFalse((self.root / directory / ".gitignore").exists())

    def test_failed_replacement_is_retried(self):
        directory = LEAVES[0]
        self.leaf(directory)
        self.source("one")
        self.make(directory)
        content = self.saved_list(directory).read_text(encoding="utf-8")
        self.source("two")

        # .gitignore を作る一時ファイルの作成を失敗させる。
        # Git for Windows の bin/bash.exe は、起動のたびに /usr/bin などを PATH の先頭へ加えるため、
        # PATH の先頭に偽の mktemp を置いても使われない。複製した makefile の中のコマンドを変える。
        # makefile の更新を作り直しの契機にしないように、更新時刻は元に戻す。
        rules = self.home / "makefiles/_gitignore.mk"
        original = rules.read_bytes()
        stamp = rules.stat()
        self.assertEqual(original.count(b"$$(mktemp "), 1)

        def replace_rules(content):
            rules.write_bytes(content)
            os.utime(rules, ns=(stamp.st_atime_ns, stamp.st_mtime_ns))

        replace_rules(original.replace(b"$$(mktemp ", b"$$(false "))
        result = self.run_make(directory)
        replace_rules(original)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(self.saved_list(directory).read_text(encoding="utf-8"), content)

        self.make(directory)
        self.assertEqual(self.ignored(directory), [SELF, "/one.c", "/two.c"])

    def test_output_sync_option_is_not_dry_run(self):
        # MAKEFLAGS の先頭の語が -Oline のとき、n を含むが、-n ではない。-j があると先頭の語にならない。
        directory = LEAVES[0]
        self.leaf(directory)
        self.source("one")
        self.make(directory, "-Oline", self.gitignore_goal(directory), jobs=())
        self.assertIn("one.c", self.saved_list(directory).read_text(encoding="utf-8"))

    def gitignore_goal(self, directory):
        """.gitignore だけを作るゴールを加え、その名前を返す。"""
        self.write(directory + "/makelocal.mk",
                   ".PHONY: gitignore_only\ngitignore_only: ; "
                   "@$(if $(_MAKEFW_GITIGNORE_ACTION),$(MAKE) --no-print-directory _makefw_update_gitignore,:)\n")
        return "gitignore_only"

    def test_windows_configuration_switch(self):
        """ビルド構成 (obj/<CRT>) を切り替えても、.gitignore が一覧と一致する。

        Linux では Windows の分岐を選び、コンパイラを使わない .gitignore の規則だけを実行する。
        Linux には Windows の分岐がパスの変換に使う cygpath がないため、配置先に空白を含めず、
        include パスを加える app の外で実行する。
        """
        directory = "sample/src/probe"
        if os.name != "nt":
            self.create_workspace("makefw-gitignore-")
            self.env.update(PLATFORM="Windows", MAKEFW_TARGET_ARCH="windows_x64", MAKEFW_BASH_PATH=BASH,
                            MAKEFW_CL_PATH="unused", MAKEFW_DOTNET_PATH="unused")
        self.leaf(directory, "../../../" + EXTERNAL)
        goal = self.gitignore_goal(directory)

        def switch(crt):
            arguments = (goal, "CONFIG=Debug", f"MSVC_CRT={crt}")
            self.make(directory, *arguments)
            self.assertEqual(self.ignored(directory), self.expected())
            self.assert_unchanged(directory, *arguments)

        self.source("one")
        switch("shared")
        self.source("two")
        switch("static")
        (self.root / EXTERNAL / "two.c").unlink()
        switch("shared")
        switch("static")
        for name in ("mdd", "mtd"):
            self.assertTrue((self.root / directory / "obj" / name).is_dir(), name)

    def test_long_list(self):
        # MSYS の sh.exe が切り詰める長さ (約 8,186 文字) を超える一覧にする。
        # .gitignore へ書く一覧は環境変数で渡すため、Windows の環境変数の上限 (32,767 文字) には収める。
        # see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
        # see: https://learn.microsoft.com/en-us/windows/win32/api/processenv/nf-processenv-setenvironmentvariablew
        directory = LEAVES[0]
        self.leaf(directory)
        for index in range(400):
            self.source(f"imported_source_with_a_long_descriptive_name_{index:04d}")
        goal = self.gitignore_goal(directory)
        self.make(directory, goal)
        self.assertEqual(self.ignored(directory), self.expected())
        self.assertGreater(self.saved_list(directory).stat().st_size, 16384)
        self.assert_unchanged(directory, goal)

        # 一覧の末尾の 1 件だけを変えて、末尾まで比べていることを確かめる。
        (self.root / EXTERNAL / "imported_source_with_a_long_descriptive_name_0399.c").unlink()
        self.make(directory, goal)
        self.assertEqual(self.ignored(directory), self.expected())
        self.assert_unchanged(directory, goal)

    def test_special_characters_round_trip(self):
        """makefile の構文で意味を持つ文字を含む名前を、保存して読み直しても同じ一覧になる。

        名前を環境変数で渡し、_gitignore.mk だけを読み込む。make は、これらの文字を含む名前の
        一部をターゲットとして扱えないため、配置の規則までは作らない。
        """
        shell = BASH.replace("\\", "/")
        self.write("probe/makefile", f"""SHELL := {shell}
.DEFAULT_GOAL := build
include $(subst $(_empty) ,\\ ,$(MAKEFW_HOME))/makefiles/_path_functions.mk
_makefw_pack_path_roots =
should_skip =
OBJDIR := obj
CP_SRCS := $(value RAW_NAMES)
notdir_names = $(notdir $(CP_SRCS))
include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_gitignore.mk)
$(OBJDIR):
	@mkdir -p $@
.PHONY: build
build:
""")
        samples = ["a$b.c", "a$$b.c", "a$(b).c", "a#b.c", "a b.c", "a%b.c", "a%20b.c", "a%2520b.c", "a%24b.c"]
        if os.name != "nt":
            # Windows では \ がディレクトリの区切りになり、名前に含められない。
            samples.append("a\\#b.c")
        previous = None
        for names in samples:
            with self.subTest(names=names):
                self.env["RAW_NAMES"] = names
                self.make("probe")
                self.assertEqual(self.ignored("probe"), [SELF] + ["/" + name for name in names.split()])
                saved = self.saved_list("probe").read_text(encoding="utf-8")
                self.assertNotEqual(saved, previous)
                previous = saved
                self.assert_unchanged("probe")


if __name__ == "__main__":
    unittest.main()
