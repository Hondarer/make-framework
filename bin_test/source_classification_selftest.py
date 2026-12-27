#!/usr/bin/env python3
"""多数の外部ソースの分類・反復ビルド・元ソース更新・clean を実テンプレートで確認する。"""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

MAKEFW = Path(__file__).resolve().parents[1]
BASH = shutil.which("bash") or "bash"


def run_both(directory, args, env):
    """make を実行し、標準出力と標準エラー出力を返す。"""
    result = subprocess.run(["make", "--no-print-directory", "-j2", "IDENT=0", *args],
                            cwd=directory, env=env, capture_output=True, encoding="utf-8", timeout=240)
    assert result.returncode == 0, result.stdout + result.stderr
    assert "unexpected EOF" not in result.stderr, result.stderr
    return result.stdout, result.stderr


def run(directory, args, env):
    return run_both(directory, args, env)[0]


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8", newline="\n")



def check_directory_aliases(root, home, external, env):
    # 単体の共通関数を通して、存在しない入力と現在ディレクトリの別名を確認する。
    probe = root / "probe"
    probe.mkdir()
    write(probe / "local.c", "")
    write(external / "external.c", "")
    alias = "../probe/./local.c"
    write(probe / "makefile", f"SHELL := {BASH.replace(chr(92), '/')}\n"
          f"include {home.as_posix().replace(chr(32), chr(92) + chr(32))}/makefiles/_path_functions.mk\n"
          ".PHONY: check\ncheck:\n"
          "\t@printf '%s\\n' '$(call _makefw_source_directory_kind,missing/no.c)' "
          f"'$(call _makefw_source_directory_kind,{alias})' "
          "'$(call _makefw_source_directory_kind,../external_sources_with_a_long_directory_name/external.c)'\n")
    assert run(probe, ["check"], env).splitlines() == ["missing", "local", "external"]
    if os.name != "nt":
        (root / "alias").symlink_to(probe, target_is_directory=True)
        text = (probe / "makefile").read_text(encoding="utf-8").replace(alias, "../alias/local.c")
        write(probe / "makefile", text)
        assert run(probe, ["check"], env).splitlines() == ["missing", "local", "external"]
        (probe / ".hidden.c").symlink_to("local.c")
        with (probe / "makefile").open("a", encoding="utf-8", newline="\n") as output:
            output.write(".PHONY: links\nlinks:\n\t@printf '%s\\n' '$(call _makefw_source_link_names,$(_makefw_source_link_scan))'\n")
        assert "./.hidden.c" in run(probe, ["links"], env).split()
    else:
        text = (probe / "makefile").read_text(encoding="utf-8").replace(alias, probe.as_posix().upper() + "/local.c")
        write(probe / "makefile", text)
        assert run(probe, ["check"], env).splitlines() == ["missing", "local", "external"]
    print("PASS: missing directories and directory aliases")

def check_partial_names(root, home, env):
    """名前の一部が TEST_SRCS と一致するだけのソースを、テスト対象として扱わないことを確認する (Linux / Windows)。"""
    directory = root / "app/probe/prod/src/partial"
    external = root / "external_partial"
    write(directory / "makefile", (home / "makefiles/__template.mk").read_text(encoding="utf-8"))
    names = ("path_group.c", "path_group_context.c", "group_context.c")
    for name in names:
        stem = name[:-2]
        write(external / name, f'#ifdef _IN_TEST_SRC\nconst char {stem}_kind[] = "KIND_TEST";\n#else\nconst char {stem}_kind[] = "KIND_NORMAL";\n#endif\n')
    write(directory / "main.c", "int main(void) { return 0; }\n")
    relative = {name: Path(os.path.relpath(external / name, directory)).as_posix() for name in names}
    write(directory / "makepart.mk", f"TEST_SRCS := {relative[names[1]]}\nADD_SRCS := {relative[names[0]]} {relative[names[2]]}\n"
          + ("" if os.name == "nt" else "LIBS += gcov\n"))
    run(directory, ["build"], env)
    for name in names:
        found = [p for p in (directory / "obj").rglob(name[:-2] + (".obj" if os.name == "nt" else ".o"))]
        expected = b"KIND_TEST" if name == names[1] else b"KIND_NORMAL"
        assert len(found) == 1 and expected in found[0].read_bytes(), f"{name}: テスト対象の判定が違います"
    print("PASS: exact match of test source names")


