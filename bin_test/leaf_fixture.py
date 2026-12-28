"""一時ワークスペースの末端のディレクトリを、実際の C/C++ テンプレートでビルドするテストの共通部分。

Windows では、実際のツールでビルドする。
Linux では、Linux の分岐を GCC でビルドするほか、Windows の分岐を偽のツールで動かす。
偽のツールは、このファイルを `python3 leaf_fixture.py --tool <名前> <引数...>` の形で起動する。
テスト用の環境変数 MAKEFW_FIXTURE_LOG のディレクトリに、起動したツールと引数を、起動ごとに 1 つのファイルで記録する。
"""

import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]
WINDOWS = os.name == "nt"
# この OS で確かめるテンプレートの分岐。Linux では、Windows の分岐を偽のツールで確かめる。
PLATFORMS = ("Windows",) if WINDOWS else ("Linux", "Windows")
# PATH 上の bash を明示し、Windows の System32 にある WSL 用 bash を避ける。
# see: https://learn.microsoft.com/en-us/windows/win32/api/processthreadsapi/nf-processthreadsapi-createprocessw
BASH = shutil.which("bash") or "bash"


def log_tool(name, args):
    log = os.environ.get("MAKEFW_FIXTURE_LOG")
    if log:
        # make は複数のツールを同時に起動する。Windows では、1 つのファイルへ同時に追記すると記録が失われる場合がある。
        # see: https://learn.microsoft.com/en-us/cpp/c-runtime-library/reference/open-wopen
        path = Path(log) / f"{time.time_ns():020}-{os.getpid()}.json"
        path.write_text(json.dumps([name, *args], ensure_ascii=False), encoding="utf-8")


def option_values(args, name):
    return [args[index + 1] for index, arg in enumerate(args[:-1]) if arg == name]


def read_response_files(args):
    """link.exe と lib.exe と同じく、応答ファイル (@<ファイル>) の中の引数を展開する。"""
    expanded = []
    for arg in args:
        if arg.startswith("@"):
            for line in Path(arg[1:]).read_text(encoding="utf-8").splitlines():
                expanded.extend(shlex.split(line))
        else:
            expanded.append(arg)
    return expanded


def fake_rc(args):
    """.rc と、そこから読むファイルの内容だけで決まる .res を書く。"""
    source = Path(args[-1])
    directories = [Path("."), *map(Path, option_values(args, "/i"))]
    output = Path(option_values(args, "/fo")[0])
    text = source.read_text(encoding="utf-8")
    parts = [" ".join(arg for arg in args if arg.startswith("/d")), text]
    for name in re.findall(r'"([^"]+)"', text):
        found = next((directory / name for directory in directories if (directory / name).is_file()), None)
        if found:
            parts.append(found.read_text(encoding="utf-8"))
    if "RC_NOTICE" in text:
        print(f"{source} : warning RC4005 : RC_NOTICE")
    if "RC_FAILURE" in "".join(parts):
        # 途中まで書いてから失敗する。
        output.write_text("partial\n", encoding="utf-8")
        print(f"{source}(1) : error RC2104 : RC_FAILURE")
        return 1
    output.write_text("\n".join(parts), encoding="utf-8")
    return 0


def fake_mc(args):
    """.mc の内容と指定で決まる .rc、.h、.bin を書く。"""
    source = Path(args[-1])
    text = source.read_text(encoding="utf-8")
    flags = " ".join(args[:-1])
    (Path(option_values(args, "-r")[0]) / (source.stem + ".rc")).write_text(f"1 11 \"MSG00001.bin\"\n// {flags}\n", encoding="utf-8")
    if "MC_FAILURE" in text:
        print(f"{source}(1) : error : MC_FAILURE")
        return 1
    (Path(option_values(args, "-r")[0]) / "MSG00001.bin").write_text(text, encoding="utf-8")
    (Path(option_values(args, "-h")[0]) / (source.stem + ".h")).write_text(f"/* {flags} */\n{text}", encoding="utf-8")
    return 0


