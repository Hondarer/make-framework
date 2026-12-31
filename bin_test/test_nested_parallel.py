"""階層を持つテスト群の並行実行、共通スロット上限、失敗伝播、担当の処理の消失の検出、
末端のディレクトリへの並列度の受け渡しを確認する。"""
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from leaf_fixture import PLATFORMS, Workspace  # noqa: E402

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")
RUNNER = Path(__file__).resolve().parents[1] / "bin_internal/run_ordered_subdir_target.sh"
BASH = shutil.which("bash") or "bash"
IS_WINDOWS = os.name == "nt"


class NestedParallelTest(unittest.TestCase):
    def run_groups(self, leaves=1, barrier=True, failure=False, failing_date=False, progress=False):
        with tempfile.TemporaryDirectory(prefix="nested parallel ") as temporary:
            root = Path(temporary)
            worker = root / "worker.py"
            worker.write_text('''import json, pathlib, sys, time
root, name, barrier, fail = sys.argv[1:]
root = pathlib.Path(root)
start = time.monotonic()
(root / (name + ".start")).write_text(str(start), encoding="utf-8")
if barrier == "1":
    deadline = start + 45
    while len(list(root.glob("*.start"))) < 2:
        if time.monotonic() > deadline:
            raise RuntimeError("independent groups did not overlap")
        time.sleep(0.05)
time.sleep(1)
(root / (name + ".json")).write_text(json.dumps([start, time.monotonic()]), encoding="utf-8")
sys.exit(7 if fail == "1" else 0)
''', encoding="utf-8")
            for group in ("one", "two"):
                directory = root / group
                directory.mkdir()
                children = []
                for index in range(leaves):
                    name = f"{group}_{index}"
                    child = directory / name
                    child.mkdir()
                    children.append(name)
                    command = (
                        f'"{Path(sys.executable).as_posix()}" "{worker.as_posix()}" '
                        f'"{root.as_posix()}" {name} {int(barrier)} '
                        f'{int(failure and group == "one" and index == 0)}'
                    )
                    (child / "makefile").write_text(
                        "SHELL := /bin/bash\n.PHONY: _makefw_is_test_leaf _test_run\n"
                        "_makefw_is_test_leaf:\n\t@echo 1\n_test_run:\n\t@" + command + "\n",
                        encoding="utf-8",
                    )
                (directory / "makefile").write_text(
                    "SHELL := /bin/bash\n.PHONY: _makefw_is_test_leaf _test_run\n"
                    "_makefw_is_test_leaf:\n\t@echo 0\n_test_run:\n"
                    f'\t@bash "{RUNNER.as_posix()}" 2 _test_run ' + " ".join(children) + "\n",
                    encoding="utf-8",
                )
            env = dict(os.environ, MAKEFW_TEST_RUN_JOBS="2")
            for key in ("MAKEFLAGS", "MFLAGS", "MAKEFW_TEST_SLOT_DIR", "MAKEFW_FORCE_LEAF"):
                env.pop(key, None)
            if failing_date:
                # 時刻を出力したうえで 0 以外の終了コードを返す date に差し替える。
                # Git for Windows の bin/bash.exe は、起動のたびに /usr/bin などを PATH の先頭へ加える。
                # PATH の先頭に置いた偽のコマンドは使われないため、BASH_ENV が読み込ませる関数で差し替える。
                # see: https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html
                functions = root / "functions.sh"
                functions.write_text(
                    f"date() {{ : > '{(root / 'date.called').as_posix()}'; printf '1700000000\\n'; return 1; }}\n",
                    encoding="utf-8", newline="\n")
                env["BASH_ENV"] = functions.as_posix()
            result = subprocess.run(
                [BASH, RUNNER.as_posix(), *(["--progress"] if progress else []), "2", "_test_run", "one", "two"],
                cwd=root, env=env,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                encoding="utf-8", timeout=240,
            )
            intervals = [json.loads(path.read_text(encoding="utf-8")) for path in root.glob("*.json")]
            if failing_date:
                self.assertTrue((root / "date.called").exists(), "差し替えた date が使われていません")
            return result, intervals

    def test_independent_groups_overlap(self):
        result, intervals = self.run_groups()
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(len(intervals), 2)
        self.assertLess(max(start for start, _ in intervals), min(end for _, end in intervals))

    def test_nested_groups_share_leaf_budget(self):
        result, intervals = self.run_groups(leaves=2, barrier=False)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertEqual(len(intervals), 4)
        events = sorted([(start, 1) for start, _ in intervals] + [(end, -1) for _, end in intervals])
        active = peak = 0
        for _, change in events:
            active += change
            peak = max(peak, active)
        self.assertLessEqual(peak, 2)

    def test_failure_propagates_after_other_group_finishes(self):
        result, intervals = self.run_groups(failure=True)
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(len(intervals), 2)

    def test_progress_shows_elapsed_on_done(self):
        result, _ = self.run_groups(barrier=False, progress=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        for group in ("one", "two"):
            self.assertRegex(
                result.stdout, r"(?m)^INFO: done \[\d/2\] " + group + r" rc=0 elapsed=\d{2}:\d{2}$")

    def test_failing_date_does_not_break_wait_loop(self):
        result, intervals = self.run_groups(failing_date=True)
        self.assertEqual(result.returncode, 0, result.stdout)
        self.assertNotIn("syntax error", result.stdout)
        self.assertEqual(len(intervals), 2)


class LostWorkerTest(unittest.TestCase):
    """担当の処理が終了コードを書かずに消えた場合の動作を確認する。"""

    # make の代わりに渡すスクリプト。-C で渡されたディレクトリの action.sh を、同じプロセスで実行する。
    # 親は、runner がそのディレクトリのために起動した担当の処理である。
    # 末端かどうかの問い合わせには、group.txt がなければ末端と答える。
    FAKE_MAKE = '''#!/bin/bash
while [ "$#" -gt 0 ]; do
    if [ "$1" = "-C" ]; then
        directory="$2"
    fi
    target="$1"
    shift
done
if [ "$target" = "_makefw_is_test_leaf" ]; then
    if [ -f "$directory/group.txt" ]; then echo 0; else echo 1; fi
    exit 0
fi
. "$directory/action.sh"
'''
    KILL_WORKER = 'kill -KILL "$PPID"\n'

    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="lost worker ")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.fake_bin = self.root / "fake bin"
        self.fake_bin.mkdir()
        self.fake_make = self.write_script(self.fake_bin / "fake_make", self.FAKE_MAKE)

    @staticmethod
    def write_script(path, text):
        path.write_text(text, encoding="utf-8", newline="\n")
        path.chmod(0o755)
        return path

    def create_directory(self, name, action, deps=""):
        directory = self.root / name
        directory.mkdir()
        (directory / "makefile").write_text("all:\n", encoding="utf-8", newline="\n")
        (directory / "appdeps.mk").write_text(f"APP_DEPS := {deps}\n", encoding="utf-8", newline="\n")
        (directory / "action.sh").write_text(action, encoding="utf-8", newline="\n")

    def read_text(self, name):
        return (self.root / name).read_text(encoding="utf-8").strip()

    def run_runner(self, *arguments, **extra_env):
        env = {
            key: value for key, value in os.environ.items()
            if not key.startswith("MAKEFW_") and key not in ("MAKEFLAGS", "MFLAGS", "BASH_ENV")
        }
        env["MAKEFW_SUBDIR_MAKE"] = self.fake_make.as_posix()
        env.update(extra_env)
        process = subprocess.Popen(
            [BASH, RUNNER.as_posix(), "--progress", *arguments], cwd=self.root, env=env,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8",
        )
        try:
            output, _ = process.communicate(timeout=60)
        except subprocess.TimeoutExpired:
            # runner が後片付けできるように、強制終了の前に終了を求める。
            process.terminate()
            try:
                output, _ = process.communicate(timeout=20)
            except subprocess.TimeoutExpired:
                process.kill()
                output, _ = process.communicate()
            self.fail("runner did not finish\n" + output)
        return process.returncode, output

    def assert_lost(self, output, name, status=None):
        match = re.search(
            r"(?m)^ERROR: " + name + r" ended without reporting its exit code \(process status (\d+)\)\.$",
            output)
        self.assertIsNotNone(match, output)
        self.assertNotEqual(int(match.group(1)), 0, output)
        if status is not None:
            self.assertEqual(int(match.group(1)), status, output)

    @staticmethod
    def process_running(pid):
        """プロセスが動いていれば True を返す (Linux)。回収を待つだけのプロセスは、終了したものとして扱う。"""
        try:
            stat = Path(f"/proc/{pid}/stat").read_text(encoding="utf-8", errors="replace")
        except (FileNotFoundError, ProcessLookupError):
            return False
        return stat.rsplit(")", 1)[1].split()[0] not in ("Z", "X")

    def test_killed_worker_fails_without_waiting(self):
        # 改行のない出力の後に強制終了しても、理由は独立した行に出る。
        self.create_directory("lost", "printf 'partial output'\n" + self.KILL_WORKER)
        self.create_directory("dependent", "touch dependent.started\n", deps="lost")
        self.create_directory("independent", "sleep 6\ntouch independent.finished\n")
        returncode, output = self.run_runner("--app-deps", "3", "default", "lost", "dependent", "independent")
        self.assertNotEqual(returncode, 0, output)
        self.assert_lost(output, "lost", status=None if IS_WINDOWS else 137)
        self.assertRegex(output, r"(?m)^partial output$")
        # 後に終わる独立の app を待たずに、失敗にする。
        self.assertRegex(output, r"(?m)^INFO: done \[1/3\] lost rc=[1-9]\d*")
        self.assertRegex(output, r"(?m)^ERROR: Skipping dependent because a dependency failed\.$")
        self.assertFalse((self.root / "dependent.started").exists(), output)
        self.assertTrue((self.root / "independent.finished").exists(), output)
        self.assertRegex(output, r"(?m)^INFO: done \[\d/3\] independent rc=0")

    def test_killed_worker_returns_test_slot(self):
        self.create_directory("lost", self.KILL_WORKER)
        self.create_directory("next", "touch next.finished\n")
        returncode, output = self.run_runner(
            "2", "_test_run", "lost", "next", MAKEFW_FORCE_LEAF="1", MAKEFW_TEST_RUN_JOBS="1")
        self.assertNotEqual(returncode, 0, output)
        self.assert_lost(output, "lost")
        self.assertTrue((self.root / "next.finished").exists(), output)

    def test_normal_end_between_checks_is_not_lost(self):
        # 終了コードのファイルがないことを確かめた直後に、担当の処理が正常に終わる状況を作る。
        # kill -0 を、対象のプロセスが終わるまで待ってから実行する関数に差し替える。
        shim = self.root / "wait_before_kill.sh"
        shim.write_text('''kill() {
    if [ "$#" -eq 2 ] && [ "$1" = "-0" ]; then
        while builtin kill -0 "$2" 2>/dev/null; do
            sleep 0.05
        done
        echo "overlapped" >> kill.log
    fi
    builtin kill "$@"
}
''', encoding="utf-8", newline="\n")
        self.create_directory("normal", "sleep 1\ntouch normal.finished\n")
        returncode, output = self.run_runner("1", "default", "normal", MAKEFW_FORCE_LEAF="1", BASH_ENV=shim.as_posix())
        self.assertTrue((self.root / "kill.log").exists(), output)
        self.assertEqual(returncode, 0, output)
        self.assertTrue((self.root / "normal.finished").exists(), output)
        self.assertNotIn("ended without reporting", output)

    @unittest.skipIf(IS_WINDOWS, "[Linux] setsid is used only on Linux")
    def test_setsid_failure_is_reported(self):
        setsid = shutil.which("setsid")
        self.write_script(self.fake_bin / "setsid", f'''#!/bin/bash
for argument in "$@"; do
    case "$argument" in
        failing) exit 3 ;;
        silent) exit 0 ;;
    esac
done
exec "{setsid}" "$@"
''')
        self.create_directory("failing", "touch failing.started\n")
        self.create_directory("silent", "touch silent.started\n")
        self.create_directory("dependent", "touch dependent.started\n", deps="failing")
        self.create_directory("independent", "touch independent.finished\n")
        returncode, output = self.run_runner(
            "--app-deps", "4", "default", "failing", "silent", "dependent", "independent",
            PATH=str(self.fake_bin) + os.pathsep + os.environ.get("PATH", ""))
        self.assertNotEqual(returncode, 0, output)
        self.assert_lost(output, "failing", status=3)
        # 終了の状態が 0 でも、終了コードを書いていなければ失敗にする。
        self.assert_lost(output, "silent", status=1)
        self.assertEqual([path.name for path in self.root.glob("*.started")], [], output)
        self.assertTrue((self.root / "independent.finished").exists(), output)

    @unittest.skipIf(IS_WINDOWS, "[Linux] leftover processes are stopped only on Linux")
    def test_leftover_process_receives_term(self):
        self.create_directory("lost", '''trap 'touch leftover.terminated; exit 0' TERM
echo "$$" > leftover.pid
kill -KILL "$PPID"
for ((count = 0; count < 300; count++)); do sleep 0.1; done
''')
        returncode, output = self.run_runner("--app-deps", "1", "default", "lost")
        self.assertEqual(returncode, 137, output)
        self.assert_lost(output, "lost", status=137)
        self.assertTrue((self.root / "leftover.terminated").exists(), output)
        self.assertFalse(self.process_running(self.read_text("leftover.pid")), output)

    @unittest.skipIf(IS_WINDOWS, "[Linux] leftover processes are stopped only on Linux")
    def test_leftover_process_ignoring_term_is_killed_before_next_test(self):
        # 残った子の処理は 0.1 秒ごとに時刻を記録する。次のテストは、開始の時刻を記録する。
        self.create_directory("lost", '''trap '' TERM
echo "$$" > leftover.pid
date +%s.%N > lost.time
kill -KILL "$PPID"
for ((count = 0; count < 300; count++)); do
    date +%s.%N > leftover.tmp
    mv leftover.tmp leftover.time
    sleep 0.1
done
''')
        self.create_directory("next", "date +%s.%N > next.time\n")
        returncode, output = self.run_runner(
            "2", "_test_run", "lost", "next", MAKEFW_FORCE_LEAF="1", MAKEFW_TEST_RUN_JOBS="1")
        self.assertEqual(returncode, 137, output)
        self.assert_lost(output, "lost", status=137)
        self.assertFalse(self.process_running(self.read_text("leftover.pid")), output)
        lost, leftover, following = (
            float(self.read_text(name)) for name in ("lost.time", "leftover.time", "next.time"))
        # 終了を求めてから 5 秒は待つ。
        self.assertGreater(leftover - lost, 4.5, output)
        # 残った子の処理が終わるまで、枠が 1 つのときの次のテストを始めない。
        self.assertGreater(following, leftover, output)

    @unittest.skipIf(IS_WINDOWS, "[Linux] leftover processes are stopped only on Linux")
    def test_leftover_nested_runner_returns_test_slot(self):
        # 上位の担当の処理が消え、残った入れ子の runner の下で、TERM を無視するテストが枠を持っている状況を作る。
        self.create_directory("group", f'''echo "$PPID" > group.worker
bash "{RUNNER.as_posix()}" 1 _test_run leaf
''')
        (self.root / "group" / "group.txt").touch()
        self.create_directory("leaf", '''trap '' TERM
kill -KILL "$(cat group.worker)"
for ((count = 0; count < 200; count++)); do sleep 0.1; done
''')
        self.create_directory("next", "touch next.finished\n")
        returncode, output = self.run_runner("1", "_test_run", "group", "next", MAKEFW_TEST_RUN_JOBS="1")
        self.assertEqual(returncode, 137, output)
        self.assert_lost(output, "group", status=137)
        self.assertTrue((self.root / "next.finished").exists(), output)

    @unittest.skipIf(IS_WINDOWS, "[Linux] leftover processes are stopped only on Linux")
    def test_leftover_process_is_killed_when_runner_exits(self):
        # 残った子の処理を待つ間に、runner 自身がエラーで終わる状況を作る。
        shim = self.root / "exit_while_waiting.sh"
        shim.write_text('''sleep() {
    if [ "${leftover_count:-0}" -gt 0 ]; then
        exit 5
    fi
    command sleep "$@"
}
''', encoding="utf-8", newline="\n")
        self.create_directory("lost", '''trap '' TERM
echo "$$" > leftover.pid
kill -KILL "$PPID"
for ((count = 0; count < 200; count++)); do sleep 0.1; done
touch leftover.finished
''')
        returncode, output = self.run_runner("--app-deps", "1", "default", "lost", BASH_ENV=shim.as_posix())
        self.assertEqual(returncode, 5, output)
        self.assertFalse((self.root / "leftover.finished").exists(), output)
        self.assertFalse(self.process_running(self.read_text("leftover.pid")), output)

    def run_with_recorded_waits(self, clock_step, *names):
        """runner が待った秒数の一覧を、空白区切りで返す。

        runner の時計 (SECONDS) は、runner が 1 回待つたびに clock_step 秒だけ進む変数に差し替える。
        app の実行にかかった実際の時間は、結果に影響しない。
        """
        log = self.root / "wait.log"
        log.touch()
        shim = self.root / "record_waits.sh"
        shim.write_text(f'''unset SECONDS
SECONDS=0
sleep() {{
    case "$0" in
        */{RUNNER.name})
            printf '%s ' "$1" >> "{log.as_posix()}"
            SECONDS=$((SECONDS + {clock_step}))
            command sleep 0.05
            ;;
        *) command sleep "$@" ;;
    esac
}}
# runner の待ちの記録が、引数の拡張正規表現に合うまで待つ。
wait_for_log() {{
    local count

    for ((count = 0; count < 400; count++)); do
        if [[ "$(cat "{log.as_posix()}")" =~ $1 ]]; then
            return 0
        fi
        command sleep 0.1
    done
    return 1
}}
''', encoding="utf-8", newline="\n")
        returncode, output = self.run_runner("--app-deps", "1", "default", *names, BASH_ENV=shim.as_posix())
        self.assertEqual(returncode, 0, output)
        return log.read_text(encoding="utf-8")

    def test_short_apps_are_checked_at_short_intervals(self):
        # どの app も、runner が 1 回以上待った後に終わる。
        names = ("one", "two", "three")
        for name in names:
            self.create_directory(name, 'wait_for_log "^$(cat wait.log).+"\n')
        waits = self.run_with_recorded_waits(0, *names)
        self.assertRegex(waits, r"^(0\.05 ){3,}$")

    def test_long_app_is_checked_every_second(self):
        # どちらの app も、待つ間隔が 1 秒に変わった後に終わる。間隔は、次の app を始めたときに短く戻る。
        self.create_directory("one", "wait_for_log '^0.* 1 1 '\n")
        self.create_directory("two", "wait_for_log '^0.* 1 0.* 1 1 '\n")
        waits = self.run_with_recorded_waits(1, "one", "two")
        # 始めた時刻から 2 秒後までの、時計の値が 3 つの間は、短い間隔で待つ。
        self.assertRegex(waits, r"^(0\.05 ){3}(1 ){2,}(0\.05 ){3}(1 ){2,}$")