def check_source_switch(root, home, env):
    """inject ファイルとフィルター ファイルの追加・削除による、リンクとコピーの切り替わりを確認する。"""
    if os.name == "nt":
        print("SKIP: 引き込み方の切り替わり (Windows は常にコピーで引き込みます)")
        return
    external = root / "external_switch"
    source_a, source_b = external / "a.c", external / "b.c"
    for kind, relative in (("library", "app/probe/prod/libsrc/switch"), ("executable", "app/probe/prod/src/switch")):
        directory = root / relative
        write(directory / "makefile", (home / "makefiles/__template.mk").read_text(encoding="utf-8"))
        if kind == "executable":
            write(directory / "main.c", "int main(void) { return 0; }\n")
        write(source_a, "int function_a(void) { return 1; }\n")
        write(source_b, "int function_b(void) { return 2; }\n")
        relative_sources = [Path(os.path.relpath(p, directory)).as_posix() for p in (source_a, source_b)]
        write(directory / "makepart.mk", "ADD_SRCS := " + " ".join(relative_sources) + "\n")
        local_a, local_b = directory / "a.c", directory / "b.c"
        inject, filter_file = directory / "a.inject.c", directory / "b.c.filter.sh"
        obj_a, obj_b = directory / "obj/a.o", directory / "obj/b.o"

        # 段階 1: リンクで引き込む
        run(directory, ["build"], env)
        assert local_a.is_symlink() and local_b.is_symlink(), f"{kind}: stage 1"

        # 段階 2: inject を追加してコピー元を編集し、ドライ ランがファイルを変えないことを確認する
        time.sleep(1.1)
        write(inject, "int inject_a(void) { return 3; }\n")
        write(source_a, "int function_a(void) { return 10; }\n")
        run(directory, ["-n", "build"], env)
        assert local_a.is_symlink(), f"{kind}: stage 2 (make -n changed the file)"

        # 段階 3: リンクからコピーへ置き換わる
        run(directory, ["build"], env)
        text = local_a.read_text(encoding="utf-8")
        assert not local_a.is_symlink() and "return 10" in text and text.rstrip().splitlines()[-2] == '#include "a.inject.c"', f"{kind}: stage 3\n{text}"

        # 段階 4: 再実行しても再コンパイルされない
        stamp = obj_a.stat().st_mtime_ns
        run(directory, ["build"], env)
        assert obj_a.stat().st_mtime_ns == stamp, f"{kind}: stage 4"

        # 段階 5: コピー元の編集がコピーへ反映される
        time.sleep(1.1)
        write(source_a, "int function_a(void) { return 11; }\n")
        run(directory, ["build"], env)
        text = local_a.read_text(encoding="utf-8")
        assert "return 11" in text and '#include "a.inject.c"' in text, f"{kind}: stage 5\n{text}"

        # 段階 6: フィルター ファイルを追加しても、コピー元が壊れない
        write(filter_file, "sed 's/return 2/return 20/'\n")
        run(directory, ["build"], env)
        assert source_b.read_text(encoding="utf-8") == "int function_b(void) { return 2; }\n", f"{kind}: stage 6 (source changed)"
        assert not local_b.is_symlink() and "return 20" in local_b.read_text(encoding="utf-8"), f"{kind}: stage 6"

        # 段階 7: inject とフィルターを削除すると、リンクへ戻り、コピーから作ったオブジェクトは再コンパイルされる
        stamps = (obj_a.stat().st_mtime_ns, obj_b.stat().st_mtime_ns)
        time.sleep(1.1)
        inject.unlink()
        filter_file.unlink()
        run(directory, ["build"], env)
        assert local_a.is_symlink() and local_b.is_symlink(), f"{kind}: stage 7"
        assert "return 2;" in local_b.read_text(encoding="utf-8"), f"{kind}: stage 7 (filtered content remains)"
        assert obj_a.stat().st_mtime_ns != stamps[0] and obj_b.stat().st_mtime_ns != stamps[1], f"{kind}: stage 7 (not recompiled)"

        # 段階 8: コピー元の編集がリンク経由で反映され、再コンパイルされる
        stamp = obj_b.stat().st_mtime_ns
        time.sleep(1.1)
        write(source_b, "int function_b(void) { return 21; }\n")
        run(directory, ["build"], env)
        assert "return 21" in local_b.read_text(encoding="utf-8"), f"{kind}: stage 8"
        assert obj_b.stat().st_mtime_ns != stamp, f"{kind}: stage 8 (not recompiled)"
        print(f"PASS: switching between link and copy ({kind})")


