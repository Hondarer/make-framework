#!/usr/bin/env python3
"""doxy_signature.py の v2 署名、変更検知、ツール版の扱いを検証する。"""

from __future__ import annotations

import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

MAKEFW = Path(__file__).resolve().parents[1]
SIGNATURE_SCRIPT = MAKEFW / "bin_internal/doxy_signature.py"

MAKEFW_LIST_SCRIPT = """#!/bin/bash
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || exit
makefw_dir=$(cd "$script_dir/.." && pwd -P) || exit
{
    for path in "$makefw_dir"/makefiles/* "$script_dir"/*.sh "$script_dir"/*.py "$script_dir"/*.ps1; do
        [ -f "$path" ] && printf '%s\\n' "$path"
    done
} | LC_ALL=C sort
"""

DOXYFW_LIST_SCRIPT = """#!/bin/bash
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P) || exit
doxyfw_dir=$(cd "$script_dir/.." && pwd -P) || exit
{
    for name in makefile Doxyfile doxybook2-config.json; do
        path="$doxyfw_dir/$name"
        [ -f "$path" ] && printf '%s\\n' "$path"
    done
    for dir_name in bin_internal templates; do
        dir_path="$doxyfw_dir/$dir_name"
        if [ -d "$dir_path" ]; then
            find "$dir_path" -name __pycache__ -prune -o -type f -print
        fi
    done
} | LC_ALL=C sort
"""


