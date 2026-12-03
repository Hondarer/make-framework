"""Exercise the MSVC compile source list through the actual make rules on any OS."""
import pathlib
import shlex
import subprocess
import sys
import tempfile
import unittest


class MsvcCompileSourcesTest(unittest.TestCase):
    """Windows の MSVC コンパイルのルールを、PowerShell を記録用のスクリプトに置き換えて動かす。"""

    def test_generated_and_many_sources_are_compiled(self):
        home = pathlib.Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory(prefix='msvc-compile-sources-') as directory:
            root = pathlib.Path(directory)
            (root / 'obj').mkdir()
            # 1 行のレシピへ一覧を展開すると MSYS の切り詰め (約 8,186 文字) を超える本数と長さにする。
            static_sources = [
                f'msvc_compile_source_with_a_deliberately_long_file_name_for_recipe_length_{index:03d}.c'
                for index in range(120)]
            for name in static_sources:
                (root / name).write_text('int x;\n', encoding='utf-8')
            self.assertGreater(len(' '.join(static_sources)), 8192)
            generated_sources = ['gen/generated_first.c', 'gen/generated_second.c']

            # PowerShell の代わりに、渡された -Sources を記録する。
            recorder = root / 'record-sources.py'
            recorder.write_text(
                'import sys\n'
                'args = sys.argv[1:]\n'
                'with open("compiled", "a", encoding="utf-8") as f:\n'
                '    f.write("\\n".join(args[args.index("-Sources") + 1].split()) + "\\n")\n',
                encoding='utf-8')
            # レシピのシェルに渡される -c の長さを記録する。
            shell = root / 'record-shell'
            shell.write_text(
                '#!/bin/sh\n'
                'if [ "$1" = "-c" ]; then printf \'%s\\n\' "${#2}" >> shell-lengths; fi\n'
                'exec /bin/sh "$@"\n', encoding='utf-8')
            shell.chmod(0o755)

            # 生成ソースは前提条件のレシピで作る。一覧の評価が前提条件の完了より前だと漏れる。
            # MAKEFW_POWERSHELL_COMMAND はレシピの sh が解釈するため、Windows のバックスラッシュが消えないように
            # / 区切りにして引用符で囲む。
            (root / 'makefile').write_text(f'''MAKEFW_HOME := {home}
WORKSPACE_DIR := {root}
PLATFORM_WINDOWS := 1
SHELL := {shell}
OBJDIR := obj
OUTPUT_DIR := obj
TARGET := sample.lib
LIB_TYPE := static
MAKEFW_POWERSHELL_COMMAND := {shlex.quote(pathlib.Path(sys.executable).as_posix())} {shlex.quote(recorder.as_posix())}
MAKEFW_BUILD_INPUT_PRE := generate
SRCS_C = $(sort $(wildcard *.c gen/*.c))
SRCS_CPP =
.DEFAULT_GOAL := _msvc_compile
include {home}/makefiles/_msvc_compile.mk
.PHONY: generate
generate:
\t@mkdir -p gen && touch {' '.join(generated_sources)}
''', encoding='utf-8')

            subprocess.run(['make'], cwd=root, check=True, capture_output=True)

            compiled = (root / 'compiled').read_text(encoding='utf-8').split()
            self.assertEqual(sorted(static_sources + generated_sources), sorted(compiled))
            lengths = [int(line) for line in (root / 'shell-lengths').read_text(encoding='utf-8').split()]
            self.assertLess(max(lengths), 8000)


if __name__ == '__main__':
    unittest.main()
