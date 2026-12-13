#!/usr/bin/env python3
"""
check_windows_path_budget.py - Windows で通るワークスペースのルートの長さの上限を検査する。

【目的】
  長いパスを宣言していないプロセス (make.exe、cl.exe、link.exe) は、260 文字以上のパスの
  ファイルを開けない。ワークスペースのルートの長さ (保証の長さ) と、ビルドが開くファイルの
  ワークスペースからの相対パスの最大長から、Windows でビルドできるかを Linux でも判定する。
  see: https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation

【対象】
  ビルドの後の作業ツリーにある、次のファイルのワークスペースからの相対パス。
  - C/C++ のソースとヘッダー (.c、.cc、.cpp、.h、.hpp)。Git の管理外のファイルも含む。
  - obj/ の配下の成果物。Windows の OBJDIR はランタイム別の階層 (obj/md、obj/mdd など) を持つため、
    4 文字を加えて数える。さらに、Linux の .o は、Windows の .obj として 2 文字を加えて数える。
    *.link.mk は、Windows だけにある成果物の名前の差分として、11 文字を一律に加えて数える。
  .git、node_modules などのディレクトリは走査しない。

【条件】
  <保証の長さ> + 1 (区切りの \\) + <最大長> <= 259
  満たさない場合は、該当するパスと長さ、通るルートの長さの上限を示して 1 で終わる。

【使い方】
  python framework/makefw/bin/check_windows_path_budget.py --workspace <ルート> [--root-length <N>]

  --workspace    ワークスペースのルート
  --root-length  保証するワークスペースのルートの長さ (既定 100、区切りの \\ を除く)
"""

import argparse
import os
import sys
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
sys.stderr.reconfigure(encoding="utf-8")

# Windows で開けるパスの最大の長さ (MAX_PATH の 260 から終端の NUL を除く)。
MAX_PATH_LENGTH = 259
DEFAULT_ROOT_LENGTH = 100
SOURCE_SUFFIXES = (".c", ".cc", ".cpp", ".h", ".hpp")
OBJECT_DIR_NAME = "obj"
# Windows の OBJDIR は obj/<ランタイム> (md、mdd、mt、mtd) で、Linux の obj より最大 4 文字 (mdd/) 深い。
OBJECT_RUNTIME_DIR_GROWTH = len("mdd/")
# Linux の .o は、Windows では .obj になる。
OBJECT_SUFFIX_GROWTH = {".o": len(".obj") - len(".o")}
# *.link.mk の名前は、リンクする成果物の名前に .link.mk を付けた形になる。Windows の成果物の名前は、
# Linux より最大 11 文字長い (.exe の 4 文字と .output の 7 文字)。成果物の種類ごとの規則は持たず、
# *.link.mk に一律に加える。DLL などでは実際より長く数えるが、実際より短く数えることはない。
LINK_STATE_SUFFIX = ".link.mk"
LINK_STATE_NAME_GROWTH = len(".exe") + len(".output")
SKIP_DIR_NAMES = {".git", "node_modules", ".venv", "__pycache__"}


def iter_build_files(workspace):
    """ビルドが開くファイルの、ワークスペースからの相対パスと Windows での長さを返す。"""
    for directory, subdirs, files in os.walk(workspace):
        subdirs[:] = sorted(name for name in subdirs if name not in SKIP_DIR_NAMES)
        relative_dir = Path(directory).relative_to(workspace)
        in_obj = OBJECT_DIR_NAME in relative_dir.parts
        for name in sorted(files):
            suffix = os.path.splitext(name)[1]
            if not in_obj and suffix not in SOURCE_SUFFIXES:
                continue
            relative = (relative_dir / name).as_posix()
            growth = 0
            if in_obj:
                growth = OBJECT_RUNTIME_DIR_GROWTH + OBJECT_SUFFIX_GROWTH.get(suffix, 0)
                if name.endswith(LINK_STATE_SUFFIX):
                    growth += LINK_STATE_NAME_GROWTH
            yield relative, len(relative) + growth


def root_length_limit(max_length):
    """最大長のパスが開ける、ワークスペースのルートの長さの上限。"""
    return MAX_PATH_LENGTH - 1 - max_length


def check(workspace, root_length):
    """検査して、終了コードを返す。"""
    entries = list(iter_build_files(workspace))
    if not entries:
        print(f"ERROR: 対象のファイルが見つかりません: {workspace}", file=sys.stderr)
        return 1
    max_path, max_length = max(entries, key=lambda entry: (entry[1], entry[0]))
    limit = root_length_limit(max_length)
    print(f"対象のファイル: {len(entries)} 件")
    print(f"相対パスの最大長: {max_length} 文字 ({max_path})")
    print(f"通るルートの長さの上限: {limit} 文字 (保証の長さ: {root_length} 文字)")
    allowed = MAX_PATH_LENGTH - 1 - root_length
    over = sorted((entry for entry in entries if entry[1] > allowed), key=lambda entry: (-entry[1], entry[0]))
    if not over:
        return 0
    print(
        f"ERROR: ルートの長さ {root_length} 文字では、次のパスが Windows の上限 ({MAX_PATH_LENGTH} 文字) を超えます。"
        f" 相対パスを {allowed} 文字以下にしてください。",
        file=sys.stderr,
    )
    for path, length in over:
        print(f"  {length} 文字 (通るルートの長さの上限: {root_length_limit(length)} 文字): {path}", file=sys.stderr)
    return 1


def positive_int(value):
    number = int(value)
    if number <= 0:
        raise argparse.ArgumentTypeError(f"正の整数を指定してください: {value}")
    return number


def main(argv=None):
    parser = argparse.ArgumentParser(description="Windows で通るワークスペースのルートの長さの上限を検査する。")
    parser.add_argument("--workspace", required=True, help="ワークスペースのルート")
    parser.add_argument(
        "--root-length", type=positive_int, default=DEFAULT_ROOT_LENGTH,
        help=f"保証するワークスペースのルートの長さ (既定 {DEFAULT_ROOT_LENGTH})",
    )
    args = parser.parse_args(argv)
    workspace = Path(args.workspace).resolve()
    if not workspace.is_dir():
        print(f"ERROR: ワークスペースが見つかりません: {args.workspace}", file=sys.stderr)
        return 2
    return check(workspace, args.root_length)


if __name__ == "__main__":
    sys.exit(main())
