"""階層を持つテスト群の並行実行、共通スロット上限、失敗伝播、担当の処理の消失の検出を確認する。"""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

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
                [BASH, str(RUNNER), *(["--progress"] if progress else []), "2", "_test_run", "one", "two"],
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
            [BASH, str(RUNNER), "--progress", *arguments], cwd=self.root, env=env,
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


if __name__ == "__main__":
    unittest.main()