def fake_powershell(args):
    script = Path(args[args.index("-File") + 1]).name
    if script != "msvc_compile.ps1":
        sys.stdout.write(sys.stdin.read())
        return 0
    objdir = Path(args[args.index("-ObjDir") + 1])
    condition = Path(args[args.index("-ConditionFile") + 1]).read_text(encoding="utf-8").strip()
    for source in args[args.index("-Sources") + 1].split():
        stem = Path(source).stem
        (objdir / (stem + ".obj")).write_text(Path(source).read_text(encoding="utf-8"), encoding="utf-8")
        (objdir / (stem + ".d")).write_text(
            f"{objdir.as_posix()}/{stem}.obj: {source}\n\n_MAKEFW_COMPILED_CONFIG_{stem}.obj := {condition}\n",
            encoding="utf-8")
    for flag in args[args.index("-Flags") + 1].split():
        if flag.startswith("/Fd:"):
            Path(flag[4:]).touch()
    return 0


def fake_cl(args):
    """1 つのソースだけを、直接コンパイルする呼び出し (_ident.mk)。"""
    output = Path(next(arg[3:] for arg in args if arg.startswith("/Fo")))
    output.write_text(Path(args[-1]).read_text(encoding="utf-8"), encoding="utf-8")
    return 0


def fake_link(args):
    """引数と、リンカーが読む .def とマニフェストの内容を、成果物に書く。"""
    args = read_response_files(args)
    output = Path(next(arg[5:] for arg in args if arg.startswith("/OUT:")))
    inputs = {arg: Path(arg.split(":", 1)[1]).read_text(encoding="utf-8")
              for arg in args if arg.startswith(("/DEF:", "/MANIFESTINPUT:"))}
    output.write_text(json.dumps({"args": args, "inputs": inputs}, ensure_ascii=False), encoding="utf-8")
    if output.suffix != ".lib":
        output.with_suffix(".pdb").touch()
    if output.suffix == ".dll":
        output.with_suffix(".lib").touch()
    return 0


def fake_cvtres(args):
    output = next(arg[5:] for arg in args if arg.startswith("/OUT:"))
    shutil.copyfile(args[-1], output)
    return 0


def fake_cygpath(args):
    for arg in args:
        if not arg.startswith("-"):
            print(arg)
    return 0


TOOLS = {"rc.exe": fake_rc, "mc.exe": fake_mc, "powershell": fake_powershell, "cl": fake_cl, "link": fake_link,
         "lib": fake_link, "cvtres": fake_cvtres, "cygpath": fake_cygpath}


