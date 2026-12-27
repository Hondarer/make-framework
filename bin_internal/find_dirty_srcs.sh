#!/bin/bash
# 再コンパイルが必要なソースを抽出するスクリプト
# 引数: $1=OBJDIR, $2=WORKSPACE_DIR, 続けて次のどちらか
#       --list <ソース リスト (スペース区切り) を書いたファイル>
#       -- <ソース>...
# 終了コード: 0=判定できた, 1=ソース リストを読めない, 2=引数の誤り
# ファイルは作らず、変更しない (make -n でも呼ばれる)。
#
# Windows (MSYS) では外部コマンドの起動が 1 回数十 [ms] かかる。
# ソースごとに basename / sed / grep / sort を起動すると、ソース数に比例して
# 数秒単位の時間がかかるため、bash の組み込み機能だけで判定する。

OBJDIR="$1"
WORKSPACE_DIR="$2"
case "$3" in
    --list)
        if ! SRCS=$(<"$4"); then
            echo "ERROR: Cannot read the source list: $4" >&2
            exit 1
        fi
        # Windows の make の $(file) は、改行を CRLF で書く。
        SRCS="${SRCS//$'\r'/}"
        ;;
    --)
        SRCS="${*:4}"
        ;;
    *)
        echo "ERROR: Expected --list or -- but got: $3" >&2
        exit 2
        ;;
esac

# MSVC が生成する .d のパスは小文字化される一方 WORKSPACE_DIR は実際の表記のため、
# 大文字小文字を無視して照合する。Windows の FS は case-insensitive なので
# 抽出した小文字パスでも後続の -f / -nt は正しく評価される。
ws_lower="${WORKSPACE_DIR//\\//}"
ws_lower="${ws_lower,,}"
ws_lower="${ws_lower%/}/"

# ヘッダーがあるかどうかは、同じヘッダーについて 1 回だけ調べる。
# MSYS ではファイル情報の取得が 1 回 0.5 [ms] 前後かかり、テストでは gtest の
# ヘッダー数十個を、すべてのソースが読むため。
# 時刻は、最も古い .obj と 1 回だけ比べる。それより新しいヘッダーだけを、.obj ごとに比べる。
declare -A known_headers
oldest=""
for src in $SRCS; do
    base="${src##*/}"
    obj="$OBJDIR/${base%.*}.obj"
    if [[ -f "$obj" ]] && [[ -z "$oldest" || "$obj" -ot "$oldest" ]]; then
        oldest="$obj"
    fi
done

for src in $SRCS; do
    base="${src##*/}"
    base="${base%.*}"
    obj="$OBJDIR/$base.obj"
    dep="$OBJDIR/$base.d"

    # .obj が存在しない、または .c/.cpp が新しい、または .d が存在しない
    if [[ ! -f "$obj" || "$src" -nt "$obj" || ! -f "$dep" ]]; then
        echo "$src"
        continue
    fi

    # .d 内のワークスペース内ヘッダーが、.obj より新しいか、なくなっていれば再コンパイルする。
    # プリコンパイル済みヘッダー (.pch) も .d に並ぶため、同じ判定になる。
    # read -a は空白で分割し、パス名展開を行わない。
    # -r を指定せず、make が保護した空白と行継続のバックスラッシュを解釈する。
    # 末尾がコロンのトークン (先頭行のターゲットと、ヘッダーごとの空ターゲット行) は
    # 依存の並びに現れるヘッダーの重複なので読み飛ばす。
    # -nt は存在しないファイルに対して偽を返すため、なくなったヘッダーは別に調べる。
    dirty=0
    while IFS=$' \t\r' read -a tokens || (( ${#tokens[@]} > 0 )); do
        for h in "${tokens[@]}"; do
            [[ "$h" == *: ]] && continue
            [[ "${h,,}" == "$ws_lower"* ]] || continue
            if [[ -z "${known_headers[$h]}" ]]; then
                if [[ ! -f "$h" ]]; then
                    known_headers[$h]=missing
                elif [[ "$h" -nt "$oldest" ]]; then
                    known_headers[$h]=recent
                else
                    known_headers[$h]=old
                fi
            fi
            state="${known_headers[$h]}"
            if [[ "$state" == missing || ( "$state" == recent && "$h" -nt "$obj" ) ]]; then
                dirty=1
                break 2
            fi
        done
        tokens=()
    done < "$dep"

    if [[ $dirty -eq 1 ]]; then
        echo "$src"
    fi
done

exit 0
