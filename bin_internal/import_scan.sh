#!/bin/bash
# カレント ディレクトリのソースのうち、makefw が作った可能性のあるリンクと、Git で管理しているものを調べるスクリプト
# 引数: なし
# 出力: 次の語と、末尾の完了の印
#   link|<名前>                  別のディレクトリの、同じ名前のファイルを指すリンク (リンク先がなくてもよい)
#   tracked|<名前>               Git で管理しているファイル (Git を実行できない場合は出力しない)
#   __MAKEFW_IMPORT_SCAN_OK__    走査が最後まで終わった印
#
# 調べるのは、TEST_SRCS と ADD_SRCS に書けるソースと、その付属のファイルの名前だけである。
# make の解析時に呼ばれるため、ファイルを作らず、変更しない (make -n でも実行される)。

for name in *.c *.cc *.cpp *.filter.sh; do
    [[ -L "$name" ]] || continue
    target="$(readlink -- "$name")"
    [[ "${target##*/}" == "$name" ]] || continue
    if [[ "$target" == */* ]]; then directory="${target%/*}/"; else directory=./; fi
    # 同じディレクトリかどうかは、パスの表記ではなく実体で比べる。
    [[ "$directory" -ef . ]] && continue
    printf 'link|%s\n' "$name"
done

# glob の指定では * が / に一致しないため、サブディレクトリのファイルは出力されない。
# see: https://git-scm.com/docs/gitglossary#Documentation/gitglossary.txt-aiddefpathspecapathspec
while IFS= read -r -d '' name; do
    printf 'tracked|%s\n' "$name"
done < <(git ls-files -z -- ':(glob)*.c' ':(glob)*.cc' ':(glob)*.cpp' ':(glob)*.filter.sh' 2>/dev/null)

printf '__MAKEFW_IMPORT_SCAN_OK__\n'
