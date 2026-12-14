"""app 間のコンパイル予算の共有 (run_ordered_subdir_target.sh と _parallel.mk) を確認する。"""

import json
import math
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

MAKEFW = Path(__file__).resolve().parents[1]
RUNNER = MAKEFW / "bin_internal" / "run_ordered_subdir_target.sh"
PARALLEL_MK = MAKEFW / "makefiles" / "_parallel.mk"
# PATH 上の bash を明示し、Windows の System32 にある WSL 用 bash を避ける。
# see: https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw
BASH = shutil.which("bash") or "bash"


def clean_makefw_env(extra=None):
    """CI の MAKEFW_CPU_BUDGET などの影響を受けない環境を作る。"""
    env = {
        key: value
        for key, value in os.environ.items()
        if not key.startswith("MAKEFW_")
        and key not in ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "JOBS", "JOBS_EFFECTIVE")
    }
    if extra:
        env.update(extra)
    return env


def peak_usage(records):
    """各実行区間 [start, end] から、同時実行数と予算合計の最大値を返す。"""
    events = []
    for rec in records:
        budget = int(rec["budget"]) if rec["budget"] is not None else 0
        events.append((rec["start"], 1, budget))
        events.append((rec["end"], -1, -budget))
    events.sort(key=lambda item: (item[0], item[1]))
    active_count = 0
    active_budget = 0
    max_count = 0
    max_budget = 0
    for _, count_delta, budget_delta in events:
        active_count += count_delta
        active_budget += budget_delta
        max_count = max(max_count, active_count)
        max_budget = max(max_budget, active_budget)
    return max_count, max_budget


class RunnerBudgetTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="makefw_budget_")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.worker = self.root / "worker.py"
        self.worker.write_text(
            """import json, os, pathlib, sys, time
root, name, duration, fail = sys.argv[1:]
root = pathlib.Path(root)
start = time.monotonic()
(root / f"{name}.started").write_text(str(start), encoding="utf-8")
time.sleep(float(duration))
end = time.monotonic()
budget_file = os.environ.get("MAKEFW_APP_COMPILE_BUDGET_FILE")
budget_file_text = None
if budget_file and os.path.exists(budget_file):
    with open(budget_file, encoding="utf-8", newline="") as stream:
        budget_file_text = stream.read()
record = {
    "name": name,
    "start": start,
    "end": end,
    "budget": os.environ.get("MAKEFW_APP_COMPILE_BUDGET"),
    "budget_file_text": budget_file_text,
}
(root / f"{name}.json").write_text(json.dumps(record), encoding="utf-8")
sys.exit(int(fail))
""",
            encoding="utf-8",
            newline="\n",
        )

    def create_app(self, name, deps=(), duration=0.35, fail_code=0):
        app_dir = self.root / name
        app_dir.mkdir(parents=True, exist_ok=True)
        if deps:
            (app_dir / "appdeps.mk").write_text(
                "APP_DEPS := " + " ".join(deps) + "\n",
                encoding="utf-8",
                newline="\n",
            )
        cmd = (
            f'"{Path(sys.executable).as_posix()}" "{self.worker.as_posix()}" '
            f'"{self.root.as_posix()}" {name} {duration} {fail_code}'
        )
        (app_dir / "makefile").write_text(
            "SHELL := /bin/bash\n.PHONY: default\ndefault:\n\t@" + cmd + "\n",
            encoding="utf-8",
            newline="\n",
        )

    def run_runner(self, args, extra_env=None, check=True):
        result = subprocess.run(
            [BASH, str(RUNNER), *args],
            cwd=self.root,
            env=clean_makefw_env(extra_env),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            encoding="utf-8",
            timeout=120,
        )
        if check:
            self.assertEqual(result.returncode, 0, result.stdout)
        return result

    def read_records(self, names):
        return {
            name: json.loads((self.root / f"{name}.json").read_text(encoding="utf-8"))
            for name in names
        }

    def test_single_app_gets_full_budget(self):
        self.create_app("solo")
        self.run_runner(["--app-deps", "--app-compile-budget", "4", "4", "default", "solo"])
        records = self.read_records(["solo"])
        self.assertEqual(records["solo"]["budget"], "4")
        _, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_budget, 4)

    def test_three_ready_apps_split_budget_4(self):
        names = ["a", "b", "c"]
        for name in names:
            self.create_app(name)
        self.run_runner(["--app-deps", "--app-compile-budget", "4", "4", "default", *names])
        records = self.read_records(names)
        self.assertEqual([records[n]["budget"] for n in names], ["2", "1", "1"])
        _, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_budget, 4)

    def test_three_ready_apps_split_budget_7(self):
        names = ["a", "b", "c"]
        for name in names:
            self.create_app(name)
        self.run_runner(["--app-deps", "--app-compile-budget", "7", "3", "default", *names])
        records = self.read_records(names)
        self.assertEqual([records[n]["budget"] for n in names], ["3", "2", "2"])
        _, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_budget, 7)

    def test_eight_ready_apps_split_budget_36(self):
        names = [f"app{i}" for i in range(8)]
        for name in names:
            self.create_app(name)
        self.run_runner(["--app-deps", "--app-compile-budget", "36", "8", "default", *names])
        records = self.read_records(names)
        self.assertEqual(
            [records[n]["budget"] for n in names],
            ["5", "5", "5", "5", "4", "4", "4", "4"],
        )
        _, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_budget, 36)

    def test_ready_apps_exceed_jobs(self):
        names = [f"p{i}" for i in range(5)]
        # p0 だけ先に終了し、p1..p3 が実行中の間に p4 が戻った予算 1 を受けて起動する。
        for i, name in enumerate(names):
            duration = 0.2 if i == 0 else 2.2
            self.create_app(name, duration=duration)
        self.run_runner(["--app-deps", "--app-compile-budget", "4", "4", "default", *names])
        records = self.read_records(names)
        for name in names[:4]:
            self.assertEqual(records[name]["budget"], "1")
        self.assertEqual(records["p4"]["budget"], "1")
        # 5 つ目は最初の 4 つのいずれかが終了した後に起動する。
        earliest_end = min(records[name]["end"] for name in names[:4])
        self.assertGreaterEqual(records["p4"]["start"], earliest_end)
        max_count, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_count, 4)
        self.assertLessEqual(max_budget, 4)

    def test_ready_apps_exceed_budget(self):
        names = [f"q{i}" for i in range(4)]
        for name in names:
            self.create_app(name, duration=0.4)
        self.run_runner(["--app-deps", "--app-compile-budget", "2", "4", "default", *names])
        records = self.read_records(names)
        for name in names:
            self.assertEqual(records[name]["budget"], "1")
        max_count, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_count, 2)
        self.assertLessEqual(max_budget, 2)

    def test_dependency_chain_and_parallel_mix(self):
        # 鎖 (a -> b -> c) では各 app が 4 を受ける。
        self.create_app("a")
        self.create_app("b", deps=("a",))
        self.create_app("c", deps=("b",))
        self.run_runner(["--app-deps", "--app-compile-budget", "4", "4", "default", "a", "b", "c"])
        chain = self.read_records(["a", "b", "c"])
        self.assertEqual([chain[n]["budget"] for n in ("a", "b", "c")], ["4", "4", "4"])
        self.assertGreaterEqual(chain["b"]["start"], chain["a"]["end"])
        self.assertGreaterEqual(chain["c"]["start"], chain["b"]["end"])
        _, max_budget = peak_usage(chain.values())
        self.assertLessEqual(max_budget, 4)

        # 鎖と並列の混在 (r -> x, r -> y, x -> z) でも依存順と上限 4 を保つ。
        self.create_app("r")
        self.create_app("x", deps=("r",))
        self.create_app("y", deps=("r",))
        self.create_app("z", deps=("x",))
        self.run_runner(
            ["--app-deps", "--app-compile-budget", "4", "4", "default", "r", "x", "y", "z"]
        )
        mixed = self.read_records(["r", "x", "y", "z"])
        self.assertEqual(mixed["r"]["budget"], "4")
        self.assertGreaterEqual(mixed["x"]["start"], mixed["r"]["end"])
        self.assertGreaterEqual(mixed["y"]["start"], mixed["r"]["end"])
        self.assertGreaterEqual(mixed["z"]["start"], mixed["x"]["end"])
        _, max_budget_mixed = peak_usage(mixed.values())
        self.assertLessEqual(max_budget_mixed, 4)

    def test_failed_app_returns_budget(self):
        # make ではなく終了コード 7 を直接返すラッパーで、runner が終了コード 7 を保つことも確認する。
        self.create_app("f0", duration=0.2, fail_code=7)
        self.create_app("f1", duration=2.2, fail_code=0)
        self.create_app("f2", duration=0.2, fail_code=0)
        fake_make = self.root / "fake_make.sh"
        fake_make.write_text(
            f"""#!/bin/bash
dir=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -C) dir="$2"; shift 2 ;;
        *) shift ;;
    esac
done
fail=0
if [ "$dir" = "f0" ]; then fail=7; fi
dur=0.2
if [ "$dir" = "f1" ]; then dur=2.2; fi
exec "{Path(sys.executable).as_posix()}" "{self.worker.as_posix()}" "{self.root.as_posix()}" "$dir" "$dur" "$fail"
""",
            encoding="utf-8",
            newline="\n",
        )
        fake_make.chmod(0o755)
        result = self.run_runner(
            ["--app-deps", "--app-compile-budget", "2", "2", "default", "f0", "f1", "f2"],
            extra_env={"MAKEFW_SUBDIR_MAKE": fake_make.as_posix()},
            check=False,
        )
        self.assertEqual(result.returncode, 7, result.stdout)
        records = self.read_records(["f0", "f1", "f2"])
        self.assertEqual(records["f2"]["budget"], "1")
        _, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_budget, 2)

    def test_sigterm_stops_and_does_not_launch_new_apps(self):
        for i in range(4):
            duration = 30.0 if i < 2 else 0.5
            self.create_app(f"s{i}", duration=duration)
        script = (
            f'bash "{RUNNER.as_posix()}" --app-deps --progress --app-compile-budget 2 2 default s0 s1 s2 s3 &\n'
            'pid=$!\n'
            'deadline=$((SECONDS + 30))\n'
            'while [ ! -f s0.started ] && [ "$SECONDS" -lt "$deadline" ]; do sleep 0.05; done\n'
            'sleep 0.2\n'
            'kill -TERM "$pid"\n'
            'wait "$pid"\n'
            'exit $?\n'
        )
        result = subprocess.run(
            [BASH, "-c", script],
            cwd=self.root,
            env=clean_makefw_env(),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            encoding="utf-8",
            timeout=60,
        )
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertFalse((self.root / "s2.started").exists(), result.stdout)
        self.assertFalse((self.root / "s3.started").exists(), result.stdout)
        self.assertIn("Interrupt received (TERM)", result.stdout)
        self.assertIn("blocked s2 (interrupt received)", result.stdout)
        self.assertIn("blocked s3 (interrupt received)", result.stdout)

    def test_without_option_preserves_environment(self):
        self.create_app("noopt")
        self.run_runner(["--app-deps", "2", "default", "noopt"])
        self.assertIsNone(self.read_records(["noopt"])["noopt"]["budget"])

        self.create_app("inherited")
        self.run_runner(
            ["--app-deps", "2", "default", "inherited"],
            extra_env={"MAKEFW_APP_COMPILE_BUDGET": "9"},
        )
        self.assertEqual(self.read_records(["inherited"])["inherited"]["budget"], "9")

    def test_invalid_options_exit_2(self):
        self.create_app("inv")
        cases = [
            ["--app-deps", "--app-compile-budget", "0", "2", "default", "inv"],
            ["--app-deps", "--app-compile-budget", "00", "2", "default", "inv"],
            ["--app-deps", "--app-compile-budget", "abc", "2", "default", "inv"],
            ["--app-deps", "--app-compile-budget"],
            ["--app-compile-budget", "4", "2", "default", "inv"],
        ]
        for args in cases:
            result = self.run_runner(args, check=False)
            self.assertEqual(result.returncode, 2, f"args={args}\n{result.stdout}")
            self.assertIn("ERROR:", result.stdout)

    def test_progress_dispatch_and_done_format(self):
        self.create_app("p0")
        self.create_app("p1")
        result = self.run_runner(
            ["--app-deps", "--progress", "--app-compile-budget", "3", "2", "default", "p0", "p1"]
        )
        self.assertRegex(result.stdout, r"(?m)^INFO: dispatch \[1/2\] p0 compile_budget=2$")
        self.assertRegex(result.stdout, r"(?m)^INFO: dispatch \[2/2\] p1 compile_budget=1$")
        # 子プロセスが残っていない場合は、done の行に何も付けない。
        self.assertRegex(result.stdout, r"(?m)^INFO: done \[\d/2\] p0 rc=0 elapsed=\d{2}:\d{2}$")
        self.assertRegex(result.stdout, r"(?m)^INFO: done \[\d/2\] p1 rc=0 elapsed=\d{2}:\d{2}$")

    def test_grow_after_no_pending_apps(self):
        # short が終わると起動を待つ app がなくなるため、空いた予算 2 を long へ渡す。
        self.create_app("long", duration=3.0)
        self.create_app("short", duration=0.3)
        result = self.run_runner(
            ["--app-deps", "--progress", "--app-compile-budget", "4", "4", "default", "long", "short"]
        )
        records = self.read_records(["long", "short"])
        self.assertEqual(records["long"]["budget"], "2")
        self.assertEqual(records["short"]["budget"], "2")
        self.assertRegex(result.stdout, r"(?m)^INFO: grow long compile_budget=2->4$")
        self.assertNotIn("INFO: grow short", result.stdout)
        # 予算のファイルは、起動時の予算の行に、増やした予算の行を追記したものになる。
        self.assertEqual(records["long"]["budget_file_text"], "2\n4\n")
        self.assertEqual(records["short"]["budget_file_text"], "2\n")

    def test_no_grow_while_app_waits_for_dependency(self):
        # b が終わっても、依存の完了を待つ c が残るため、a の予算を増やさない。
        self.create_app("a", duration=2.5)
        self.create_app("b", duration=0.3)
        self.create_app("c", deps=("a",), duration=0.3)
        result = self.run_runner(
            ["--app-deps", "--progress", "--app-compile-budget", "4", "4", "default", "a", "b", "c"]
        )
        records = self.read_records(["a", "b", "c"])
        self.assertNotIn("INFO: grow", result.stdout)
        self.assertEqual(records["a"]["budget_file_text"], "2\n")
        # c は、a と b が返した予算のすべてを受けて起動する。
        self.assertEqual(records["c"]["budget"], "4")
        _, max_budget = peak_usage(records.values())
        self.assertLessEqual(max_budget, 4)

    def test_grow_splits_evenly_and_gives_remainder_to_earlier_apps(self):
        # 予算 8 を 4 つに 2 ずつ割り振り、w が返した 2 を走っている 3 つに分ける。
        # 均等に分けると 0 ずつで、端数の 2 を先に起動した x と y へ 1 ずつ渡す。
        names = ["x", "y", "z", "w"]
        for name in names:
            self.create_app(name, duration=0.3 if name == "w" else 3.0)
        result = self.run_runner(
            ["--app-deps", "--progress", "--app-compile-budget", "8", "4", "default", *names]
        )
        records = self.read_records(names)
        self.assertEqual([records[n]["budget"] for n in names], ["2", "2", "2", "2"])
        # 遅いランナーでは x、y、z の終わる時刻がずれ、先に終わった app の予算がさらに渡される。
        # w の終了の直後から次の終了までの grow の行だけを確かめる。
        lines = result.stdout.splitlines()
        start = next(i for i, line in enumerate(lines) if line.startswith("INFO: done [1/4] w "))
        first_grows = []
        for line in lines[start + 1:]:
            if line.startswith("INFO: done "):
                break
            if line.startswith("INFO: grow "):
                first_grows.append(line)
        self.assertEqual(
            first_grows,
            ["INFO: grow x compile_budget=2->3", "INFO: grow y compile_budget=2->3"],
        )
        self.assertTrue(records["x"]["budget_file_text"].startswith("2\n3\n"))
        self.assertTrue(records["z"]["budget_file_text"].startswith("2\n"))

    def test_grow_respects_cap(self):
        # 予算 10 を 4、3、3 に割り振り、z が返した 3 を x と y に分ける。
        # 均等に分けると x に 2、y に 1 だが、上限 5 の x には 1 だけ渡し、残りの 1 を y へ回す。
        names = ["x", "y", "z"]
        for name in names:
            self.create_app(name, duration=0.3 if name == "z" else 3.0)
        result = self.run_runner(
            [
                "--app-deps", "--progress",
                "--app-compile-budget", "10", "--app-compile-budget-cap", "5",
                "3", "default", *names,
            ]
        )
        records = self.read_records(names)
        self.assertEqual([records[n]["budget"] for n in names], ["4", "3", "3"])
        self.assertRegex(result.stdout, r"(?m)^INFO: grow x compile_budget=4->5$")
        self.assertRegex(result.stdout, r"(?m)^INFO: grow y compile_budget=3->5$")
        self.assertEqual(records["x"]["budget_file_text"], "4\n5\n")
        self.assertEqual(records["y"]["budget_file_text"], "3\n5\n")

    def test_grow_skips_apps_at_cap(self):
        # 上限に達した app には渡さず、空いた予算は使われないまま残る。
        self.create_app("big", duration=2.5)
        self.create_app("small", duration=0.3)
        result = self.run_runner(
            [
                "--app-deps", "--progress",
                "--app-compile-budget", "6", "--app-compile-budget-cap", "3",
                "2", "default", "big", "small",
            ]
        )
        records = self.read_records(["big", "small"])
        self.assertEqual(records["big"]["budget"], "3")
        self.assertNotIn("INFO: grow", result.stdout)
        self.assertEqual(records["big"]["budget_file_text"], "3\n")

    @unittest.skipIf(os.name == "nt", "[Linux] 子プロセスの残りの表示は Linux だけで行う")
    def test_done_reports_remaining_children(self):
        app_dir = self.root / "bg"
        app_dir.mkdir()
        # make の終了後も残る子プロセス (sleep) を、app のプロセス グループの中に作る。
        (app_dir / "makefile").write_text(
            "SHELL := /bin/bash\n.PHONY: default\ndefault:\n\t@(sleep 2 &)\n",
            encoding="utf-8",
            newline="\n",
        )
        result = self.run_runner(
            ["--app-deps", "--progress", "--app-compile-budget", "2", "2", "default", "bg"]
        )
        self.assertRegex(
            result.stdout,
            r"(?m)^INFO: done \[1/1\] bg rc=0 elapsed=\d{2}:\d{2} children=remaining\[\d+:sleep\]$",
        )

    def test_invalid_cap_options_exit_2(self):
        self.create_app("inv")
        cases = [
            ["--app-deps", "--app-compile-budget", "4", "--app-compile-budget-cap", "0", "2", "default", "inv"],
            ["--app-deps", "--app-compile-budget", "4", "--app-compile-budget-cap", "x", "2", "default", "inv"],
            ["--app-deps", "--app-compile-budget-cap", "4", "2", "default", "inv"],
        ]
        for args in cases:
            result = self.run_runner(args, check=False)
            self.assertEqual(result.returncode, 2, f"args={args}\n{result.stdout}")
            self.assertIn("ERROR:", result.stdout)


class ParallelResolutionTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="makefw_parallel_")
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.makefile = self.root / "makefile"
        self.makefile.write_text(
            f"""SHELL := /bin/bash
include {PARALLEL_MK.as_posix()}

.PHONY: inspect inspect-budget
inspect:
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \\
	$(call _MAKEFW_APP_BUDGET_SHELL) \\
	printf 'jobs=%s\\n' "$$jobs"; \\
	printf 'compile_budget=%s\\n' "$$compile_budget"; \\
	printf 'cl_jobs=%s\\n' "$$cl_jobs"; \\
	printf 'msbuild_jobs=%s\\n' "$$msbuild_jobs"; \\
	printf 'parallel_user_explicit=%s\\n' "$$parallel_user_explicit"; \\
	printf 'app_budget_args=%s\\n' "$$app_budget_args"; \\
	printf 'parallel_make_args=%s\\n' "$$parallel_make_args"; \\
	printf 'has_jobs_eff=%s\\n' "$${{JOBS_EFFECTIVE+x}}"; \\
	printf 'has_cl_mp=%s\\n' "$${{MAKEFW_CL_MP_JOBS+x}}"; \\
	printf 'has_msbuild=%s\\n' "$${{MAKEFW_MSBUILD_JOBS+x}}"; \\
	printf 'has_cpu_budget=%s\\n' "$${{MAKEFW_CPU_BUDGET+x}}"
""",
            encoding="utf-8",
            newline="\n",
        )

    def eval_make(self, args=(), extra_env=None, check=True):
        result = subprocess.run(
            ["make", "--no-print-directory", f"SHELL={BASH}", *args],
            cwd=self.root,
            env=clean_makefw_env(extra_env),
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            encoding="utf-8",
            timeout=30,
        )
        if check:
            self.assertEqual(result.returncode, 0, result.stdout)
        parsed = {}
        for line in result.stdout.splitlines():
            if "=" in line:
                key, value = line.split("=", 1)
                parsed[key] = value
        return result, parsed

    def test_app_compile_budget_overrides_compile_budget(self):
        _, linux = self.eval_make(
            args=["OS=Linux"],
            extra_env={"MAKEFW_APP_COMPILE_BUDGET": "3", "MAKEFW_CPU_BUDGET": "8"},
        )
        self.assertEqual(linux["compile_budget"], "3")
        self.assertEqual(linux["jobs"], "3")

        _, windows = self.eval_make(
            args=["OS=Windows_NT"],
            extra_env={"MAKEFW_APP_COMPILE_BUDGET": "3", "MAKEFW_CPU_BUDGET": "8"},
        )
        self.assertEqual(windows["compile_budget"], "3")
        self.assertLessEqual(int(windows["jobs"]) * int(windows["cl_jobs"]), 3)
        self.assertLessEqual(int(windows["jobs"]) * int(windows["msbuild_jobs"]), 3)

    def test_invalid_app_compile_budget_exits_2(self):
        for bad in ("0", "abc"):
            res, _ = self.eval_make(
                args=["OS=Linux"],
                extra_env={"MAKEFW_APP_COMPILE_BUDGET": bad},
                check=False,
            )
            self.assertEqual(res.returncode, 2, res.stdout)
            self.assertIn("MAKEFW_APP_COMPILE_BUDGET must be a positive integer", res.stdout)

    def test_explicit_parallel_options_disable_budget_allocation(self):
        cases = [
            (["OS=Linux", "-j4"], {}),
            (["OS=Linux", "-j"], {}),
            (["OS=Linux", "JOBS=4"], {}),
            (["OS=Linux", "JOBS_EFFECTIVE=4"], {}),
            (["OS=Linux"], {"JOBS_EFFECTIVE": "4"}),
            (["OS=Linux"], {"MAKEFW_CL_MP_JOBS": "2"}),
            (["OS=Linux"], {"MAKEFW_MSBUILD_JOBS": "2"}),
        ]
        for args, env in cases:
            _, parsed = self.eval_make(args=args, extra_env={**env, "MAKEFW_CPU_BUDGET": "8"})
            self.assertEqual(parsed["parallel_user_explicit"], "1", f"args={args}, env={env}")
            self.assertEqual(parsed["app_budget_args"], "", f"args={args}, env={env}")

    def test_default_enables_budget_allocation_and_unsets_inherited_vars(self):
        _, parsed = self.eval_make(
            args=["OS=Linux"],
            extra_env={"MAKEFW_CPU_BUDGET": "8", "MAKEFW_APP_BUILD_JOBS": "2"},
        )
        self.assertEqual(parsed["parallel_user_explicit"], "")
        self.assertEqual(parsed["app_budget_args"], "--app-compile-budget 4 --app-compile-budget-cap 8")
        self.assertEqual(parsed["has_jobs_eff"], "")
        self.assertEqual(parsed["has_cl_mp"], "")
        self.assertEqual(parsed["has_msbuild"], "")
        self.assertEqual(parsed["has_cpu_budget"], "x")

    def test_app_compile_budget_cap_by_os(self):
        # Linux は make の並列度の上限 8。Windows は make の並列度の上限と /MP の上限 16 の積。
        for target_os, cpu, cap in (("Linux", "72", 8), ("Windows_NT", "8", 4 * 16), ("Windows_NT", "72", 12 * 16)):
            _, parsed = self.eval_make(args=[f"OS={target_os}"], extra_env={"MAKEFW_CPU_BUDGET": cpu})
            self.assertTrue(
                parsed["app_budget_args"].endswith(f" --app-compile-budget-cap {cap}"),
                f"os={target_os}, cpu={cpu}: {parsed['app_budget_args']}",
            )

    def write_budget_file(self, content):
        path = self.root / "node.budget"
        path.write_bytes(content.encode("utf-8"))
        return path

    def eval_with_budget_file(self, content, args=("OS=Linux",), app_budget="1"):
        env = {"MAKEFW_CPU_BUDGET": "16", "MAKEFW_APP_COMPILE_BUDGET": app_budget}
        if content is None:
            env["MAKEFW_APP_COMPILE_BUDGET_FILE"] = (self.root / "missing.budget").as_posix()
        else:
            env["MAKEFW_APP_COMPILE_BUDGET_FILE"] = self.write_budget_file(content).as_posix()
        _, parsed = self.eval_make(args=list(args), extra_env=env)
        return parsed

    def test_budget_file_uses_last_valid_line(self):
        cases = [
            ("1\n4\n", "4"),
            # 改行で終わらない最後の行は、書き込みの途中として読み飛ばす。
            ("1\n4\n6", "4"),
            ("2\n", "2"),
            # 形式が正しくない行は読み飛ばし、その前の正しい行を使う。
            ("3\nabc\n", "3"),
            ("3\n0\n07\n5x\n\n", "3"),
            # 正しい行がない場合は MAKEFW_APP_COMPILE_BUDGET を使う。
            ("abc\n", "1"),
            ("5", "1"),
            ("", "1"),
            # ファイルがない場合も MAKEFW_APP_COMPILE_BUDGET を使う。
            (None, "1"),
        ]
        for content, expected in cases:
            parsed = self.eval_with_budget_file(content)
            self.assertEqual(parsed["compile_budget"], expected, f"content={content!r}")
            self.assertEqual(parsed["jobs"], expected, f"content={content!r}")

    def test_budget_file_overrides_values_inherited_from_parent_make(self):
        # 予算 1 で起動した app の子の make は、-j1 と、起動時の予算から解決した値を引き継ぐ。
        # ジョブ サーバーを持たないため、予算のファイルを読み直し、増えた予算から並列度を解決し直す。
        inherited = ["-j1", "JOBS_EFFECTIVE=1", "MAKEFW_CL_MP_JOBS=1", "MAKEFW_MSBUILD_JOBS=1"]
        linux = self.eval_with_budget_file("1\n4\n", args=["OS=Linux", *inherited])
        self.assertEqual(linux["compile_budget"], "4")
        self.assertEqual(linux["jobs"], "4")
        self.assertTrue(linux["parallel_make_args"].startswith("-j4 JOBS_EFFECTIVE=4 "), linux)

        windows = self.eval_with_budget_file("1\n6\n", args=["OS=Windows_NT", *inherited])
        # CPU 16 の Windows の make の並列度は min(ceil(sqrt(32)), 12, 6) = 6、/MP は floor(6 / 6) = 1。
        self.assertEqual(windows["compile_budget"], "6")
        self.assertEqual(windows["jobs"], "6")
        self.assertEqual(windows["cl_jobs"], "1")
        self.assertTrue(windows["parallel_make_args"].startswith("-j6 JOBS_EFFECTIVE=6 "), windows)

        windows_mp = self.eval_with_budget_file("1\n8\n", args=["OS=Windows_NT", "MAKEFW_CPU_BUDGET=4", *inherited])
        # CPU 4 の Windows の make の並列度は min(ceil(sqrt(8)), 12, 8) = 3、/MP と -m は floor(8 / 3) = 2。
        self.assertEqual(windows_mp["jobs"], "3")
        self.assertEqual(windows_mp["cl_jobs"], "2")
        self.assertEqual(windows_mp["msbuild_jobs"], "2")

        # 増えていない場合は、引き継いだ値と同じ並列度になる。
        same = self.eval_with_budget_file("1\n", args=["OS=Linux", *inherited])
        self.assertEqual(same["jobs"], "1")
        self.assertEqual(same["cl_jobs"], "1")

    def test_budget_file_is_not_read_under_jobserver(self):
        # ジョブ サーバーを持つ make は、上位の make の並列度の中で動くため読み直さない。
        parsed = self.eval_with_budget_file("2\n4\n", args=["OS=Linux", "-j2"], app_budget="2")
        self.assertEqual(parsed["compile_budget"], "2")
        self.assertEqual(parsed["jobs"], "2")

    def test_budget_file_requires_app_compile_budget(self):
        # MAKEFW_APP_COMPILE_BUDGET がない (runner が割り振っていない) 場合は読まない。
        path = self.write_budget_file("4\n")
        _, parsed = self.eval_make(
            args=["OS=Linux"],
            extra_env={"MAKEFW_CPU_BUDGET": "16", "MAKEFW_APP_COMPILE_BUDGET_FILE": path.as_posix()},
        )
        self.assertEqual(parsed["compile_budget"], "8")

    def test_invalid_app_compile_budget_is_checked_before_budget_file(self):
        path = self.write_budget_file("4\n")
        res, _ = self.eval_make(
            args=["OS=Linux"],
            extra_env={"MAKEFW_APP_COMPILE_BUDGET": "abc", "MAKEFW_APP_COMPILE_BUDGET_FILE": path.as_posix()},
            check=False,
        )
        self.assertEqual(res.returncode, 2, res.stdout)
        self.assertIn("MAKEFW_APP_COMPILE_BUDGET must be a positive integer", res.stdout)

    def test_property_all_cpus_and_budgets_stay_within_budget(self):
        # _parallel.mk の _MAKEFW_RESOLVE_PARALLEL_SHELL を各 (OS, CPU, b) で実際に make 評価する。
        prop_mk = self.root / "prop.makefile"
        prop_mk.write_text(
            f"""SHELL := /bin/bash
include {PARALLEL_MK.as_posix()}
MAKEFW_ALLOW_JOB_FALLBACK := 1

.PHONY: eval-one
eval-one:
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \\
	printf '%s %s %s %s %s %s\\n' "$(OS)" "$(MAKEFW_CPU_BUDGET)" "$(MAKEFW_APP_COMPILE_BUDGET)" "$$jobs" "$$cl_jobs" "$$msbuild_jobs"
""",
            encoding="utf-8",
            newline="\n",
        )
        for target_os in ("Linux", "Windows_NT"):
            for cpu in (1, 2, 3, 4, 6, 8, 16, 72):
                max_b = math.ceil(cpu / 2)
                for b in range(1, max_b + 1):
                    res, _ = self.eval_make(
                        args=["-f", str(prop_mk), f"OS={target_os}", "eval-one"],
                        extra_env={
                            "MAKEFW_CPU_BUDGET": str(cpu),
                            "MAKEFW_APP_COMPILE_BUDGET": str(b),
                        },
                    )
                    fields = res.stdout.strip().split()
                    self.assertEqual(len(fields), 6, res.stdout)
                    _, _, _, jobs_s, cl_s, msbuild_s = fields
                    jobs = int(jobs_s)
                    cl_jobs = int(cl_s)
                    msbuild_jobs = int(msbuild_s)
                    self.assertGreaterEqual(jobs, 1, fields)
                    self.assertLessEqual(jobs, b, fields)
                    if target_os == "Linux":
                        self.assertEqual(jobs, min(b, 8), fields)
                    else:
                        self.assertGreaterEqual(cl_jobs, 1, fields)
                        self.assertLessEqual(cl_jobs, 16, fields)
                        self.assertGreaterEqual(msbuild_jobs, 1, fields)
                        self.assertLessEqual(msbuild_jobs, 16, fields)
                        self.assertLessEqual(jobs * cl_jobs, b, fields)
                        self.assertLessEqual(jobs * msbuild_jobs, b, fields)


if __name__ == "__main__":
    unittest.main()
