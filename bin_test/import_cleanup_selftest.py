#!/usr/bin/env python3
"""TEST_SRCS と ADD_SRCS から外したソースの片付けを、実テンプレートで確認する (Linux / Windows)。

一時ディレクトリに makefw を複製し、小さい app をビルドする。
Linux では、inject ファイルを置いてコピーでの引き込みにする。Windows は、いつもコピーで引き込む。
"""

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]
WINDOWS = os.name == "nt"
OBJECT_SUFFIX = ".obj" if WINDOWS else ".o"
REMOVED = "INFO: Removing {} (no longer listed in TEST_SRCS or ADD_SRCS)"
KEPT = ("WARNING: {} is no longer listed in TEST_SRCS or ADD_SRCS, but it was edited after it was generated; "
        "keeping it as a regular source in this directory.\n         Delete it if it is not needed.\n")


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8", newline="\n")


def exists(path):
    """リンク先のないリンクも、あるものとして扱う。"""
    return path.is_symlink() or path.exists()


class Workspace:
    def __init__(self, root):
        self.root = root
        self.home = root / "framework/makefw"
        for name in ("makefiles", "bin_internal"):
            shutil.copytree(MAKEFW / name, self.home / name)
        write(root / ".workspaceRoot", "")
        self.template = (self.home / "makefiles/__template.mk").read_text(encoding="utf-8")
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith(("MAKEFW_", "GIT_")) and key not in
                    ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "WORKSPACE_DIR", "MYAPP_DIR", "APP_DIR", "IDENT", "CONFIG")}
        self.env.update(MAKEFW_HOME=self.home.as_posix(), MAKEFW_CL_MP_JOBS="2", MAKEFW_FILES_LANG="C.UTF-8", IDENT="0")


class Probe:
    """1 つの末端のディレクトリと、引き込むソースを置く外のディレクトリ。"""

    def __init__(self, workspace, name, kind="libsrc"):
        self.name = name
        self.directory = workspace.root / "app/probe/prod" / kind / name
        self.shared = workspace.root / "app/probe/prod/shared" / name
        self.env = dict(workspace.env)
        write(self.directory / "makefile", workspace.template)
        write(self.directory / "own.c", "const char own_mark[] = \"OWN_MARK\";\n")

    def source(self, name, mark=None):
        """名前から決まる目印の文字列を持つソースを、外のディレクトリに作る。"""
        stem = re.sub(r"\W", "_", name)
        write(self.shared / name, f"extern const char {stem}_mark[];\nconst char {stem}_mark[] = \"{mark or stem.upper() + '_MARK'}\";\n")

    def copied(self, *names):
        """Linux でも、コピーで引き込ませる。"""
        for name in names:
            stem, suffix = name.rsplit(".", 1)
            write(self.directory / f"{stem}.inject.{suffix}", "")

    def list(self, *names):
        write(self.directory / "makepart.mk", "ADD_SRCS := " + " ".join(f"../../shared/{self.name}/{name}" for name in names) + "\n")

    def make(self, *args, ok=True):
        result = subprocess.run(["make", "--no-print-directory", "-j2", *args], cwd=self.directory, env=self.env,
                                capture_output=True, encoding="utf-8", errors="replace", timeout=240)
        self.output = result.stdout + result.stderr
        assert (result.returncode == 0) == ok, self.output
        return self.output

    def stamps(self):
        return {path.name: path.stat().st_mtime_ns for path in (self.directory / "obj").rglob("*" + OBJECT_SUFFIX)}

    def settled(self):
        """もう 1 回の make で、何も表示せず、何も作り直さないことを確かめる。"""
        before = self.stamps()
        output = self.make("build")
        assert "INFO: Removing" not in output and "WARNING" not in output, output
        assert self.stamps() == before, output

    def artifact(self):
        found = [path for path in (self.directory / "lib").glob("*") if path.suffix in (".a", ".lib")]
        assert len(found) <= 1, found
        return found[0].read_bytes() if found else None

    def local(self, name):
        return self.directory / name

    def leftovers(self, name):
        """削除した引き込みに対応する、記録などのファイルを返す。"""
        stem = name.rsplit(".", 1)[0]
        return [path for path in self.directory.rglob("*")
                if path.name in (name, name + ".warn", name + ".record", stem + ".d", stem + ".ident")]