class Workspace:
    """makefw を複製した、パスに空白を含む一時ワークスペース。使い終えたら close で削除する。"""

    def __init__(self, platform):
        self.fake = platform == "Windows" and not WINDOWS
        self.platform = platform
        self.temporary = tempfile.TemporaryDirectory(prefix="makefw leaf ")
        self.root = Path(self.temporary.name).resolve()
        self.home = self.root / "framework/makefw"
        for name in ("makefiles", "bin_internal"):
            shutil.copytree(MAKEFW / name, self.home / name)
        self.write(".workspaceRoot", "")
        self.log = self.root / "tools-log"
        self.log.mkdir()
        self.template = (self.home / "makefiles/__template.mk").read_text(encoding="utf-8")
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith(("MAKEFW_", "GIT_")) and key not in
                    ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "WORKSPACE_DIR", "MYAPP_DIR", "APP_DIR", "IDENT", "CONFIG",
                     "PLATFORM", "PLATFORM_LINUX", "PLATFORM_WINDOWS")}
        self.env.update(MAKEFW_HOME=self.home.as_posix(), MAKEFW_CL_MP_JOBS="2", MAKEFW_FILES_LANG="C.UTF-8",
                        MAKEFW_FIXTURE_LOG=self.log.as_posix())
        self.arguments = ["IDENT=0"]
        if self.fake:
            # MAKEFW_POWERSHELL などのコマンドのパスには、空白を含められない。
            self.temporary_tools = tempfile.TemporaryDirectory(prefix="makefw-tools-")
            self.tools = Path(self.temporary_tools.name)
            for name in TOOLS:
                self.fake_tool(self.tools, name)
            tool = {name: (self.tools / name).as_posix() for name in TOOLS}
            self.env.update(PLATFORM="Windows", MAKEFW_TARGET_ARCH="windows_x64", MAKEFW_BASH_PATH=BASH,
                            MAKEFW_CL_PATH="unused", MAKEFW_DOTNET_PATH="unused",
                            PATH=self.tools.as_posix() + os.pathsep + os.environ["PATH"])
            self.arguments += ["CC=cl", "CXX=cl", f"LD={tool['link']}", f"AR={tool['lib']}",
                               f"MAKEFW_POWERSHELL={tool['powershell']}", f"CVTRES={tool['cvtres']}"]

    def close(self):
        self.temporary.cleanup()
        if self.fake:
            self.temporary_tools.cleanup()

    def fake_tool(self, directory, name):
        directory.mkdir(parents=True, exist_ok=True)
        path = directory / name
        path.write_text("#!/bin/bash\nexec " + shlex.join([sys.executable, Path(__file__).resolve().as_posix(), "--tool", name])
                        + ' "$@"\n', encoding="utf-8", newline="\n")
        path.chmod(0o755)
        return path

    def write(self, relative, content):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8", newline="\n")
        return path


class Leaf:
    """1 つの末端のディレクトリ。kind は src (EXE) か libsrc (ライブラリ)。"""

    def __init__(self, workspace, kind, name="probe"):
        self.workspace = workspace
        self.relative = f"sample/{kind}/{name}"
        self.directory = workspace.root / self.relative
        self.write("makefile", workspace.template)
        self.output = ""

    def write(self, name, content):
        return self.workspace.write(f"{self.relative}/{name}", content)

    def make(self, *arguments, ok=True, jobs=("-j2",), env=None):
        """make を実行し、起動したツールの記録を self.tools に残す。"""
        for record in self.workspace.log.iterdir():
            record.unlink()
        result = subprocess.run(
            ["make", "--no-print-directory", *jobs, *self.workspace.arguments, *arguments],
            cwd=self.directory, env={**self.workspace.env, **(env or {})},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf-8", errors="backslashreplace", timeout=300)
        self.output = result.stdout
        if (result.returncode == 0) != ok:
            raise AssertionError(f"make の終了コード: {result.returncode}\n{result.stdout}")
        self.tools = [json.loads(record.read_text(encoding="utf-8")) for record in sorted(self.workspace.log.iterdir())]
        return self.output

    def snapshot(self):
        """ディレクトリの下の全ファイルの更新時刻。増えたファイルと消えたファイルも違いになる。"""
        files = {path.relative_to(self.directory).as_posix(): path.lstat().st_mtime_ns
                 for path in self.directory.rglob("*") if not path.is_dir()}
        if self.workspace.platform == "Linux":
            return files
        # Windows では、変更がなくても、スクリプトやリンカーへ渡す一覧のファイルを毎回書き出す
        # (_link_objects.mk の引数の一覧と、_msvc_compile.mk のソースの一覧)。更新時刻は判定に使われない。
        return {name: stamp for name, stamp in files.items()
                if ".link-" not in name and not name.endswith((".link.mk.output", "/_find_dirty_srcs.list"))}

    def changes(self, *arguments, **options):
        """make で増えたファイル、消えたファイル、更新されたファイルの名前を返す。"""
        before = self.snapshot()
        self.make(*arguments, **options)
        after = self.snapshot()
        return sorted(name for name in before.keys() | after.keys() if before.get(name) != after.get(name))


def main():
    name, args = sys.argv[2], sys.argv[3:]
    log_tool(name, args)
    return TOOLS[name](args)


if __name__ == "__main__":
    sys.exit(main())
