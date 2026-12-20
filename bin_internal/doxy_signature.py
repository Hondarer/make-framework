#!/usr/bin/env python3
"""Emit a stable v2 signature for app and framework Doxygen inputs."""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# Windows の subprocess は System32 を PATH より先に探すため、名前だけで起動すると
# WSL の bash.exe を選ぶことがある。PATH 上の bash (Git Bash など) を明示して使う。
# see: https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw
BASH = shutil.which("bash") or "bash"

DOXYGEN_EXTENSIONS = {
    ".c",
    ".cc",
    ".cxx",
    ".cpp",
    ".c++",
    ".java",
    ".ii",
    ".ixx",
    ".ipp",
    ".i++",
    ".inl",
    ".idl",
    ".ddl",
    ".odl",
    ".h",
    ".hh",
    ".hxx",
    ".hpp",
    ".h++",
    ".cs",
    ".d",
    ".php",
    ".php4",
    ".php5",
    ".phtml",
    ".inc",
    ".m",
    ".markdown",
    ".md",
    ".mm",
    ".dox",
    ".py",
    ".pyw",
    ".f90",
    ".f95",
    ".f03",
    ".f08",
    ".f",
    ".for",
    ".tcl",
    ".vhd",
    ".vhdl",
    ".ucf",
    ".qsf",
}

IMAGE_EXTENSIONS = {
    ".bmp",
    ".gif",
    ".jpeg",
    ".jpg",
    ".pbm",
    ".pgm",
    ".png",
    ".ppm",
    ".svg",
    ".webp",
    ".xpm",
}

EXCLUDED_DIRS = {
    "bin",
    "lib",
    "obj",
}

TOOLS = ("doxygen", "doxybook2")

ASSIGNMENT_RE = re.compile(r"^[ \t]*(@?[A-Za-z0-9_]+)[ \t]*(\+?=)[ \t]*(.*)$")


class SignatureError(RuntimeError):
    """Raised when the Doxygen signature cannot be computed safely."""


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Emit a stable Doxygen input signature for app and frameworks."
    )
    parser.add_argument("app_dir", help="app/<name> directory")
    parser.add_argument(
        "--workspace-dir",
        default=None,
        help="Workspace root directory (defaults to WORKSPACE_DIR or app_dir/../..)",
    )
    parser.add_argument(
        "--makefw-dir",
        default=None,
        help="framework/makefw directory (defaults to MAKEFW_HOME or script parent)",
    )
    parser.add_argument(
        "--doxyfw-dir",
        default=None,
        help="framework/doxyfw directory (defaults to DOXYFW_HOME or workspace/framework/doxyfw)",
    )
    return parser.parse_args()


def is_special_doxyfile(path: Path) -> bool:
    name = path.name
    return name == "Doxyfile.part" or name.startswith("Doxyfile.part.")


def is_doxygen_source(path: Path) -> bool:
    suffix = path.suffix.lower()
    return suffix in DOXYGEN_EXTENSIONS


def is_image_file(path: Path) -> bool:
    suffix = path.suffix.lower()
    return suffix in IMAGE_EXTENSIONS


def split_config_values(value: str) -> list[str]:
    try:
        return shlex.split(value, comments=False, posix=True)
    except ValueError:
        return value.split()


def read_config_values(path: Path, key: str, *, accumulate: bool = False) -> list[str]:
    values: list[str] = []
    pending_key = ""
    pending_operator = ""
    pending_value = ""

    def apply_value(target_key: str, operator: str, raw_value: str) -> None:
        nonlocal values
        if target_key != key:
            return
        parsed = split_config_values(raw_value)
        if operator == "=" and not accumulate:
            values = parsed
        else:
            values.extend(parsed)

    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.rstrip()
        if pending_key:
            continued = line.endswith("\\")
            if continued:
                line = line[:-1]
            pending_value = f"{pending_value} {line.strip()}"
            if continued:
                continue
            apply_value(pending_key, pending_operator, pending_value)
            pending_key = ""
            pending_operator = ""
            pending_value = ""
            continue

        match = ASSIGNMENT_RE.match(line)
        if match is None:
            continue

        current_key, operator, current_value = match.groups()
        continued = current_value.endswith("\\")
        if continued:
            current_value = current_value[:-1]

        if continued:
            pending_key = current_key
            pending_operator = operator
            pending_value = current_value.strip()
            continue

        apply_value(current_key, operator, current_value)

    if pending_key:
        apply_value(pending_key, pending_operator, pending_value)

    return values


