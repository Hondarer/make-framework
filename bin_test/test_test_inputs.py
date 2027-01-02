#!/usr/bin/env python3
"""テストの実行の入力の一覧 (resolve_app_deps.sh --test-inputs) を、空白を含む一時ワークスペースで確認する。

テストのデータは Git の一覧から求めるため、ワークスペースを Git のリポジトリにする。
"""

import hashlib
import os
from pathlib import Path
import re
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

# 一覧の 1 行の形。"<SHA-256>  <ワークスペースからの相対パス>"
LINE = re.compile(r"([0-9a-f]{64})  (.+)")

# 成果物 (cbin/、lib/)、テストの実行ファイル (bin/)、一時的なデータ (*.tmp)、生成したヘッダーを無視する。
GITIGNORE = "/gitconfig\n/functions.sh\nobj/\nbin/\nlib/\ncbin/\n*.tmp\ngenerated.h\n"

# setUp が作るファイル。app/top は app/middle に、app/middle は app/bottom に依存する。
FILES = {
    "app/top/makefile": "",
    "app/top/appdeps.mk": "APP_DEPS := middle\n",
    "app/top/prod/libsrc/top.c": "int top(void) { return 1; }\n",
    "app/top/prod/config/sample.jsonc": "{ \"value\": 1 }\n",
    "app/top/test/makefile": "",
    "app/top/test/src/aTest/aTest.cc": "int main() { return 0; }\n",
    "app/top/test/src/aTest/data/ca.pem": "ca\n",
    "app/top/test/src/aTest/bin/aTest": "program\n",
    "app/middle/makefile": "",
    "app/middle/appdeps.mk": "APP_DEPS := bottom\n",
    "app/middle/prod/include/middle.h": "#define MIDDLE 1\n",
    "app/middle/test/data/input.json": "{}\n",
    "app/bottom/makefile": "",
    "app/bottom/prod/include/bottom.h": "#define BOTTOM 1\n",
    "app/bottom/prod/lib/libbottom.so": "bottom\n",
    "app/other/makefile": "",
    "app/other/prod/data/other.dat": "other\n",
    "framework/testfw/makefile": "",
    "framework/testfw/libsrc/mock/mock.cc": "int mock() { return 0; }\n",
    "framework/testfw/lib/libmock_syslog.so": "mock\n",
    "framework/testfw/test/src/mockSyslogTest/mockSyslogTest.cc": "int main() { return 0; }\n",
    "framework/testfw/test/src/mockSyslogTest/data/message.txt": "message\n",
    "framework/testfw/test/src/mockSyslogTest/bin/mockSyslogTest": "program\n",
}

# FILES のうち、app/top のテストの入力になるもの。
TOP_INPUTS = (
    "app/top/prod/config/sample.jsonc",
    "app/top/test/src/aTest/data/ca.pem",
    "app/middle/prod/include/middle.h",
    "app/middle/test/data/input.json",
    "app/bottom/prod/include/bottom.h",
    "app/bottom/prod/lib/libbottom.so",
    "framework/testfw/lib/libmock_syslog.so",
)

# FILES のうち、testfw のテストの入力になるもの。
TESTFW_INPUTS = (
    "framework/testfw/test/src/mockSyslogTest/data/message.txt",
    "framework/testfw/lib/libmock_syslog.so",
)

# 除くファイルの表のデータの行の例。1 行目の種類と 2 行目の種類を、すべて並べる。
EXCLUDED_DATA = (
    "a.c", "a.cc", "a.cpp", "a.cxx", "a.h", "a.hh", "a.hpp", "a.hxx", "a.cs", "lexer.l", "parser.y",
    "app.rc", "messages.mc", "exports.def", "exports.map", "app.ico", "tool.csproj", "tool.sln",
    "build.props", "build.targets", "rules.mk", "makefile", "probe.filter.sh", "value.inject.txt",
    "README.md", ".gitignore", ".gitkeep", "Doxyfile", "Doxyfile.local",
)