# コンパイラ (Linux) と PowerShell (Windows) の代わりに動かす記録用のスクリプト
# 1 回のコンパイルごとに、渡された並列度と、始めたときに動いているコンパイルの一覧を、1 つのファイルへ書く。
# 一覧は、始めたときに作り、終わる前に消すファイルから求める。実際に同時に動いた数より多くなることはない。
# 環境変数 RECORD_MEET=<数> では、同じディレクトリでその数のコンパイルが始まるまで待つ。
# 環境変数 RECORD_MEET_DIRECTORIES=<数> では、その数のディレクトリでコンパイルが始まるまで待つ。
COMPILE_RECORDER = """import json
import os
from pathlib import Path
import re
import sys
import time

args = sys.argv[1:]
value = lambda name: args[args.index(name) + 1] if name in args else ""
if "-c" not in args and Path(value("-File")).name != "msvc_compile.ps1":
    # コンパイラの版の問い合わせと、出力の整形
    print("8" if any(arg.startswith("-dump") for arg in args) else sys.stdin.read(), end="")
    sys.exit(0)
if "-PreparePch" in args:
    Path(value("-PchPlanFile")).write_text("", encoding="utf-8")
    sys.exit(0)

log = Path(os.environ["RECORD_DIR"])
directory = Path.cwd().name
name = f"{directory}-{os.getpid()}-{time.time_ns()}"
(log / f"{name}.active").touch()
active = [path.name.split("-")[0] for path in log.glob("*.active")]
started = time.time_ns()
# 一覧を作った後に書く。先に書くと、一覧を作る前に、待ち合わせた相手が終わることがある。
(log / f"{name}.started").touch()
limit = time.monotonic() + 60
while (len(list(log.glob(f"{directory}-*.started"))) < int(os.environ.get("RECORD_MEET", "1"))
       or len({path.name.split("-")[0] for path in log.glob("*.started")})
       < int(os.environ.get("RECORD_MEET_DIRECTORIES", "1"))):
    if time.monotonic() > limit:
        sys.exit("compilers did not run at the same time")
    time.sleep(0.02)

if "-c" in args:
    flags = ""
    output = Path(value("-o"))
    output.touch()
    output.with_suffix(".d").write_text(f"{output.as_posix()}: {args[args.index('-o') + 2]}\\n", encoding="utf-8")
else:
    flags = value("-Flags")
    objdir = Path(value("-ObjDir"))
    condition = Path(value("-ConditionFile")).read_text(encoding="utf-8").strip()
    for source in value("-Sources").split():
        stem = Path(source).stem
        (objdir / f"{stem}.obj").touch()
        (objdir / f"{stem}.d").write_text(f"_MAKEFW_COMPILED_CONFIG_{stem}.obj := {condition}\\n", encoding="utf-8")
    Path(re.search(r"/Fd:(\\S+)", flags).group(1)).touch()
jobs = re.search(r"(?:^| )-j(\\d+)", os.environ.get("MAKEFLAGS", ""))
mp = re.search(r"/MP(\\d+)", flags)
record = {"directory": directory, "active": active, "started": started, "jobs": int(jobs.group(1)) if jobs else 1,
          "cl_jobs": os.environ.get("MAKEFW_CL_MP_JOBS", ""), "mp": int(mp.group(1)) if mp else 1}
(log / f"{name}.json").write_text(json.dumps(record), encoding="utf-8")
(log / f"{name}.active").unlink()
"""