def check_copy_regeneration(root, home, env):
    """コピーで引き込んだソースが、配置の記録との不一致で作り直されることを確認する (Linux / Windows)。"""
    edited = "was edited after it was generated"
    external = root / "external_regeneration"
    names = ("plain", "inj", "both", "open")
    inject_lines = '/* Inject from test framework */\n#ifdef _IN_TEST_SRC\n#include "{}.inject.c"\n#endif // _IN_TEST_SRC\n'
    for kind, relative in (("library", "app/probe/prod/libsrc/regeneration"), ("executable", "app/probe/prod/src/regeneration")):
        directory = root / relative
        write(directory / "makefile", (home / "makefiles/__template.mk").read_text(encoding="utf-8"))
        if kind == "executable":
            write(directory / "main.c", "int main(void) { return 0; }\n")
        sources = {name: external / f"{name}.c" for name in names}
        for index, name in enumerate(names):
            write(sources[name], f"int {name}_function(void) {{ return {index + 1}; }}\n")
        # open.c は、改行で終わらないコピー元
        write(sources["open"], "int open_function(void) { return 4; }")
        relative_sources = [Path(os.path.relpath(sources[name], directory)).as_posix() for name in names]
        write(directory / "makepart.mk", "ADD_SRCS := " + " ".join(relative_sources) + "\n")
        local = {name: directory / f"{name}.c" for name in names}
        records = directory / "obj/.placement"
        inj_inject, both_inject = directory / "inj.inject.c", directory / "both.inject.c"
        write(directory / "open.inject.c", "int open_injected(void) { return 30; }\n")
        both_filter = directory / "both.c.filter.sh"
        write(inj_inject, "int inj_injected(void) { return 10; }\n")
        write(both_inject, "int both_injected(void) { return 20; }\n")
        # サイズを変えないフィルター (return 3 を return 7 に置き換える)
        write(both_filter, "sed 's/return 3/return 7/'\n")
        copies = names if os.name == "nt" else ("inj", "both", "open")

        def object_of(name):
            found = [p for p in (directory / "obj").rglob(f"{name}.obj" if os.name == "nt" else f"{name}.o")]
            assert len(found) == 1, (name, found)
            return found[0]

        def placed():
            return "".join(f"{name}:{local[name].stat().st_mtime_ns}:{local[name].read_text(encoding='utf-8')}" for name in copies)

        def record_texts():
            return {p.name: p.read_text(encoding="utf-8") for p in sorted(records.glob("*.record"))}

        # 段階 1: ドライ ランは記録もコピーも作らない
        run(directory, ["-n", "build"], env)
        assert not records.exists() and not any(local[name].exists() for name in names), f"{kind}: stage 1 (make -n changed files)"

        # 段階 2: 初回のビルドで、コピーと同じ数の記録ができる
        run(directory, ["build"], env)
        assert sorted(record_texts()) == sorted(f"{name}.c.record" for name in copies), f"{kind}: stage 2 {sorted(record_texts())}"
        # inject の結合は、コピー元の内容、空行 1 行、結合の 4 行の順になる。
        # コピー元が改行で終わらない場合は、改行を補ってから同じ形にする。
        text = local["inj"].read_bytes().decode("utf-8")
        assert text == "int inj_function(void) { return 2; }\n\n" + inject_lines.format("inj"), f"{kind}: stage 2 (inject)\n{text!r}"
        text = local["open"].read_bytes().decode("utf-8")
        assert text == "int open_function(void) { return 4; }\n\n" + inject_lines.format("open"), f"{kind}: stage 2 (no trailing newline)\n{text!r}"
        text = local["both"].read_text(encoding="utf-8")
        assert "return 7" in text and '#include "both.inject.c"' in text, f"{kind}: stage 2 (filter)\n{text}"

        # 段階 3: 変化のないビルドは、コピーを作り直さず、何も表示せず、再コンパイルしない
        before, stamps = placed(), {name: object_of(name).stat().st_mtime_ns for name in names}
        saved_records = record_texts()
        out, err = run_both(directory, ["build"], env)
        assert placed() == before and record_texts() == saved_records, f"{kind}: stage 3 (copy regenerated)"
        assert stamps == {name: object_of(name).stat().st_mtime_ns for name in names}, f"{kind}: stage 3 (recompiled)"
        assert not any(line.startswith(("cp ", "cat ", "echo ")) for line in out.splitlines()) and edited not in err, f"{kind}: stage 3 (output)\n{out}{err}"

        # 段階 4: コピーを手で編集しても、ドライ ランはコピーも記録も変えない
        time.sleep(1.1)
        for name in copies:
            with local[name].open("a", encoding="utf-8", newline="\n") as output:
                output.write("int hand_edit;\n")
        before = placed()
        run(directory, ["-n", "build"], env)
        assert placed() == before and record_texts() == saved_records, f"{kind}: stage 4 (make -n changed files)"

        # 段階 5: 手で編集したコピーは、警告を表示して作り直され、再コンパイルされる
        out, err = run_both(directory, ["build"], env)
        for name in copies:
            assert "hand_edit" not in local[name].read_text(encoding="utf-8"), f"{kind}: stage 5 ({name} was not regenerated)"
            assert f"WARNING: {name}.c {edited}" in err, f"{kind}: stage 5 ({name}: no warning)\n{err}"
            assert object_of(name).stat().st_mtime_ns != stamps[name], f"{kind}: stage 5 ({name} was not recompiled)"
        assert "return 7" in local["both"].read_text(encoding="utf-8"), f"{kind}: stage 5 (filter)"
        out, err = run_both(directory, ["build"], env)
        assert edited not in err, f"{kind}: stage 5 (warning repeated)\n{err}"

        # 段階 6: 更新日時を保ったままサイズが変わる編集も、作り直される
        stat_before = local["inj"].stat()
        with local["inj"].open("a", encoding="utf-8", newline="\n") as output:
            output.write("int hand_edit;\n")
        os.utime(local["inj"], ns=(stat_before.st_atime_ns, stat_before.st_mtime_ns))
        out, err = run_both(directory, ["build"], env)
        assert "hand_edit" not in local["inj"].read_text(encoding="utf-8") and f"WARNING: inj.c {edited}" in err, f"{kind}: stage 6\n{err}"

        # 段階 7: コピー元の変更は、警告なしでコピーへ反映される (コピー元がコピーより古い日時でも反映される)
        write(sources["inj"], "int inj_function(void) { return 12; }\n")
        past = time.time() - 3600
        os.utime(sources["inj"], (past, past))
        out, err = run_both(directory, ["build"], env)
        text = local["inj"].read_text(encoding="utf-8")
        assert "return 12" in text and '#include "inj.inject.c"' in text and edited not in err, f"{kind}: stage 7\n{text}{err}"

        # 段階 8: 記録を削除すると、警告なしで作り直される
        (records / "inj.c.record").unlink()
        stamp = local["inj"].stat().st_mtime_ns
        time.sleep(1.1)
        out, err = run_both(directory, ["build"], env)
        assert local["inj"].stat().st_mtime_ns != stamp and (records / "inj.c.record").exists() and edited not in err, f"{kind}: stage 8\n{err}"

        # 段階 9: フィルター ファイルだけを削除すると、inject を残したまま、フィルターなしで作り直される
        #         (フィルターはコピーのサイズを変えないため、有無の記録で検出する)
        stamp = object_of("both").stat().st_mtime_ns
        time.sleep(1.1)
        both_filter.unlink()
        out, err = run_both(directory, ["build"], env)
        text = local["both"].read_text(encoding="utf-8")
        assert "return 3" in text and '#include "both.inject.c"' in text and not local["both"].is_symlink(), f"{kind}: stage 9\n{text}"
        assert edited not in err and object_of("both").stat().st_mtime_ns != stamp, f"{kind}: stage 9 (warning or not recompiled)\n{err}"

        # 段階 10: inject ファイルを削除すると、次のビルドが成功し、inject なしの内容へ置き換わる
        #          (Linux はリンクへ戻る。Windows は inject の結合がないコピーになる)
        stamp = object_of("inj").stat().st_mtime_ns
        time.sleep(1.1)
        inj_inject.unlink()
        out, err = run_both(directory, ["build"], env)
        text = local["inj"].read_text(encoding="utf-8")
        assert "inj.inject.c" not in text and "return 12" in text and edited not in err, f"{kind}: stage 10\n{text}{err}"
        assert local["inj"].is_symlink() == (os.name != "nt"), f"{kind}: stage 10 (placement kind)"
        assert object_of("inj").stat().st_mtime_ns != stamp, f"{kind}: stage 10 (not recompiled)"

        # 段階 11: inject ファイルを戻すと、次のビルドで inject を結合したコピーへ置き換わる
        time.sleep(1.1)
        write(inj_inject, "int inj_injected(void) { return 11; }\n")
        out, err = run_both(directory, ["build"], env)
        text = local["inj"].read_text(encoding="utf-8")
        assert not local["inj"].is_symlink() and '#include "inj.inject.c"' in text and edited not in err, f"{kind}: stage 11\n{text}{err}"

        # 段階 12: clean は、コピーと記録を削除する
        run(directory, ["clean"], env)
        assert not records.exists() and not any(local[name].exists() for name in names), f"{kind}: stage 12"
        print(f"PASS: regeneration of copied sources ({kind})")


