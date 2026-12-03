"""Exercise the MSVC compile source list through the actual make rules on any OS."""
import pathlib
import shlex
import subprocess
import sys
import tempfile
import unittest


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

    def prepare(self, prefix):
        """ワークスペースを作る。prefix に空白を含めると、CI と同じく空白を含むパスで動かす。"""
        home = pathlib.Path(__file__).resolve().parents[1]
        directory = tempfile.TemporaryDirectory(prefix=prefix)
        self.addCleanup(directory.cleanup)
        root = pathlib.Path(directory.name)
        for name in self.STATIC_SOURCES:
            (root / name).write_text('int x;\n', encoding='utf-8')
        self.assertGreater(len(' '.join(self.STATIC_SOURCES)), 8192)

        # PowerShell の代わりに、渡された -Sources を作業ディレクトリの compiled へ記録する。
        recorder = self.tools / 'record-sources.py'
        recorder.write_text(
            'import sys\n'
            'args = sys.argv[1:]\n'
            'with open("compiled", "a", encoding="utf-8") as f:\n'
            '    f.write("\\n".join(args[args.index("-Sources") + 1].split()) + "\\n")\n',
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
.DEFAULT_GOAL := _msvc_compile
include $(MAKEFW_HOME)/makefiles/_msvc_compile.mk
$(OBJDIR):
\tmkdir -p $@
.PHONY: generate
generate:
\t@mkdir -p gen && touch {' '.join(self.GENERATED_SOURCES)}
''', encoding='utf-8')
        return root

    def make(self, root, *arguments):
        result = subprocess.run(
            ['make', *arguments], cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding='utf-8', errors='replace')
        self.assertEqual(0, result.returncode, result.stdout[-2000:])
        return result.stdout

    def check_compiled(self, root):
        self.make(root)
        compiled = (root / 'compiled').read_text(encoding='utf-8').split()
        self.assertEqual(sorted(self.STATIC_SOURCES + self.GENERATED_SOURCES), sorted(compiled))
        lengths = [int(line) for line in (root / 'shell-lengths').read_text(encoding='utf-8').split()]
        self.assertLess(max(lengths), 8000)

    def test_generated_and_many_sources_are_compiled(self):
        self.check_compiled(self.prepare('msvc-compile-sources-'))

    def test_workspace_path_with_spaces(self):
        self.check_compiled(self.prepare('msvc compile sources '))

    def test_dry_run_has_no_side_effects(self):
        # 未作成の OBJDIR から make -n を実行しても止まらず、リスト ファイルもコンパイルも残さない。
        root = self.prepare('msvc compile dry run ')
        self.make(root, '-n')
        self.assertFalse((root / 'obj').exists())
        self.assertFalse((root / 'compiled').exists())
        self.assertFalse((root / 'gen').exists())


if __name__ == '__main__':
    unittest.main()
