"""Exercise the MSVC compile source list through the actual make rules on any OS."""
import os
import pathlib
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest

BASH = shutil.which("bash") or "bash"


class MsvcCompileSourcesTest(unittest.TestCase):
    """Windows の MSVC コンパイルのルールを、PowerShell を記録用のスクリプトに置き換えて動かす。"""

    # 1 行のレシピへ一覧を展開すると MSYS の切り詰め (約 8,186 文字) を超える本数と長さにする。
    STATIC_SOURCES = [
        f'msvc_compile_source_with_a_deliberately_long_file_name_for_recipe_length_{index:03d}.c'
        for index in range(120)]
    GENERATED_SOURCES = ['gen/generated_first.c', 'gen/generated_second.c']

    def setUp(self):
        # 記録用のスクリプトは空白のない場所に置く (make の SHELL は空白を含むパスを扱えない)。
        tools = tempfile.TemporaryDirectory(prefix='msvc-compile-tools-')
        self.addCleanup(tools.cleanup)
        self.tools = pathlib.Path(tools.name)

    def prepare(self, prefix, sources=STATIC_SOURCES):
        """ワークスペースを作る。prefix に空白を含めると、CI と同じく空白を含むパスで動かす。"""
        home = pathlib.Path(__file__).resolve().parents[1]
        directory = tempfile.TemporaryDirectory(prefix=prefix)
        self.addCleanup(directory.cleanup)
        root = pathlib.Path(directory.name)
        for name in sources:
            (root / name).write_text('int x;\n', encoding='utf-8')

        # PowerShell の代わりに、渡された -Sources を作業ディレクトリの compiled へ記録する。
        # msvc_compile.ps1 と同じく、-ConditionFile の内容を、オブジェクトごとの .d に書く。
        recorder = self.tools / 'record-sources.py'
        recorder.write_text(
            'import pathlib\n'
            'import sys\n'
            'args = sys.argv[1:]\n'
            'value = lambda name: args[args.index(name) + 1]\n'
            'sources = value("-Sources").split()\n'
            'with open("compiled", "a", encoding="utf-8") as f:\n'
            '    f.write("\\n".join(sources) + "\\n")\n'
            'condition = pathlib.Path(value("-ConditionFile")).read_text(encoding="utf-8").strip()\n'
            'objdir = pathlib.Path(value("-ObjDir"))\n'
            'for source in sources:\n'
            '    stem = pathlib.Path(source).stem\n'
            '    (objdir / f"{stem}.d").write_text(f"_MAKEFW_COMPILED_CONFIG_{stem}.obj := {condition}\\n", encoding="utf-8")\n'
            '    (objdir / f"{stem}.obj").touch()\n'
            '(objdir / "sample.pdb").touch()\n',
            encoding='utf-8')
        # レシピのシェルに渡される -c の長さを作業ディレクトリの shell-lengths へ記録する。
        shell = self.tools / 'record-shell'
        shell.write_text(
            '#!/bin/sh\n'
            'if [ "$1" = "-c" ]; then printf \'%s\\n\' "${#2}" >> shell-lengths; fi\n'
            'exec /bin/sh "$@"\n', encoding='utf-8')
        shell.chmod(0o755)

        # 生成ソースは前提条件のレシピで作る。一覧の評価が前提条件の完了より前だと漏れる。
        # MAKEFW_POWERSHELL_COMMAND はレシピの sh が解釈するため、Windows のバックスラッシュが消えないように
        # / 区切りにして引用符で囲む。
        # OBJDIR は makefw と同じく相対パスで、前提条件のレシピで作る (make -n では作られない)。
        (root / 'makefile').write_text(f'''MAKEFW_HOME := {home.as_posix()}
WORKSPACE_DIR := {root.as_posix()}
PLATFORM_WINDOWS := 1
SHELL := {shell.as_posix()}
OBJDIR := obj/md
OUTPUT_DIR := obj/md
TARGET := sample.lib
LIB_TYPE := static
MAKEFW_POWERSHELL_COMMAND := {shlex.quote(pathlib.Path(sys.executable).as_posix())} {shlex.quote(recorder.as_posix())}
MAKEFW_BUILD_INPUT_PRE := generate
SRCS_C = $(sort $(wildcard *.c gen/*.c))
SRCS_CPP =
CC := cl
MSVC_PDB := $(OBJDIR)/sample.pdb
.DEFAULT_GOAL := _msvc_compile
include $(MAKEFW_HOME)/makefiles/_path_functions.mk
include $(MAKEFW_HOME)/makefiles/_compile_conditions.mk
include $(MAKEFW_HOME)/makefiles/_msvc_compile.mk
-include $(wildcard $(OBJDIR)/*.d)
$(OBJDIR):
\tmkdir -p $@
.PHONY: generate
generate:
\t@mkdir -p gen && touch {' '.join(self.GENERATED_SOURCES)}
''', encoding='utf-8')
        return root

    def run_make(self, root, *arguments, environment=None):
        return subprocess.run(
            ['make', '--no-print-directory', *arguments], cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding='utf-8', errors='replace', env={**os.environ, **(environment or {})})

    def make(self, root, *arguments, environment=None):
        result = self.run_make(root, *arguments, environment=environment)
        self.assertEqual(0, result.returncode, result.stdout[-2000:])
        return result.stdout

    def check_shell_lengths(self, root):
        lengths = [int(line) for line in (root / 'shell-lengths').read_text(encoding='utf-8').split()]
        self.assertLess(max(lengths), 8000)

    def check_compiled(self, root):
        self.assertGreater(len(' '.join(self.STATIC_SOURCES)), 8192)
        self.make(root)
        compiled = (root / 'compiled').read_text(encoding='utf-8').split()
        self.assertEqual(sorted(self.STATIC_SOURCES + self.GENERATED_SOURCES), sorted(compiled))
        self.check_shell_lengths(root)

    def test_generated_and_many_sources_are_compiled(self):
        self.check_compiled(self.prepare('msvc-compile-sources-'))

    def test_workspace_path_with_spaces(self):
        self.check_compiled(self.prepare('msvc compile sources '))

    def test_condition_is_passed_and_compared(self):
        """作ったときの条件を渡し、条件が同じ間はコンパイルせず、変わるとすべてコンパイルする。"""
        root = self.prepare('msvc compile condition ', ['first.c', 'second.c'])
        everything = sorted(['first.c', 'second.c'] + self.GENERATED_SOURCES)
        # 1 行のレシピの上限 (約 8,186 文字) を超える長さの条件も、切り詰めずに渡して比べる。
        # 生成ソースは毎回 touch するため、条件が同じ間も対象になる。
        long_environment = {'INCLUDE': 'include;' * 2000}
        for environment, expected in (({}, everything), ({}, self.GENERATED_SOURCES),
                                      (long_environment, everything), (long_environment, self.GENERATED_SOURCES),
                                      ({}, everything)):
            self.make(root, environment=environment)
            self.assertEqual(expected, sorted((root / 'compiled').read_text(encoding='utf-8').split()))
            (root / 'compiled').unlink()

    def test_changed_source_in_long_list_is_compiled(self):
        """一覧が長くても、変えたソースを見落とさず、変えていないソースはコンパイルしない。"""
        root = self.prepare('msvc compile long list ')
        self.make(root)
        # 生成ソースは毎回 touch するため、変更の有無によらず対象になる。
        for changed in ([], [self.STATIC_SOURCES[0], self.STATIC_SOURCES[-1]]):
            (root / 'compiled').unlink()
            for name in changed:
                (root / name).touch()
            self.make(root)
            compiled = (root / 'compiled').read_text(encoding='utf-8').split()
            self.assertEqual(sorted(changed + self.GENERATED_SOURCES), sorted(compiled))
        self.check_shell_lengths(root)

    def test_failed_check_stops_make(self):
        """変更を調べるスクリプトが失敗したら、「変更なし」とみなさず make を失敗で終える。"""
        root = self.prepare('msvc compile failed check ', ['first.c'])
        self.make(root)
        (root / 'compiled').unlink()
        (root / 'first.c').touch()
        failing = self.tools / 'failing-check.sh'
        failing.write_text('exit 3\n', encoding='utf-8')
        for option in ([], ['-n']):
            with self.subTest(option=option):
                result = self.run_make(root, *option, f'FIND_DIRTY_SRCS_SCRIPT={failing.as_posix()}')
                self.assertNotEqual(0, result.returncode, result.stdout[-2000:])
                self.assertIn('failing-check.sh', result.stdout)
                self.assertFalse((root / 'compiled').exists())

    def test_check_script_fails_without_list(self):
        """一覧のファイルを読めないとき、スクリプトは 0 以外で終わる。"""
        script = pathlib.Path(__file__).resolve().parents[1] / 'bin_internal' / 'find_dirty_srcs.sh'
        result = subprocess.run(
            [BASH, script.as_posix(), 'obj', self.tools.as_posix(), '--list', (self.tools / 'missing.list').as_posix()],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, encoding='utf-8', errors='replace')
        self.assertNotEqual(0, result.returncode)
        self.assertEqual('', result.stdout)

    def test_check_script_reads_crlf_list(self):
        """Windows の make が CRLF で書いた一覧も、最後のソースまで正しく読む。"""
        script = pathlib.Path(__file__).resolve().parents[1] / 'bin_internal' / 'find_dirty_srcs.sh'
        sources = self.tools / 'crlf.list'
        sources.write_bytes(b'first.c second.c\r\n')
        result = subprocess.run(
            [BASH, script.as_posix(), 'obj', self.tools.as_posix(), '--list', sources.as_posix()],
            cwd=self.tools, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(0, result.returncode, result.stderr)
        self.assertEqual([b'first.c', b'second.c'], result.stdout.split(b'\n')[:-1])

    def test_dry_run_after_build_shows_changes_without_side_effects(self):
        """ビルドした後の make -n は、変えたソースを対象に含めて表示し、ファイルもフォルダーも変えない。"""
        root = self.prepare('msvc compile dry run after build ', ['first.c', 'second.c', 'third.c'])
        # 生成ソースの touch で、いつも対象になることを避ける。
        makefile = (root / 'makefile').read_text(encoding='utf-8')
        (root / 'makefile').write_text(makefile.replace('MAKEFW_BUILD_INPUT_PRE := generate\n', ''), encoding='utf-8')
        self.make(root)
        (root / 'shell-lengths').unlink()

        def snapshot():
            return {path.relative_to(root).as_posix(): path.stat().st_mtime_ns for path in (root / 'obj', *(root / 'obj').rglob('*'))}

        for changed in ((), ('first.c', 'third.c')):
            for name in changed:
                (root / name).touch()
            before = snapshot()
            output = self.make(root, '-n')
            self.assertEqual(bool(changed), '_msvc_compile_c_normal.srcs' in output, output)
            self.assertEqual(before, snapshot())

    def test_dry_run_checks_every_source_in_long_list(self):
        """make -n も、長い一覧の最後まで調べ、シェルのコマンドを切り詰められない長さに保つ。"""
        root = self.prepare('msvc compile dry run long list ')
        makefile = (root / 'makefile').read_text(encoding='utf-8')
        makefile = makefile.replace('MAKEFW_BUILD_INPUT_PRE := generate\n', '')
        (root / 'makefile').write_text(makefile + '.PHONY: show_dirty\nshow_dirty:\n\t@echo dirty: $(SRCS_C_DIRTY)\n', encoding='utf-8')
        self.make(root)
        (root / 'shell-lengths').unlink()
        self.assertEqual('echo dirty: ', self.make(root, '-n', 'show_dirty').strip('\n'))
        changed = [self.STATIC_SOURCES[0], self.STATIC_SOURCES[20], self.STATIC_SOURCES[-1]]
        for name in changed:
            (root / name).touch()
        self.assertEqual('echo dirty: ' + ' '.join(changed), self.make(root, '-n', 'show_dirty').strip('\n'))
        self.check_shell_lengths(root)

    def test_dry_run_has_no_side_effects(self):
        # 未作成の OBJDIR から make -n を実行しても止まらず、リスト ファイルもコンパイルも残さない。
        root = self.prepare('msvc compile dry run ')
        self.make(root, '-n')
        self.assertFalse((root / 'obj').exists())
        self.assertFalse((root / 'compiled').exists())
        self.assertFalse((root / 'gen').exists())


if __name__ == '__main__':
    unittest.main()