def iter_files_under(root_dir: Path, include_images: bool):
    for root, dirs, files in os.walk(root_dir):
        root_path = Path(root)
        rel_root = root_path.relative_to(root_dir)

        dirs[:] = sorted(
            directory
            for directory in dirs
            if directory not in EXCLUDED_DIRS
            and not any(part in EXCLUDED_DIRS for part in (rel_root / directory).parts)
        )

        for filename in sorted(files):
            path = root_path / filename
            if is_doxygen_source(path) or (include_images and is_image_file(path)):
                yield path


def resolve_within(base_dir: Path, root_dir: Path, value: str) -> Path | None:
    path = Path(value)
    if not path.is_absolute():
        path = base_dir / path
    try:
        resolved = path.resolve()
        resolved.relative_to(root_dir)
    except (OSError, ValueError):
        return None
    return resolved


def normalize_shell_paths(raw_paths: list[str]) -> list[Path]:
    if not raw_paths:
        return []
    # Windows (MSYS/Git Bash) の list_signature_inputs.sh は /d/... 形式のパスを返すため、
    # Python 側で扱える混在 Windows 形式へ変換する。
    # see: https://cygwin.com/cygwin-ug-net/cygpath.html
    if os.name == "nt" and any(p.startswith("/") and not p.startswith("//") for p in raw_paths):
        cygpath = shutil.which("cygpath")
        if not cygpath:
            raise SignatureError("cygpath command not found to convert shell paths on Windows")
        result = subprocess.run(
            [cygpath, "-m", "-f", "-"],
            input="\n".join(raw_paths) + "\n",
            text=True,
            encoding="utf-8",
            capture_output=True,
        )
        if result.returncode != 0:
            raise SignatureError(f"cygpath failed: {result.stderr.strip()}")
        converted = result.stdout.splitlines()
        if len(converted) != len(raw_paths):
            raise SignatureError(
                f"cygpath returned {len(converted)} paths for {len(raw_paths)} inputs"
            )
        return [Path(p).resolve() for p in converted]
    return [Path(p).resolve() for p in raw_paths]


def resolve_dir_arg(raw: str | None, env_name: str, fallback: Path) -> Path:
    value = raw if raw is not None else os.environ.get(env_name)
    if value:
        return normalize_shell_paths([value])[0]
    return fallback.resolve()


def to_workspace_rel(path: Path, workspace_dir: Path) -> str:
    # app 外の入力 (framework のスクリプトや他 app の @INCLUDE) を区別し、
    # ワークスペース内の配置として一意に表現するため、基準をワークスペースに統一する。
    return path.resolve().relative_to(workspace_dir).as_posix()


def collect_recursive_includes(
    start_file: Path,
    prod_dir: Path,
    workspace_dir: Path,
    visited: set[Path],
    candidates: dict[str, Path],
) -> None:
    resolved_start = start_file.resolve()
    if resolved_start in visited:
        return
    visited.add(resolved_start)

    for value in read_config_values(resolved_start, "@INCLUDE", accumulate=True):
        included = resolve_within(prod_dir, workspace_dir, value)
        if included is None or not included.is_file():
            continue
        candidates[to_workspace_rel(included, workspace_dir)] = included
        collect_recursive_includes(included, prod_dir, workspace_dir, visited, candidates)


def collect_app_inputs(prod_dir: Path, workspace_dir: Path, candidates: dict[str, Path]) -> None:
    doxyfile_parts = sorted(
        path for path in prod_dir.iterdir() if path.is_file() and is_special_doxyfile(path)
    )
    visited_includes: set[Path] = set()

    for part in doxyfile_parts:
        candidates[to_workspace_rel(part, workspace_dir)] = part
        collect_recursive_includes(part, prod_dir, workspace_dir, visited_includes, candidates)

        input_values = read_config_values(part, "INPUT")
        if not input_values:
            input_values = ["."]

        image_values = read_config_values(part, "IMAGE_PATH")

        for value in input_values:
            path = resolve_within(prod_dir, prod_dir, value)
            if path is None or not path.exists():
                continue
            if path.is_file():
                if is_doxygen_source(path):
                    candidates[to_workspace_rel(path, workspace_dir)] = path
            elif path.is_dir():
                for input_file in iter_files_under(path, include_images=False):
                    candidates[to_workspace_rel(input_file, workspace_dir)] = input_file

        for value in image_values:
            path = resolve_within(prod_dir, prod_dir, value)
            if path is None or not path.exists():
                continue
            if path.is_file():
                if is_image_file(path):
                    candidates[to_workspace_rel(path, workspace_dir)] = path
            elif path.is_dir():
                for input_file in iter_files_under(path, include_images=True):
                    if is_image_file(input_file):
                        candidates[to_workspace_rel(input_file, workspace_dir)] = input_file