def check_unchanged_copy(workspace):
    probe = Probe(workspace, "unchanged")
    names = [f"import{index}.c" for index in range(40)]
    for name in names:
        probe.source(name)
    probe.copied(*names)
    probe.list(*names)
    probe.make("build", "IDENT=1", "LIB_TYPE=static")
    assert all(not probe.local(name).is_symlink() for name in names)
    write(probe.local("import1.c.warn"), "warning\n")
    probe.list(names[0])
    before = {path: path.lstat().st_mtime_ns for path in probe.directory.rglob("*")}
    probe.make("-n", "build")
    assert before == {path: path.lstat().st_mtime_ns for path in probe.directory.rglob("*")}, "make -n がファイルを変えました"
    output = probe.make("build")
    # 32 件を超える数でも、すべて片付ける。
    for name in names[1:]:
        assert output.count(REMOVED.format(name) + "\n") == 1, output
        assert not probe.leftovers(name), probe.leftovers(name)
    content = probe.artifact()
    assert b"IMPORT0_C_MARK" in content and b"OWN_MARK" in content and b"IMPORT1_C_MARK" not in content
    assert exists(probe.local(names[0])) and all((probe.shared / name).is_file() for name in names)
    probe.settled()
    print("PASS: 作ったままのコピーの削除")


def check_edited_copy(workspace):
    probe = Probe(workspace, "edited")
    names = ("first.c", "second.c")
    for name in names:
        probe.source(name)
    probe.copied(*names)
    for clean_first in (False, True):
        probe.list(*names)
        probe.make("build")
        for name in names:
            with probe.local(name).open("a", encoding="utf-8", newline="\n") as output:
                output.write("extern int edited_by_hand;\n")
        probe.list()
        output = probe.make("clean" if clean_first else "build")
        for name in names:
            assert output.count(KEPT.format(name)) == 1, output
            assert "edited_by_hand" in probe.local(name).read_text(encoding="utf-8")
        assert "INFO: Removing" not in output, output
        if clean_first:
            assert "WARNING" not in probe.make("build"), probe.output
        assert b"FIRST_C_MARK" in probe.artifact(), "残したソースが成果物に入っていません"
        probe.settled()
        # 記録がなくなった後は、make clean でも残る。
        assert "WARNING" not in probe.make("clean"), probe.output
        assert all(exists(probe.local(name)) for name in names)
        for name in names:
            probe.local(name).unlink()
    print("PASS: 手で変更したコピーの維持と、1 回だけの警告")


def check_clean(workspace):
    probe = Probe(workspace, "cleaned")
    names = ("copied.c", "linked.c")
    for name in names:
        probe.source(name)
    probe.copied("copied.c")
    probe.list(*names)
    probe.make("build")
    probe.list()
    output = probe.make("clean")
    for name in names:
        assert output.count(REMOVED.format(name) + "\n") == 1, output
        assert not exists(probe.local(name))
    assert not (probe.directory / "obj").exists()
    print("PASS: make clean での片付け")


def check_no_sources_left(workspace):
    probe = Probe(workspace, "emptied")
    probe.local("own.c").unlink()
    probe.source("only.c")
    probe.copied("only.c")
    probe.list("only.c")
    probe.make("build")
    assert probe.artifact()
    probe.list()
    probe.make("build")
    assert not exists(probe.local("only.c")) and probe.artifact() is None, "ソースがなくなった後も成果物が残っています"
    probe.make("build")
    print("PASS: ソースが 1 つもなくなった場合")


def check_unrecorded_file(workspace):
    probe = Probe(workspace, "unrecorded")
    probe.list()
    write(probe.local("mine.c"), "const char mine_mark[] = \"MINE_MARK\";\n")
    write(probe.local("noted.c"), "const char noted_mark[] = \"NOTED_MARK\";\n")
    # 解釈できない記録があるファイルは、作ったままとは確かめられないため残す。
    write(probe.local("obj/.placement/noted.c.record"), "broken\n")
    output = probe.make("build")
    assert "mine.c" not in "".join(line for line in output.splitlines() if "INFO" in line or "WARNING" in line), output
    assert KEPT.format("noted.c") in output, output
    probe.settled()
    probe.make("clean")
    assert exists(probe.local("mine.c")) and exists(probe.local("noted.c"))
    print("PASS: 記録のないファイルの維持")


