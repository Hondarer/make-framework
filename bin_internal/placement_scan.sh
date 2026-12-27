#!/bin/bash
# コピーで引き込んだソース (CP_SRCS) の配置の記録を、現在の状態と照合するスクリプト
# 引数: $1=記録のディレクトリ (obj/.placement)
# 出力: 次の 2 種類の語と、末尾の完了の印
# - いまも引き込むソースの作り直しの判定 (記録 1 件につき 0 個または 1 個)
#   fresh|<コピーの名前>|<コピー元>   入力もコピーも記録と一致する (作り直さない)
#   edited|<コピーの名前>|<コピー元>  入力は記録と一致し、コピーだけが記録と異なる (手で編集された)
#   (語なし)                          それ以外 (作り直す)
# - 指定から外れたコピーの片付けの判定 (記録 1 件につき必ず 1 個。コピー元は調べない)
#   intact|<コピーの名前>             コピーが記録と一致する (作ったまま)
#   modified|<コピーの名前>           コピーが記録と異なる、または記録を解釈できない
#   gone|<コピーの名前>               コピーがない、またはリンクに置き換わっている
# - __MAKEFW_PLACEMENT_SCAN_OK__      走査が最後まで終わった印
#
# make の解析時に呼ばれるため、ファイルを作らず、変更しない (make -n でも実行される)。
# Windows (MSYS) では外部コマンドの起動が 1 回数十 [ms] かかる。
# 記録の数によらず、外部コマンドの起動を stat の 1 回だけにする。
# 判定は更新日時 (秒) とサイズの比較であり、内容は比べない。

record_dir="$1"

recorded_names=()
recorded_stats=()
names=()
sources=()
source_stats=()
copy_stats=()
filter_stats=()
paths=()

for record in "$record_dir"/*.record; do
    [[ -f "$record" ]] || continue
    name="${record##*/}"
    name="${name%.record}"
    if [[ "$name" == *.* ]]; then
        inject_file="${name%.*}.inject.${name##*.}"
    else
        inject_file="$name.inject"
    fi
    filter_file="$name.filter.sh"
    if [[ -f "$inject_file" ]]; then inject_now=present; else inject_now=absent; fi
    if [[ -f "$filter_file" ]]; then filter_now=present; else filter_now=absent; fi

    header=""; source_line=""; inject_line=""; filter_line=""
    source_stat=""; copy_stat=""; filter_stat=""
    {
        IFS= read -r header
        IFS= read -r source_line
        IFS= read -r inject_line
        IFS= read -r filter_line
        IFS= read -r source_stat
        IFS= read -r copy_stat
        IFS= read -r filter_stat
    } < "$record"

    [[ "$header" == "makefw-placement 1" ]] || copy_stat=""
    recorded_names+=("$name")
    recorded_stats+=("$copy_stat")
    paths+=("$name")

    # 記録の形式、inject ファイルとフィルター ファイルの有無が現在と異なる記録は、作り直しの対象にする。
    [[ "$header" == "makefw-placement 1" ]] || continue
    [[ "$source_line" == "source "?* ]] || continue
    [[ "$inject_line" == "inject $inject_now" ]] || continue
    [[ "$filter_line" == "filter $filter_now" ]] || continue
    [[ -n "$source_stat" && -n "$copy_stat" ]] || continue
    if [[ "$filter_now" == present ]]; then
        [[ -n "$filter_stat" ]] || continue
        paths+=("$filter_file")
    else
        filter_stat=""
    fi

    names+=("$name")
    sources+=("${source_line#source }")
    source_stats+=("$source_stat")
    copy_stats+=("$copy_stat")
    filter_stats+=("$filter_stat")
    paths+=("${source_line#source }")
done

# 更新日時とサイズを、1 回の stat でまとめて取得する。
# 既定でリンクをたどらないため、コピーの名前がリンクの場合はリンク自体の値になる。
# 存在しないパスは出力されず、下の照合で不一致になる。
declare -A current
if [[ ${#paths[@]} -gt 0 ]]; then
    while read -r mtime size path; do
        current["$path"]="$mtime $size"
    done < <(stat -c '%Y %s %n' -- "${paths[@]}" 2>/dev/null)
fi

for index in "${!names[@]}"; do
    name="${names[$index]}"
    source="${sources[$index]}"
    [[ "${current[$source]}" == "${source_stats[$index]}" ]] || continue
    if [[ -n "${filter_stats[$index]}" ]]; then
        [[ "${current[$name.filter.sh]}" == "${filter_stats[$index]}" ]] || continue
    fi
    # 以前の引き込みのリンクが残る場合は、作り直しの対象にする (手編集としては扱わない)。
    [[ -L "$name" ]] && continue
    [[ -f "$name" ]] || continue
    if [[ "${current[$name]}" == "${copy_stats[$index]}" ]]; then
        printf 'fresh|%s|%s\n' "$name" "$source"
    else
        printf 'edited|%s|%s\n' "$name" "$source"
    fi
done

for index in "${!recorded_names[@]}"; do
    name="${recorded_names[$index]}"
    if [[ -L "$name" || ! -f "$name" ]]; then
        printf 'gone|%s\n' "$name"
    elif [[ -n "${recorded_stats[$index]}" && "${current[$name]}" == "${recorded_stats[$index]}" ]]; then
        printf 'intact|%s\n' "$name"
    else
        printf 'modified|%s\n' "$name"
    fi
done

printf '__MAKEFW_PLACEMENT_SCAN_OK__\n'