def collect_framework_inputs(
    framework_dir: Path,
    workspace_dir: Path,
    candidates: dict[str, Path],
) -> None:
    list_script = framework_dir / "bin_internal" / "list_signature_inputs.sh"
    if not list_script.is_file():
        raise SignatureError(f"signature input script not found: {list_script}")

    try:
        result = subprocess.run(
            [BASH, str(list_script)],
            text=True,
            encoding="utf-8",
            capture_output=True,
        )
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError) as exc:
        raise SignatureError(f"failed to run {list_script}: {exc}") from exc

    if result.returncode != 0:
        detail = result.stderr.strip() or f"exit code {result.returncode}"
        raise SignatureError(f"failed to run {list_script}: {detail}")

    raw_lines = [line for line in result.stdout.splitlines() if line]
    for path in normalize_shell_paths(raw_lines):
        if not path.is_file():
            raise SignatureError(f"signature input file does not exist: {path}")
        try:
            rel = to_workspace_rel(path, workspace_dir)
        except ValueError as exc:
            raise SignatureError(
                f"signature input is outside workspace ({workspace_dir}): {path}"
            ) from exc
        candidates[rel] = path


def get_tool_version(tool_name: str) -> str:
    tool_path = shutil.which(tool_name)
    if tool_path is None:
        return "absent"

    try:
        result = subprocess.run(
            [tool_path, "--version"],
            text=True,
            encoding="utf-8",
            capture_output=True,
        )
    except (OSError, subprocess.SubprocessError, UnicodeDecodeError) as exc:
        raise SignatureError(f"failed to run {tool_name} --version: {exc}") from exc

    if result.returncode != 0:
        raise SignatureError(
            f"{tool_name} --version exited with code {result.returncode}"
        )

    # doxybook2 は --version を標準エラーへ出力するため、標準出力が空なら標準エラーを使う。
    output_text = result.stdout if result.stdout.strip() else result.stderr
    lines = output_text.splitlines()
    first_line = lines[0].strip() if lines else ""
    if not first_line:
        raise SignatureError(f"{tool_name} --version returned empty output")

    return first_line


def hash_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def emit_signature(
    app_dir: Path,
    workspace_dir: Path,
    makefw_dir: Path,
    doxyfw_dir: Path,
) -> int:
    prod_dir = (app_dir / "prod").resolve()
    if not prod_dir.is_dir():
        print(f"ERROR: prod directory not found: {prod_dir}", file=sys.stderr)
        return 1

    candidates: dict[str, Path] = {}
    collect_app_inputs(prod_dir, workspace_dir, candidates)
    collect_framework_inputs(makefw_dir, workspace_dir, candidates)
    collect_framework_inputs(doxyfw_dir, workspace_dir, candidates)

    file_entries = [
        (relative_path, hash_file(candidates[relative_path]))
        for relative_path in sorted(candidates)
    ]
    tool_entries = [(tool_name, get_tool_version(tool_name)) for tool_name in TOOLS]

    digest = hashlib.sha256()
    digest.update(b"doxy-signature-v2\n")
    for relative_path, file_hash in file_entries:
        digest.update(relative_path.encode("utf-8"))
        digest.update(b"\0")
        digest.update(file_hash.encode("ascii"))
        digest.update(b"\n")
    for tool_name, version in tool_entries:
        digest.update(b"TOOL\0")
        digest.update(tool_name.encode("utf-8"))
        digest.update(b"\0")
        digest.update(version.encode("utf-8"))
        digest.update(b"\n")

    print(f"DOXY_SIGNATURE=v2:{digest.hexdigest()}")
    for relative_path, file_hash in file_entries:
        print(f"{relative_path}\t{file_hash}")
    for tool_name, version in tool_entries:
        print(f"TOOL\t{tool_name}\t{version}")

    return 0


def main() -> int:
    args = parse_args()
    try:
        app_dir = Path(args.app_dir).resolve()
        workspace_dir = resolve_dir_arg(args.workspace_dir, "WORKSPACE_DIR", app_dir.parents[1])
        makefw_dir = resolve_dir_arg(
            args.makefw_dir, "MAKEFW_HOME", Path(__file__).resolve().parents[1]
        )
        doxyfw_dir = resolve_dir_arg(
            args.doxyfw_dir, "DOXYFW_HOME", workspace_dir / "framework" / "doxyfw"
        )
        return emit_signature(app_dir, workspace_dir, makefw_dir, doxyfw_dir)
    except (OSError, SignatureError) as exc:
        print(f"ERROR: failed to calculate Doxygen signature: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