class DoxySignatureTest(unittest.TestCase):
    def setUp(self) -> None:
        temp = tempfile.TemporaryDirectory(prefix="makefw doxy sig ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve() / "workspace space"
        self.tools_dir = Path(temp.name).resolve() / "tools"
        self.tools_dir.mkdir(parents=True)

        # framework/makefw
        self.write("framework/makefw/makefiles/__each_app_template.mk", "# template\n")
        self.write("framework/makefw/bin_internal/list_signature_inputs.sh", MAKEFW_LIST_SCRIPT)
        self.write("framework/makefw/bin_internal/doxy_signature.py", SIGNATURE_SCRIPT.read_text(encoding="utf-8"))
        self.write("framework/makefw/bin_internal/unrelated.sh", "#!/bin/bash\n")

        # framework/doxyfw
        self.write("framework/doxyfw/makefile", "# doxyfw makefile\n")
        self.write("framework/doxyfw/Doxyfile", "PROJECT_NAME = Doxygen\n")
        self.write("framework/doxyfw/doxybook2-config.json", "{}\n")
        self.write("framework/doxyfw/bin_internal/list_signature_inputs.sh", DOXYFW_LIST_SCRIPT)
        self.write("framework/doxyfw/bin_internal/run_doxyfw_make.sh", "#!/bin/bash\n")
        self.write("framework/doxyfw/templates/postprocess.sh", "#!/bin/bash\n")
        self.write("framework/doxyfw/docs/guide.md", "# guide\n")
        self.write("framework/doxyfw/bin_internal/__pycache__/mod.pyc", "cache\n")

        # app/shared & app/sample
        self.write("app/shared/prod/deep.cfg", "# deep include\n")
        self.write("app/shared/prod/mid.cfg", "@INCLUDE = ../../shared/prod/deep.cfg\n")
        self.write(
            "app/sample/prod/Doxyfile.part.public",
            "INPUT = include\nIMAGE_PATH = images\n@INCLUDE = ../../shared/prod/mid.cfg\n",
        )
        self.write("app/sample/prod/include/sample.h", "int sample(void);\n")
        self.write("app/sample/prod/images/diagram.png", "PNGDATA")
        self.write("app/sample/docs/note.md", "# note\n")

        self._make_fake_tool("doxygen", "1.17.0\nextra line\n")
        self._make_fake_tool("doxybook2", "v1.6.1\n", to_stderr=True)

    def write(self, rel_path: str, content: str) -> Path:
        target = self.root / rel_path
        target.parent.mkdir(parents=True, exist_ok=True)
        with open(target, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(content)
        return target

    def _make_fake_tool(self, name: str, output: str, exit_code: int = 0, *, to_stderr: bool = False) -> Path:
        if os.name == "nt":
            path = self.tools_dir / f"{name}.cmd"
            lines = ["@echo off"]
            redir = " 1>&2" if to_stderr else ""
            for line in output.splitlines():
                if line:
                    lines.append(f"echo {line}{redir}")
                else:
                    # cmd.exe では引数なしの echo が "ECHO is off." を出力するため、
                    # 空行は echo( で出力する。
                    lines.append(f"echo({redir}")
            lines.append(f"exit /b {exit_code}")
            path.write_text("\r\n".join(lines) + "\r\n", encoding="utf-8")
        else:
            path = self.tools_dir / name
            redir = " >&2" if to_stderr else ""
            script = (
                "#!/bin/bash\n"
                f"cat <<'EOF'{redir}\n"
                f"{output}"
                "EOF\n"
                f"exit {exit_code}\n"
            )
            path.write_text(script, encoding="utf-8", newline="\n")
            path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
        return path

    def _strip_tools_env(self, base_env: dict[str, str]) -> dict[str, str]:
        # まず doxygen と doxybook2 を含むディレクトリだけを PATH から除外する。
        # シンボリック リンクに頼らず Windows でも Linux でも同じ契約を確かめられる。
        path_entries = [entry for entry in base_env.get("PATH", "").split(os.pathsep) if entry]
        filtered_entries = [
            entry
            for entry in path_entries
            if not any(shutil.which(tool, path=entry) for tool in ("doxygen", "doxybook2"))
        ]
        filtered_path = os.pathsep.join(filtered_entries)
        required_tools = ("bash", "sh", "find", "sort", "dirname")
        if os.name == "nt":
            required_tools = required_tools + ("cygpath",)

        if all(shutil.which(tool, path=filtered_path) for tool in required_tools):
            env = dict(base_env)
            env["PATH"] = filtered_path
            return env

        # bash 等と doxygen/doxybook2 が同じディレクトリに同居する場合のフォールバック。
        safe_dir = self.root.parent / "safe_bin"
        safe_dir.mkdir(exist_ok=True)
        if os.name == "nt":
            tool_dirs: list[str] = []
            resolved_tools: dict[str, str] = {}
            for tool in required_tools:
                found = shutil.which(tool, path=base_env.get("PATH", ""))
                if found:
                    resolved_tools[tool] = found
                    parent = str(Path(found).parent)
                    if parent not in tool_dirs:
                        tool_dirs.append(parent)
            # 親の Python からは safe_dir だけが見えるため doxygen/doxybook2 は absent になり、
            # ラッパーから起動される bash/cygpath の内部では元のツール ディレクトリが見える。
            escaped_dirs = os.pathsep.join(tool_dirs).replace("%", "%%")
            for tool, found in resolved_tools.items():
                escaped_found = found.replace("%", "%%")
                wrapper = safe_dir / f"{tool}.cmd"
                wrapper.write_text(
                    "@echo off\r\n"
                    "setlocal\r\n"
                    f'set "PATH={escaped_dirs};%PATH%"\r\n'
                    f'"{escaped_found}" %*\r\n',
                    encoding="utf-8",
                )
        else:
            for tool in required_tools:
                found = shutil.which(tool, path=base_env.get("PATH", ""))
                if found and not (safe_dir / Path(found).name).exists():
                    (safe_dir / Path(found).name).symlink_to(found)
        env = dict(base_env)
        env["PATH"] = str(safe_dir)
        return env

    def _env(self, *, tools_dir: Path | None = None, strip_tools: bool = False) -> dict[str, str]:
        env = dict(os.environ)
        env["WORKSPACE_DIR"] = str(self.root)
        env["MAKEFW_HOME"] = str(self.root / "framework/makefw")
        env["DOXYFW_HOME"] = str(self.root / "framework/doxyfw")
        if strip_tools:
            # bash と python3 は残し、doxygen と doxybook2 だけ PATH から外す。
            return self._strip_tools_env(env)
        elif tools_dir is not None:
            env["PATH"] = str(tools_dir) + os.pathsep + env.get("PATH", "")
        else:
            env["PATH"] = str(self.tools_dir) + os.pathsep + env.get("PATH", "")
        return env

    def run_signature(self, *, tools_dir: Path | None = None, strip_tools: bool = False):
        return subprocess.run(
            [sys.executable, str(self.root / "framework/makefw/bin_internal/doxy_signature.py"), str(self.root / "app/sample")],
            env=self._env(tools_dir=tools_dir, strip_tools=strip_tools),
            text=True,
            encoding="utf-8",
            capture_output=True,
        )

    def parse_output(self, stdout: str) -> tuple[str, dict[str, str], dict[str, str]]:
        lines = stdout.splitlines()
        self.assertTrue(lines and lines[0].startswith("DOXY_SIGNATURE=v2:"), stdout)
        files: dict[str, str] = {}
        tools: dict[str, str] = {}
        for line in lines[1:]:
            parts = line.split("\t")
            if parts[0] == "TOOL":
                tools[parts[1]] = parts[2]
            else:
                files[parts[0]] = parts[1]
        return lines[0], files, tools

    def test_stable_signature_and_entries(self) -> None:
        r1 = self.run_signature()
        r2 = self.run_signature()
        self.assertEqual(r1.returncode, 0, r1.stderr)
        self.assertEqual(r2.returncode, 0, r2.stderr)
        self.assertEqual(r1.stdout, r2.stdout)

        sig, files, tools = self.parse_output(r1.stdout)
        self.assertTrue(sig.startswith("DOXY_SIGNATURE=v2:"))
        self.assertIn("app/sample/prod/Doxyfile.part.public", files)
        self.assertIn("app/sample/prod/include/sample.h", files)
        self.assertIn("app/sample/prod/images/diagram.png", files)
        self.assertIn("app/shared/prod/mid.cfg", files)
        self.assertIn("app/shared/prod/deep.cfg", files)
        self.assertIn("framework/makefw/bin_internal/unrelated.sh", files)
        self.assertIn("framework/doxyfw/templates/postprocess.sh", files)
        self.assertNotIn("framework/doxyfw/docs/guide.md", files)
        self.assertNotIn("framework/doxyfw/bin_internal/__pycache__/mod.pyc", files)
        self.assertNotIn("app/sample/docs/note.md", files)
        self.assertEqual(tools, {"doxygen": "1.17.0", "doxybook2": "v1.6.1"})

    def test_changes_in_each_input_category_change_signature(self) -> None:
        baseline = self.run_signature()
        self.assertEqual(baseline.returncode, 0, baseline.stderr)
        base_sig = baseline.stdout.splitlines()[0]

        for rel_path, new_content in (
            ("app/sample/prod/include/sample.h", "int sample(int x);\n"),
            ("app/sample/prod/images/diagram.png", "PNGDATA2"),
            ("framework/makefw/bin_internal/unrelated.sh", "#!/bin/bash\n# changed\n"),
            ("framework/doxyfw/templates/postprocess.sh", "#!/bin/bash\n# changed\n"),
            ("app/shared/prod/deep.cfg", "# deep include changed\n"),
        ):
            with self.subTest(changed=rel_path):
                original = (self.root / rel_path).read_text(encoding="utf-8")
                self.write(rel_path, new_content)
                updated = self.run_signature()
                self.write(rel_path, original)
                self.assertEqual(updated.returncode, 0, updated.stderr)
                self.assertNotEqual(updated.stdout.splitlines()[0], base_sig)

    def test_excluded_file_change_does_not_change_signature(self) -> None:
        baseline = self.run_signature()
        self.assertEqual(baseline.returncode, 0, baseline.stderr)
        self.write("framework/doxyfw/docs/guide.md", "# updated guide\n")
        self.write("framework/doxyfw/bin_internal/__pycache__/mod.pyc", "cache2\n")
        self.write("app/sample/docs/note.md", "# updated note\n")
        after = self.run_signature()
        self.assertEqual(after.returncode, 0, after.stderr)
        self.assertEqual(baseline.stdout, after.stdout)

    def test_tool_version_change_changes_signature(self) -> None:
        baseline = self.run_signature()
        self.assertEqual(baseline.returncode, 0, baseline.stderr)
        base_sig = baseline.stdout.splitlines()[0]

        self._make_fake_tool("doxygen", "1.18.0\n")
        after_doxy = self.run_signature()
        self.assertEqual(after_doxy.returncode, 0, after_doxy.stderr)
        self.assertNotEqual(after_doxy.stdout.splitlines()[0], base_sig)

        self._make_fake_tool("doxygen", "1.17.0\n")
        self._make_fake_tool("doxybook2", "v1.6.2\n")
        after_book = self.run_signature()
        self.assertEqual(after_book.returncode, 0, after_book.stderr)
        self.assertNotEqual(after_book.stdout.splitlines()[0], base_sig)

    def test_missing_tools_emit_absent_and_change_signature(self) -> None:
        baseline = self.run_signature()
        self.assertEqual(baseline.returncode, 0, baseline.stderr)
        missing = self.run_signature(strip_tools=True)
        self.assertEqual(missing.returncode, 0, missing.stderr)
        sig, _, tools = self.parse_output(missing.stdout)
        self.assertNotEqual(sig, baseline.stdout.splitlines()[0])
        self.assertEqual(tools, {"doxygen": "absent", "doxybook2": "absent"})

    def test_failing_tool_version_fails_signature(self) -> None:
        self._make_fake_tool("doxygen", "boom\n", exit_code=2)
        result = self.run_signature()
        self.assertNotEqual(result.returncode, 0)

        self._make_fake_tool("doxygen", "\n", exit_code=0)
        empty_result = self.run_signature()
        self.assertNotEqual(empty_result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