class LeafParallelTest(unittest.TestCase):
    """サブディレクトリのないディレクトリへ、並列度が届くことを確認する。

    実際の C/C++ テンプレートでコンパイルだけを行う。Windows では、1 つのソースを 1 つの組にする。
    """

    SOURCES = 6

    def open_workspace(self, platform):
        self.workspace = Workspace(platform)
        self.addCleanup(self.workspace.close)
        # レシピのシェルは空白を含むコマンドのパスを扱えないため、空白のない場所に置く。
        tools = tempfile.TemporaryDirectory(prefix="makefw-recorder-")
        self.addCleanup(tools.cleanup)
        recorder = Path(tools.name) / "recorder.py"
        recorder.write_text(COMPILE_RECORDER, encoding="utf-8")
        command = shlex.join([Path(sys.executable).as_posix(), recorder.as_posix()])
        environment = self.workspace.env
        for key in ("MAKEFW_CL_MP_JOBS", "MAKEFW_CPU_BUDGET", "JOBS", "JOBS_EFFECTIVE"):
            environment.pop(key, None)
        if platform == "Windows":
            environment.update(OS="Windows_NT", MAKEFW_POWERSHELL=command, MAKEFW_MSVC_SOURCES_PER_BATCH="1")
            self.workspace.arguments = [
                argument for argument in self.workspace.arguments if not argument.startswith("MAKEFW_POWERSHELL=")]
        else:
            compiler = Path(tools.name) / "compiler"
            compiler.write_text(f'#!/bin/bash\nexec {command} "$@"\n', encoding="utf-8", newline="\n")
            compiler.chmod(0o755)
            environment.update(CC=compiler.as_posix(), MAKEFW_GCC_PCH="0")

    def create_leaf(self, relative, sources=SOURCES):
        """ソースを持つディレクトリを作る。makefile を読むたびに、指定されたターゲットを makes.log へ書く。"""
        self.workspace.write(f"{relative}/makefile", self.workspace.template)
        # makefile の読み直し (MAKE_RESTARTS) は、make の起動として数えない。
        self.workspace.write(
            f"{relative}/makelocal.mk",
            "NO_LINK := 1\n$(if $(MAKE_RESTARTS),,$(file >>makes.log,[$(MAKECMDGOALS)]))\n")
        for index in range(sources):
            self.workspace.write(f"{relative}/{Path(relative).name}_{index}.c", f"int value_{index};\n")
        return self.workspace.root / relative

    def make(self, directory, *arguments, meet=1, **environment):
        """make を実行し、コンパイルの記録を返す。"""
        with tempfile.TemporaryDirectory(prefix="records-") as log:
            result = subprocess.run(
                ["make", *self.workspace.arguments, *arguments], cwd=directory,
                env={**self.workspace.env, "RECORD_DIR": log, "RECORD_MEET": str(meet), **environment},
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="backslashreplace",
                timeout=300)
            self.assertEqual(result.returncode, 0, result.stdout)
            self.output = result.stdout
            return [json.loads(path.read_text(encoding="utf-8")) for path in Path(log).glob("*.json")]

    @staticmethod
    def goals(directory):
        """このディレクトリで起動した make の、指定されたターゲットの一覧。"""
        return (directory / "makes.log").read_text(encoding="utf-8").split("\n")[:-1]

    @staticmethod
    def peak(records):
        return max(len(record["active"]) for record in records)

    def assert_settings(self, records, jobs, mp):
        self.assertEqual(
            {(record["jobs"], record["mp"] if self.workspace.platform == "Windows" else int(record["cl_jobs"]))
             for record in records}, {(jobs, mp)}, self.output)

    def test_make_alone_uses_same_parallelism_as_parent_directory(self):
        # (CPU 予算, make の並列度, /MP)。CPU 予算 40 の Windows は、ceil(sqrt(80)) = 9、floor(20 / 9) = 2。
        budgets = {"Linux": ((4, 2, 1), (40, 8, 2)), "Windows": ((4, 2, 1), (40, 9, 2))}
        for platform in PLATFORMS:
            self.open_workspace(platform)
            for kind in ("libsrc", "src"):
                for budget, jobs, mp in budgets[platform]:
                    with self.subTest(platform=platform, kind=kind, budget=budget):
                        meet = min(jobs, self.SOURCES)
                        leaf = self.create_leaf(f"sample/{kind}/leaf{budget}")
                        records = self.make(leaf, meet=meet, MAKEFW_CPU_BUDGET=str(budget))
                        self.assertEqual(len(records), self.SOURCES, self.output)
                        self.assert_settings(records, jobs, mp)
                        self.assertEqual(self.peak(records), meet)
                        self.assertEqual(self.goals(leaf), ["[]", "[_build_impl]"])

                        parent = self.create_leaf(f"sample/{kind}/parent{budget}")
                        self.workspace.write(f"sample/{kind}/parent{budget}/makechild.mk", "NO_LINK := 1\n")
                        child = self.create_leaf(f"sample/{kind}/parent{budget}/child")
                        records = self.make(parent, meet=meet, MAKEFW_CPU_BUDGET=str(budget))
                        self.assertEqual(len(records), self.SOURCES * 2, self.output)
                        self.assert_settings(records, jobs, mp)
                        self.assertEqual(self.goals(parent), ["[]", "[_build_impl]"])
                        # 親が付けた -j を受け取るため、起動し直さない。
                        self.assertEqual(self.goals(child), ["[]"], self.output)

    def test_explicit_jobs_are_used_without_restart(self):
        for platform in PLATFORMS:
            self.open_workspace(platform)
            for kind in ("libsrc", "src"):
                for jobs in (1, 2):
                    with self.subTest(platform=platform, kind=kind, jobs=jobs):
                        leaf = self.create_leaf(f"sample/{kind}/explicit{jobs}")
                        records = self.make(leaf, f"-j{jobs}", meet=jobs, MAKEFW_CPU_BUDGET="40")
                        self.assertEqual(len(records), self.SOURCES, self.output)
                        self.assertEqual({record["jobs"] for record in records}, {jobs})
                        # 計算した値を使わない。
                        self.assertEqual({record["cl_jobs"] for record in records}, {""})
                        self.assertEqual(self.peak(records), jobs)
                        self.assertEqual(self.goals(leaf), ["[]"])

    def test_jobs_variable_restarts_with_given_jobs(self):
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                self.open_workspace(platform)
                leaf = self.create_leaf("sample/libsrc/variable")
                records = self.make(leaf, "JOBS=3", meet=3, MAKEFW_CPU_BUDGET="40")
                self.assert_settings(records, 3, 6)
                self.assertEqual(self.peak(records), 3)
                self.assertEqual(self.goals(leaf), ["[]", "[_build_impl]"])

    def test_parent_jobs_are_shared_without_restart(self):
        for platform in PLATFORMS:
            for jobs, goal in ((1, ""), (3, "build")):
                with self.subTest(platform=platform, jobs=jobs):
                    self.open_workspace(platform)
                    leaves = [self.create_leaf(f"sample/libsrc/{name}") for name in ("one", "two")]
                    self.workspace.write(
                        "sample/libsrc/makefile",
                        ".PHONY: all one two\nall: one two\none two:\n\t$(MAKE) -C $@ $(GOAL)\n")
                    records = self.make(
                        self.workspace.root / "sample/libsrc", f"-j{jobs}", f"GOAL={goal}", MAKEFW_CPU_BUDGET="40")
                    self.assertEqual(len(records), self.SOURCES * 2, self.output)
                    self.assertEqual({record["jobs"] for record in records}, {jobs})
                    self.assertLessEqual(self.peak(records), jobs)
                    for leaf in leaves:
                        self.assertEqual(self.goals(leaf), [f"[{goal}]"], self.output)

    def test_other_targets_are_not_restarted(self):
        # make の並列度は 1 なので、/MP は CPU 予算の半分になる。上限は 16。
        cases = {"Linux": (("_build_main", 72, 16), ("clean build", 72, 16)),
                 "Windows": (("_build_main", 7, 4), ("_build_main", 30, 15), ("_build_main", 31, 16),
                             ("clean build", 72, 16))}
        for platform in PLATFORMS:
            self.open_workspace(platform)
            for index, (goals, budget, mp) in enumerate(cases[platform]):
                with self.subTest(platform=platform, goals=goals, budget=budget):
                    leaf = self.create_leaf(f"sample/libsrc/other{index}")
                    records = self.make(leaf, *goals.split(), MAKEFW_CPU_BUDGET=str(budget))
                    self.assertEqual(len(records), self.SOURCES, self.output)
                    self.assertEqual({record["jobs"] for record in records}, {1})
                    self.assertEqual(self.peak(records), 1)
                    if platform == "Windows":
                        self.assertEqual({record["mp"] for record in records}, {mp})
                    self.assertEqual(self.goals(leaf), [f"[{goals}]"])

    def test_unchanged_build_compiles_nothing(self):
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                self.open_workspace(platform)
                leaf = self.create_leaf("sample/libsrc/unchanged")
                self.make(leaf, MAKEFW_CPU_BUDGET="4")
                self.assertEqual(self.make(leaf, MAKEFW_CPU_BUDGET="40"), [], self.output)

    # framework/testfw/libsrc と同じ形。ソースの少ないディレクトリを先に同時に進め、その後に、
    # ソースの多いディレクトリの中を同時に進める makefile。
    TWO_STEP_MAKEFILE = r"""_makefw_empty :=
_makefw_space := $(_makefw_empty) $(_makefw_empty)
SHELL := /bin/bash
include $(subst $(_makefw_space),\$(_makefw_space),$(MAKEFW_HOME))/makefiles/_parallel.mk
RUN = MAKEFW_SUBDIR_MAKE="$(MAKE)" "$(SHELL)" "$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" \
	--app-deps --silent-missing --echo-command
.PHONY: default
default:
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	JOBS_EFFECTIVE=1 RECORD_MEET=1 $(RUN) "$${jobs:-1}" default small1 small2 small3 small4 && \
	RECORD_MEET_DIRECTORIES=1 $(RUN) 1 default large
"""

    def test_small_directories_then_sources_of_large_directory(self):
        small = [f"small{index}" for index in range(1, 5)]
        # 直接の make、-j の指定、親の make のジョブ サーバーを受け取る場合。CPU 予算 8 の半分を、make と /MP に分ける。
        cases = (("direct", (), 4, 1), ("option", ("-j2",), 2, 2), ("jobserver", ("-j2", "-f", "parent.mk"), 2, 2))
        for platform in PLATFORMS:
            for name, arguments, jobs, mp in cases:
                with self.subTest(platform=platform, name=name):
                    self.open_workspace(platform)
                    self.workspace.write("sample/libsrc/makefile", self.TWO_STEP_MAKEFILE)
                    self.workspace.write("sample/libsrc/parent.mk", "all:\n\t$(MAKE) -f makefile default\n")
                    leaves = [self.create_leaf(f"sample/libsrc/{leaf}", 2) for leaf in small]
                    leaves.append(self.create_leaf("sample/libsrc/large"))
                    records = self.make(
                        self.workspace.root / "sample/libsrc", *arguments, meet=jobs, MAKEFW_CPU_BUDGET="8",
                        RECORD_MEET_DIRECTORIES=str(jobs))

                    first = [record for record in records if record["directory"] in small]
                    self.assertEqual(len(first), 2 * 4, self.output)
                    self.assert_settings(first, 1, mp)
                    self.assertEqual(self.peak(first), jobs)
                    for record in first:
                        self.assertEqual(
                            len(set(record["active"])), len(record["active"]), "1 つのディレクトリの中が同時に進みました")

                    second = [record for record in records if record["directory"] == "large"]
                    self.assertEqual(len(second), self.SOURCES, self.output)
                    self.assert_settings(second, jobs, mp)
                    self.assertEqual(self.peak(second), jobs)
                    for record in second:
                        self.assertEqual(set(record["active"]), {"large"}, "2 つの段階が同時に進みました")
                    self.assertLess(
                        max(record["started"] for record in first), min(record["started"] for record in second))
                    for leaf in leaves:
                        self.assertEqual(self.goals(leaf), ["[default]", "[_build_impl]"], self.output)

    def test_failure_of_small_directory_stops_before_large_directory(self):
        for platform in PLATFORMS:
            with self.subTest(platform=platform):
                self.open_workspace(platform)
                self.workspace.write("sample/libsrc/makefile", self.TWO_STEP_MAKEFILE)
                for index in range(1, 5):
                    self.workspace.write(f"sample/libsrc/small{index}/makefile", f"default:\n\t@exit {index // 4}\n")
                self.workspace.write("sample/libsrc/large/makefile", "default:\n\t@echo large-started\n")
                result = subprocess.run(
                    ["make", *self.workspace.arguments], cwd=self.workspace.root / "sample/libsrc",
                    env={**self.workspace.env, "MAKEFW_CPU_BUDGET": "8"},
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="backslashreplace",
                    timeout=300)
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertNotIn("large-started", result.stdout)


if __name__ == "__main__":
    unittest.main()
