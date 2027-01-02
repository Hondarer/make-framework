#!/bin/bash

set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)

find_workspace_root() {
    local dir="$1"

    while [[ "$dir" != "/" ]]; do
        if [[ -f "$dir/.workspaceRoot" ]]; then
            printf '%s\n' "$dir"
            return 0
        fi
        dir=$(dirname -- "$dir")
    done

    return 1
}

usage() {
    cat <<'EOF' >&2
Usage:
  resolve_app_deps.sh --paths <app-dir> <include|include_internal|lib|test_include|test_include_override|test_lib>
  resolve_app_deps.sh --paths-all <app-dir> [test]
  resolve_app_deps.sh --signature <app-dir> [build|test]
  resolve_app_deps.sh --test-inputs <dir-in-app-or-testfw>
  resolve_app_deps.sh --assured <app-dir|framework-dir>
  resolve_app_deps.sh --assured-selftest
  resolve_app_deps.sh --app-order
  resolve_app_deps.sh --coverity-apps
  resolve_app_deps.sh --gen-build-apps
EOF
}

WORKSPACE_DIR=$(find_workspace_root "$SCRIPT_DIR") || {
    echo "workspace root not found" >&2
    exit 2
}
APP_ROOT_DIR="$WORKSPACE_DIR/app"

# pwd -P は 8.3 形式の短い名前 (RUNNER~1 など) を長い形式へ展開する。
# 呼び出し元の make が短い名前のままのパスを持つ場合、長い形式で返すと相対化できないため、
# 出力するワークスペースの接頭辞を呼び出し元の表記 (MAKEFW_WORKSPACE_DIR) へ戻す。
# see: https://learn.microsoft.com/en-us/windows/win32/fileio/naming-a-file#short-vs-long-names
LONG_WORKSPACE_PREFIX=""
CALLER_WORKSPACE_PREFIX=""
if [[ "${MAKEFW_WORKSPACE_DIR:-}" == *"~"* ]] && command -v cygpath >/dev/null 2>&1; then
    _long_ws=$(cygpath -m "$WORKSPACE_DIR")
    _caller_ws=$(cygpath -m "$MAKEFW_WORKSPACE_DIR")
    if [[ "$(cygpath -l -m "$MAKEFW_WORKSPACE_DIR")" == "$_long_ws" && "$_caller_ws" != "$_long_ws" ]]; then
        LONG_WORKSPACE_PREFIX="$_long_ws"
        CALLER_WORKSPACE_PREFIX="$_caller_ws"
    fi
    unset _long_ws _caller_ws
fi

# cygpath -m で変換したパスのワークスペースの接頭辞を、呼び出し元の表記へ置き換える。
to_caller_workspace_form() {
    local path="$1"

    if [[ -n "$LONG_WORKSPACE_PREFIX" ]] &&
        [[ "$path" == "$LONG_WORKSPACE_PREFIX" || "$path" == "$LONG_WORKSPACE_PREFIX"/* ]]; then
        path="${CALLER_WORKSPACE_PREFIX}${path#"$LONG_WORKSPACE_PREFIX"}"
    fi
    printf '%s\n' "$path"
}

to_make_include_path() {
    local path="$1"

    if command -v cygpath >/dev/null 2>&1; then
        to_caller_workspace_form "$(cygpath -m "$path")"
        return 0
    fi

    printf '%s\n' "$path"
}

# appdeps.mk から APP_DEPS の値を make 経由で取得するフォールバック。
# make 関数 ($(...)) やバッククォートを含む複雑な appdeps.mk のための保険。
read_direct_deps_via_make() {
    local app_name="$1"
    local deps_file="$APP_ROOT_DIR/$app_name/appdeps.mk"
    local deps_makefile_path
    local tmp_makefile
    local output

    deps_makefile_path=$(to_make_include_path "$deps_file")

    tmp_makefile=$(mktemp)
    {
        printf 'APP_DEPS :=\n'
        printf -- '-include %s\n' "${deps_makefile_path// /\\ }"
        cat <<'EOF'
print:
	@printf '%s\n' "$(APP_DEPS)"
EOF
    } > "$tmp_makefile"

    output=$(MAKEFLAGS= MFLAGS= make --no-print-directory -f "$tmp_makefile" print)
    rm -f "$tmp_makefile"

    if [[ -n "$output" ]]; then
        printf '%s\n' $output
    fi
}

read_direct_deps() {
    local app_name="$1"
    local deps_file="$APP_ROOT_DIR/$app_name/appdeps.mk"
    local output
    local rc=0

    if [[ ! -f "$deps_file" ]]; then
        return 0
    fi

    # appdeps.mk は通常 `APP_DEPS := <names>` の自明な代入のみ。
    # make の起動 (約 600[ms]/回) を避けるため awk 1 回で直接解析する。
    # make 関数呼び出し ($(...)) やバッククォートを検出した場合は exit 9 を返し、
    # make による厳密な評価へフォールバックする。
    output=$(awk '
        BEGIN { collecting = 0; complex = 0; n = 0 }
        ($0 ~ /\$\(/ || $0 ~ /`/) { complex = 1 }
        {
            line = $0
            sub(/#.*/, "", line)
            if (collecting) {
                cont = (line ~ /\\[[:space:]]*$/)
                sub(/\\[[:space:]]*$/, "", line)
                m = split(line, a, /[[:space:]]+/)
                for (i = 1; i <= m; i++) if (a[i] != "") tok[++n] = a[i]
                if (!cont) collecting = 0
                next
            }
            if (line ~ /^[[:space:]]*APP_DEPS[[:space:]]*[:+]?=/) {
                sub(/^[[:space:]]*APP_DEPS[[:space:]]*[:+]?=/, "", line)
                cont = (line ~ /\\[[:space:]]*$/)
                sub(/\\[[:space:]]*$/, "", line)
                m = split(line, a, /[[:space:]]+/)
                for (i = 1; i <= m; i++) if (a[i] != "") tok[++n] = a[i]
                if (cont) collecting = 1
            }
        }
        END {
            if (complex) exit 9
            for (i = 1; i <= n; i++) print tok[i]
        }
    ' "$deps_file") || rc=$?

    if [[ "$rc" -eq 9 ]]; then
        read_direct_deps_via_make "$app_name"
        return 0
    fi

    if [[ -n "$output" ]]; then
        printf '%s\n' $output
    fi
}

read_prod_include_class_via_make() {
    local app_name="$1"
    local deps_file="$APP_ROOT_DIR/$app_name/appdeps.mk"
    local deps_makefile_path
    local tmp_makefile

    deps_makefile_path=$(to_make_include_path "$deps_file")
    tmp_makefile=$(mktemp)
    {
        printf 'APP_PROD_INCLUDE_CLASS := normal\n'
        printf -- '-include %s\n' "${deps_makefile_path// /\\ }"
        cat <<'EOF'
print:
	@printf '%s\n' "$(APP_PROD_INCLUDE_CLASS)"
EOF
    } > "$tmp_makefile"

    MAKEFLAGS= MFLAGS= make --no-print-directory -f "$tmp_makefile" print
    rm -f "$tmp_makefile"
}

read_prod_include_class() {
    local app_name="$1"
    local deps_file="$APP_ROOT_DIR/$app_name/appdeps.mk"
    local include_class="normal"

    if [[ -f "$deps_file" ]]; then
        if grep -Eq '\$\(|`' "$deps_file"; then
            include_class=$(read_prod_include_class_via_make "$app_name")
        else
            include_class=$(awk '
                {
                    line = $0
                    sub(/#.*/, "", line)
                    if (line ~ /^[[:space:]]*APP_PROD_INCLUDE_CLASS[[:space:]]*[:?+]?=/) {
                        sub(/^[[:space:]]*APP_PROD_INCLUDE_CLASS[[:space:]]*[:?+]?=/, "", line)
                        gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
                        value = line
                    }
                }
                END {
                    if (value != "") print value
                }
            ' "$deps_file")
            include_class="${include_class:-normal}"
        fi
    fi

    case "$include_class" in
        normal|system)
            printf '%s\n' "$include_class"
            ;;
        *)
            echo "ERROR: APP_PROD_INCLUDE_CLASS for '$app_name' must be normal or system: $include_class" >&2
            return 1
            ;;
    esac
}

list_apps() {
    find "$APP_ROOT_DIR" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | LC_ALL=C sort
}

resolve_root_app() {
    local app_dir="$1"
    local full_path
    local relative

    full_path=$(cd "$app_dir" && pwd -P)
    relative="${full_path#$APP_ROOT_DIR/}"

    if [[ "$relative" == "$full_path" ]]; then
        echo "app directory is outside workspace app/: $app_dir" >&2
        return 1
    fi

    printf '%s\n' "${relative%%/*}"
}