def main():
    with tempfile.TemporaryDirectory(prefix="makefw-classification-") as temporary:
        root = Path(temporary)
        home = root / "framework/makefw"
        for name in ("makefiles", "bin_internal"):
            shutil.copytree(MAKEFW / name, home / name)
        write(root / ".workspaceRoot", "")
        directory = root / "app/probe/prod/libsrc/probe"
        write(directory / "makefile", (home / "makefiles/__template.mk").read_text(encoding="utf-8") + "\n"
              ".PHONY: classify\nclassify:\n"
              "\t@printf 'DIRECT=%s COPY=%s LINK=%s\\n' '$(words $(DIRECT_SRCS))' '$(words $(CP_SRCS))' '$(words $(LINK_SRCS))'\n")
        external = root / "external_sources_with_a_long_directory_name"
        sources = []
        for i in range(80):
            path = external / f"source_{i:03d}_with_a_long_name_for_source_classification.c"
            write(path, f"int function_{i}(void) {{ return {i}; }}\n")
            sources.append(path)
        relative = [Path(os.path.relpath(p, directory)).as_posix() for p in sources]
        write(directory / "makepart.mk", "ADD_SRCS := " + " ".join(relative) + "\n")
        env = {key: value for key, value in os.environ.items()
               if not key.startswith("MAKEFW_") and key not in ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "WORKSPACE_DIR", "MYAPP_DIR", "APP_DIR")}
        env["MAKEFW_HOME"] = home.as_posix()
        env["MAKEFW_CL_MP_JOBS"] = "2"
        env["MAKEFW_FILES_LANG"] = "C.UTF-8"
        run(directory, ["-n", "build"], env)
        assert not list(directory.rglob("*.expected")), "dry run wrote link configuration"
        run(directory, ["build"], env)
        expected = "DIRECT=0 COPY=80 LINK=0" if os.name == "nt" else "DIRECT=0 COPY=0 LINK=80"
        assert expected in run(directory, ["classify"], env)
        objects = list((directory / "obj").rglob("*.obj" if os.name == "nt" else "*.o"))
        assert len(objects) == 80, len(objects)
        stamps = {p: p.stat().st_mtime_ns for p in objects}
        run(directory, ["build"], env)
        assert expected in run(directory, ["classify"], env)
        assert stamps == {p: p.stat().st_mtime_ns for p in objects}, "unchanged build recompiled objects"
        time.sleep(1.1)
        write(sources[-1], "int function_79(void) { return 100; }\n")
        run(directory, ["build"], env)
        changed = [p for p in objects if p.stat().st_mtime_ns != stamps[p]]
        assert any(p.stem == sources[-1].stem for p in changed), changed
        if os.name == "nt":
            assert len(changed) == 1, changed
        assert "return 100" in (directory / sources[-1].name).read_text(encoding="utf-8")
        run(directory, ["clean"], env)
        assert not any((directory / p.name).exists() for p in sources), "clean left imported sources"
        print("PASS: 80 external sources, repeat build, last-source update and clean")

        # 外部のソースと同名のローカル実体は、以前の引き込みの残骸として扱い、両 OS で次のビルドで引き込み直す。
        # Linux ではリンクへ置き換わる。Windows では配置の記録と一致しないため、コピーへ置き換わる。
        write(directory / sources[0].name, "int local_override(void) { return 1; }\n")
        result = run(directory, ["classify"], env)
        assert expected in result, result
        run(directory, ["build"], env)
        if os.name != "nt":
            assert (directory / sources[0].name).is_symlink(), "local file was not replaced by a link"
        assert "return 0" in (directory / sources[0].name).read_text(encoding="utf-8")
        print("PASS: local file with an external source name is replaced")

        check_directory_aliases(root, home, external, env)
        check_partial_names(root, home, env)
        check_source_switch(root, home, env)
        check_copy_regeneration(root, home, env)
        warnings = [p for p in root.rglob("*.warn") if p.stat().st_size]
        assert not warnings, warnings


if __name__ == "__main__":
    main()