# 大文字の名前の例。Windows では大文字と小文字だけが違う名前を同じディレクトリに置けないため、別のディレクトリに置く。
EXCLUDED_UPPER_CASE_DATA = (
    "Makefile", "UPPER.C", "RULES.MK", "TOOL.CSPROJ", "PROBE.FILTER.SH", "VALUE.INJECT.TXT",
    "NOTES.MD", ".GITKEEP", "DOXYFILE_EXTRA",
)

# 除く種類に似ているが、当てはまらない名前。データとして出す。
SIMILAR_DATA = (
    "makefile.txt", "rules.mkx", "source.c.json", "value.inject", "run.filter.sh.txt",
    "notes.md.txt", "gitignore", "MyDoxyfile",
)


class TestInputsTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="makefw test inputs ")
        self.addCleanup(temp.cleanup)
        self.outside = Path(temp.name).resolve()
        self.root = self.outside / "workspace space"
        for directory in ("makefiles", "bin_internal"):
            shutil.copytree(MAKEFW / directory, self.root / "framework/makefw" / directory)
        self.write(".workspaceRoot", "")
        self.write(".gitignore", GITIGNORE)
        for path, content in FILES.items():
            self.write(path, content)
        # 一時ファイルが残らないことを確かめるため、mktemp の作る場所を分ける。
        self.temporary = self.outside / "temporary"
        self.temporary.mkdir()
        self.env = {
            key: value for key, value in os.environ.items()
            if not key.startswith(("MAKEFW_", "GIT_"))
            and key not in ("WORKSPACE_DIR", "BASH_ENV")
        }
        # 利用者の Git の設定 (無視するファイルの一覧など) に結果を左右されないようにする。
        # see: https://git-scm.com/docs/git-config#ENVIRONMENT
        self.env.update(GIT_CONFIG_GLOBAL=self.write("gitconfig", "[user]\n\tname = test\n\temail = test@example.invalid\n").as_posix(),
                        GIT_CONFIG_NOSYSTEM="1", TMPDIR=self.temporary.as_posix())
        self.git("init", "-q")

    def git(self, *arguments, cwd=None):
        subprocess.run([shutil.which("git"), *arguments], cwd=cwd or self.root, env=self.env, check=True, timeout=60)

    def write(self, path, content):
        target = self.root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        with open(target, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(content)
        return target

    def path(self, relative):
        return (self.root / relative).as_posix()

    def run_inputs(self, *arguments):
        return subprocess.run(
            [BASH, str(self.root / "framework/makefw/bin_internal/resolve_app_deps.sh"), "--test-inputs", *arguments],
            env=self.env, capture_output=True, encoding="utf-8", timeout=60,
        )

    def inputs(self, directory):
        """directory で一覧を作り、{パス: SHA-256} を返す。行の形、パスの順、一時ファイルの後始末も確かめる。"""
        result = self.run_inputs(self.path(directory))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")
        lines = result.stdout.split("\n")
        self.assertEqual(lines.pop(), "", result.stdout)
        paths = []
        entries = {}
        for line in lines:
            match = LINE.fullmatch(line)
            self.assertIsNotNone(match, line)
            paths.append(match.group(2))
            entries[match.group(2)] = match.group(1)
        # UTF-8 のバイト列の順は、文字の番号の順と同じになる。LC_ALL=C の sort の順と比べられる。
        self.assertEqual(sorted(paths), paths)
        self.assertEqual(len(entries), len(paths))
        self.assertEqual([], list(self.temporary.iterdir()))
        return entries

    def expected(self, *paths):
        return {path: hashlib.sha256((self.root / path).read_bytes()).hexdigest() for path in paths}

    def assert_fails(self, *arguments, returncode=1, stderr=None):
        """失敗し、一覧を出さず、一時ファイルを残さない。returncode が None なら、0 以外であることだけを確かめる。"""
        result = self.run_inputs(*arguments)
        if returncode is None:
            self.assertNotEqual(result.returncode, 0, result.stderr)
        else:
            self.assertEqual(result.returncode, returncode, result.stderr)
        self.assertEqual(result.stdout, "")
        if stderr is not None:
            self.assertEqual(result.stderr, stderr)
        self.assertEqual([], list(self.temporary.iterdir()))
        return result

    def make_unreadable(self, path):
        if os.name == "nt":
            # 共有を許さずに開いたままにし、ほかのプログラムが読めない状態にする。
            # see: https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew
            import ctypes
            from ctypes import wintypes
            kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
            kernel32.CreateFileW.restype = wintypes.HANDLE
            kernel32.CreateFileW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                                             wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE)
            kernel32.CloseHandle.argtypes = (wintypes.HANDLE,)
            generic_read = 0x80000000
            open_existing = 3
            handle = kernel32.CreateFileW(str(path), generic_read, 0, None, open_existing, 0, None)
            if handle in (None, wintypes.HANDLE(-1).value):
                raise ctypes.WinError(ctypes.get_last_error())
            self.addCleanup(kernel32.CloseHandle, handle)
            return
        path.chmod(0)
        self.addCleanup(path.chmod, 0o644)
        try:
            with open(path, "rb"):
                pass
        except PermissionError:
            return
        self.skipTest("[Privilege] 管理者の権限では、権限を外してもファイルを読めます")

    def test_app_inputs_from_any_directory(self):
        """app と依存先の app (依存先の依存先も含む) の入力と testfw の共有ライブラリを、app のどの階層からも同じに出す。"""
        expected = self.expected(*TOP_INPUTS)
        for directory in ("app/top", "app/top/prod/libsrc", "app/top/test", "app/top/test/src/aTest"):
            with self.subTest(directory=directory):
                self.assertEqual(expected, self.inputs(directory))
        # 依存先の app の一覧は、その app から先だけを含む。
        self.assertEqual(self.expected("app/bottom/prod/include/bottom.h", "app/bottom/prod/lib/libbottom.so",
                                       "framework/testfw/lib/libmock_syslog.so"),
                         self.inputs("app/bottom"))

    def test_data_listed_by_git(self):
        """データは、prod/ と test/ の Git が無視しないファイルに限る。登録の有無で変わらない。"""
        added = ("app/top/prod/data/table.csv", "app/middle/test/src/mTest/data/expected.bin")
        for path in added:
            self.write(path, "data\n")
        for path in ("app/top/test/src/aTest/data/scratch.tmp", "app/top/docs/usage.txt", "app/top/notes.txt",
                     "app/other/test/data/other.dat"):
            self.write(path, "not listed\n")
        expected = self.expected(*TOP_INPUTS, *added)
        self.assertEqual(expected, self.inputs("app/top"))
        self.git("add", ".")
        self.assertEqual(expected, self.inputs("app/top"))

    def test_public_headers(self):
        """公開ヘッダーは、Git が無視する生成したヘッダーも含め、prod/include/ の .md 以外のすべてのファイルを出す。"""
        headers = ("app/top/prod/include/top.h", "app/middle/prod/include/generated.h",
                   "app/middle/prod/include/middle/detail.hpp", "app/bottom/prod/include/bottom.inc")
        for path in headers:
            self.write(path, "/* header */\n")
        # prod/include/ の外のヘッダーは、データから除く。
        self.write("app/top/prod/libsrc/top.h", "/* internal */\n")
        self.write("app/top/test/include/mock.h", "/* mock */\n")
        self.write("app/middle/prod/include/middle/detail.md", "detail\n")
        self.write("app/bottom/prod/include/NOTES.MD", "notes\n")
        self.assertEqual(self.expected(*TOP_INPUTS, *headers), self.inputs("app/top"))

    def test_programs_and_shared_libraries(self):
        """prod/cbin/ と prod/lib/ のファイルを出し、除くファイルの表の成果物の行を、大文字と小文字によらずに除く。"""
        listed = ("app/top/prod/cbin/top-test", "app/top/prod/cbin/top.exe", "app/middle/prod/lib/middle.dll",
                  "app/bottom/prod/lib/libbottom.so.1")
        excluded = (
            # .a、.lib、.exp
            "app/bottom/prod/lib/libbottom.a", "app/middle/prod/lib/middle.lib", "app/middle/prod/lib/middle.exp",
            "app/middle/prod/lib/EXTRA.LIB",
            # .pdb、.ilk、.warn、.ident を含む名前
            "app/top/prod/cbin/top.pdb", "app/top/prod/cbin/top.ilk", "app/top/prod/cbin/top.exe.warn",
            "app/bottom/prod/lib/libbottom.so.ident", "app/bottom/prod/lib/libbottom.ident.txt",
            "app/middle/prod/lib/MIDDLE.PDB",
        )
        for path in (*listed, *excluded):
            self.write(path, f"{path}\n")
        self.assertEqual(self.expected(*TOP_INPUTS, *listed), self.inputs("app/top"))

    def test_testfw_shared_libraries(self):
        """framework/testfw/lib/ は、.so と .dll だけを、app と testfw のどちらのテストにも出す。"""
        listed = ("framework/testfw/lib/mock_syslog.dll", "framework/testfw/lib/UPPER.SO")
        for path in (*listed, "framework/testfw/lib/libgtest.a", "framework/testfw/lib/gtest.lib",
                     "framework/testfw/lib/mock_syslog.pdb", "framework/testfw/lib/notes.txt"):
            self.write(path, f"{path}\n")
        self.assertEqual(self.expected(*TOP_INPUTS, *listed), self.inputs("app/top"))
        self.assertEqual(self.expected(*TESTFW_INPUTS, *listed), self.inputs("framework/testfw"))

    def test_testfw_tests(self):
        """testfw のテストは、framework/testfw/test/ のデータと testfw の共有ライブラリだけを、どの階層からも同じに出す。"""
        self.write("framework/testfw/test/makefile", "")
        self.write("framework/testfw/test/src/mockSyslogTest/data/scratch.tmp", "ignored\n")
        self.write("framework/testfw/docs/notes.txt", "notes\n")
        expected = self.expected(*TESTFW_INPUTS)
        for directory in ("framework/testfw", "framework/testfw/test", "framework/testfw/test/src/mockSyslogTest"):
            with self.subTest(directory=directory):
                self.assertEqual(expected, self.inputs(directory))

    def test_excluded_data(self):
        """除くファイルの表のデータの行を、大文字と小文字によらずに除く。似た名前は除かない。"""
        data = "app/top/test/src/aTest/data/"
        for name in EXCLUDED_DATA:
            self.write(data + name, "excluded\n")
        for name in EXCLUDED_UPPER_CASE_DATA:
            self.write("app/top/test/src/upper/" + name, "excluded\n")
        # prod/ と依存先の app でも除く。
        self.write("app/top/prod/libsrc/lexer.l", "%%\n")
        self.write("app/middle/test/data/README.md", "readme\n")
        listed = tuple(data + name for name in SIMILAR_DATA)
        for path in listed:
            self.write(path, "listed\n")
        self.assertEqual(self.expected(*TOP_INPUTS, *listed), self.inputs("app/top"))

    def test_symbolic_links(self):
        """リンクは、リンク先が通常のファイルのものだけを、リンク先の内容で出す。"""
        data = self.root / "app/top/test/src/aTest/data"
        lib = self.root / "app/bottom/prod/lib"
        self.write("app/top/test/src/aTest/data/sub/inner.txt", "inner\n")
        links = (
            (data / "link.pem", "ca.pem", False),
            (data / "directory-link", "sub", True),
            (data / "broken.pem", "missing.pem", False),
            (lib / "libalias.so", "libbottom.so", False),
            (lib / "include-link", "../include", True),
            (lib / "broken.so", "missing.so", False),
        )
        try:
            for link, target, is_directory in links:
                link.symlink_to(target, target_is_directory=is_directory)
        except OSError as error:
            # see: https://docs.python.org/3/library/os.html#os.symlink
            self.skipTest(f"[Privilege] シンボリック リンクを作れません: {error}")
        listed = ("app/top/test/src/aTest/data/link.pem", "app/top/test/src/aTest/data/sub/inner.txt",
                  "app/bottom/prod/lib/libalias.so")
        entries = self.inputs("app/top")
        self.assertEqual(self.expected(*TOP_INPUTS, *listed), entries)
        self.assertEqual(entries["app/top/test/src/aTest/data/ca.pem"], entries["app/top/test/src/aTest/data/link.pem"])

    def test_paths_with_spaces_and_japanese(self):
        """空白や日本語を含むパスも、ほかのパスと同じに扱う。"""
        listed = ("app/top/test/src/データ test/証明書 a.pem", "app/top/prod/cbin/ツール x.exe",
                  "app/middle/prod/include/公開 api.h")
        for path in listed:
            self.write(path, f"{path}\n")
        self.assertEqual(self.expected(*TOP_INPUTS, *listed), self.inputs("app/top/test/src/データ test"))

    def test_deleted_files(self):
        """Git に登録済みで作業ツリーにないファイルは、削除されたものとして出さない。"""
        paths = ("app/middle/test/data/old.pem", "app/top/prod/include/old.h")
        for path in paths:
            self.write(path, "old\n")
        self.git("add", ".")
        self.assertEqual(self.expected(*TOP_INPUTS, *paths), self.inputs("app/top"))
        for path in paths:
            (self.root / path).unlink()
        self.assertEqual(self.expected(*TOP_INPUTS), self.inputs("app/top"))

    def test_unreadable_file(self):
        """読めないファイルがあると、読み取りのエラーを表示し、終了コード 1 で終わる。"""
        path = self.write("app/middle/test/data/locked.pem", "locked\n")
        # 登録済みのファイルは、一覧を作るときに 1 個ずつ調べないため、内容を読む段階の失敗を確かめられる。
        self.git("add", ".")
        self.make_unreadable(path)
        result = self.assert_fails(self.path("app/top"))
        self.assertIn("locked.pem", result.stderr)

    def test_file_removed_before_reading(self):
        """一覧を作った後、読む前にファイルが消えると、終了コード 1 で終わる。"""
        # Git for Windows の bin/bash.exe は、起動のたびに /usr/bin などを PATH の先頭へ加える。
        # PATH の先頭に置いた偽のコマンドは使われないため、BASH_ENV が読み込ませる関数で差し替える。
        # see: https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html
        functions = self.write("functions.sh", 'xargs() { rm -f "$REMOVED_INPUT"; command xargs "$@"; }\n')
        removed = self.root / "app/middle/test/data/input.json"
        self.env.update(BASH_ENV=functions.as_posix(), REMOVED_INPUT=removed.as_posix())
        result = self.assert_fails(self.path("app/top"))
        self.assertIn("input.json", result.stderr)

    def assert_git_unavailable(self):
        self.assert_fails(self.path("app/top/test"), stderr="Warning: Git cannot list the files of app/top.\n")
        self.assert_fails(self.path("framework/testfw/test"),
                          stderr="Warning: Git cannot list the files of framework/testfw.\n")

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

    def test_dependency_without_git(self):
        """依存先の依存先の app だけが Git の一覧にない場合も、失敗する。"""
        self.write(".gitignore", GITIGNORE + "/app/bottom/\n")
        self.assert_fails(self.path("app/top"), stderr="Warning: Git cannot list the files of app/bottom.\n")

    def test_directories_outside_of_app_and_testfw(self):
        """app/<name> と framework/testfw の外のディレクトリは、失敗する。"""
        self.write("framework/testfw-extra/makefile", "")
        elsewhere = self.outside / "elsewhere"
        elsewhere.mkdir()
        for directory in (self.root, self.root / "app", self.root / "framework/makefw",
                          self.root / "framework/testfw-extra", elsewhere, self.root / "app/missing"):
            with self.subTest(directory=directory):
                self.assert_fails(directory.as_posix(), returncode=None)

    def test_argument_errors(self):
        for arguments in ((), ("",), (self.path("app/top"), "extra")):
            with self.subTest(arguments=arguments):
                self.assert_fails(*arguments, returncode=None)


if __name__ == "__main__":
    unittest.main()