collect_app_closure() {
    local root_app="$1"
    local -A visited=()
    local -a queue=("$root_app")
    local -a ordered=()
    local app
    local dep

    while (( ${#queue[@]} > 0 )); do
        app="${queue[0]}"
        queue=("${queue[@]:1}")

        if [[ -n "${visited[$app]+x}" ]]; then
            continue
        fi
        visited["$app"]=1

        if [[ ! -d "$APP_ROOT_DIR/$app" ]]; then
            echo "ERROR: app dependency '$app' was declared but directory '$APP_ROOT_DIR/$app' does not exist." >&2
            return 1
        fi

        ordered+=("$app")

        while IFS= read -r dep; do
            if [[ -n "$dep" ]]; then
                queue+=("$dep")
            fi
        done < <(read_direct_deps "$app")
    done

    printf '%s\n' "${ordered[@]}"
}

emit_paths() {
    local app_dir="$1"
    local kind="$2"
    local suffix
    local root_app
    local app
    local path
    local -a items=()

    case "$kind" in
        include)
            suffix="prod/include"
            ;;
        include_internal)
            suffix="prod/include_internal"
            ;;
        lib)
            suffix="prod/lib"
            ;;
        test_include)
            suffix="test/include"
            ;;
        test_include_override)
            suffix="test/include_override"
            ;;
        test_lib)
            suffix="test/lib"
            ;;
        *)
            usage
            return 2
            ;;
    esac

    root_app=$(resolve_root_app "$app_dir")

    if [[ "$kind" == "include_internal" ]]; then
        path="$APP_ROOT_DIR/$root_app/$suffix"
        if [[ -d "$path" ]]; then
            to_make_include_path "$path"
        fi
        return 0
    fi

    while IFS= read -r app; do
        path="$APP_ROOT_DIR/$app/$suffix"
        if [[ -d "$path" ]]; then
            items+=("$(to_make_include_path "$path")")
        fi
    done < <(collect_app_closure "$root_app")

    printf '%s\n' "${items[*]}"
}

