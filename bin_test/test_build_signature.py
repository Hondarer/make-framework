#!/usr/bin/env python3
"""ビルド署名に app、makefw、testfw の入力が含まれることを、空白を含む一時ワークスペースで確認する。

app の入力は Git の一覧から求めるため、ワークスペースを Git のリポジトリにする。
"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

# Windows の subprocess は System32 を PATH より先に探すため、名前だけで起動すると
# WSL の bash.exe を選ぶことがある。PATH 上の bash (Git Bash など) を明示して使う。
# see: https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw
BASH = shutil.which("bash") or "bash"

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]

# testfw の list_signature_scripts.sh の代わりに、bin_internal/ 直下のスクリプトを出力する。
LIST_SIGNATURE_SCRIPTS = """#!/bin/bash
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || exit
for path in "$script_dir"/*.py "$script_dir"/*.sh; do
    [ -f "$path" ] && printf '%s\\n' "$path"
done | LC_ALL=C sort
"""


class BuildSignatureTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="makefw signature ")
        self.addCleanup(temp.cleanup)
        self.outside = Path(temp.name).resolve()
        self.root = self.outside / "workspace space"
        for directory in ("makefiles", "bin_internal"):
            shutil.copytree(MAKEFW / directory, self.root / "framework/makefw" / directory)
        self.write(".workspaceRoot", "")
        self.write("app/tested/makefile", "")
        self.write("app/tested/prod/libsrc/tested.c", "int tested(void) { return 1; }\n")
        self.write("app/tested/test/makefile", "")
        self.write("app/untested/makefile", "")
        self.write("app/untested/prod/libsrc/untested.c", "int untested(void) { return 1; }\n")
        self.env = {
            key: value for key, value in os.environ.items()
            if not key.startswith(("MAKEFW_", "GIT_"))
            and key not in ("WORKSPACE_DIR", "CONFIG", "CFLAGS", "CXXFLAGS", "LDFLAGS", "DEFINES", "LIBS")
        }
        self.env["MAKEFW_ASSURED_ACTIVE"] = "0"
        # 利用者の Git の設定 (無視するファイルの一覧など) に結果を左右されないようにする。
        # see: https://git-scm.com/docs/git-config#ENVIRONMENT
        self.env.update(GIT_CONFIG_GLOBAL=self.write("gitconfig", "[user]\n\tname = test\n\temail = test@example.invalid\n").as_posix(),
                        GIT_CONFIG_NOSYSTEM="1")
        self.write(".gitignore", "/gitconfig\nobj/\nlib/\n")
        self.git("init", "-q")

    def git(self, *arguments, cwd=None):
        subprocess.run([shutil.which("git"), *arguments], cwd=cwd or self.root, env=self.env, check=True, timeout=60)

    def write(self, path, content):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        with open(target, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(content)
        return target

    def write_testfw(self):
        self.write("framework/testfw/makefile", "")
        self.write("framework/testfw/bin_internal/list_signature_scripts.sh", LIST_SIGNATURE_SCRIPTS)
        self.write("framework/testfw/bin_internal/results.py", "print('result')\n")
        self.write("framework/testfw/libsrc/mock/mock.cc", "int mock() { return 0; }\n")
        self.write("framework/testfw/libsrc/mock/obj/mock.o", "object\n")
        self.write("framework/testfw/include/testfw.h", "#define TESTFW 1\n")
        self.write("framework/testfw/gtest/TARGET_GTEST_VERSION", "1.0.0\n")

    def run_signature(self, app, mode):
        return subprocess.run(
            [BASH, str(self.root / "framework/makefw/bin_internal/resolve_app_deps.sh"),
             "--signature", (self.root / "app" / app).as_posix(), mode],
            env=self.env, capture_output=True, encoding="utf-8", timeout=60,
        )

    def signature(self, app, mode):
        result = self.run_signature(app, mode)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        lines = result.stdout.splitlines()
        signature = next(line for line in lines if line.startswith("BUILD_SIGNATURE="))
        entries = [line.split("\t")[0] for line in lines if "\t" in line]
        return signature, entries

    def test_shared_input_is_hashed_once(self):
        self.write("app/tested/appdeps.mk", "APP_DEPS := untested\n")
        self.write("Directory.Build.props", "<Project />\n")
        # Git for Windows の bin/bash.exe は、起動のたびに /usr/bin などを PATH の先頭へ加える。
        # PATH の先頭に置いた偽のコマンドは使われないため、BASH_ENV が読み込ませる関数で差し替える。
        # see: https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html
        # sha256sum へ渡すパスの一覧 (xargs の標準入力) を記録し、処理はそのまま行う。
        functions = self.write("functions.sh", 'xargs() { tee -a "$HASH_CALLS" | command xargs "$@"; }\n')
        calls = self.root / "hash-calls"
        self.env.update(BASH_ENV=functions.as_posix(), HASH_CALLS=calls.as_posix())
        before, entries = self.signature("tested", "build")
        hashed = calls.read_text(encoding="utf-8").split("\0")
        self.assertEqual(1, sum(path.endswith("/Directory.Build.props") for path in hashed))
        self.assertIn("Directory.Build.props", entries)
        self.write("Directory.Build.props", "<Project><!-- changed --></Project>\n")
        after, _ = self.signature("tested", "build")
        self.assertNotEqual(before, after)

    def assert_changes_signature(self, app, change):
        """change の実行で、build と test の署名が変わる。変更後の build の入力の一覧を返す。"""
        before = [self.signature(app, mode)[0] for mode in ("build", "test")]
        change()
        after = [self.signature(app, mode) for mode in ("build", "test")]
        for old, new in zip(before, after):
            self.assertNotEqual(old, new[0])
        return after[0][1]

    def test_any_file_listed_by_git_changes_signature(self):
        self.write("app/tested/appdeps.mk", "APP_DEPS := untested\n")
        names = ("prod/libsrc/lexer.l", "prod/libsrc/parser.y", "prod/libsrc/exports.map", "prod/src/tool/app.ico",
                 "prod/Makefile.txt", "prod/bin/run", "test/src/data/expected.bin",
                 "prod/libsrc/名前 with space.dat")
        for app in ("tested", "untested"):
            for name in names:
                with self.subTest(app=app, name=name):
                    path = f"app/{app}/{name}"
                    # 未追跡のファイルの追加と、中身の変化
                    self.assertIn(path, self.assert_changes_signature("tested", lambda: self.write(path, "one\n")))
                    self.assert_changes_signature("tested", lambda: self.write(path, "two\n"))
        # 登録しても、中身が同じなら変わらない。
        before, _ = self.signature("tested", "build")
        self.git("add", ".")
        self.assertEqual(before, self.signature("tested", "build")[0])
        # 登録済みのファイルを、作業ツリーからだけ消す。
        for name in names:
            with self.subTest(deleted=name):
                path = self.root / "app/untested" / name
                self.assertNotIn(f"app/untested/{name}", self.assert_changes_signature("tested", path.unlink))

    def test_files_outside_of_prod_and_test_do_not_change_signature(self):
        before, _ = self.signature("tested", "test")
        self.write("app/tested/docs/usage.md", "usage\n")
        self.write("app/tested/README.md", "readme\n")
        self.write("app/tested/prod/libsrc/obj/tested.o", "object\n")
        self.assertEqual(before, self.signature("tested", "test")[0])

    def test_markdown_changes_only_build_signature(self):
        """.md の変化は、make の判定 (build) を変え、make test の判定 (test) を変えない。"""
        self.write("app/tested/appdeps.mk", "APP_DEPS := untested\n")
        for path in ("app/tested/prod/README.md", "app/tested/test/src/data/notes.md", "app/untested/prod/docs/USAGE.MD"):
            for content in ("one\n", "two\n"):
                with self.subTest(path=path, content=content):
                    build_before, _ = self.signature("tested", "build")
                    test_before, _ = self.signature("tested", "test")
                    self.write(path, content)
                    build_after, build_entries = self.signature("tested", "build")
                    test_after, test_entries = self.signature("tested", "test")
                    self.assertNotEqual(build_before, build_after)
                    self.assertIn(path, build_entries)
                    self.assertEqual(test_before, test_after)
                    self.assertNotIn(path, test_entries)

    def test_products_change_only_test_signature(self):
        """依存先の依存先までのプログラムと共有ライブラリの変化は、test の判定だけを変える。"""
        # 実際の app と同じく、成果物のディレクトリは Git が無視する。
        self.write(".gitignore", "/gitconfig\nobj/\nlib/\ncbin/\n")
        self.write("app/tested/appdeps.mk", "APP_DEPS := untested\n")
        self.write("app/untested/appdeps.mk", "APP_DEPS := base\n")
        self.write("app/base/makefile", "")
        listed = ("app/tested/prod/cbin/tested-test", "app/tested/prod/cbin/tested.exe",
                  "app/untested/prod/lib/libuntested.so", "app/base/prod/lib/base.dll")
        excluded = (
            "app/untested/prod/lib/libuntested.a", "app/untested/prod/lib/untested.lib",
            "app/untested/prod/lib/untested.exp", "app/tested/prod/cbin/tested.pdb", "app/tested/prod/cbin/tested.ilk",
            "app/tested/prod/cbin/tested.exe.warn", "app/base/prod/lib/base.ident.txt", "app/base/prod/lib/BASE.PDB",
        )
        build, _ = self.signature("tested", "build")
        test, _ = self.signature("tested", "test")
        for path in (*listed, *excluded):
            self.write(path, "first\n")
        self.assertEqual(build, self.signature("tested", "build")[0])
        after, entries = self.signature("tested", "test")
        self.assertNotEqual(test, after)
        for path in listed:
            self.assertIn(path, entries)
        for path in excluded:
            self.assertNotIn(path, entries)
        # 作り直して内容だけが変わった場合
        for path in listed:
            with self.subTest(path=path):
                test = after
                self.write(path, "rebuilt\n")
                self.assertEqual(build, self.signature("tested", "build")[0])
                after, _ = self.signature("tested", "test")
                self.assertNotEqual(test, after)
        for path in excluded:
            self.write(path, "rebuilt\n")
        self.assertEqual(after, self.signature("tested", "test")[0])

    def test_ignored_build_input_changes_signature(self):
        """Git が無視するファイルも、ビルドの入力の種類なら調べる。"""
        self.write("app/tested/prod/include/.gitignore", "vendor.h\n")
        path = "app/tested/prod/include/vendor.h"
        self.assertIn(path, self.assert_changes_signature("tested", lambda: self.write(path, "#define ONE 1\n")))
        self.assert_changes_signature("tested", lambda: self.write(path, "#define TWO 2\n"))

    def test_missing_gitignore_changes_signature(self):
        """.gitignore だけが消えると、引き込んだソースが無視されなくなったことを検出する。"""
        self.write("app/tested/test/src/probe/tested.c", "int tested(void) { return 1; }\n")
        gitignore = self.write("app/tested/test/src/probe/.gitignore", "/.gitignore\n/tested.c\n")
        before, entries = self.signature("tested", "build")
        self.assertIn("app/tested/test/src/probe/tested.c", entries)
        self.assertNotIn("app/tested/test/src/probe/.gitignore", entries)
        gitignore.unlink()
        self.assertNotEqual(before, self.signature("tested", "build")[0])

    def test_links_and_nested_repository(self):
        """リンク先が通常のファイルのリンクだけを調べる。登録の有無で扱いを変えない。"""
        source = "app/tested/prod/libsrc"
        links = {"valid.dat": "tested.c", "broken.dat": "missing.dat", "directory.dat": "nested"}
        self.write(f"{source}/nested/value.dat", "value\n")
        try:
            for name, target in links.items():
                (self.root / source / name).symlink_to(target, target_is_directory=target == "nested")
        except OSError as error:
            # see: https://docs.python.org/3/library/os.html#os.symlink
            self.skipTest(f"[Privilege] シンボリック リンクを作れません: {error}")
        inner = self.root / source / "inner"
        inner.mkdir()
        self.git("init", "-q", cwd=inner)
        self.write(f"{source}/inner/inner.dat", "inner\n")
        self.git("add", ".", cwd=inner)
        self.git("commit", "-q", "-m", "inner", cwd=inner)
        signatures = []
        for registered in (False, True):
            with self.subTest(registered=registered):
                if registered:
                    self.git("-c", "advice.addEmbeddedRepo=false", "add", ".")
                signature, entries = self.signature("tested", "build")
                signatures.append(signature)
                self.assertIn(f"{source}/valid.dat", entries)
                self.assertIn(f"{source}/nested/value.dat", entries)
                for name in ("broken.dat", "directory.dat", "inner", "inner/", "inner/inner.dat"):
                    self.assertNotIn(f"{source}/{name}", entries)
        self.assertEqual(signatures[0], signatures[1])

    def test_failure_of_hash_stops_signature(self):
        """4 つに分けた sha256sum の 1 つだけが失敗しても、失敗を返し、一時ファイルを残さない。"""
        temporary = self.outside / "temporary"
        temporary.mkdir()
        # 一覧にあるファイルの 1 つを、読む直前に消した状態を作る。
        functions = self.write("functions.sh", 'xargs() { rm -f "$REMOVED_INPUT"; command xargs "$@"; }\n')
        removed = self.write("app/tested/prod/libsrc/removed.dat", "removed\n")
        self.env.update(BASH_ENV=functions.as_posix(), REMOVED_INPUT=removed.as_posix(),
                        TMPDIR=temporary.as_posix())
        result = self.run_signature("tested", "build")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("BUILD_SIGNATURE=", result.stdout)
        self.assertEqual([], list(temporary.iterdir()))

    def test_submodule(self):
        """app がサブモジュールでも、その中のファイルを調べる。"""
        source = self.outside / "module"
        source.mkdir()
        self.git("init", "-q", cwd=source)
        for name in ("makefile", "prod/libsrc/exports.map"):
            path = source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("# first\n", encoding="utf-8", newline="\n")
        self.git("add", ".", cwd=source)
        self.git("commit", "-q", "-m", "first", cwd=source)
        self.git("-c", "protocol.file.allow=always", "submodule", "--quiet", "add", source.as_posix(), "app/module")
        self.write("app/tested/appdeps.mk", "APP_DEPS := module\n")
        path = "app/module/prod/libsrc/exports.map"
        for app in ("module", "tested"):
            with self.subTest(app=app):
                self.assertIn(path, self.assert_changes_signature(app, lambda: self.write(path, f"# {app}\n")))
                other = f"app/module/prod/{app}.dat"
                self.assertIn(other, self.assert_changes_signature(app, lambda: self.write(other, "new\n")))

    def assert_git_unavailable(self):
        for mode in ("build", "test"):
            with self.subTest(mode=mode):
                result = self.run_signature("tested", mode)
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stderr, "Warning: Git cannot list the files of app/tested.\n")
                self.assertNotIn("BUILD_SIGNATURE=", result.stdout)

    def test_git_command_is_missing(self):
        # PATH の先頭に置いた偽のコマンドは Git for Windows の bash では使われないため、関数で差し替える。
        functions = self.write("functions.sh", "git() { return 127; }\n")
        self.env["BASH_ENV"] = functions.as_posix()
        self.assert_git_unavailable()

    def test_outside_of_git_work_tree(self):
        (self.root / ".git").rename(self.outside / "moved.git")
        # 一時ディレクトリの上位にある Git の作業ツリーを探させない。
        self.env["GIT_CEILING_DIRECTORIES"] = self.outside.as_posix()
        self.assert_git_unavailable()

    def test_owner_of_work_tree_is_different(self):
        # Git 自身のテストが使う変数で、作業ツリーの所有者が違う場合の動作にする。
        # see: https://github.com/git/git/blob/master/t/t0033-safe-directory.sh
        self.env["GIT_TEST_ASSUME_DIFFERENT_OWNER"] = "1"
        self.assert_git_unavailable()
        config = self.write("gitconfig", "[safe]\n\tdirectory = *\n")
        self.assertTrue(config.is_file())
        self.signature("tested", "build")

    def test_ignored_by_outer_work_tree(self):
        (self.root / ".git").rename(self.outside / "moved.git")
        self.git("init", "-q", cwd=self.outside)
        self.signature("tested", "build")
        (self.outside / ".gitignore").write_text("/workspace space/\n", encoding="utf-8", newline="\n")
        self.assert_git_unavailable()

    def test_dependency_without_git(self):
        """依存先の app だけが Git の一覧にない場合も、前回と比べない。"""
        self.write("app/tested/appdeps.mk", "APP_DEPS := untested\n")
        self.write(".gitignore", "/gitconfig\n/app/untested/\n")
        result = self.run_signature("tested", "build")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stderr, "Warning: Git cannot list the files of app/untested.\n")

    def test_namespace_lists_change_signature(self):
        for name in ("public_symbols.txt", "public_api_macros.txt"):
            with self.subTest(name=name):
                path = f"app/tested/prod/{name}"
                self.write(path, "demo_open\n")
                before, entries = self.signature("tested", "build")
                self.assertIn(path, entries)
                self.write(path, "demo_open\ndemo_close\n")
                after, _ = self.signature("tested", "build")
                self.assertNotEqual(before, after)

    def test_dependency_content_change_with_restored_timestamp(self):
        self.write("app/tested/appdeps.mk", "APP_DEPS := untested\n")
        dependency = self.root / "app/untested/prod/libsrc/untested.c"
        original_stat = dependency.stat()
        before, _ = self.signature("tested", "build")
        content = dependency.read_bytes()
        dependency.write_bytes(content.replace(b"return 1", b"return 2"))
        os.utime(dependency, ns=(original_stat.st_atime_ns, original_stat.st_mtime_ns))
        self.assertEqual(original_stat.st_size, dependency.stat().st_size)
        after, _ = self.signature("tested", "build")
        self.assertNotEqual(before, after)

    def test_debug_compression_changes_build_and_test_signatures(self):
        for mode in ("build", "test"):
            with self.subTest(mode=mode):
                self.env.pop("MAKEFW_GCC_DEBUG_COMPRESSION", None)
                before, _ = self.signature("untested", mode)
                self.env["MAKEFW_GCC_DEBUG_COMPRESSION"] = "zlib"
                after, _ = self.signature("untested", mode)
                self.assertNotEqual(before, after)

    def test_makefw_inputs_change_all_signatures(self):
        for app in ("tested", "untested"):
            for mode in ("build", "test"):
                with self.subTest(app=app, mode=mode):
                    _, entries = self.signature(app, mode)
                    self.assertIn("framework/makefw/makefiles/__template.mk", entries)
                    self.assertIn("framework/makefw/makefiles/standard.manifest", entries)
                    self.assertIn("framework/makefw/bin_internal/resolve_app_deps.sh", entries)
                    self.assertIn("framework/makefw/bin_internal/msvc_compile.ps1", entries)

        for path in ("framework/makefw/makefiles/_flags.mk", "framework/makefw/bin_internal/normalize_paths.sh",
                     "framework/makefw/bin_internal/msvc_compile.ps1"):
            for app in ("tested", "untested"):
                with self.subTest(path=path, app=app):
                    before, _ = self.signature(app, "build")
                    with open(self.root / path, "a", encoding="utf-8", newline="\n") as handle:
                        handle.write("# changed\n")
                    after, _ = self.signature(app, "build")
                    self.assertNotEqual(before, after)

    def test_makefw_subdirectories_and_other_files_do_not_change_signature(self):
        before, _ = self.signature("untested", "build")
        self.write("framework/makefw/bin_internal/__pycache__/helper.cpython-311.pyc", "cache\n")
        self.write("framework/makefw/bin_internal/notes.txt", "notes\n")
        self.write("framework/makefw/bin/sync.sh", "echo sync\n")
        after, entries = self.signature("untested", "build")
        self.assertEqual(before, after)
        self.assertNotIn("framework/makefw/bin_internal/notes.txt", entries)

    def test_testfw_inputs_change_both_signatures(self):
        self.write_testfw()
        for mode in ("build", "test"):
            with self.subTest(mode=mode):
                _, entries = self.signature("tested", mode)
                self.assertIn("framework/testfw/makefile", entries)
                self.assertIn("framework/testfw/bin_internal/results.py", entries)
                self.assertIn("framework/testfw/libsrc/mock/mock.cc", entries)
                self.assertIn("framework/testfw/include/testfw.h", entries)
                self.assertIn("framework/testfw/gtest/TARGET_GTEST_VERSION", entries)
                self.assertNotIn("framework/testfw/libsrc/mock/obj/mock.o", entries)

        for path in ("framework/testfw/bin_internal/results.py", "framework/testfw/libsrc/mock/mock.cc",
                     "framework/testfw/include/testfw.h", "framework/testfw/gtest/TARGET_GTEST_VERSION"):
            for mode in ("build", "test"):
                with self.subTest(path=path, mode=mode):
                    before, _ = self.signature("tested", mode)
                    with open(self.root / path, "a", encoding="utf-8", newline="\n") as handle:
                        handle.write("// changed\n")
                    after, _ = self.signature("tested", mode)
                    self.assertNotEqual(before, after)

    def test_generated_files_do_not_change_signature(self):
        self.write_testfw()
        before, _ = self.signature("tested", "test")
        self.write("framework/testfw/libsrc/mock/obj/mock.o", "rebuilt\n")
        self.assertEqual(before, self.signature("tested", "test")[0])

    def test_app_without_tests_ignores_testfw(self):
        self.write_testfw()
        before, entries = self.signature("untested", "build")
        self.assertFalse([entry for entry in entries if entry.startswith("framework/testfw/")])
        self.write("framework/testfw/libsrc/mock/mock.cc", "int mock() { return 1; }\n")
        self.assertEqual(before, self.signature("untested", "build")[0])

    def test_signature_without_testfw(self):
        _, entries = self.signature("tested", "test")
        self.assertIn("app/tested/prod/libsrc/tested.c", entries)
        self.assertFalse([entry for entry in entries if entry.startswith("framework/testfw/")])

    def test_quicktest_shares_signature_with_test(self):
        self.env.pop("TESTFW_QUICKTEST", None)
        build_before, _ = self.signature("tested", "build")
        test_before, _ = self.signature("tested", "test")
        self.env["TESTFW_QUICKTEST"] = "1"
        build_after, _ = self.signature("tested", "build")
        test_after, _ = self.signature("tested", "test")
        self.assertEqual(build_before, build_after)
        self.assertEqual(test_before, test_after)


if __name__ == "__main__":
    unittest.main()
