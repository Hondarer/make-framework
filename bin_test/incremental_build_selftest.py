#!/usr/bin/env python3
"""コンパイルの条件とヘッダーの変化が、次の make へ反映されることを実テンプレートで確認する (Linux / Windows)。

一時ディレクトリに makefw を複製し、小さい app をビルドする。
作り直したかどうかは、オブジェクトの更新時刻の変化で判定する。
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
# Windows では、オブジェクトの置き場所が同じ構成の組を使う (Debug は別のディレクトリになる)。
OTHER_CONFIG = "Release"


def write(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8", newline="\n")


def rewrite(path, content):
    """更新時刻を、必ず新しくして書き直す。"""
    time.sleep(0.05 if not WINDOWS else 1.1)
    write(path, content)


def make(directory, env, *args, ok=True):
    result = subprocess.run(["make", "--no-print-directory", "-j2", *args], cwd=directory, env=env,
                            capture_output=True, encoding="utf-8", errors="replace", timeout=240)
    output = result.stdout + result.stderr
    assert (result.returncode == 0) == ok, output
    return output


class Workspace:
    def __init__(self, root):
        self.root = root
        self.home = root / "framework/makefw"
        for name in ("makefiles", "bin_internal"):
            shutil.copytree(MAKEFW / name, self.home / name)
        write(root / ".workspaceRoot", "")
        self.template = (self.home / "makefiles/__template.mk").read_text(encoding="utf-8")
        self.env = {key: value for key, value in os.environ.items()
                    if not key.startswith("MAKEFW_") and key not in
                    ("MAKEFLAGS", "MFLAGS", "MAKELEVEL", "WORKSPACE_DIR", "MYAPP_DIR", "APP_DIR", "IDENT", "CONFIG",
                     "CPATH", "C_INCLUDE_PATH", "CPLUS_INCLUDE_PATH", "CL", "_CL_")}
        self.env.update(MAKEFW_HOME=self.home.as_posix(), MAKEFW_CL_MP_JOBS="2", MAKEFW_FILES_LANG="C.UTF-8",
                        IDENT="0", MAKEFW_GCC_PCH_MIN_SOURCES="99")


class Probe:
    """1 つの末端のディレクトリ。build は、作り直したオブジェクトの名前 (拡張子なし) を返す。"""

    def __init__(self, workspace, name, makepart="", sources=None, kind="libsrc"):
        self.workspace = workspace
        self.directory = workspace.root / "app/probe/prod" / kind / name
        self.env = dict(workspace.env)
        write(self.directory / "makefile", workspace.template)
        self.makepart(makepart)
        for source, content in (sources or {}).items():
            write(self.directory / source, content)

    def makepart(self, content):
        write(self.directory / "makepart.mk", content)

    def stamps(self):
        return {path.stem: path.stat().st_mtime_ns for path in (self.directory / "obj").rglob("*" + OBJECT_SUFFIX)}

    def build(self, *args, ok=True):
        before = self.stamps()
        self.output = make(self.directory, self.env, "build", *args, ok=ok)
        return {name for name, stamp in self.stamps().items() if before.get(name) != stamp}

    def expect(self, title, names, *args):
        """names だけを作り直し、もう 1 回の make では何も作り直さないことを確かめる。"""
        built = self.build(*args)
        assert built == set(names), f"{title}: 作り直したもの {sorted(built)}\n{self.output}"
        again = self.build(*args)
        assert not again, f"{title}: 2 回目に作り直したもの {sorted(again)}\n{self.output}"

    def object(self, name):
        found = list((self.directory / "obj").rglob(name + OBJECT_SUFFIX))
        assert len(found) == 1, (name, found)
        return found[0]

    def depfile(self, name):
        return self.object(name).with_suffix(".d")


def snapshot(root):
    """ファイルとディレクトリの一覧、ファイルの更新時刻と内容を返す。

    ディレクトリの更新時刻は比べない。make -n も、長いソースの一覧を渡すファイルを作って消すため、更新時刻だけが変わる。
    """
    return {path.relative_to(root).as_posix(): (path.lstat().st_mtime_ns, path.read_bytes()) if path.is_file() else None
            for path in root.rglob("*")}


def check_conditions(workspace):
    marked = "#ifdef _IN_TEST_SRC\nconst char {0}_mark[] = \"TEST_SOURCE_MARK\";\n#else\nconst char {0}_mark[] = \"OTHER\";\n#endif\n"
    external = workspace.root / "app/probe/prod/shared"
    write(external / "moved.c", marked.format("moved"))
    write(external / "other.c", marked.format("other"))
    # テスト対象はカバレッジの指定でコンパイルするため、Linux では gcov をリンクする。
    listed = "TEST_SRCS := {}\nADD_SRCS := {}\n" + ("" if WINDOWS else "LIBS += gcov\n")
    probe = Probe(workspace, "conditions", listed.format("", "../../shared/moved.c ../../shared/other.c"),
                  {"main.c": "int main(void) { return 0; }\n", "plus.cc": "int plus() { return 1; }\n"}, kind="src")
    everything = {"moved", "other", "main", "plus"}
    probe.expect("初回", everything)
    assert b"TEST_SOURCE_MARK" not in probe.object("moved").read_bytes()

    moved = listed.format("../../shared/moved.c", "../../shared/other.c")
    probe.makepart(moved)
    probe.expect("ADD_SRCS から TEST_SRCS への移動", {"moved"})
    assert b"TEST_SOURCE_MARK" in probe.object("moved").read_bytes(), "移したソースがテスト対象になっていません"

    # Windows のテスト対象への指定は、最適化の指定を除くため、この 2 つの構成で同じになる。
    configured = everything - {"moved"} if WINDOWS else everything
    probe.expect("CONFIG の切り替え", configured, "CONFIG=" + OTHER_CONFIG)
    probe.expect("CONFIG を元に戻す", configured)
    probe.makepart(moved + "DEFINES += FOO=1\n")
    probe.expect("DEFINES の追加", everything)
    # 空白、引用符、$、#、% を含む指定も、記録と比べられる。
    # Windows は、引用符と $ を含む指定を、いまもシェルの引数として渡せない。
    probe.makepart(moved + ("CXXFLAGS += /DTEXT=a%b\n" if WINDOWS else "CXXFLAGS += -DTEXT='\"a%20b\\#c$$$$d\"'\n"))
    probe.expect("記号を含む指定", everything)
    probe.makepart(moved)
    probe.expect("C++ だけの指定を元に戻す", {"plus"})

    assert not probe.build("MAKEFW_CL_MP_JOBS=5"), "並列数だけの変更で作り直しました"
    assert not probe.build("-j3"), "並列数だけの変更で作り直しました"

    for name, value in (("CL", "/DFROM_ENVIRONMENT"),) if WINDOWS else (
            ("CPATH", str(external)), ("C_INCLUDE_PATH", str(external)), ("CPLUS_INCLUDE_PATH", str(external))):
        probe.env[name] = value
        probe.expect(f"環境変数 {name}", everything)
        del probe.env[name]
        probe.expect(f"環境変数 {name} の削除", everything)

    # 記録のない .d と、壊れた記録は、条件が違うものとして 1 回だけ作り直す。
    for title, replacement in (("記録のない .d", ""), ("壊れた記録", "_MAKEFW_COMPILED_CONFIG_other" + OBJECT_SUFFIX + " := v1|compi\n")):
        depfile = probe.depfile("other")
        stat = depfile.stat()
        kept = [line for line in depfile.read_text(encoding="utf-8").splitlines(True) if not line.startswith("_MAKEFW_COMPILED_CONFIG_")]
        write(depfile, "".join(kept) + replacement)
        os.utime(depfile, ns=(stat.st_atime_ns, stat.st_mtime_ns))
        probe.expect(title, {"other"})

    # make -n は、作り直しが必要な状態でも、何も変えない。
    probe.makepart(moved + "DEFINES += DRY_RUN\n")
    before = snapshot(probe.directory)
    make(probe.directory, probe.env, "-n", "build")
    assert snapshot(probe.directory) == before, "make -n がファイルを変えました"

    # app の直下の make と末端の make は、同じ条件になる。
    app = workspace.root / "app/probe"
    for path in (app, app / "prod", app / "prod/src"):
        write(path / "makefile", workspace.template)
    stamps = None
    for turn in range(4):
        make(app if turn % 2 == 0 else probe.directory, probe.env, "build")
        if stamps is not None:
            assert probe.stamps() == stamps, "app の直下と末端の make を交互に実行すると作り直しました"
        stamps = probe.stamps()
    print("PASS: 条件の変化と、変化がない場合")


def check_target_specific_flags(workspace):
    """1 つのオブジェクトだけに足した指定も比べる。オブジェクトごとの規則を持つ Linux だけで使える書き方である。"""
    if WINDOWS:
        return
    generated = "GENDIR_EXTRA_C := gen/made.c gen/also.c\ngen/%.c: %.txt | gen\n\tcp $< $@\n"
    probe = Probe(workspace, "target_specific", generated, {
        "a.c": "int a = 1;\n", "b.c": "int b = 1;\n", "made.txt": "int made = 1;\n", "also.txt": "int also = 1;\n"})
    probe.expect("初回", {"a", "b", "made", "also"})
    probe.makepart(generated + "obj/a.o: CFLAGS += -DONLY_A\n")
    probe.expect("a.o だけの指定", {"a"})
    probe.makepart(generated + "obj/a.o obj/made.o: CFLAGS += -DONLY_A\n")
    probe.expect("生成したソースの made.o だけの指定", {"made"})
    print("PASS: 1 つのオブジェクトだけの指定")


def check_compiler(workspace):
    probe = Probe(workspace, "compiler", "", {"a.c": "int a = 1;\n", "b.cc": "int b = 1;\n"})
    if WINDOWS:
        # cl.exe のパスは、ツールセットの版を含む。同じファイルを指す別の表記で、版の違いを代わりに確かめる。
        found = Path(shutil.which("cl", path=probe.env.get("PATH")))
        probe.env["MAKEFW_CL_PATH"] = str(found)
        probe.expect("初回", {"a", "b"})
        probe.env["MAKEFW_CL_PATH"] = str(found.parent) + "\\.\\" + found.name
        probe.expect("cl.exe のパスの変化", {"a", "b"})
        print("PASS: コンパイラの変化")
        return
    version = workspace.root / "compiler_version"
    for name in ("gcc", "g++"):
        wrapper = workspace.root / ("wrapped-" + name)
        write(wrapper, f'#!/bin/sh\ncase "$*" in *-dumpfullversion*) cat "{version}-{name}";; *) exec {name} "$@";; esac\n')
        wrapper.chmod(0o755)
        write(Path(f"{version}-{name}"), "8.5.0\n")
    arguments = [f"CC={workspace.root}/wrapped-gcc", f"CXX={workspace.root}/wrapped-g++"]
    probe.expect("初回", {"a", "b"})
    probe.expect("コンパイラの変更", {"a", "b"}, *arguments)
    write(Path(f"{version}-gcc"), "8.5.1\n")
    probe.expect("gcc の版の変化", {"a"}, *arguments)
    write(Path(f"{version}-g++"), "8.5.1\n")
    probe.expect("g++ の版の変化", {"b"}, *arguments)
    print("PASS: コンパイラの変化")


def check_headers(workspace):
    include = workspace.root / "app/probe/prod/headers"
    system = workspace.root / "app/probe/prod/system_headers"
    write(include / "first/choice.h", "#pragma once\n#define CHOICE 1\n")
    write(include / "second/choice.h", "#pragma once\n#define CHOICE 2\n")
    write(system / "vendor.h", "#pragma once\n#define VENDOR 1\n")
    probe = Probe(workspace, "headers",
                  "INCDIR += ../../headers/first ../../headers/second\nSYSTEM_INCDIR += ../../system_headers\n",
                  {"uses.c": "#include <choice.h>\n#include <vendor.h>\n#include <stdio.h>\nint uses(void) { return CHOICE + VENDOR; }\n",
                   "independent.c": "int independent(void) { return 1; }\n"})
    probe.expect("初回", {"uses", "independent"})
    recorded = probe.depfile("uses").read_text(encoding="utf-8")
    assert "vendor.h" in recorded and "choice.h" in recorded, recorded
    assert "stdio.h" not in recorded, f"ワークスペースの外のヘッダーが記録に残っています\n{recorded}"
    rewrite(system / "vendor.h", "#pragma once\n#define VENDOR 2\n")
    probe.expect("-isystem のヘッダーの変化", {"uses"})
    # 消えたヘッダーの代わりに、探索順で次のディレクトリにある同じ名前のヘッダーを読む。
    (include / "first/choice.h").unlink()
    probe.expect("ヘッダーの削除", {"uses"})
    assert "/second/choice.h" in probe.depfile("uses").read_text(encoding="utf-8").replace("\\", "/")
    print("PASS: ヘッダーの変化と削除")


def check_precompiled_header(workspace):
    """自動のプリコンパイル済みヘッダーを使う場合も、変化のあるときだけ作り直し、2 回目は何も作り直さない。"""
    include = workspace.root / "app/probe/prod/shared_headers"
    write(include / "common.h", "#pragma once\n#include <stdio.h>\nstatic inline int common(void) { return 1; }\n")
    names = [f"part{index}" for index in range(6)]
    probe = Probe(workspace, "precompiled", "INCDIR += ../../shared_headers\n",
                  {name + ".c": f"#include <common.h>\nint {name}(void) {{ return common(); }}\n" for name in names})
    probe.env["MAKEFW_GCC_PCH_MIN_SOURCES"] = "2"
    probe.expect("初回", names)
    created = [path for path in probe.directory.rglob("*") if path.suffix in (".gch", ".pch")]
    assert len(created) == 1, created
    recorded = probe.depfile(names[3]).read_text(encoding="utf-8").replace("\\", "/")
    assert "/common.h" in recorded and created[0].name in recorded and "stdio.h" not in recorded, recorded
    # 作成元のソースも、ほかのソースも、変えたものだけをコンパイルする。
    for name in names:
        rewrite(probe.directory / (name + ".c"), f"#include <common.h>\nint {name}(void) {{ return common() + 1; }}\n")
        probe.expect(f"{name}.c の変化", {name})
    rewrite(include / "common.h", "#pragma once\n#include <stdio.h>\nstatic inline int common(void) { return 2; }\n")
    probe.expect("共通のヘッダーの変化", names)
    probe.makepart("INCDIR += ../../shared_headers\nDEFINES += FOO=1\n")
    probe.expect("指定の変化", names)
    print("PASS: プリコンパイル済みヘッダーを使う場合")


def check_header_changed_while_compiling(workspace):
    """コンパイルの途中で保存されたヘッダーを、次の make で反映する。

    コンパイラの代わりに、ヘッダーを読み終えた後、オブジェクトを書き終える前に、ヘッダーを
    書き換えるスクリプトを使う。書き換えた後にオブジェクトの更新時刻を進めて、この順序を再現する。
    Windows では bin_test/msvc_pch_selftest.ps1 が、オブジェクトの時刻を確かめる。
    """
    if WINDOWS:
        return
    for title, minimum in (("通常", "99"), ("PCH", "2")):
        header = workspace.root / f"app/probe/prod/saved_{minimum}/saved.h"
        trigger = workspace.root / f"trigger_{minimum}"
        write(header, "#pragma once\nstatic inline int saved(void) { return 1; }\n")
        wrapper = workspace.root / f"saving-gcc-{minimum}"
        # ヘッダーを読み終えた後、かつ、コンパイラが終わる前に保存する。
        # .gch を作る間の保存は、同じ make のコンパイルが重複定義で失敗することがあるため、
        # bin_test/gcc_pch_selftest.py が .gch の時刻で確かめる。
        write(wrapper, f'#!/bin/sh\ncase "$*" in *-dump*|*-fsyntax-only*|*c-header*) exec gcc "$@";; esac\ngcc "$@"; code=$?\n'
                       f'if [ -f "{trigger}" ]; then rm -f "{trigger}"; sleep 0.05; '
                       f"sed -i 's/return 1/return 2/' \"{header}\"; sleep 0.05; "
                       'while [ $# -gt 1 ]; do [ "$1" != -o ] || touch "$2"; shift; done; fi\nexit $code\n')
        wrapper.chmod(0o755)
        body = "#include <saved.h>\nint {0}(void) {{ return saved(); }}\n"
        probe = Probe(workspace, f"saved_{minimum}", f"INCDIR += ../../saved_{minimum}\n",
                      {name + ".c": body.format(name) for name in ("one", "two")})
        probe.env["MAKEFW_GCC_PCH_MIN_SOURCES"] = minimum
        arguments = [f"CC={wrapper}", "-j1"]
        write(trigger, "")
        assert probe.build(*arguments) == {"one", "two"}
        assert not trigger.exists()
        has_pch = bool(list(probe.directory.rglob("*.gch")))
        assert has_pch == (minimum == "2"), f"{title}: .gch の有無が想定と違います"
        rebuilt = probe.build(*arguments)
        assert "one" in rebuilt, f"{title}: 途中で変わったヘッダーを反映していません\n{probe.output}"
        assert not probe.build(*arguments), f"{title}: 2 回目も作り直しました\n{probe.output}"
        program = workspace.root / f"program_{minimum}"
        main = workspace.root / f"main_{minimum}.c"
        write(main, "int one(void);\nint two(void);\nint main(void) { return one() * 10 + two(); }\n")
        subprocess.run(["gcc", "-o", str(program), str(main), str(probe.object("one")), str(probe.object("two"))], check=True)
        assert subprocess.run([str(program)], check=False).returncode == 22, f"{title}: 古いヘッダーの内容が残っています"
    print("PASS: コンパイルの途中で変わったヘッダー")


def check_failure(workspace):
    broken = "#ifdef BREAK\n#error broken\n#endif\n#ifdef BREAK_OR_NOT\nint mode = 1;\n#else\nint mode = 0;\n#endif\n"
    probe = Probe(workspace, "failure", "", {"good.c": "int good = 1;\n", "bad.c": broken})
    probe.expect("初回", {"good", "bad"})
    probe.makepart("DEFINES += BREAK\n")
    probe.build("-k", ok=False)
    assert "broken" in probe.output, probe.output
    probe.build("-k", ok=False)
    assert "broken" in probe.output, f"失敗したソースをコンパイルし直していません\n{probe.output}"
    probe.makepart("")
    probe.build()
    assert not probe.build(), "条件を戻した後、2 回目も作り直しました"
    symbols = {name: probe.depfile(name).read_text(encoding="utf-8") for name in ("good", "bad")}
    assert all("BREAK" not in text for text in symbols.values()), symbols
    print("PASS: コンパイルの失敗の後")


def check_generated_sources(workspace):
    makepart = ("INCDIR += ../../generated_headers\nGENDIR_EXTRA_C := gen/made.c gen/also.c\n"
                "gen/%.c: %.txt | gen\n\tcp $< $@\n")
    header = workspace.root / "app/probe/prod/generated_headers/value.h"
    write(header, "#pragma once\n#define VALUE 1\n")
    probe = Probe(workspace, "generated", makepart, {
        "made.txt": "#include <value.h>\nint made(void) { return VALUE; }\n",
        "also.txt": "int also(void) { return 1; }\n", "plain.c": "int plain(void) { return 1; }\n"})
    probe.expect("初回", {"made", "also", "plain"})
    rewrite(header, "#pragma once\n#define VALUE 2\n")
    probe.expect("生成したソースが読むヘッダーの変化", {"made"})
    probe.makepart(makepart + "DEFINES += FOO=1\n")
    probe.expect("生成したソースへの指定の変化", {"made", "also", "plain"})
    rewrite(probe.directory / "also.txt", "int also(void) { return 2; }\n")
    probe.expect("生成元の変化", {"also"})
    if shutil.which("bison"):
        write(probe.directory / "grammar.y", "%{\nint yylex(void); void yyerror(const char *text);\n%}\n%%\ninput: ;\n%%\n"
                                             "int yylex(void) { return 0; }\nvoid yyerror(const char *text) { (void)text; }\n")
        # 生成したヘッダーは、同じディレクトリの生成したソースすべての前提条件である。
        assert "grammar.tab" in probe.build() and not probe.build(), f"bison の出力の追加\n{probe.output}"
        probe.makepart(makepart)
        probe.expect("bison の出力がある場合の指定の変化", {"made", "also", "plain", "grammar.tab"})
    print("PASS: 生成したソース")


def check_ident_manifest(workspace):
    probe = Probe(workspace, "manifest", "", {"main.c": "int main(void) { return 0; }\n"}, kind="src")
    probe.env["IDENT"] = "1"
    probe.expect("初回", {"main", "_ident_manifest"})
    probe.makepart("DEFINES += FOO=1\n")
    probe.expect("指定の変化", {"main", "_ident_manifest"})
    print("PASS: IDENT の一覧のオブジェクト")


def main():
    checks = (check_conditions, check_target_specific_flags, check_compiler, check_headers,
              check_precompiled_header, check_header_changed_while_compiling, check_failure, check_generated_sources, check_ident_manifest)
    selected = sys.argv[1:]
    with tempfile.TemporaryDirectory(prefix="makefw-incremental-") as temporary:
        root = Path(temporary).resolve()
        for check in checks:
            if selected and check.__name__ not in selected:
                continue
            workspace_root = root / re.sub(r"^check_", "", check.__name__)
            check(Workspace(workspace_root))
        warnings = [path for path in root.rglob("*.warn") if path.stat().st_size and "failure" not in path.parts]
        assert not warnings, [(str(path), path.read_text(encoding="utf-8", errors="replace")) for path in warnings]


if __name__ == "__main__":
    main()