def check_links(workspace):
    if WINDOWS:
        return
    probe = Probe(workspace, "links")
    for name in ("listed.c", "stale.c", "gone.c", "plus.cc", "different.c"):
        probe.source(name)
    probe.list("listed.c", "stale.c", "gone.c", "plus.cc")
    probe.make("build")
    probe.local("alias.c").symlink_to(f"../../shared/{probe.name}/different.c")
    probe.local("other.h").symlink_to(f"../../shared/{probe.name}/other.h")
    (probe.shared / "gone.c").unlink()
    probe.list("listed.c")
    output = probe.make("build")
    for name in ("stale.c", "gone.c", "plus.cc"):
        assert output.count(REMOVED.format(name) + "\n") == 1 and not exists(probe.local(name)), output
    assert output.count("INFO: Removing") == 3, output
    content = probe.artifact()
    assert b"LISTED_C_MARK" in content and b"DIFFERENT_C_MARK" in content
    assert b"STALE_C_MARK" not in content and b"PLUS_CC_MARK" not in content
    assert (probe.shared / "stale.c").is_file(), "リンク先のファイルを削除しました"
    probe.settled()
    probe.make("clean")
    assert probe.local("alias.c").is_symlink() and probe.local("other.h").is_symlink()
    print("PASS: リンクの削除と維持")


def check_tracked_files(workspace):
    """Git で管理しているファイルは残す。リポジトリを作らず、git ls-files の出力を差し替えて確かめる。"""
    probe = Probe(workspace, "tracked")
    names = ["copied.c"] + ([] if WINDOWS else ["linked.c"])
    for name in names:
        probe.source(name)
    probe.copied("copied.c")
    probe.list(*names)
    probe.make("build")
    # Git for Windows の bash は、起動のたびに /usr/bin などを PATH の先頭へ加えるため、PATH に置いた偽の git は使われない。
    # sh の名前で起動した bash は BASH_ENV も読まない。複製した makefw のスクリプトに、差し替える関数を加える。
    # see: https://www.gnu.org/software/bash/manual/html_node/Bash-Startup-Files.html
    script = workspace.home / "bin_internal/import_scan.sh"
    original = script.read_bytes()
    first, rest = original.split(b"\n", 1)
    listed = "".join(f"printf '%s\\0' {name}\n" for name in names)
    script.write_bytes(first + b"\n" + f'git() {{\n[ "$1 $2" = "ls-files -z" ] || return 1\n{listed}}}\n'.encode("utf-8") + rest)
    probe.list()
    for goal in ("build", "build", "clean"):
        output = probe.make(goal)
        assert "INFO: Removing" not in output and "WARNING" not in output, output
        assert all(exists(probe.local(name)) for name in names), f"{goal}: Git で管理しているファイルを削除しました"
    script.write_bytes(original)
    print("PASS: Git で管理しているファイルの維持")


def check_replaced_source(workspace):
    """同じ名前の別のファイルと、同じ名前で拡張子だけが違うファイルへの変更。"""
    probe = Probe(workspace, "replaced")
    probe.source("a/same.c", "FROM_A")
    probe.source("b/same.c", "FROM_B")
    past = time.time() - 3600
    os.utime(probe.shared / "b/same.c", (past, past))
    probe.source("changed.cc", "FROM_CC")
    probe.source("changed.cpp", "FROM_CPP")
    os.utime(probe.shared / "changed.cpp", (past, past))
    probe.list("a/same.c", "changed.cc")
    probe.make("build")
    assert b"FROM_A" in probe.artifact() and b"FROM_CC" in probe.artifact()
    probe.list("b/same.c", "changed.cpp")
    output = probe.make("build")
    content = probe.artifact()
    assert b"FROM_B" in content and b"FROM_A" not in content, output
    assert b"FROM_CPP" in content and b"FROM_CC" not in content, output
    assert output.count("INFO: Removing") == 1 and REMOVED.format("changed.cc") in output, output
    probe.settled()
    print("PASS: 同じ名前の別のファイルへの変更")