# 依存閉包を 1 度だけ計算し、INCDIR / LIBSDIR 系のパスを全種別まとめて出力する。
# prepare.mk が --paths を種別ごとに呼ぶと bash 起動と collect_app_closure が
# 重複するため、それを 1 回の呼び出しに集約する。
# 出力は 1 行 1 トークン "KIND:path" 形式。KIND は呼び出し側 (Make) が
# $(filter)/$(patsubst) で種別ごとに展開する。
#   INCLUDE   : 通常扱いの prod/include (閉包全体)
#   SYSTEM_INCLUDE: system 扱いの prod/include (閉包全体)
#   INTERNAL  : prod/include_internal (root app のみ。emit_paths と同じ扱い)
#   LIB       : prod/lib          (閉包全体)
#   TESTINC   : test/include      (want_test=test のときのみ、閉包全体)
#   TESTOVR   : test/include_override (want_test=test のときのみ、閉包全体。自 app が先頭)
#   TESTLIB   : test/lib          (want_test=test のときのみ、閉包全体)
emit_paths_all() {
    local app_dir="$1"
    local want_test="${2:-}"
    local root_app
    local app
    local include_kind
    local path
    local -a closure=()
    local -a kinds=()
    local -a paths=()
    local closure_output
    local converted
    local i

    root_app=$(resolve_root_app "$app_dir")

    closure_output=$(collect_app_closure "$root_app") || return $?
    while IFS= read -r app; do
        [[ -n "$app" ]] && closure+=("$app")
    done <<< "$closure_output"

    for app in "${closure[@]}"; do
        path="$APP_ROOT_DIR/$app/prod/include"
        include_kind=$(read_prod_include_class "$app") || return $?
        if [[ "$include_kind" == "system" ]]; then
            include_kind="SYSTEM_INCLUDE"
        else
            include_kind="INCLUDE"
        fi
        kinds+=("$include_kind")
        paths+=("$path")
    done

    path="$APP_ROOT_DIR/$root_app/prod/include_internal"
    kinds+=(INTERNAL)
    paths+=("$path")

    for app in "${closure[@]}"; do
        path="$APP_ROOT_DIR/$app/prod/lib"
        kinds+=(LIB)
        paths+=("$path")
    done

    if [[ "$want_test" == "test" ]]; then
        for app in "${closure[@]}"; do
            path="$APP_ROOT_DIR/$app/test/include"
            kinds+=(TESTINC)
            paths+=("$path")
        done
        for app in "${closure[@]}"; do
            path="$APP_ROOT_DIR/$app/test/include_override"
            kinds+=(TESTOVR)
            paths+=("$path")
        done
        for app in "${closure[@]}"; do
            path="$APP_ROOT_DIR/$app/test/lib"
            kinds+=(TESTLIB)
            paths+=("$path")
        done
    fi

    # Windows は全パスを 1 回の cygpath で変換する。Linux はそのまま出力する。
    # 種別とパスの順序を保ち、通常 include と system include の区別も維持する。
    if command -v cygpath >/dev/null 2>&1; then
        converted=$(cygpath -m "${paths[@]}") || return $?
        mapfile -t paths <<< "$converted"
        if [[ ${#paths[@]} -ne ${#kinds[@]} ]]; then
            echo "ERROR: cygpath returned an unexpected number of dependency paths." >&2
            return 1
        fi
        if [[ -n "$LONG_WORKSPACE_PREFIX" ]]; then
            for ((i = 0; i < ${#paths[@]}; i++)); do
                paths[i]=$(to_caller_workspace_form "${paths[i]}")
            done
        fi
    fi
    for ((i = 0; i < ${#paths[@]}; i++)); do
        printf '%s:%s\n' "${kinds[$i]}" "${paths[$i]}"
    done

    return 0
}

# <親>/<name>.assured.stamp の省略が有効なら 1、無効なら 0 を stdout へ出す。
# 対象は app/<name> と framework/<name> のように、ワークスペース配下のサブモジュールとする。
# スタンプが無いときは 0 で、警告しない。
# 有効条件は、対象がワークスペースのサブモジュールであり、スタンプの
# 16 進ハッシュが HEAD と一致し、作業ツリーに追加・削除・変更が無いこと。
# 無視対象 (ビルド成果物) は git status に出ないため差分に含めない。
# サブモジュールでないときにスタンプがあると stderr へ警告する。
# シンボリック名 (HEAD など) は、後のコミットでも一致してしまうため拒否する。
query_assured_active() {
    local app_dir="$1"
    local stamp name rel stage mode toplevel head recorded resolved status_out

    if ! app_dir=$(cd -- "$app_dir" && pwd -P); then
        printf '0\n'
        return 0
    fi
    if command -v cygpath >/dev/null 2>&1; then
        app_dir=$(cygpath -u "$app_dir")
        app_dir=$(cd -- "$app_dir" && pwd -P)
    fi

    name=$(basename -- "$app_dir")
    stamp="$(dirname -- "$app_dir")/${name}.assured.stamp"
    if [[ ! -f "$stamp" ]]; then
        printf '0\n'
        return 0
    fi

    # サブモジュールの判定には、ワークスペースからの相対パスを使う。
    # app/ 以外 (framework/ など) の配置でも同じ条件で判定する。
    case "$app_dir" in
        "$WORKSPACE_DIR"/*)
            rel=${app_dir#"$WORKSPACE_DIR"/}
            ;;
        *)
            echo "Warning: ${app_dir} is outside the workspace. Ignoring ${name}.assured.stamp." >&2
            printf '0\n'
            return 0
            ;;
    esac
    if ! stage=$(git -C "$WORKSPACE_DIR" ls-files --stage -- ":(literal)${rel}"); then
        echo "Warning: failed to inspect the git index for ${rel}. Ignoring ${name}.assured.stamp." >&2
        printf '0\n'
        return 0
    fi
    stage=${stage%%$'\n'*}
    mode=${stage%%[[:space:]]*}
    if [[ "$mode" != "160000" ]]; then
        echo "Warning: ${rel} is not a submodule. Ignoring ${name}.assured.stamp." >&2
        printf '0\n'
        return 0
    fi

    if ! toplevel=$(git -C "$app_dir" rev-parse --show-toplevel); then
        echo "Warning: ${rel} is not a checked-out submodule. Ignoring ${name}.assured.stamp." >&2
        printf '0\n'
        return 0
    fi
    if command -v cygpath >/dev/null 2>&1; then
        toplevel=$(cygpath -u "$toplevel")
    fi
    if ! toplevel=$(cd -- "$toplevel" && pwd -P); then
        echo "Warning: ${rel} is not a checked-out submodule. Ignoring ${name}.assured.stamp." >&2
        printf '0\n'
        return 0
    fi
    if [[ "$toplevel" != "$app_dir" ]]; then
        echo "Warning: ${rel} is not a checked-out submodule. Ignoring ${name}.assured.stamp." >&2
        printf '0\n'
        return 0
    fi

    if ! head=$(git -C "$app_dir" rev-parse HEAD); then
        echo "Warning: failed to read HEAD of ${rel}. Ignoring ${name}.assured.stamp." >&2
        printf '0\n'
        return 0
    fi

    recorded=$(tr -d '[:space:]' < "$stamp")
    if [[ ! "$recorded" =~ ^[0-9a-fA-F]{4,64}$ ]]; then
        printf '0\n'
        return 0
    fi
    # recorded は上で 16 進だけに絞ってある。`--` を付けると ^{commit} が
    # リビジョンとして解釈されず、git rev-parse が失敗する。
    if ! resolved=$(git -C "$app_dir" rev-parse --verify "${recorded}^{commit}" 2>/dev/null); then
        printf '0\n'
        return 0
    fi
    if [[ "$resolved" != "$head" ]]; then
        printf '0\n'
        return 0
    fi

    if ! status_out=$(git -C "$app_dir" status --porcelain --untracked-files=normal); then
        echo "Warning: failed to read git status of ${rel}. Ignoring ${name}.assured.stamp." >&2
        printf '0\n'
        return 0
    fi
    if [[ -n "$status_out" ]]; then
        printf '0\n'
        return 0
    fi

    printf '1\n'
    return 0
}

emit_signature() {
    local app_dir="$1"
    local mode="${2:-build}"
    local root_app
    local assured
    local app
    local tmp_entries
    local tmp_paths
    local tmp_git_list
    local tmp_git_check
    local tmp_git_paths
    local git_exclude=""
    local digest
    local msvc_crt="${MSVC_CRT_SUBDIR:-}"
    local config="${CONFIG:-}"
    local debug_compression="${MAKEFW_GCC_DEBUG_COMPRESSION:-}"
    local target_arch="${TARGET_ARCH:-${MAKEFW_TARGET_ARCH:-}}"
    local cflags="${CFLAGS:-}"
    local cxxflags="${CXXFLAGS:-}"
    local ldflags="${LDFLAGS:-}"
    local defines="${DEFINES:-}"
    local libs="${LIBS:-}"
    local -a product_dirs=()

    case "$mode" in
        build|test)
            ;;
        *)
            echo "ERROR: signature mode must be build or test: $mode" >&2
            return 2
            ;;
    esac

    # test の署名では、Git の一覧から .md を除く。文書だけの変更で、テストを実行し直さないため。
    if [[ "$mode" == "test" ]]; then
        git_exclude=md
    fi

    root_app=$(resolve_root_app "$app_dir")
    # makefile が --assured の結果を渡したときは再判定しない。
    # 再判定すると、サブモジュールでない警告が parse 時と署名時で 2 回出る。
    if [[ -n "${MAKEFW_ASSURED_ACTIVE+x}" ]]; then
        case "$MAKEFW_ASSURED_ACTIVE" in
            0|1)
                assured=$MAKEFW_ASSURED_ACTIVE
                ;;
            *)
                echo "ERROR: MAKEFW_ASSURED_ACTIVE must be 0 or 1: $MAKEFW_ASSURED_ACTIVE" >&2
                return 2
                ;;
        esac
    else
        assured=$(query_assured_active "$app_dir")
    fi
    create_signature_temporary_files || return 1

    # test の署名には、app と依存先の app の prod/cbin/ と prod/lib/ にあるプログラムと共有ライブラリを加える。
    # テストは、ソースではなく作り直した成果物を読む。依存先を作り直す前に、古い成果物でテストが
    # 成功した場合も、作り直した後の make test がテストを省略しないため。
    while IFS= read -r app; do
        if ! collect_signature_files "$app" "$mode" "$root_app" "$assured"; then
            remove_signature_temporary_files
            return 1
        fi
        if [[ "$mode" == "test" ]]; then
            product_dirs+=("$APP_ROOT_DIR/$app/prod/cbin" "$APP_ROOT_DIR/$app/prod/lib")
        fi
    done < <(collect_app_closure "$root_app")
    if ! select_git_signature_files "$git_exclude"; then
        remove_signature_temporary_files
        return 1
    fi
    if ! append_found_files product "${product_dirs[@]}"; then
        remove_signature_temporary_files
        return 1
    fi

    collect_makefw_signature_files
    if [[ -d "$APP_ROOT_DIR/$root_app/test" ]]; then
        collect_testfw_signature_files
    fi

    if ! hash_signature_files; then
        remove_signature_temporary_files
        return 1
    fi

    {
        printf 'MODE\t%s\n' "$mode"
        if [[ "$assured" == "1" ]]; then
            printf 'ASSURED\t1\n'
        fi
        printf 'CONFIG\t%s\n' "$config"
        printf 'MAKEFW_GCC_DEBUG_COMPRESSION\t%s\n' "$debug_compression"
        printf 'MSVC_CRT\t%s\n' "$msvc_crt"
        printf 'TARGET_ARCH\t%s\n' "$target_arch"
        printf 'CFLAGS\t%s\n' "$cflags"
        printf 'CXXFLAGS\t%s\n' "$cxxflags"
        printf 'LDFLAGS\t%s\n' "$ldflags"
        printf 'DEFINES\t%s\n' "$defines"
        printf 'LIBS\t%s\n' "$libs"
        LC_ALL=C sort -u "$tmp_entries"
    } > "$tmp_entries.sorted"
    mv "$tmp_entries.sorted" "$tmp_entries"

    digest=$(sha256sum "$tmp_entries" | awk '{ print $1 }')

    printf 'CLEAN=1\n'
    if [[ "$assured" == "1" ]]; then
        printf 'ASSURED=1\n'
    fi
    printf 'SIGNATURE_MODE=%s\n' "$mode"
    printf 'BUILD_SIGNATURE=v1:%s\n' "$digest"
    if [[ -n "$config" ]]; then
        printf 'CONFIG=%s\n' "$config"
    fi
    if [[ -n "$msvc_crt" ]]; then
        printf 'MSVC_CRT=%s\n' "$msvc_crt"
    fi
    if [[ -n "$target_arch" ]]; then
        printf 'TARGET_ARCH=%s\n' "$target_arch"
    fi
    if [[ -n "$cflags" ]]; then
        printf 'CFLAGS=%s\n' "$cflags"
    fi
    if [[ -n "$cxxflags" ]]; then
        printf 'CXXFLAGS=%s\n' "$cxxflags"
    fi
    if [[ -n "$ldflags" ]]; then
        printf 'LDFLAGS=%s\n' "$ldflags"
    fi
    if [[ -n "$defines" ]]; then
        printf 'DEFINES=%s\n' "$defines"
    fi
    if [[ -n "$libs" ]]; then
        printf 'LIBS=%s\n' "$libs"
    fi
    cat "$tmp_entries"
    remove_signature_temporary_files
}

# emit_signature と emit_test_inputs が使う一時ファイルを作り、名前を呼び出し側の変数
# (tmp_entries、tmp_paths、tmp_git_list、tmp_git_check、tmp_git_paths) へ入れる。
# Windows ではプロセスの起動が遅いため、mktemp は 1 回だけ使い、ほかの一時ファイルは接尾辞で分ける。
create_signature_temporary_files() {
    tmp_entries=$(mktemp) || return 1
    tmp_paths="$tmp_entries.paths"
    tmp_git_list="$tmp_entries.git_list"
    tmp_git_check="$tmp_entries.git_check"
    tmp_git_paths="$tmp_entries.git_paths"
    : > "$tmp_paths"
    : > "$tmp_git_list"
}

# create_signature_temporary_files が作った一時ファイルを消す。名前は、すべて $tmp_entries に接尾辞を付けたもの。
remove_signature_temporary_files() {
    rm -f "$tmp_entries" "$tmp_entries".*
}

# 収集した全ファイルのハッシュを求め、$tmp_entries へ書く。行の形は引数で選ぶ。
#   signature (既定) : "<rel>\t<hash>" の行。emit_signature が使う。
#   list             : "<hash>  <rel>" の行。emit_test_inputs が使う。
# Windows ではファイルを読む時間が大きいため、一覧を 4 つに分けて sha256sum を同時に実行する。
# 行が混ざらないよう、出力は組ごとに別のファイルへ書く。行の順は、呼び出し側が並べ替える。
# signature の形では、Git の一覧にあるファイルの行の末尾に印 (git) を加える。内容が同じでも、Git が無視する
# ファイルかどうかが変わると、行が変わる。makefw が作る .gitignore だけが消えた作業ツリーで、
# 引き込んだソースが無視されなくなったことを検出し、下のディレクトリの make で作り直すため。
hash_signature_files() {
    local format="${1:-signature}"
    local part
    local pid
    local failed=0
    local -a pids=()

    for part in 0 1 2 3; do
        : > "$tmp_entries.list.$part"
    done
    LIST_PREFIX="$tmp_entries.list." awk '
        BEGIN { RS = "\0"; ORS = "\0"; prefix = ENVIRON["LIST_PREFIX"] }
        !seen[$0]++ { print > (prefix (n++ % 4)) }
    ' "$tmp_paths" "$tmp_git_paths" || return 1

    for part in 0 1 2 3; do
        xargs -0 -r sha256sum < "$tmp_entries.list.$part" > "$tmp_entries.hash.$part" &
        pids+=("$!")
    done
    for pid in "${pids[@]}"; do
        wait "$pid" || failed=1
    done
    if [[ "$failed" -ne 0 ]]; then
        return 1
    fi

    # sha256sum の出力 "<64桁hash>  <abspath>" を変換する。
    # Windows の sha256sum は、パスの前の空白の 1 つを「*」にすることがあるため、パスは決まった桁から取り出す。
    GIT_PATHS="$tmp_git_paths" awk -v ws="$WORKSPACE_DIR/" -v format="$format" '
        BEGIN {
            list = ENVIRON["GIT_PATHS"]
            RS = "\0"
            while ((getline path < list) > 0) listed[path] = 1
            close(list)
            RS = "\n"
        }
        {
            hash = substr($0, 1, 64)
            path = substr($0, 67)
            mark = (path in listed) ? "\tgit" : ""
            if (substr(path, 1, length(ws)) == ws) {
                path = substr(path, length(ws) + 1)
            }
            if (format == "list") {
                print hash "  " path
            } else {
                print path "\t" hash mark
            }
        }' "$tmp_entries".hash.[0-3] > "$tmp_entries"
}

is_signature_file() {
    local path="$1"
    local base="${path##*/}"

    case "$base" in
        makefile|makepart.mk|makechild.mk|makelocal.mk|appdeps.mk|Directory.Build.props|Directory.Build.targets|*.csproj|*.sln|*.props|*.targets|*.filter.sh|*.inject.*)
            return 0
            ;;
    esac

    case "${base,,}" in
        *.c|*.cc|*.cpp|*.cxx|*.h|*.hh|*.hpp|*.hxx|*.cs|*.mc|*.rc)
            return 0
            ;;
    esac

    return 1
}

is_excluded_signature_path() {
    local rel="$1"

    case "$rel" in
        */bin/*|bin/*|*/lib/*|lib/*|*/obj/*|obj/*|*/gcov/*|gcov/*|*/lcov/*|lcov/*|*/coverage/*|coverage/*|*/results/*|results/*|*/docs/doxybook2*|docs/doxybook2*|*/xml/*|xml/*|*/xml_org/*|xml_org/*)
            return 0
            ;;
        *.warn|make_build.stamp|make_test.stamp|make_doxy.stamp|coverage.xml)
            return 0
            ;;
    esac

    return 1
}

# 署名対象ファイルを収集する。ハッシュ計算はここでは行わず、
# 絶対パスを NUL 区切りで $tmp_paths へ追記するのみとする。
# 全ファイルを集めた後に emit_signature が一括で sha256sum する
# (ファイル 1 個ごとの sha256sum 起動を避ける)。
add_signature_file() {
    local path="$1"
    local rel

    if [[ ! -f "$path" ]]; then
        return 0
    fi

    rel="${path#$WORKSPACE_DIR/}"
    if [[ "$rel" == "$path" ]]; then
        return 0
    fi
    if is_excluded_signature_path "$rel"; then
        return 0
    fi
    if ! is_signature_file "$path"; then
        return 0
    fi

    printf '%s\0' "$path" >> "$tmp_paths"
}

# is_signature_file()/is_excluded_signature_path() のフィルターを経由せず、
# ファイルを直接署名対象へ加える。
#
# 両フィルターは prod/ と test/ のツリー走査 (collect_tree_signature_files)
# のための規則であり、出力ディレクトリ (prod/cbin、test/.../bin など) を
# 除外するために拡張子を .c/.h 系などへ絞り込み、bin/ 配下を丸ごと除外する。
# しかし app/cjson・app/sqlite・app/lua のように外来 OSS を取り込む app では、
# patches/*.patch、packages/ 配下の配布アーカイブ、bin_internal/*.py・bin_internal/*.sh
# (展開スクリプト) 自体がビルド入力であり、これらは上記フィルターの対象外
# 拡張子であるか、通常のソース走査の対象外であるために全滅してしまう。
# そのため、この関数はワークスペース内かどうかと実在確認だけを行い、
# 呼び出し側 (collect_vendor_import_signature_files) が対象ディレクトリと
# 拡張子をあらかじめ絞り込んだうえで直接追加する。
add_signature_file_direct() {
    local path="$1"
    local rel

    if [[ ! -f "$path" ]]; then
        return 0
    fi

    rel="${path#$WORKSPACE_DIR/}"
    if [[ "$rel" == "$path" ]]; then
        return 0
    fi

    printf '%s\0' "$path" >> "$tmp_paths"
}

# 外来 OSS を取り込む app (app/cjson, app/sqlite, app/lua) の取り込み入力を
# 署名へ加える。展開処理は makepart.mk の $(shell) でサブディレクトリの
# make 読み込み時に走るため、app 直下 make が署名一致でサブディレクトリへの
# 再帰を省くと、展開もパッチ適用も一切実行されなくなる。
# それを防ぐため、実際に展開・パッチ適用へ使われる入力だけを対象にする。
#   - patches/*.patch      : framework/makefw/bin_internal/apply_patches.py が
#                             ファイル名昇順に適用するパッチ本体。
#   - packages/ 配下のアーカイブ : 各 app の bin_internal/extract_package.py が
#                             正規表現でファイル名を照合して選ぶ配布アーカイブ。
#   - bin_internal/*.py, bin_internal/*.sh : 展開処理そのものを行うスクリプト。
#   - prod/public_symbols.txt, prod/public_api_macros.txt : 展開後に公開 API の
#                             名前空間ヘッダーを生成し、公開ヘッダーを書き換える入力。
# いずれのディレクトリにも運用手順を記した README.md が置かれることがあるが
# (例: app/cjson/packages/README.md, app/cjson/patches/README.md)、
# extract_package.py・apply_patches.py のどちらも README.md を一切参照しない
# ため、これらは実際のビルド入力ではない。署名へ含めると文書だけの変更でも
# 不要な再展開・再ビルドを招くため、対象から除外する。
collect_vendor_import_signature_files() {
    local app_path="$1"
    local f

    if [[ -d "$app_path/patches" ]]; then
        for f in "$app_path"/patches/*.patch; do
            add_signature_file_direct "$f"
        done
    fi

    if [[ -d "$app_path/packages" ]]; then
        for f in "$app_path"/packages/*.zip "$app_path"/packages/*.tar.gz \
                 "$app_path"/packages/*.tgz "$app_path"/packages/*.tar.xz \
                 "$app_path"/packages/*.tar.bz2 "$app_path"/packages/*.tbz2; do
            add_signature_file_direct "$f"
        done
    fi

    if [[ -d "$app_path/bin_internal" ]]; then
        for f in "$app_path"/bin_internal/*.py "$app_path"/bin_internal/*.sh; do
            add_signature_file_direct "$f"
        done
    fi

    # 公開 API 名前空間の入力 (generate_symbol_namespace.py が読む一覧)。
    # 拡張子が .txt のため、prod/ のツリー走査では対象にならない。
    add_signature_file_direct "$app_path/prod/public_symbols.txt"
    add_signature_file_direct "$app_path/prod/public_api_macros.txt"
}

collect_tree_signature_files() {
    local dir="$1"

    if [[ ! -d "$dir" ]]; then
        return 0
    fi

    # find が返す各ファイルを 1 個の awk で一括フィルターし、合格パスを
    # NUL 区切りで $tmp_paths へ追記する。ファイル単位の bash ループ
    # (add_signature_file の繰り返し呼び出し) を廃し、プロセス内反復コストを削減する。
    # フィルター条件は is_excluded_signature_path() / is_signature_file() と
    # 1 対 1 で対応させること (下記コメント参照)。find が -type f を保証するため
    # add_signature_file() の [[ -f ]] 検査は省く。
    find "$dir" \
        \( -path '*/bin' -o -path '*/lib' -o -path '*/obj' -o -path '*/gcov' -o -path '*/lcov' -o -path '*/coverage' -o -path '*/results' \) -prune \
        -o -type f -print0 \
    | awk -v ws="$WORKSPACE_DIR/" '
        BEGIN { RS = "\0"; ORS = "\0" }
        {
            path = $0
            if (path == "") next

            # ワークスペース外は対象外 (add_signature_file の rel==path 判定に相当)
            wl = length(ws)
            if (substr(path, 1, wl) != ws) next
            rel = substr(path, wl + 1)

            # is_excluded_signature_path() 相当
            #   */bin/* | bin/* | ... | */xml_org/* | xml_org/*
            if (rel ~ /(^|\/)(bin|lib|obj|gcov|lcov|coverage|results|xml|xml_org)\//) next
            #   */docs/doxybook2* | docs/doxybook2*
            if (rel ~ /(^|\/)docs\/doxybook2/) next
            #   *.warn
            if (rel ~ /\.warn$/) next
            #   make_build.stamp | make_test.stamp | make_doxy.stamp | coverage.xml (rel 完全一致)
            if (rel == "make_build.stamp" || rel == "make_test.stamp" || rel == "make_doxy.stamp" || rel == "coverage.xml") next

            # is_signature_file() 相当 (base = パス最終要素)
            n = split(path, parts, "/")
            base = parts[n]
            keep = 0
            #   固定名 (大文字小文字を区別)
            if (base == "makefile" || base == "makepart.mk" || base == "makechild.mk" || base == "makelocal.mk" || base == "appdeps.mk" || base == "Directory.Build.props" || base == "Directory.Build.targets") {
                keep = 1
            #   *.csproj | *.sln | *.props | *.targets | *.filter.sh | *.inject.*
            } else if (base ~ /\.(csproj|sln|props|targets)$/ || base ~ /\.filter\.sh$/ || base ~ /\.inject\./) {
                keep = 1
            } else {
                #   ソース拡張子は小文字化して判定: *.c|*.cc|*.cpp|*.cxx|*.h|*.hh|*.hpp|*.hxx|*.cs|*.mc|*.rc
                lb = tolower(base)
                if (lb ~ /\.(c|cc|cpp|cxx|h|hh|hpp|hxx|cs|mc|rc)$/) keep = 1
            }

            if (keep) print path
        }
    ' >> "$tmp_paths"
}

# 引数のディレクトリ (ないものは飛ばす) の下から、規則に合うファイルを探し、
# 絶対パスを NUL 区切りで $tmp_paths へ追記する。
# リンクは、リンク先が通常のファイルのものだけを加える。ディレクトリへのリンクの中へは進まない。
# 大文字と小文字は区別しない。規則は次のとおり。
#   header  : .md を除くすべてのファイル。公開ヘッダー (prod/include/) に使う。
#   product : prod/cbin/ と prod/lib/ のプログラムと共有ライブラリ。次を除く。
#             - .a、.lib、.exp : 変化は、リンクしたテストの実行ファイルの内容に現れる。
#             - .pdb、.ilk、.warn と、名前に .ident を含むファイル : テストの結果に影響しない。
#   shared  : .so と .dll。testfw の lib/ に使う。
# 引数: $1=規則、以降=調べるディレクトリ
append_found_files() {
    local rule="$1"
    shift
    local dir
    local -a dirs=()
    local -a tests=()

    case "$rule" in
        header)
            tests=('!' -iname '*.md')
            ;;
        product)
            tests=('!' -iname '*.a' '!' -iname '*.lib' '!' -iname '*.exp'
                   '!' -iname '*.pdb' '!' -iname '*.ilk' '!' -iname '*.warn' '!' -iname '*.ident*')
            ;;
        shared)
            tests=(\( -iname '*.so' -o -iname '*.dll' \))
            ;;
        *)
            echo "ERROR: unknown file rule: $rule" >&2
            return 1
            ;;
    esac

    for dir in "$@"; do
        if [[ -d "$dir" ]]; then
            dirs+=("$dir")
        fi
    done
    if (( ${#dirs[@]} == 0 )); then
        return 0
    fi

    # -xtype f は、リンクをリンク先の種類で判定する。find は 1 回だけ起動する。
    find "${dirs[@]}" -xtype f "${tests[@]}" -print0 >> "$tmp_paths"
}

# app の Git の一覧にあるファイル (Git が無視しないファイル。未追跡も含む) を署名へ加える。
# 拡張子やディレクトリでは絞り込まない。.l、exports.map、アイコンのように、ビルドの入力の種類を
# すべて並べることはできないためである。
# emit_test_inputs は、同じ方法で app と testfw のテストのデータを集める。
# 対象のディレクトリで実行する。親のリポジトリから調べると、サブモジュールの中のファイルが出ない。
# 登録済みで作業ツリーにないファイル、リンク先のないリンク、サブモジュールのディレクトリは除く。
# シンボリック リンクは、リンク先の内容を比べる。
# Git が使えない場合は失敗を返し、app 直下の make は前回と比べずに下のディレクトリへ進む。
# 別の Git の作業ツリーの、無視される場所に展開された app では、Git は成功して空の一覧を返す。
# 対象の makefile が一覧にあることを確かめて、この場合も失敗にする。
# 引数: $1=警告に使うワークスペースからの相対パス (app/<name> など)、$2=対象のディレクトリ、以降=調べる範囲
# see: https://git-scm.com/docs/git-ls-files
collect_git_signature_files() {
    local label="$1"
    local app_path="$2"
    shift 2

    # 対象の見出しに続けて、Git の一覧を書く。選別は select_git_signature_files がまとめて行う。
    printf '@ %s\t%s\0' "$label" "$app_path" >> "$tmp_git_list"
    if ! git -C "$app_path" ls-files -z -t -s --cached --others --deleted --exclude-standard -- "$@" \
            >> "$tmp_git_list" 2>/dev/null; then
        echo "Warning: Git cannot list the files of ${label}." >&2
        return 1
    fi
}

# collect_git_signature_files が集めた一覧から、調べるファイルを選んで $tmp_git_paths へ書く。
# Windows では、bash でファイルを 1 個ずつ調べると遅いため、awk でまとめて選ぶ。
# Git は、登録済みのファイルを「印 モード ハッシュ 段階<タブ>パス」、未追跡のファイルを「? パス」で返す。
#   - 印が R の行は、登録済みで作業ツリーにないファイルを示す。
#   - モードは、120000 がシンボリック リンク、160000 がサブモジュールを示す。
# リンク先の有無は Git では分からないため、リンクと未追跡のファイルだけを、後で 1 個ずつ調べる。
# 引数 $1 で、名前により除くファイルを選ぶ。大文字と小文字は区別しない。
#   (なし) : 除かない。build の署名に使う。
#   md     : .md を除く。test の署名に使う。
#   data   : テストのデータとして調べないファイルを除く。emit_test_inputs が使う。
#            - ソース、リソース、リンクの設定、ビルドの設定 (.c、.h、.l、.rc、.def、.mk、makefile、
#              *.filter.sh、*.inject.* など) : 変化は、作り直したプログラム、共有ライブラリ、
#              テストの実行ファイルの内容に現れる。
#            - .md、.gitignore、.gitkeep、Doxyfile で始まる名前 : テストの結果に影響しない。
select_git_signature_files() {
    local exclude="${1:-}"
    local path

    : > "$tmp_git_check"
    GIT_CHECK="$tmp_git_check" awk -v exclude="$exclude" '
        function excluded(path,    name) {
            if (exclude == "") return 0
            name = tolower(path)
            sub(/.*\//, "", name)
            if (name ~ /\.md$/) return 1
            if (exclude != "data") return 0
            if (name ~ /\.(c|cc|cpp|cxx|h|hh|hpp|hxx|cs|l|y|rc|mc|def|map|ico|csproj|sln|props|targets|mk)$/) return 1
            if (name ~ /\.filter\.sh$/ || name ~ /\.inject\./) return 1
            return name == "makefile" || name == ".gitignore" || name == ".gitkeep" || name ~ /^doxyfile/
        }
        BEGIN { RS = "\0"; ORS = "\0"; check = ENVIRON["GIT_CHECK"] }
        /^@ / {
            tab = index($0, "\t")
            app = substr($0, 3, tab - 3)
            prefix = substr($0, tab + 1) "/"
            apps[++app_count] = app
            next
        }
        {
            tag = substr($0, 1, 1)
            if (tag == "?") {
                mode = "?"
                path = substr($0, 3)
            } else {
                mode = substr($0, 3, 6)
                path = substr($0, index($0, "\t") + 1)
            }
            if (path == "makefile") found[app] = 1
            if (excluded(path)) next
            path = prefix path
            if (tag == "R") { removed[path] = 1; next }
            if (mode == "160000") next
            paths[++n] = path
            modes[n] = mode
        }
        END {
            for (i = 1; i <= app_count; i++) {
                if (!(apps[i] in found)) {
                    printf "Warning: Git cannot list the files of %s.\n", apps[i] > "/dev/stderr"
                    exit 1
                }
            }
            for (i = 1; i <= n; i++) {
                if (paths[i] in removed) continue
                if (modes[i] == "120000" || modes[i] == "?") print paths[i] > check
                else print paths[i]
            }
        }' "$tmp_git_list" > "$tmp_git_paths" || return 1

    # read は通常のファイルからまとめて読む。パイプから読むと 1 文字ずつの読み取りになり、遅い。
    while IFS= read -r -d '' path; do
        if [[ -f "$path" ]]; then
            printf '%s\0' "$path"
        fi
    done < "$tmp_git_check" >> "$tmp_git_paths"
}

# 署名には、次の 2 種類のファイルを加える。
#   1. Git が無視しない、すべてのファイル (collect_git_signature_files)。test の署名では .md を除く。
#   2. ビルドの入力の種類のファイル。Git が無視するものも含める (collect_tree_signature_files など)。
#      取り込んだ外来 OSS のヘッダーのように、Git が無視する生成物もビルドの入力になるためである。
# test の署名には、emit_signature が、prod/cbin/ と prod/lib/ のプログラムと共有ライブラリも加える。
collect_signature_files() {
    local app="$1"
    local mode="$2"
    local root_app="$3"
    local assured="${4:-0}"
    local app_path="$APP_ROOT_DIR/$app"
    local extra
    local -a git_scope=(makefile prod)

    if [[ "$app" == "$root_app" && "$assured" == "1" ]]; then
        git_scope+=(test/libsrc)
    else
        git_scope+=(test)
    fi
    collect_git_signature_files "app/$app" "$app_path" "${git_scope[@]}" || return 1

    add_signature_file "$app_path/makefile"
    add_signature_file "$app_path/makepart.mk"
    add_signature_file "$app_path/makelocal.mk"
    add_signature_file "$app_path/appdeps.mk"
    collect_vendor_import_signature_files "$app_path"
    collect_tree_signature_files "$app_path/prod"

    # `make` (default) は app 配下の test/ も SUBDIRS として再帰しビルドするため、
    # build 署名にも test/ を含める。これにより test/ の変更が `make` の BUILD_STAMP
    # 短絡をすり抜けることがなくなる。
    # app/<name>.assured.stamp の省略が有効な対象 app では、app 直下 make が
    # test/src をビルドしないため、そのツリーを署名から外し、モック (test/libsrc) と
    # test/ 直下の設定だけ残す。省略が無効 (ハッシュ不一致や差分あり) のときは
    # test/ 全体を署名に含め、テスト ソースの変更で再ビルドする。
    if [[ -d "$app_path/test" ]]; then
        if [[ "$app" == "$root_app" && "$assured" == "1" ]]; then
            add_signature_file "$app_path/test/makefile"
            add_signature_file "$app_path/test/makepart.mk"
            add_signature_file "$app_path/test/makelocal.mk"
            add_signature_file "$app_path/test/makechild.mk"
            collect_tree_signature_files "$app_path/test/libsrc"
        else
            collect_tree_signature_files "$app_path/test"
        fi
    fi

    add_signature_file "$WORKSPACE_DIR/Directory.Build.props"
    add_signature_file "$WORKSPACE_DIR/Directory.Build.targets"

    if [[ "$mode" == "test" && "$app" == "$root_app" && "$assured" != "1" ]]; then
        while IFS= read -r extra; do
            [[ -z "$extra" ]] && continue
            add_signature_file "$extra"
        done < <(
            find "$app_path/test" -name makepart.mk -o -name makelocal.mk 2>/dev/null \
                | while IFS= read -r make_config; do
                    awk '
                        /^[[:space:]]*(TEST_SRCS|ADD_SRCS)[[:space:]]*[+:?]?=/ {
                            in_var = 1
                        }
                        in_var {
                            continued = ($0 ~ /\\$/)
                            gsub(/\\$/, "")
                            for (i = 1; i <= NF; i++) {
                                if ($i ~ /^\$\(MYAPP_DIR\)/ || $i ~ /^\$\(APP_DIR\)/ || $i ~ /^\$\(WORKSPACE_DIR\)/) {
                                    value = $i
                                    gsub(/\$\(MYAPP_DIR\)/, "'"$app_path"'", value)
                                    gsub(/\$\(APP_DIR\)/, "'"$APP_ROOT_DIR"'", value)
                                    gsub(/\$\(WORKSPACE_DIR\)/, "'"$WORKSPACE_DIR"'", value)
                                    print value
                                }
                            }
                            if (!continued) {
                                in_var = 0
                            }
                        }
                    ' "$make_config"
                done
        )
    fi
}

# すべての app の署名へ makefw の入力を加える。build と test の両方の署名に加える。
# makefw のテンプレートとスクリプトは、テストの有無にかかわらずすべての app のビルドの入力であり、
# コンパイル オプションやリンクの規則を変えた後も、ソースに変更のない app のビルドを省略しないため。
# 範囲は list_signature_inputs.sh で定義し、テスト ディレクトリ単位の判定と共有する。
# makefiles/ の .manifest や bin_internal/ の .ps1 はソースの拡張子の絞り込みの対象外のため、
# 絞り込みを通さずに加える。スクリプトがない構成では、makefw の入力を加えない。
collect_makefw_signature_files() {
    local list_script="$WORKSPACE_DIR/framework/makefw/bin_internal/list_signature_inputs.sh"
    local path

    if [[ ! -f "$list_script" ]]; then
        return 0
    fi

    while IFS= read -r path; do
        [[ -z "$path" ]] && continue
        add_signature_file_direct "$path"
    done < <(bash "$list_script")
}

# テストを持つ app の署名へ testfw の入力を加える。build と test の両方の署名に加える。
# app 直下の make はテストもビルドするため、test の署名だけに加えると、testfw の
# ライブラリを変えた後の make がテストのビルドを省略し、古いライブラリとリンクした
# テストが残る。
#   - make ファイル、libsrc/、include*/ : テストがリンク・インクルードするライブラリの入力。
#                                         既存のツリー走査で obj/ などの生成物を除く。
#   - gtest/TARGET_GTEST_VERSION        : ビルド済みの Google Test の版。
#   - list_signature_scripts.sh の出力 : テストの実行と結果の生成に使うスクリプト。
#                                         範囲はテスト ディレクトリ単位の判定と共有する。
# testfw やスクリプトがない構成 (makefw 単体のテストなど) では、存在する入力だけを加える。
collect_testfw_signature_files() {
    local testfw_dir="$WORKSPACE_DIR/framework/testfw"
    local dir
    local script

    if [[ ! -d "$testfw_dir" ]]; then
        return 0
    fi

    add_signature_file "$testfw_dir/makefile"
    add_signature_file "$testfw_dir/makepart.mk"
    for dir in libsrc include include_internal include_override; do
        collect_tree_signature_files "$testfw_dir/$dir"
    done
    add_signature_file_direct "$testfw_dir/gtest/TARGET_GTEST_VERSION"

    if [[ -f "$testfw_dir/bin_internal/list_signature_scripts.sh" ]]; then
        while IFS= read -r script; do
            [[ -z "$script" ]] && continue
            add_signature_file_direct "$script"
        done < <(bash "$testfw_dir/bin_internal/list_signature_scripts.sh")
    fi
}

# テストの実行の入力の一覧を、1 行に 1 ファイルの "<SHA-256>  <ワークスペースからの相対パス>" で、
# パスの順 (LC_ALL=C) に標準出力へ書く。テストのディレクトリの make test が、前回の成功時と比べる。
# 引数のディレクトリは、app/<name> か framework/testfw の中の、どの階層でもよい。
#   app のテスト    : app と依存先の app (依存先の依存先も含む) の次のファイル。
#                     - prod/ と test/ の、Git が無視しないファイル (テストのデータ)
#                     - prod/include/ の、.md を除くすべてのファイル。生成したヘッダーも含む
#                     - prod/cbin/ と prod/lib/ のプログラムと共有ライブラリ
#                     - framework/testfw/lib/ の .so と .dll
#   testfw のテスト : framework/testfw/test/ の、Git が無視しないファイルと、framework/testfw/lib/ の .so と .dll
# テストのデータから除くファイルは select_git_signature_files の data、成果物から除くファイルは
# append_found_files の product に定める。
# 途中の処理が 1 つでも失敗したら、終了コード 1 を返す。呼び出し側は、このときの出力を使わない。
emit_test_inputs() {
    local target_dir="$1"
    local testfw_dir="$WORKSPACE_DIR/framework/testfw"
    local full_path
    local root_app=""
    local tmp_entries
    local tmp_paths
    local tmp_git_list
    local tmp_git_check
    local tmp_git_paths
    local status=0

    if ! full_path=$(cd -- "$target_dir" && pwd -P); then
        return 1
    fi
    if [[ "$full_path" != "$testfw_dir" && "$full_path" != "$testfw_dir"/* ]]; then
        if ! root_app=$(resolve_root_app "$full_path" 2>/dev/null); then
            echo "ERROR: directory is outside app/<name> and framework/testfw: $target_dir" >&2
            return 1
        fi
    fi

    create_signature_temporary_files || return 1
    collect_test_inputs "$root_app" || status=1
    remove_signature_temporary_files
    return "$status"
}

# emit_test_inputs の一覧を作り、標準出力へ書く。$1 は app の名前で、空のときは testfw のテストとする。
# 呼び出し側が失敗を受け取って一時ファイルを消すため、失敗はすべて戻り値で返す。
collect_test_inputs() {
    local root_app="$1"
    local testfw_dir="$WORKSPACE_DIR/framework/testfw"
    local closure
    local app
    local -a apps=()
    local -a header_dirs=()
    local -a product_dirs=()

    if [[ -n "$root_app" ]]; then
        closure=$(collect_app_closure "$root_app") || return 1
        mapfile -t apps <<< "$closure"
        # makefile は、Git が対象の一覧を返したことを select_git_signature_files が確かめるために含める。
        # テストのデータからは、data の規則で除く。
        for app in "${apps[@]}"; do
            collect_git_signature_files "app/$app" "$APP_ROOT_DIR/$app" makefile prod test || return 1
            header_dirs+=("$APP_ROOT_DIR/$app/prod/include")
            product_dirs+=("$APP_ROOT_DIR/$app/prod/cbin" "$APP_ROOT_DIR/$app/prod/lib")
        done
    else
        collect_git_signature_files "framework/testfw" "$testfw_dir" makefile test || return 1
    fi
    select_git_signature_files data || return 1
    append_found_files header "${header_dirs[@]}" || return 1
    append_found_files product "${product_dirs[@]}" || return 1
    append_found_files shared "$testfw_dir/lib" || return 1

    hash_signature_files list || return 1
    # 行は "<64 桁のハッシュ>  <パス>" のため、空白で区切った 3 番目の欄から行末までがパスになる。
    LC_ALL=C sort -t ' ' -k 3 "$tmp_entries"
}

visit_app_for_order() {
    local app="$1"
    local source_app="${2:-$1}"
    local dep
    local state_name="$3"
    local ordered_name="$4"
    local -n state_map="$state_name"
    local -n ordered_list="$ordered_name"
    local -a deps=()

    if [[ "${state_map[$app]-}" == "done" ]]; then
        return 0
    fi
    if [[ "${state_map[$app]-}" == "visiting" ]]; then
        echo "ERROR: cyclic app dependency detected at '$app'." >&2
        return 1
    fi
    if [[ ! -d "$APP_ROOT_DIR/$app" ]]; then
        echo "ERROR: app dependency '$app' was declared by '$source_app' but directory '$APP_ROOT_DIR/$app' does not exist." >&2
        return 1
    fi

    state_map["$app"]="visiting"

    while IFS= read -r dep; do
        [[ -z "$dep" ]] && continue
        deps+=("$dep")
    done < <(read_direct_deps "$app")

    if (( ${#deps[@]} > 0 )); then
        IFS=$'\n' deps=($(printf '%s\n' "${deps[@]}" | LC_ALL=C sort -u))
        unset IFS
        for dep in "${deps[@]}"; do
            visit_app_for_order "$dep" "$app" "$state_name" "$ordered_name" || return 1
        done
    fi

    state_map["$app"]="done"
    ordered_list+=("$app")
}

emit_app_order() {
    local app
    local -a apps=()
    local -a ordered=()
    local -A state=()

    while IFS= read -r app; do
        [[ -z "$app" ]] && continue
        apps+=("$app")
    done < <(list_apps)

    for app in "${apps[@]}"; do
        visit_app_for_order "$app" "$app" state ordered || return 1
    done

    printf '%s\n' "${ordered[*]}"
}

emit_coverity_apps() {
    local app
    local dep
    local -A needed=()

    while IFS= read -r app; do
        [[ -z "$app" ]] && continue
        [[ -f "$APP_ROOT_DIR/$app/prod/coverity.mk" ]] || continue
        while IFS= read -r dep; do
            [[ -n "$dep" ]] && needed["$dep"]=1
        done < <(collect_app_closure "$app")
    done < <(list_apps)

    if (( ${#needed[@]} > 0 )); then
        printf '%s\n' "${!needed[@]}" | LC_ALL=C sort
    fi
}

# appdeps.mk が APP_GEN_REQUIRES_BUILD := 1 を宣言しているとき 0 を返す。
# 自前でビルドした生成器が gen/ のソースを作る app の宣言であり、make gen で prod をビルドする。
# APP_DEPS と同じく自明な代入だけを awk で解析する (make の起動を避ける)。
declares_gen_requires_build() {
    local app_name="$1"
    local deps_file="$APP_ROOT_DIR/$app_name/appdeps.mk"

    [[ -f "$deps_file" ]] || return 1

    awk '
        {
            line = $0
            sub(/#.*/, "", line)
            if (line ~ /^[[:space:]]*APP_GEN_REQUIRES_BUILD[[:space:]]*[:+]?=/) {
                sub(/^[[:space:]]*APP_GEN_REQUIRES_BUILD[[:space:]]*[:+]?=/, "", line)
                gsub(/[[:space:]]/, "", line)
                value = line
            }
        }
        END { exit (value == "1") ? 0 : 1 }
    ' "$deps_file"
}

# make gen で prod をビルドする app を列挙する。
# 宣言した app と、その APP_DEPS の推移的な依存先 (生成器がリンクするライブラリの供給元) を対象にする。
emit_gen_build_apps() {
    local app
    local dep
    local -A needed=()

    while IFS= read -r app; do
        [[ -z "$app" ]] && continue
        declares_gen_requires_build "$app" || continue
        while IFS= read -r dep; do
            [[ -n "$dep" ]] && needed["$dep"]=1
        done < <(collect_app_closure "$app")
    done < <(list_apps)

    if (( ${#needed[@]} > 0 )); then
        printf '%s\n' "${!needed[@]}" | LC_ALL=C sort
    fi
}

_assured_selftest_commit() {
    local repo="$1"
    local message="$2"
    git -C "$repo" -c user.name=assured-selftest -c user.email=assured-selftest@example.com commit -q -m "$message"
}

_assured_selftest_expect() {
    local want="$1"
    local dir="$2"
    local label="$3"
    local warn_substr="${4:-}"
    local got errfile

    errfile=$(mktemp)
    if ! got=$(query_assured_active "$dir" 2>"$errfile"); then
        echo "FAIL: ${label}: query_assured_active returned non-zero" >&2
        cat "$errfile" >&2
        ASSURED_SELFTEST_FAIL=1
        rm -f "$errfile"
        return 0
    fi
    if [[ "$got" != "$want" ]]; then
        echo "FAIL: ${label}: expected ${want} but got [${got}]" >&2
        cat "$errfile" >&2
        ASSURED_SELFTEST_FAIL=1
    elif [[ -n "$warn_substr" ]]; then
        if ! grep -F -- "$warn_substr" "$errfile" >/dev/null; then
            echo "FAIL: ${label}: missing warning [${warn_substr}]" >&2
            cat "$errfile" >&2
            ASSURED_SELFTEST_FAIL=1
        fi
    elif [[ -s "$errfile" ]]; then
        echo "FAIL: ${label}: unexpected stderr" >&2
        cat "$errfile" >&2
        ASSURED_SELFTEST_FAIL=1
    fi
    rm -f "$errfile"
}

# 一時的な gitlink と通常ディレクトリで、省略条件と署名からの test/src 除外を確認する。
run_assured_selftest() {
    local tmp ws sample hash fw_hash stamp sig errfile
    local saved_ws saved_app

    tmp=$(mktemp -d)
    tmp=$(cd -- "$tmp" && pwd -P)
    trap "rm -rf $(printf '%q' "$tmp")" EXIT
    ws="$tmp/ws"
    saved_ws=$WORKSPACE_DIR
    saved_app=$APP_ROOT_DIR
    ASSURED_SELFTEST_FAIL=0

    git init -q -b main "$ws"
    mkdir -p "$ws/app/sample" "$ws/app/plain"
    git init -q -b main "$ws/app/sample"
    printf 'int a(void) { return 1; }\n' > "$ws/app/sample/a.c"
    printf 'all:\n' > "$ws/app/sample/makefile"
    git -C "$ws/app/sample" add a.c makefile
    _assured_selftest_commit "$ws/app/sample" init
    hash=$(git -C "$ws/app/sample" rev-parse HEAD)
    git -C "$ws" update-index --add --cacheinfo "160000,${hash},app/sample"

    printf 'int b(void) { return 2; }\n' > "$ws/app/plain/b.c"
    git -C "$ws" add app/plain/b.c

    ws=$(cd -- "$ws" && pwd -P)
    WORKSPACE_DIR=$ws
    APP_ROOT_DIR="$ws/app"
    sample="$ws/app/sample"
    stamp="$ws/app/sample.assured.stamp"

    _assured_selftest_expect 0 "$sample" "no stamp"

    printf '%s\n' "$hash" > "$stamp"
    _assured_selftest_expect 1 "$sample" "full hash and clean tree"

    printf ' %s \r\n' "$hash" > "$stamp"
    _assured_selftest_expect 1 "$sample" "hash surrounded by whitespace"

    printf '%s\n' "$(git -C "$sample" rev-parse --short=12 HEAD)" > "$stamp"
    _assured_selftest_expect 1 "$sample" "unique abbreviated hash"

    printf 'HEAD\n' > "$stamp"
    _assured_selftest_expect 0 "$sample" "symbolic HEAD is rejected"

    printf '0123456789abcdef0123456789abcdef01234567\n' > "$stamp"
    _assured_selftest_expect 0 "$sample" "different hash"

    printf '%s\n' "$hash" > "$stamp"
    printf 'int a(void) { return 3; }\n' > "$sample/a.c"
    _assured_selftest_expect 0 "$sample" "modified tracked file"
    git -C "$sample" checkout -q -- a.c
    _assured_selftest_expect 1 "$sample" "restored after modification"

    rm -f "$sample/a.c"
    _assured_selftest_expect 0 "$sample" "deleted tracked file"
    git -C "$sample" checkout -q -- a.c
    _assured_selftest_expect 1 "$sample" "restored after deletion"

    printf 'int extra(void) { return 4; }\n' > "$sample/extra.c"
    _assured_selftest_expect 0 "$sample" "untracked addition"
    rm -f "$sample/extra.c"
    _assured_selftest_expect 1 "$sample" "untracked addition removed"

    printf 'int extra(void) { return 4; }\n' > "$sample/extra.c"
    git -C "$sample" add extra.c
    _assured_selftest_expect 0 "$sample" "staged addition"
    git -C "$sample" reset -q -- extra.c
    rm -f "$sample/extra.c"
    _assured_selftest_expect 1 "$sample" "staged addition removed"

    printf '*.o\n' > "$sample/.gitignore"
    printf 'obj\n' > "$sample/a.o"
    git -C "$sample" add .gitignore
    _assured_selftest_commit "$sample" "ignore objects"
    hash=$(git -C "$sample" rev-parse HEAD)
    printf '%s\n' "$hash" > "$stamp"
    _assured_selftest_expect 1 "$sample" "ignored build output stays clean"
    rm -f "$sample/a.o"

    printf 'int a(void) { return 9; }\n' > "$sample/a.c"
    git -C "$sample" add a.c
    _assured_selftest_commit "$sample" "change a"
    _assured_selftest_expect 0 "$sample" "stamp left on the previous commit"
    hash=$(git -C "$sample" rev-parse HEAD)
    printf '%s\n' "$hash" > "$stamp"
    _assured_selftest_expect 1 "$sample" "stamp updated to the new commit"

    mkdir -p "$sample/test/src" "$sample/test/libsrc"
    printf 'int mock(void) { return 0; }\n' > "$sample/test/libsrc/mock.c"
    printf 'int test_foo(void) { return 0; }\n' > "$sample/test/src/foo.c"
    git -C "$sample" add test/libsrc/mock.c test/src/foo.c
    _assured_selftest_commit "$sample" "add tests"
    hash=$(git -C "$sample" rev-parse HEAD)
    printf '%s\n' "$hash" > "$stamp"
    _assured_selftest_expect 1 "$sample" "clean tree includes committed tests"

    sig=$(emit_signature "$sample" build)
    if ! grep -F 'ASSURED=1' <<<"$sig" >/dev/null; then
        echo "FAIL: active signature has no ASSURED=1" >&2
        ASSURED_SELFTEST_FAIL=1
    fi
    if ! grep -F 'app/sample/test/libsrc/mock.c' <<<"$sig" >/dev/null; then
        echo "FAIL: active signature dropped test/libsrc/mock.c" >&2
        ASSURED_SELFTEST_FAIL=1
    fi
    if grep -F 'app/sample/test/src/foo.c' <<<"$sig" >/dev/null; then
        echo "FAIL: active signature still contains test/src/foo.c" >&2
        ASSURED_SELFTEST_FAIL=1
    fi

    printf 'int test_foo(void) { return 1; }\n' > "$sample/test/src/foo.c"
    _assured_selftest_expect 0 "$sample" "modified test source disables assured"
    sig=$(emit_signature "$sample" build)
    if grep -F 'ASSURED=1' <<<"$sig" >/dev/null; then
        echo "FAIL: dirty signature still has ASSURED=1" >&2
        ASSURED_SELFTEST_FAIL=1
    fi
    if ! grep -F 'app/sample/test/src/foo.c' <<<"$sig" >/dev/null; then
        echo "FAIL: dirty signature dropped test/src/foo.c" >&2
        ASSURED_SELFTEST_FAIL=1
    fi

    sig=$(MAKEFW_ASSURED_ACTIVE=1 emit_signature "$sample" build)
    if grep -F 'app/sample/test/src/foo.c' <<<"$sig" >/dev/null; then
        echo "FAIL: MAKEFW_ASSURED_ACTIVE=1 still hashed test/src/foo.c" >&2
        ASSURED_SELFTEST_FAIL=1
    fi

    errfile=$(mktemp)
    if MAKEFW_ASSURED_ACTIVE=2 emit_signature "$sample" build >/dev/null 2>"$errfile"; then
        echo "FAIL: MAKEFW_ASSURED_ACTIVE=2 was accepted" >&2
        ASSURED_SELFTEST_FAIL=1
    elif ! grep -F 'MAKEFW_ASSURED_ACTIVE must be 0 or 1' "$errfile" >/dev/null; then
        echo "FAIL: invalid MAKEFW_ASSURED_ACTIVE did not explain the error" >&2
        cat "$errfile" >&2
        ASSURED_SELFTEST_FAIL=1
    fi
    rm -f "$errfile"

    # framework/ 配下のサブモジュールも同じ条件で判定する。
    mkdir -p "$ws/framework"
    git init -q -b main "$ws/framework/fw"
    printf 'x\n' > "$ws/framework/fw/x.txt"
    git -C "$ws/framework/fw" add x.txt
    _assured_selftest_commit "$ws/framework/fw" init
    fw_hash=$(git -C "$ws/framework/fw" rev-parse HEAD)
    git -C "$ws" update-index --add --cacheinfo "160000,${fw_hash},framework/fw"
    _assured_selftest_expect 0 "$ws/framework/fw" "framework without stamp"
    printf '%s\n' "$fw_hash" > "$ws/framework/fw.assured.stamp"
    _assured_selftest_expect 1 "$ws/framework/fw" "framework submodule with matching stamp"
    printf 'y\n' > "$ws/framework/fw/y.txt"
    _assured_selftest_expect 0 "$ws/framework/fw" "framework submodule with untracked addition"
    rm -f "$ws/framework/fw/y.txt"
    mkdir -p "$ws/framework/plainfw"
    printf '%s\n' "$fw_hash" > "$ws/framework/plainfw.assured.stamp"
    _assured_selftest_expect 0 "$ws/framework/plainfw" "framework plain directory" "framework/plainfw is not a submodule"

    printf '%s\n' "$hash" > "$ws/app/plain.assured.stamp"
    _assured_selftest_expect 0 "$ws/app/plain" "plain directory" "is not a submodule"

    mkdir -p "$ws/app/missing"
    git -C "$ws" update-index --add --cacheinfo "160000,${hash},app/missing"
    printf '%s\n' "$hash" > "$ws/app/missing.assured.stamp"
    _assured_selftest_expect 0 "$ws/app/missing" "gitlink without checkout" "not a checked-out submodule"

    WORKSPACE_DIR=$saved_ws
    APP_ROOT_DIR=$saved_app
    if [[ "$ASSURED_SELFTEST_FAIL" -ne 0 ]]; then
        echo "assured selftest failed" >&2
        return 1
    fi
    echo "assured selftest passed"
    return 0
}

main() {
    local mode="${1:-}"
    local app_dir="${2:-}"
    local kind="${3:-}"

    case "$mode" in
        --paths)
            if [[ -z "$app_dir" || -z "$kind" ]]; then
                usage
                return 2
            fi
            emit_paths "$app_dir" "$kind"
            ;;
        --paths-all)
            if [[ -z "$app_dir" ]]; then
                usage
                return 2
            fi
            emit_paths_all "$app_dir" "$kind"
            ;;
        --signature)
            if [[ -z "$app_dir" ]]; then
                usage
                return 2
            fi
            emit_signature "$app_dir" "${kind:-build}"
            ;;
        --test-inputs)
            if [[ $# -ne 2 || -z "$app_dir" ]]; then
                usage
                return 2
            fi
            emit_test_inputs "$app_dir"
            ;;
        --assured)
            if [[ -z "$app_dir" ]]; then
                usage
                return 2
            fi
            query_assured_active "$app_dir"
            ;;
        --assured-selftest)
            run_assured_selftest
            ;;
        --app-order)
            emit_app_order
            ;;
        --coverity-apps)
            emit_coverity_apps
            ;;
        --gen-build-apps)
            emit_gen_build_apps
            ;;
        *)
            usage
            return 2
            ;;
    esac
}

main "$@"
