#!/bin/bash

# dotnet build のラッパー スクリプト
# dotnet build wrapper script
#
# 正常終了 (warning/error なし、終了コード 0) の場合は出力を抑制する。
# warning/error が検出された場合、またはビルド失敗の場合は、
# バッファーしていた全出力を着色して表示する。
#
# Suppresses output on clean success (no warnings/errors, exit code 0).
# When warnings/errors are detected or build fails,
# flushes all buffered output with colorization.
#
# パイプ経由で dotnet build を実行するため、ターミナル ロガーは自動的に無効化され、
# 無着色のクラシック ロガー出力が得られる。この出力に対して sed で着色を付与する。
# Running dotnet build through a pipe automatically disables the terminal logger,
# producing uncolored classic logger output. sed then adds coloring.
#
# MSBuild は、コンパイルをしなかったビルドでは警告を出さない。WARN_FILE の警告の記録を消さないよう、
# プロジェクトのディレクトリの obj/ にある DLL がビルドの前後で書き換わったかどうかで、コンパイルの有無を調べる。
# MSBuild prints no warnings when it does not compile. Compare the DLLs under obj/ before and after
# the build, and keep WARN_FILE when nothing was compiled.
#
# 着色ルール / Coloring rules:
#   - ": warning " を含む行 → 黄色 (Yellow)
#   - ": error " を含む行   → 赤色 (Red)
#   - サマリーの警告行 (1 件以上) → 黄色 (Yellow)
#   - サマリーのエラー行 (1 件以上) → 赤色 (Red)
#
# Usage:
#   dotnet_build.sh [dotnet build arguments...]
#
# Example:
#   dotnet_build.sh -c RelWithDebInfo -o ./lib

# 実行コマンドを表示
# Show the command being executed
echo "dotnet build $*"

DOTNET_CMD="${DOTNET:-}"
if [ -z "$DOTNET_CMD" ]; then
    DOTNET_CMD=$(command -v dotnet 2>/dev/null)
fi

if [ -z "$DOTNET_CMD" ]; then
    echo "dotnet executable not found" >&2
    exit 127
fi

# obj/ の DLL の名前、更新時刻、大きさの一覧
# List the name, modification time and size of the DLLs under obj/
list_compiled_dlls() {
    find obj -name '*.dll' -printf '%p %T@ %s\n' 2>/dev/null | sort
}

# 残すかどうかの判断が必要なのは、前回の警告の記録があるときだけである
# Compilation needs to be detected only when a warning record of a previous build exists
dlls_before=""
if [ -n "$WARN_FILE" ] && [ -f "$WARN_FILE" ]; then
    dlls_before=$(list_compiled_dlls)
fi

# dotnet build を実行し、出力をシェル変数にバッファリングする
# Run dotnet build and buffer output in a shell variable
buf=$("$DOTNET_CMD" build "$@" 2>&1)
rc=$?

# 警告行を WARN_FILE に書き出す (警告がなければファイルを作成しない)
# 警告がなくても、コンパイルをせずに成功した場合は、前回の記録を残す。
# ビルドが失敗すると出力先ディレクトリ (bin/ など) が作られないため、書き出す前に作成する。
# Write warning lines to WARN_FILE (do not create file when no warnings).
# Keep the previous record when the build succeeded without compiling.
# Create the parent directory first because a failed build may not create it.
if [ -n "$WARN_FILE" ]; then
    warnings=$(echo "$buf" | grep -E ': warning ' || true)
    if [ -n "$warnings" ]; then
        mkdir -p "$(dirname -- "$WARN_FILE")"
        printf '%s\n' "$warnings" > "$WARN_FILE"
    elif [ $rc -eq 0 ] && [ -n "$dlls_before" ] && [ "$(list_compiled_dlls)" = "$dlls_before" ]; then
        :
    else
        rm -f "$WARN_FILE"
    fi
fi

# warning/error が検出された場合、またはビルド失敗の場合のみ詳細を表示
# Display details only when warnings/errors are detected or build failed
if [ $rc -ne 0 ] || echo "$buf" | grep -qE ': (warning|error) '; then
    echo "$buf" | sed \
      -e 's/\(.*: warning .*\)/\x1b[33m\1\x1b[0m/' \
      -e 's/\(.*: error .*\)/\x1b[31m\1\x1b[0m/' \
      -e 's/\(.*[1-9][0-9]* 個の警告\)/\x1b[33m\1\x1b[0m/' \
      -e 's/\(.*[1-9][0-9]* Warning(s)\)/\x1b[33m\1\x1b[0m/' \
      -e '/[1-9][0-9]* エラー/s/\(.*エラー\)/\x1b[31m\1\x1b[0m/' \
      -e '/[1-9][0-9]* Error(s)/s/\(.*Error(s)\)/\x1b[31m\1\x1b[0m/'
fi

exit $rc
