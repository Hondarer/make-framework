"""Exercise the MSVC compile source list through the actual make rules on any OS."""
import json
import os
import pathlib
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest

BASH = shutil.which("bash") or "bash"


# PowerShell の代わりに動かす記録用のスクリプト
# - 渡されたソースを、作業ディレクトリの compiled へ追記する。
# - 呼び出しごとに、ターゲット、引数、始めと終わりの時刻を calls/ のファイルへ書く。
# - msvc_compile.ps1 と同じく、-ConditionFile の内容を、オブジェクトごとの .d に書く。
# - 組に分ける前の処理 (-PreparePch) では、コンパイルせずに計画を書く。計画のない組は失敗する。
# 環境変数 RECORD_MEET=<数> では、その数の組が同時に動くまで待つ。RECORD_FAIL=<ソース> を含む組は失敗する。
RECORDER = '''import json
import os
import pathlib
import sys
import time

args = sys.argv[1:]
value = lambda name: args[args.index(name) + 1] if name in args else ""
begin = time.time_ns()
condition_file = pathlib.Path(value("-ConditionFile"))
target = condition_file.stem
prepare = "-PreparePch" in args
plan = value("-PchPlanFile")
sources = (pathlib.Path(value("-SourcesFile")).read_text(encoding="utf-8") if prepare else value("-Sources")).split()
objdir = pathlib.Path(value("-ObjDir"))
calls = pathlib.Path("calls")
calls.mkdir(exist_ok=True)
status = 0
if prepare:
    time.sleep(0.3)
    pathlib.Path(plan).write_text("\\n".join(sources), encoding="utf-8")
else:
    if plan and not set(sources) <= set(pathlib.Path(plan).read_text(encoding="utf-8").split()):
        sys.exit("source is not in the plan")
    meet = int(os.environ.get("RECORD_MEET", "0"))
    if meet:
        (calls / f"{target}.started").touch()
        limit = time.monotonic() + 60
        while len(list(calls.glob("*.started"))) < meet:
            if time.monotonic() > limit:
                sys.exit("batches did not run at the same time")
            time.sleep(0.02)
    if os.environ.get("RECORD_FAIL") in sources:
        status = 1
    else:
        # Windows の追記は、末尾への移動と書き込みに分かれる。同時に動く組が上書きし合わないように、1 つずつ書く。
        while True:
            try:
                (calls / "lock").mkdir()
                break
            except (FileExistsError, PermissionError):
                time.sleep(0.01)
        with open("compiled", "a", encoding="utf-8") as f:
            f.write("\\n".join(sources) + "\\n")
        (calls / "lock").rmdir()
        condition = condition_file.read_text(encoding="utf-8").strip()
        for source in sources:
            stem = pathlib.Path(source).stem
            (objdir / f"{stem}.d").write_text(f"_MAKEFW_COMPILED_CONFIG_{stem}.obj := {condition}\\n", encoding="utf-8")
            (objdir / f"{stem}.obj").touch()
        (objdir / "sample.pdb").touch()
record = {"target": target, "prepare": prepare, "plan": plan, "sources": sources, "begin": begin, "end": time.time_ns()}
(calls / f"{target}-{os.getpid()}-{begin}.json").write_text(json.dumps(record), encoding="utf-8")
sys.exit(status)
'''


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

        recorder = self.tools / 'record-sources.py'
        recorder.write_text(RECORDER, encoding='utf-8')
        # 変更を調べるスクリプトの起動の回数を、作業ディレクトリの checks へ記録する。
        checker = self.tools / 'record-check.sh'
        script = home / 'bin_internal' / 'find_dirty_srcs.sh'
        checker.write_text(f'echo check >> checks\nexec bash {shlex.quote(script.as_posix())} "$@"\n', encoding='utf-8', newline='\n')
        # レシピのシェルに渡される -c の長さを作業ディレクトリの shell-lengths へ記録する。
        shell = self.tools / 'record-shell'
        shell.write_text(
            '#!/bin/sh\n'
            'if [ "$1" = "-c" ]; then printf \'%s\\n\' "${#2}" >> shell-lengths; fi\n'
            'exec /bin/sh "$@"\n', encoding='utf-8')
        shell.chmod(0o755)

        # 生成ソースは前提条件のレシピで作り、名前は makefile を読むときに渡す (_collect_srcs.mk と同じ)。
        # 変更の有無の判定が前提条件の完了より前だと、生成したソースの変化が漏れる。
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
SRCS_C := $(sort $(wildcard *.c) {' '.join(self.GENERATED_SOURCES)})
SRCS_CPP := $(sort $(wildcard *.cc))
TEST_SRCS := $(wildcard target_*)
CC := cl
CXX := cl
MSVC_PDB := $(OBJDIR)/sample.pdb
.DEFAULT_GOAL := _msvc_compile
include $(MAKEFW_HOME)/makefiles/_path_functions.mk
include $(MAKEFW_HOME)/makefiles/_compile_conditions.mk
include $(MAKEFW_HOME)/makefiles/_msvc_compile.mk
FIND_DIRTY_SRCS_SCRIPT := {checker.as_posix()}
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

    def calls(self, root):
        """組ごとの呼び出しと、組に分ける前の処理の記録を、始めた順に返す。"""
        records = [json.loads(path.read_text(encoding='utf-8')) for path in (root / 'calls').glob('*.json')]
        return sorted(records, key=lambda record: record['begin'])

    def clear_records(self, root):
        shutil.rmtree(root / 'calls', ignore_errors=True)
        for name in ('compiled', 'checks'):
            (root / name).unlink(missing_ok=True)

    def check_batches(self, root, group, expected, prepared):
        """1 種類のソースが、期待する組に分かれ、事前の処理の後に進んだことを確かめる。"""
        records = [record for record in self.calls(root) if record['target'].startswith(group + '_')]
        batches = {record['target']: record for record in records if not record['prepare']}
        self.assertEqual({f'{group}_{number}': sources for number, sources in enumerate(expected, 1) if sources},
                         {target: record['sources'] for target, record in batches.items()})
        preparations = [record for record in records if record['prepare']]
        self.assertEqual(1 if prepared else 0, len(preparations))
        self.assertEqual(len(batches) + len(preparations), len(records))
        plan = f'obj/md/{group}_pch.plan' if prepared else ''
        self.assertEqual({plan}, {record['plan'] for record in records})
        if prepared:
            self.assertEqual([source for sources in expected for source in sources], preparations[0]['sources'])
            self.assertLessEqual(preparations[0]['end'], min(record['begin'] for record in batches.values()))
        for target, record in batches.items():
            self.assertEqual(record['sources'], (root / 'obj/md' / f'{target}.srcs').read_text(encoding='utf-8').split())
            self.assertTrue((root / 'obj/md' / f'{target}.condition').read_text(encoding='utf-8').startswith('v1|'))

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

    def test_batches_cover_every_source_once(self):
        """32 個ずつの組に分け、最後の組が残りを受け持つ。変更の判定は、C と C++ のそれぞれで 1 回だけ行う。"""
        plain = [f'plain_{index:03d}.c' for index in range(68)]
        cpp = [f'plain_cpp_{index:03d}.cc' for index in range(33)]
        targets = [f'target_{index:03d}.cc' for index in range(3)]
        everything = sorted(plain + self.GENERATED_SOURCES)
        for jobs in ('-j1', '-j4'):
            with self.subTest(jobs=jobs):
                root = self.prepare('msvc compile batches ', plain + cpp + targets)
                self.make(root, jobs)
                # .pdb がない最初のビルドでは、変更を調べずにすべてを対象にする。2 回目で起動の回数を数える。
                self.clear_records(root)
                for name in plain + cpp + targets:
                    (root / name).touch()
                self.make(root, jobs)
                self.check_batches(root, '_msvc_compile_c_normal', [everything[:32], everything[32:64], everything[64:]], True)
                self.check_batches(root, '_msvc_compile_cpp_normal', [cpp[:32], cpp[32:]], True)
                self.check_batches(root, '_msvc_compile_cpp_test', [targets], False)
                self.assertEqual(sorted(everything + cpp + targets), sorted((root / 'compiled').read_text(encoding='utf-8').split()))
                self.assertEqual(2, len((root / 'checks').read_text(encoding='utf-8').split()))
                if jobs == '-j1':
                    records = self.calls(root)
                    for previous, following in zip(records, records[1:]):
                        self.assertLessEqual(previous['end'], following['begin'])

    def test_batches_run_at_the_same_time(self):
        """make -j の空いた枠で、1 つのディレクトリの組が同時に進む。"""
        root = self.prepare('msvc compile parallel ', [f'plain_{index:03d}.c' for index in range(94)])
        self.make(root, '-j4', environment={'RECORD_MEET': '3'})
        self.assertEqual(3, len([record for record in self.calls(root) if not record['prepare']]))

    def test_batch_boundaries(self):
        """32 個までは 1 つの組で進め、組に分ける前の処理を動かさない。"""
        for count, sizes in ((30, [32]), (31, [32, 1]), (62, [32, 32]), (63, [32, 32, 1])):
            with self.subTest(count=count + len(self.GENERATED_SOURCES)):
                plain = [f'plain_{index:03d}.c' for index in range(count)]
                everything = sorted(plain + self.GENERATED_SOURCES)
                root = self.prepare('msvc compile boundary ', plain)
                self.make(root, '-j4')
                expected = [everything[32 * index:32 * index + size] for index, size in enumerate(sizes)]
                self.check_batches(root, '_msvc_compile_c_normal', expected, len(sizes) > 1)

    def test_unused_batches_start_nothing(self):
        """コンパイルするソースが 1 組に収まれば、余った組も、組に分ける前の処理も、シェルを起動しない。"""
        plain = [f'plain_{index:03d}.c' for index in range(94)]
        root = self.prepare('msvc compile unused ', plain)
        makefile = (root / 'makefile').read_text(encoding='utf-8')
        (root / 'makefile').write_text(makefile.replace('MAKEFW_BUILD_INPUT_PRE := generate\n', ''), encoding='utf-8')
        (root / 'gen').mkdir()
        for name in self.GENERATED_SOURCES:
            (root / name).touch()
        self.make(root, '-j4')
        for changed, expected, prepared in (([], [], False), (plain[70:71], [plain[70:71]], False),
                                            (plain[:33], [plain[:32], plain[32:33]], True)):
            with self.subTest(changed=len(changed)):
                self.clear_records(root)
                (root / 'shell-lengths').unlink(missing_ok=True)
                for name in changed:
                    (root / name).touch()
                self.make(root, '-j4')
                if changed:
                    self.check_batches(root, '_msvc_compile_c_normal', expected, prepared)
                else:
                    self.assertEqual([], self.calls(root))
                shells = (root / 'shell-lengths').read_text(encoding='utf-8').split() if (root / 'shell-lengths').exists() else []
                # 変更を調べるスクリプトの起動は、シェルを通る場合と通らない場合がある。
                self.assertLessEqual(len(shells), len(self.calls(root)) + 1)

    def test_failed_batch_keeps_finished_sources(self):
        """1 つの組が失敗したら make も失敗する。成功したソースは、次の make でコンパイルし直さない。"""
        plain = [f'plain_{index:03d}.c' for index in range(94)]
        everything = sorted(plain + self.GENERATED_SOURCES)
        root = self.prepare('msvc compile failed batch ', plain)
        result = self.run_make(root, '-j4', environment={'RECORD_MEET': '3', 'RECORD_FAIL': everything[40]})
        self.assertNotEqual(0, result.returncode, result.stdout[-2000:])
        finished = (root / 'compiled').read_text(encoding='utf-8').split()
        self.assertEqual(sorted(everything[:32] + everything[64:]), sorted(finished))
        self.clear_records(root)
        self.make(root, '-j4')
        # 生成ソースは毎回 touch するため、いつも対象になる。
        self.assertEqual(sorted(set(everything[32:64] + self.GENERATED_SOURCES)),
                         sorted((root / 'compiled').read_text(encoding='utf-8').split()))

    def test_batch_size(self):
        """組の大きさは変えられる。正の整数でなければ、値を示して失敗する。"""
        plain = [f'plain_{index:03d}.c' for index in range(10)]
        everything = sorted(plain + self.GENERATED_SOURCES)
        root = self.prepare('msvc compile batch size ', plain)
        self.make(root, '-j4', 'MAKEFW_MSVC_SOURCES_PER_BATCH=5')
        self.check_batches(root, '_msvc_compile_c_normal', [everything[:5], everything[5:10], everything[10:]], True)
        for value in ('0', '-1', 'abc', '3x', '1.5', '', '4 5'):
            with self.subTest(value=value):
                root = self.prepare('msvc compile invalid size ', plain)
                result = self.run_make(root, '-j4', f'MAKEFW_MSVC_SOURCES_PER_BATCH={value}')
                self.assertNotEqual(0, result.returncode, result.stdout[-2000:])
                self.assertIn(f'ERROR: MAKEFW_MSVC_SOURCES_PER_BATCH must be a positive integer: {value}\n', result.stdout)
                self.assertFalse((root / 'compiled').exists())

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
            self.assertEqual(bool(changed), '_msvc_compile_c_normal_1.srcs' in output, output)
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