def check_fragments(workspace):
    """引き込んだ inject ファイルとフィルター ファイルを外すと、対象のソースも作り直す。"""
    probe = Probe(workspace, "fragments")
    probe.source("base.c", "BASE_BEFORE")
    probe.source("filtered.c", "FILTER_BEFORE")
    write(probe.shared / "base.inject.c", "extern const char injected[];\nconst char injected[] = \"INJECTED\";\n")
    write(probe.shared / "filtered.c.filter.sh", "sed 's/FILTER_BEFORE/FILTER_AFTER_/'\n")
    probe.list("base.c", "base.inject.c", "filtered.c", "filtered.c.filter.sh")
    probe.make("build")
    probe.make("build")
    assert '#include "base.inject.c"' in probe.local("base.c").read_text(encoding="utf-8")
    assert b"FILTER_AFTER_" in probe.artifact()
    probe.list("base.c", "filtered.c")
    output = probe.make("build")
    for name in ("base.inject.c", "filtered.c.filter.sh"):
        assert REMOVED.format(name) in output and not exists(probe.local(name)), output
    assert "WARNING" not in output, output
    assert "inject" not in probe.local("base.c").read_text(encoding="utf-8")
    assert b"FILTER_BEFORE" in probe.artifact() and b"FILTER_AFTER_" not in probe.artifact()
    probe.settled()
    print("PASS: inject ファイルとフィルター ファイルの片付け")


def check_source_changed_while_copying(workspace):
    probe = Probe(workspace, "copying")
    probe.source("late.c")
    source = (probe.shared / "late.c").as_posix()
    trigger = (workspace.root / "trigger").as_posix()
    # コピー元を読み終えた後に、コピー元を書き換えるフィルター。
    write(probe.local("late.c.filter.sh"),
          f'cat\nif [ -f "{trigger}" ]; then rm -f "{trigger}"; sleep 1.1; echo "extern int late_edit;" >> "{source}"; fi\n')
    write(workspace.root / "trigger", "")
    probe.list("late.c")
    probe.make("build")
    assert "late_edit" not in probe.local("late.c").read_text(encoding="utf-8")
    probe.make("build")
    assert "late_edit" in probe.local("late.c").read_text(encoding="utf-8"), "コピーの途中の変更を反映していません"
    probe.settled()
    print("PASS: コピーの途中で変わったコピー元")


def check_removal_failure(workspace):
    """削除に失敗したら make を失敗にする。rm を、指定した名前だけ失敗するものに差し替える。"""
    if WINDOWS:
        return
    probe = Probe(workspace, "failing")
    probe.source("locked.c")
    probe.copied("locked.c")
    probe.list("locked.c")
    probe.make("build")
    probe.list()
    tools = workspace.root / "tools"
    write(tools / "rm", f'#!/bin/sh\nfor name in "$@"; do [ "$name" != locked.c ] || exit 1; done\nexec {shutil.which("rm")} "$@"\n')
    (tools / "rm").chmod(0o755)
    path = probe.env["PATH"]
    probe.env["PATH"] = str(tools) + os.pathsep + path
    before = probe.artifact()
    probe.make("build", ok=False)
    assert exists(probe.local("locked.c")) and probe.artifact() == before
    probe.env["PATH"] = path
    probe.local("locked.c").unlink()
    probe.make("build")
    assert b"LOCKED_C_MARK" not in probe.artifact()
    print("PASS: 削除の失敗")


def check_ident_manifest(workspace):
    probe = Probe(workspace, "manifest", kind="src")
    write(probe.local("main.c"), "int main(void) { return 0; }\n")
    probe.source("outside.c")
    probe.copied("outside.c")
    # makefile を変えずに、指定だけを変える。makefile の変化は、それだけで IDENT の一覧を作り直させる。
    write(probe.local("makepart.mk"), "ADD_SRCS := $(wildcard ../../shared/manifest/*.c)\n")
    probe.env["IDENT"] = "1"
    probe.make("build")
    manifests = list((probe.directory / "obj").rglob("_ident_manifest.c"))
    assert len(manifests) == 1 and "outside.c" in manifests[0].read_text(encoding="utf-8")
    (probe.shared / "outside.c").unlink()
    probe.make("build")
    assert "outside.c" not in manifests[0].read_text(encoding="utf-8"), "IDENT の一覧に、外したソースが残っています"
    probe.settled()
    print("PASS: IDENT の一覧")


def main():
    checks = (check_unchanged_copy, check_edited_copy, check_clean, check_no_sources_left, check_unrecorded_file,
              check_links, check_tracked_files, check_replaced_source, check_fragments,
              check_source_changed_while_copying, check_removal_failure, check_ident_manifest)
    selected = sys.argv[1:]
    with tempfile.TemporaryDirectory(prefix="makefw-cleanup-") as temporary:
        root = Path(temporary).resolve()
        for check in checks:
            if selected and check.__name__ not in selected:
                continue
            check(Workspace(root / re.sub(r"^check_", "", check.__name__)))
        warnings = [path for path in root.rglob("*.warn") if path.stat().st_size]
        assert not warnings, warnings


if __name__ == "__main__":
    main()
