#!/bin/bash

set -u

run_node_worker() {
    local dir="$1"
    local out_file="$2"
    local leaf="$3"
    local status_file="$4"
    local worker_make_cmd="$5"
    local worker_target="$6"
    local worker_test_run_jobs="$7"
    local worker_slot_root="$8"
    local worker_echo_command="$9"
    local slot_file="${10}"
    local lock_dir=""
    local rc

    release_worker_slot() {
        if [ -n "$lock_dir" ]; then
            rmdir "$lock_dir" 2>/dev/null || true
            : > "$slot_file"
            lock_dir=""
        fi
    }

    finish_worker() {
        rc=$?
        trap - EXIT INT TERM HUP
        release_worker_slot
        printf '%s\n' "$rc" > "$status_file"
        exit "$rc"
    }

    acquire_worker_slot() {
        local candidate
        local candidate_lock

        while :; do
            for candidate in "$worker_slot_root"/slot-*; do
                [ -d "$candidate" ] || continue
                candidate_lock="$candidate/lock"
                if mkdir "$candidate_lock" 2>/dev/null; then
                    # 強制終了されたときに runner が枠を返せるように、取った直後に場所を記録する。
                    printf '%s\n' "$candidate_lock" > "$slot_file"
                    lock_dir="$candidate_lock"
                    return 0
                fi
            done
            sleep 0.05
        done
    }

    trap finish_worker EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP

    {
        if [ "$worker_echo_command" -eq 1 ]; then
            echo "$worker_make_cmd -C $dir $worker_target"
        fi
        if [ "$leaf" -eq 1 ]; then
            acquire_worker_slot
            MAKEFLAGS= MFLAGS= MAKEFW_TEST_RUN_JOBS="$worker_test_run_jobs" MAKEFW_TEST_SLOT_DIR="$worker_slot_root" \
                "$worker_make_cmd" -j1 -C "$dir" "$worker_target"
        else
            MAKEFLAGS= MFLAGS= MAKEFW_TEST_RUN_JOBS="$worker_test_run_jobs" MAKEFW_TEST_SLOT_DIR="$worker_slot_root" \
                "$worker_make_cmd" -C "$dir" "$worker_target"
        fi
    } > "$out_file" 2>&1
    exit $?
}

if [ "${1:-}" = "--run-node" ]; then
    shift
    if [ "$#" -ne 10 ]; then
        exit 2
    fi
    run_node_worker "$@"
fi

usage() {
    echo "Usage: $0 [--app-deps] [--silent-missing] [--echo-command] [--progress] [--app-compile-budget <B> [--app-compile-budget-cap <C>]] <jobs> <target> [subdir ...]" >&2
}

app_deps=0
silent_missing=0
echo_command=0
progress=0
app_compile_budget=""
app_compile_budget_cap=""
progress_interval=60
progress_fd_open=0
script_dir=$(cd "$(dirname "$0")" && pwd)
emit_utf8_console_py="$script_dir/emit_utf8_console.py"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --app-deps)
            app_deps=1
            shift
            ;;
        --silent-missing)
            silent_missing=1
            shift
            ;;
        --echo-command)
            echo_command=1
            shift
            ;;
        --progress)
            progress=1
            shift
            ;;
        --app-compile-budget)
            if [ "$#" -lt 2 ]; then
                echo "ERROR: --app-compile-budget requires a positive integer." >&2
                exit 2
            fi
            app_compile_budget="$2"
            case "$app_compile_budget" in
                ''|*[!0-9]*)
                    echo "ERROR: --app-compile-budget must be a positive integer: $app_compile_budget" >&2
                    exit 2
                    ;;
            esac
            if [ "$app_compile_budget" -le 0 ]; then
                echo "ERROR: --app-compile-budget must be a positive integer: $app_compile_budget" >&2
                exit 2
            fi
            app_compile_budget=$((10#$app_compile_budget))
            shift 2
            ;;
        --app-compile-budget-cap)
            # 1 つの app の予算をこれ以上増やしても並列度が上がらない値 (_parallel.mk が求める)。
            # 途中で予算を増やすときだけ使い、起動時の割り振りには使わない。
            if [ "$#" -lt 2 ]; then
                echo "ERROR: --app-compile-budget-cap requires a positive integer." >&2
                exit 2
            fi
            app_compile_budget_cap="$2"
            case "$app_compile_budget_cap" in
                ''|*[!0-9]*)
                    echo "ERROR: --app-compile-budget-cap must be a positive integer: $app_compile_budget_cap" >&2
                    exit 2
                    ;;
            esac
            if [ "$app_compile_budget_cap" -le 0 ]; then
                echo "ERROR: --app-compile-budget-cap must be a positive integer: $app_compile_budget_cap" >&2
                exit 2
            fi
            app_compile_budget_cap=$((10#$app_compile_budget_cap))
            shift 2
            ;;
        --)
            shift
            break
            ;;
        -*)
            usage
            exit 2
            ;;
        *)
            break
            ;;
    esac
done

if [ -n "$app_compile_budget" ] && [ "$app_deps" -ne 1 ]; then
    echo "ERROR: --app-compile-budget requires --app-deps." >&2
    exit 2
fi

if [ -n "$app_compile_budget_cap" ] && [ -z "$app_compile_budget" ]; then
    echo "ERROR: --app-compile-budget-cap requires --app-compile-budget." >&2
    exit 2
fi

if [ "$#" -lt 2 ]; then
    usage
    exit 2
fi

jobs="$1"
target="$2"
shift 2

case "$jobs" in
    *[!0-9]*|0)
        echo "ERROR: jobs must be a positive integer: $jobs" >&2
        exit 2
        ;;
esac

test_run_jobs="${MAKEFW_TEST_RUN_JOBS:-$jobs}"
case "$test_run_jobs" in
    *[!0-9]*|0)
        echo "ERROR: MAKEFW_TEST_RUN_JOBS must be a positive integer: $test_run_jobs" >&2
        exit 2
        ;;
esac

make_cmd="${MAKEFW_SUBDIR_MAKE:-make}"
tmp_root=$(mktemp -d "${TMPDIR:-/tmp}/makefw-test-run.XXXXXX") || exit 1
created_slot_root=0
slot_root="${MAKEFW_TEST_SLOT_DIR:-}"
if [ -z "$slot_root" ]; then
    slot_root="$tmp_root/slots"
    mkdir -p "$slot_root" || exit 1
    created_slot_root=1
    slot_i=1
    while [ "$slot_i" -le "$test_run_jobs" ]; do
        mkdir "$slot_root/slot-$slot_i" || exit 1
        slot_i=$((slot_i + 1))
    done
fi

abort=0
signal_received=""
terminate_requested=0
terminate_started_at=0
force_terminate_requested=0
interrupt_grace_seconds=5
active_nested_pid=""
self_script=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")

case "$(uname -s 2>/dev/null)" in
    MINGW* | MSYS* | CYGWIN*) is_windows=1 ;;
    *) is_windows=0 ;;
esac

if [ "$is_windows" -eq 0 ] && ! command -v setsid >/dev/null 2>&1; then
    echo "ERROR: setsid is required to manage parallel process groups on Linux." >&2
    exit 2
fi

# 現在時刻を秒で 1 行だけ出力する。取得できなければ 0 を出力する。
# date は時刻を出力したうえで 0 以外の終了コードを返すことがあるため、
# 終了コードではなく出力が数値かどうかで判定する。
now_seconds() {
    local value

    value=$(date +%s 2>/dev/null) || true
    case "$value" in
        ''|*[!0-9]*) value=0 ;;
    esac
    printf '%s\n' "$value"
}

format_duration() {
    local total="$1"
    local hours
    local minutes
    local seconds

    hours=$((total / 3600))
    minutes=$(((total % 3600) / 60))
    seconds=$((total % 60))

    if [ "$hours" -gt 0 ]; then
        printf '%02d:%02d:%02d' "$hours" "$minutes" "$seconds"
    else
        printf '%02d:%02d' "$minutes" "$seconds"
    fi
}

# done / interrupted の行に付ける経過時間 (" elapsed=MM:SS") を node_elapsed_suffix に設定する。
# 時刻は呼び出し側が取得済みの値を使い、date を追加で起動しない。
# Windows ではプロセスの起動に時間がかかるため、コマンド置換 (サブシェル) も使わず printf -v で組み立てる。
# 開始または終了の時刻を取得できなかった (0 の) 場合は空にする。
set_node_elapsed_suffix() {
    local started="${node_started_at[$1]:-0}"
    local finished="$2"
    local total

    node_elapsed_suffix=""
    if [ "$started" -gt 0 ] && [ "$finished" -ge "$started" ]; then
        total=$((finished - started))
        if [ "$total" -ge 3600 ]; then
            printf -v node_elapsed_suffix ' elapsed=%02d:%02d:%02d' \
                $((total / 3600)) $(((total % 3600) / 60)) $((total % 60))
        else
            printf -v node_elapsed_suffix ' elapsed=%02d:%02d' $((total / 60)) $((total % 60))
        fi
    fi
}

setup_progress_stream() {
    if [ "$progress" -eq 0 ]; then
        return 0
    fi

    if [ -t 2 ] && { exec 3>/dev/tty; } 2>/dev/null; then
        :
    else
        exec 3>&2
    fi
    progress_fd_open=1
}

close_progress_stream() {
    if [ "$progress_fd_open" -eq 1 ]; then
        exec 3>&-
        progress_fd_open=0
    fi
}

progress_log() {
    if [ "$progress" -eq 0 ] || [ "$progress_fd_open" -eq 0 ]; then
        return 0
    fi
    printf 'INFO: %s\n' "$1" >&3
}


emit_out_file() {
    local out_file="$1"
    if [ ! -f "$emit_utf8_console_py" ]; then
        cat "$out_file"
        return $?
    fi

    python "$emit_utf8_console_py" "$out_file" || {
        cat "$out_file"
        return $?
    }
}

count_pending_nodes() {
    local pending_count=0
    local idx=0

    while [ "$idx" -lt "$count" ]; do
        if [ "${state[$idx]}" = "pending" ]; then
            pending_count=$((pending_count + 1))
        fi
        idx=$((idx + 1))
    done

    printf '%s\n' "$pending_count"
}

join_dirs_by_state() {
    local want=" $1 "
    local idx=0
    local st
    local result=""

    while [ "$idx" -lt "$count" ]; do
        st="${state[$idx]}"
        case "$want" in
            *" $st "*)
                if [ -n "$result" ]; then
                    result="$result,${dirs[$idx]}"
                else
                    result="${dirs[$idx]}"
                fi
                ;;
        esac
        idx=$((idx + 1))
    done

    printf '%s\n' "$result"
}

handle_interrupt() {
    if [ -n "$signal_received" ]; then
        force_terminate_requested=1
        if [ -n "$active_nested_pid" ] && declare -F signal_pid_tree >/dev/null 2>&1; then
            signal_pid_tree KILL "$active_nested_pid"
        fi
        printf 'INFO: Additional interrupt received. Forcing running jobs to stop...\n' >&2
        return
    fi
    signal_received="$1"
    abort=1
    if [ -n "$active_nested_pid" ] && declare -F signal_pid_tree >/dev/null 2>&1; then
        signal_pid_tree "$1" "$active_nested_pid"
    fi
    printf 'INFO: Interrupt received (%s). Stopping running jobs...\n' "$1" >&2
}

terminate_leftover_nodes() {
    local idx

    idx=0
    while [ "$idx" -lt "${count:-0}" ]; do
        if [ -n "${node_pids[$idx]:-}" ]; then
            signal_pid_tree KILL "${node_pids[$idx]}"
        fi
        idx=$((idx + 1))
    done
    if [ "${leftover_count:-0}" -gt 0 ]; then
        reap_leftover_groups 1
    fi
    if [ -n "$active_nested_pid" ]; then
        signal_pid_tree KILL "$active_nested_pid"
    fi
}

cleanup() {
    terminate_leftover_nodes
    close_progress_stream
    if [ "$created_slot_root" -eq 1 ]; then
        rm -rf "$slot_root"
    fi
    rm -rf "$tmp_root"
}
trap 'handle_interrupt INT' INT
trap 'handle_interrupt HUP' HUP
trap 'handle_interrupt TERM' TERM
trap cleanup EXIT

setup_progress_stream

has_makefile() {
    [ -f "$1/makefile" ] || [ -f "$1/GNUmakefile" ] || [ -f "$1/Makefile" ]
}

acquire_slot() {
    local slot_file="$1"
    local lock_dir
    local slot_dir

    while :; do
        if [ "$abort" -eq 1 ]; then
            return 1
        fi
        for slot_dir in "$slot_root"/slot-*; do
            [ -d "$slot_dir" ] || continue
            lock_dir="$slot_dir/lock"
            if mkdir "$lock_dir" 2>/dev/null; then
                # 強制終了されたときに runner が枠を返せるように、取った直後に場所を記録する。
                printf '%s\n' "$lock_dir" > "$slot_file"
                printf '%s\n' "$lock_dir"
                return 0
            fi
        done
        sleep 0.05
    done
}

read_app_deps() {
    local dir="$1"
    local deps=""

    if [ -f "$dir/appdeps.mk" ]; then
        deps=$(
            awk '
                BEGIN { collecting = 0 }
                {
                    line = $0
                    sub(/\r$/, "", line)
                    sub(/#.*/, "", line)

                    if (collecting) {
                        continued = (line ~ /\\[[:space:]]*$/)
                        sub(/\\[[:space:]]*$/, "", line)
                        emit_deps(line)
                        if (!continued) collecting = 0
                        next
                    }

                    if (line ~ /^[[:space:]]*APP_DEPS[[:space:]]*[+?:]?=/) {
                        sub(/^[[:space:]]*APP_DEPS[[:space:]]*[+?:]?=/, "", line)
                        continued = (line ~ /\\[[:space:]]*$/)
                        sub(/\\[[:space:]]*$/, "", line)
                        emit_deps(line)
                        if (continued) collecting = 1
                    }
                }

                function emit_deps(line, fields, count, i) {
                    count = split(line, fields, /[[:space:]]+/)
                    for (i = 1; i <= count; i++) {
                        if (fields[i] != "") print fields[i]
                    }
                }
            ' "$dir/appdeps.mk"
        )
    fi
    printf '%s\n' "$deps"
}

run_make_node() {
    local dir="$1"
    local out_file="$2"
    local leaf="$3"
    local slot_file="$4"
    local lock_dir=""
    local rc

    release_slot() {
        if [ -n "${lock_dir:-}" ]; then
            rmdir "$lock_dir" 2>/dev/null || true
            : > "$slot_file"
            lock_dir=""
        fi
    }

    trap 'release_slot' EXIT
    trap 'release_slot; exit 130' INT
    trap 'release_slot; exit 143' TERM
    trap 'release_slot; exit 129' HUP

    {
        if [ "$echo_command" -eq 1 ]; then
            echo "$make_cmd -C $dir $target"
        fi
        if [ "$leaf" -eq 1 ]; then
            lock_dir=$(acquire_slot "$slot_file") || return 130
        fi
        if [ "$leaf" -eq 1 ]; then
            MAKEFLAGS= MFLAGS= MAKEFW_TEST_RUN_JOBS="$test_run_jobs" MAKEFW_TEST_SLOT_DIR="$slot_root" \
                "$make_cmd" -j1 -C "$dir" "$target"
        else
            MAKEFLAGS= MFLAGS= MAKEFW_TEST_RUN_JOBS="$test_run_jobs" MAKEFW_TEST_SLOT_DIR="$slot_root" \
                "$make_cmd" -C "$dir" "$target"
        fi
        rc="$?"
        release_slot
        trap - EXIT INT TERM HUP
        return "$rc"
    } > "$out_file" 2>&1
}

windows_pid_for() {
    local pid="$1"
    local winpid=""

    # MSYS/Cygwin の pid は Windows の pid と一致しない場合がある。
    # /proc/<pid>/winpid が対応する Windows pid を公開する。
    # see: https://cygwin.com/cygwin-ug-net/proc.html
    if [ -r "/proc/$pid/winpid" ]; then
        winpid=$(cat "/proc/$pid/winpid" 2>/dev/null)
    fi
    printf '%s\n' "${winpid:-$pid}"
}

taskkill_pid_tree() {
    local pid="$1"
    local winpid

    [ -n "$pid" ] || return 0
    command -v taskkill.exe >/dev/null 2>&1 || return 0
    kill -0 "$pid" 2>/dev/null || return 0
    winpid=$(windows_pid_for "$pid")
    # /T で子プロセスを含めて終了する。/F なしの taskkill は
    # 終了要求を送るだけで、コンソールの make.exe / cl.exe は応答しない。
    # see: https://learn.microsoft.com/windows-server/administration/windows-commands/taskkill
    # MSYS2_ARG_CONV_EXCL は /PID などの引数がパス変換されるのを防ぐ。
    # see: https://www.msys2.org/docs/filesystem-paths/
    MSYS2_ARG_CONV_EXCL='*' taskkill.exe /PID "$winpid" /T /F >/dev/null 2>&1 || true
}

list_windows_tree_procs() {
    # 指定した Windows pid を根とするプロセス ツリーの「pid 実行体名」の
    # 一覧を返す。Windows 11 では wmic が既定で存在しないため PowerShell を使う。
    # see: https://learn.microsoft.com/en-us/windows/win32/wmisdk/wmic
    local root_winpid="$1"

    MAKEFW_TREE_ROOT="$root_winpid" powershell.exe -NoProfile -Command '
        $root = [uint32]$env:MAKEFW_TREE_ROOT
        $procs = Get-CimInstance Win32_Process | Select-Object ProcessId, ParentProcessId, Name
        $tree = New-Object "System.Collections.Generic.HashSet[uint32]"
        [void]$tree.Add($root)
        $changed = $true
        while ($changed) {
            $changed = $false
            foreach ($p in $procs) {
                if ($tree.Contains([uint32]$p.ParentProcessId) -and -not $tree.Contains([uint32]$p.ProcessId)) {
                    [void]$tree.Add([uint32]$p.ProcessId)
                    $changed = $true
                }
            }
        }
        foreach ($p in $procs) {
            if ($tree.Contains([uint32]$p.ProcessId)) {
                Write-Output ("" + $p.ProcessId + " " + $p.Name)
            }
        }
    ' 2>/dev/null | tr -d '\r'
}

terminate_native_tree_members() {
    # ノードのプロセス ツリー内の末端のネイティブ プロセスだけを個別に
    # 終了し、MSYS シェル (bash/sh) と make は残して自力で終了させる。
    #
    # コンソールの Ctrl-C を仲介できる MSYS のシグナルは、ネイティブ
    # プロセス (make.exe など) を親に挟んだ先の MSYS シェルへは届かない。
    # ネイティブの親を持つ MSYS プロセスは別のプロセス テーブルになり、
    # この runner の /proc や kill からは見えないことを本リポジトリの
    # Ctrl-C 検証で確認済み (prompt/windows-ctrl-c-handoff.md の検証記録)。
    # そのため trap を持つスクリプト (doxyfw など) へ後処理の契機を渡すには、
    # シェルが wait しているネイティブの子だけを終了して wait から戻し、
    # シェル自身のエラー経路と EXIT trap に後処理を委ねる。
    # 残った場合は interrupt_grace_seconds 経過後に KILL 経路の
    # taskkill /T /F で回収する。
    #
    # make.exe を終了させない理由は 2 つある。子の失敗を検知した make は
    # 中断ターゲットの削除を行って自力で終了できること、および列挙の
    # スナップショット後に make が生成した子プロセスは、親の make を先に
    # 終了すると孤児となり、KILL 経路の taskkill /T が親子関係を辿れず
    # ビルドを継続したまま残存すること (本リポジトリの検証で確認済み)。
    local pid="$1"
    local root_winpid member_pid member_name

    command -v taskkill.exe >/dev/null 2>&1 || return 0
    root_winpid=$(windows_pid_for "$pid")
    list_windows_tree_procs "$root_winpid" | while IFS=' ' read -r member_pid member_name; do
        [ -n "$member_pid" ] || continue
        case "$member_name" in
            bash.exe | sh.exe | dash.exe)
                # trap による後処理を持ち得る MSYS シェルは終了させない。
                continue
                ;;
            make.exe | gmake.exe | mingw32-make.exe)
                # ツリー構造の維持と make 自身の中断処理のため終了させない。
                continue
                ;;
            conhost.exe | OpenConsole.exe)
                # コンソール ホストを終了するとコンソール全体が失われる。
                continue
                ;;
        esac
        MSYS2_ARG_CONV_EXCL='*' taskkill.exe /PID "$member_pid" /F >/dev/null 2>&1 || true
    done
    return 0
}

signal_pid_tree() {
    local sig="$1"
    local pid="$2"
    local child

    [ -n "$pid" ] || return 0
    kill -0 "$pid" 2>/dev/null || return 0

    if [ "$is_windows" -eq 1 ]; then
        if [ "$sig" = "KILL" ]; then
            # Git for Windows に pgrep はなく、MSYS の kill はネイティブ Windows
            # 子プロセス (make.exe -> cl.exe) にシグナルを届けられない。
            # see: https://cygwin.com/cygwin-ug-net/kill.html
            # よって強制終了は taskkill /T /F でプロセス ツリーごと行う。
            taskkill_pid_tree "$pid"
            return 0
        fi
        # 初回の INT/TERM/HUP では taskkill /T /F を行わない。
        # trap で後処理を行うノード (doxyfw の一時領域やロックの削除など) を
        # 即時強制終了すると、後処理が完了する前にツリーごと終了され、
        # 一時ファイルやロックが残存する。ネイティブ プロセスだけを
        # 個別に終了して MSYS シェルに後処理の機会を与え、
        # interrupt_grace_seconds 経過後も残る場合に KILL 経路の
        # taskkill /T /F で回収する。
        terminate_native_tree_members "$pid"
        return 0
    fi

    # Linux では各並列ノードを setsid で独立プロセス グループにしている。
    # 負の PID を指定し、実行中に増えた子孫も含めてグループ全体へ送信する。
    kill "-$sig" -- "-$pid" 2>/dev/null || true
}

is_pid_alive() {
    local pid="$1"

    [ -n "$pid" ] || return 1
    kill -0 "$pid" 2>/dev/null
}

# 担当の処理 (app やディレクトリごとに起動したプロセス) が、終了コードを書かずに消えたかを判定する。
# 主ループから毎回呼ぶため、プロセスを起動しない。
# 動いていないと分かった後に、終了コードのファイルをもう一度調べる。担当の処理は書き終えてから終了するため、
# 最初の確認と kill -0 の間に正常に終わった場合は、ここで必ず中身が見つかる。
node_is_lost() {
    local idx="$1"

    if is_pid_alive "${node_pids[$idx]}"; then
        return 1
    fi
    [ ! -s "$tmp_root/node-$idx.status" ]
}

# 担当の処理が返さずに消えたテストの実行枠を返す。枠を持っていなければ何もしない。
# 担当の処理が動いていないことを確かめた後か、強制終了した直後に呼ぶ。
release_node_slot() {
    local slot_file="$tmp_root/node-$1.slot"
    local lock_dir=""

    if [ ! -s "$slot_file" ]; then
        return 0
    fi
    IFS= read -r lock_dir < "$slot_file" || true
    case "$lock_dir" in
        "$slot_root"/slot-*/lock) rmdir "$lock_dir" 2>/dev/null || true ;;
    esac
    : > "$slot_file"
}

# 消えた担当の処理のプロセス グループに、子の処理が残っているかを調べる (Linux 専用)。
# 担当の処理は setsid で起動するため、その PID がグループの番号になる。
# グループに処理が残っている間、OS はその番号を新しいプロセスに割り当てない。
# see: https://man7.org/linux/man-pages/man2/fork.2.html
# 番号が別のプロセスに再利用された場合は、その番号のプロセスが存在するため、残っていないものとして扱う。
leftover_group_exists() {
    if is_pid_alive "$1"; then
        return 1
    fi
    kill -0 -- "-$1" 2>/dev/null
}

# 消えた担当の処理が残した子の処理に終了を求め、テストの実行枠を返す。
# 子の処理が残っている場合は、終わったことを reap_leftover_groups が確かめてから枠を返す。
# 残った子の処理と次のテストが同時に動くと、テストの同時実行数の上限を超えるためである。
# Windows では子の処理を止めない。親が消えた後は番号だけで親子をたどることになり、
# 番号が再利用されていると無関係な処理を止めるおそれがあるためである。
stop_leftover_processes() {
    local idx="$1"
    local pid="$2"

    if [ "$is_windows" -eq 1 ] || ! leftover_group_exists "$pid"; then
        release_node_slot "$idx"
        return 0
    fi
    kill -TERM -- "-$pid" 2>/dev/null || true
    leftover_pids[$idx]="$pid"
    leftover_started_at[$idx]="$SECONDS"
    leftover_count=$((leftover_count + 1))
}

# 終了を求めた子の処理を調べ、interrupt_grace_seconds を過ぎても残っていれば強制終了する。
# 引数に 1 を渡した場合と、2 回目の割り込みを受けた場合は、待たずに強制終了する。
# SECONDS は秒未満を切り捨てた値なので、差が猶予を超えたときに、猶予の時間が必ず過ぎている。
reap_leftover_groups() {
    local force="${1:-$force_terminate_requested}"
    local idx
    local pid

    if [ "$leftover_count" -eq 0 ]; then
        return 0
    fi
    for idx in "${!leftover_pids[@]}"; do
        pid="${leftover_pids[$idx]}"
        if leftover_group_exists "$pid"; then
            if [ "$force" -ne 1 ] &&
                [ $((SECONDS - leftover_started_at[idx])) -le "$interrupt_grace_seconds" ]; then
                continue
            fi
            kill -KILL -- "-$pid" 2>/dev/null || true
        fi
        unset "leftover_pids[$idx]"
        leftover_count=$((leftover_count - 1))
        release_node_slot "$idx"
    done
}

# app の出力をまとめて出す。担当の処理が消えた場合は、出力の最後に理由を加える。
# 残った子の処理が出力ファイルへ書き続けることがあるため、理由はファイルに追記せず、直接出力する。
emit_node_output() {
    local idx="$1"
    local out_file="$tmp_root/node-$idx.out"

    if [ -f "$out_file" ]; then
        emit_out_file "$out_file"
    fi
    if [ -n "${lost_status[$idx]}" ]; then
        # 出力が行の途中で切れている場合は、改行してから出す。
        if [ -s "$out_file" ] && [ -n "$(tail -c 1 "$out_file" 2>/dev/null)" ]; then
            printf '\n'
        fi
        printf 'ERROR: %s ended without reporting its exit code (process status %s).\n' \
            "${dirs[$idx]}" "${lost_status[$idx]}"
    fi
}

status_for_signal() {
    case "$1" in
        INT) printf '%s\n' 130 ;;
        TERM) printf '%s\n' 143 ;;
        HUP) printf '%s\n' 129 ;;
        *) printf '%s\n' 130 ;;
    esac
}

begin_running_job_termination() {
    local sig
    local idx

    if [ "$terminate_requested" -eq 1 ]; then
        return 0
    fi

    sig="${signal_received:-TERM}"
    terminate_requested=1
    terminate_started_at=$(now_seconds)

    idx=0
    while [ "$idx" -lt "$count" ]; do
        if [ "${state[$idx]}" = "running" ]; then
            progress_log "stopping ${dirs[$idx]}"
            signal_pid_tree "$sig" "${node_pids[$idx]}"
        fi
        idx=$((idx + 1))
    done
}

force_running_job_termination() {
    local idx

    idx=0
    while [ "$idx" -lt "$count" ]; do
        if [ "${state[$idx]}" = "running" ]; then
            signal_pid_tree KILL "${node_pids[$idx]}"
            # 強制終了した担当の処理は、テストの実行枠を返せない。枠は上位の runner と共有していることがあり、
            # この runner も続けて上位に強制終了され得るため、終わりを待たずに返す。
            release_node_slot "$idx"
        fi
        idx=$((idx + 1))
    done
}

dirs=()
leaves=()
nested_dirs=()

for dir in "$@"; do
    if ! has_makefile "$dir"; then
        if [ "$silent_missing" -eq 0 ]; then
            nested_dirs+=("$dir")
        fi
        continue
    fi

    if [ "$app_deps" -eq 1 ]; then
        dirs+=("$dir")
        leaves+=(0)
        continue
    fi

    if [ "${MAKEFW_FORCE_LEAF:-0}" = "1" ]; then
        leaf=1
    else
        leaf=$(MAKEFLAGS= MFLAGS= "$make_cmd" -s -j1 -C "$dir" _makefw_is_test_leaf 2>/dev/null | tail -n 1)
    fi
    if [ "$leaf" = "1" ]; then
        dirs+=("$dir")
        leaves+=(1)
    elif [ "$target" = "_test_run" ]; then
        # グループも同じスケジューラーで実行する。スロットは末端だけが取得する。
        dirs+=("$dir")
        leaves+=(0)
    else
        nested_dirs+=("$dir")
    fi
done

state=()
status_values=()
deps_by_index=()
node_pids=()
node_started_at=()
node_budget=()
node_budget_file=()
# 終了コードを書かずに消えた担当の処理の、OS から受け取った終了の状態。消えていなければ空。
lost_status=()
# 消えた担当の処理が残した子の処理。添字は app の添字、値はプロセス グループの番号と、終了を求めた時刻。
leftover_pids=()
leftover_started_at=()
leftover_count=0
# app の終わりを短い間隔で確かめる期限 (SECONDS の値)。extend_short_wait が延ばす。
short_wait_until=0
# 起動した順の app の添字。予算の端数を先に起動した app へ渡すときと、待ちの表示で使う。
dispatch_sequence=()
count="${#dirs[@]}"
i=0
while [ "$i" -lt "$count" ]; do
    state[$i]=pending
    status_values[$i]=
    deps_by_index[$i]=""
    node_pids[$i]=""
    node_started_at[$i]=0
    node_budget[$i]=0
    node_budget_file[$i]=""
    lost_status[$i]=""
    i=$((i + 1))
done

if [ "$app_deps" -eq 1 ]; then
    i=0
    while [ "$i" -lt "$count" ]; do
        dir="${dirs[$i]}"
        dep_indices=""
        for dep in $(read_app_deps "$dir"); do
            dep_i=0
            while [ "$dep_i" -lt "$count" ]; do
                if [ "$(basename "${dirs[$dep_i]}")" = "$dep" ]; then
                    dep_indices="$dep_indices $dep_i"
                    break
                fi
                dep_i=$((dep_i + 1))
            done
        done
        deps_by_index[$i]="$dep_indices"
        i=$((i + 1))
    done
fi

deps_done() {
    local idx="$1"
    local dep_i

    for dep_i in ${deps_by_index[$idx]}; do
        if [ "${state[$dep_i]}" != "done" ]; then
            return 1
        fi
    done
    return 0
}

dep_failed() {
    local idx="$1"
    local dep_i

    for dep_i in ${deps_by_index[$idx]}; do
        if [ "${state[$dep_i]}" = "failed" ] || [ "${state[$dep_i]}" = "blocked" ]; then
            return 0
        fi
    done
    return 1
}

count_ready_nodes() {
    local ready_count=0
    local idx=0

    while [ "$idx" -lt "$count" ]; do
        if [ "${state[$idx]}" = "pending" ] && deps_done "$idx"; then
            ready_count=$((ready_count + 1))
        fi
        idx=$((idx + 1))
    done

    printf '%s\n' "$ready_count"
}

# 起動を待つ app (依存の完了を待つものを含む) が 1 つでもあれば 0 を返す。
# 主ループから毎回呼ぶため、コマンド置換 (サブシェル) を使わない。
has_pending_nodes() {
    local idx=0

    while [ "$idx" -lt "$count" ]; do
        if [ "${state[$idx]}" = "pending" ]; then
            return 0
        fi
        idx=$((idx + 1))
    done
    return 1
}

# 空いた予算を、走っている app へ渡す (正本: docs/build-configurations.md 「並列ビルド」)。
# - 起動を待つ app が 1 つもなくなった後だけ渡す。以後に起動する app がないため、予算を減らす処理は持たない。
# - 空いた予算を走っている app に均等に分け、端数は先に起動した app へ 1 ずつ多く渡す。
# - 上限 (--app-compile-budget-cap) に達した app には渡さず、残りをほかの app に回す。
# 新しい予算は、その app の予算のファイルへ 1 行を 1 回の書き込みで追記する。
# 予算のファイルに書き込むのは、その app を起動したこの runner だけである。
# run_ordered_nodes の局所変数 budget_free と running を参照・更新する。
grow_running_budgets() {
    local idx
    local base
    local extra
    local add
    local room
    local given
    local pos
    local line
    local -a targets=()
    local -a old_budget=()

    if [ -z "$app_compile_budget" ] || [ "$abort" -ne 0 ] || [ "$budget_free" -lt 1 ] || [ "$running" -lt 1 ]; then
        return 0
    fi
    if has_pending_nodes; then
        return 0
    fi

    for idx in "${dispatch_sequence[@]}"; do
        old_budget[$idx]="${node_budget[$idx]}"
    done

    while [ "$budget_free" -ge 1 ]; do
        targets=()
        for idx in "${dispatch_sequence[@]}"; do
            if [ "${state[$idx]}" != "running" ]; then
                continue
            fi
            if [ -n "$app_compile_budget_cap" ] && [ "${node_budget[$idx]}" -ge "$app_compile_budget_cap" ]; then
                continue
            fi
            targets+=("$idx")
        done
        if [ "${#targets[@]}" -eq 0 ]; then
            break
        fi

        base=$((budget_free / ${#targets[@]}))
        extra=$((budget_free % ${#targets[@]}))
        given=0
        pos=0
        for idx in "${targets[@]}"; do
            add="$base"
            if [ "$pos" -lt "$extra" ]; then
                add=$((add + 1))
            fi
            if [ -n "$app_compile_budget_cap" ]; then
                room=$((app_compile_budget_cap - node_budget[idx]))
                if [ "$add" -gt "$room" ]; then
                    add="$room"
                fi
            fi
            node_budget[$idx]=$((node_budget[idx] + add))
            given=$((given + add))
            pos=$((pos + 1))
        done
        budget_free=$((budget_free - given))
        if [ "$given" -eq 0 ]; then
            break
        fi
    done

    for idx in "${dispatch_sequence[@]}"; do
        if [ "${state[$idx]}" != "running" ] || [ "${node_budget[$idx]}" -eq "${old_budget[$idx]}" ]; then
            continue
        fi
        # 1 行をまとめて組み立て、1 回の書き込みで追記する。
        # 読む側 (_parallel.mk) は改行で終わる行だけを使うため、書き込みの途中の行は読み飛ばされる。
        printf -v line '%s\n' "${node_budget[$idx]}"
        printf '%s' "$line" >> "${node_budget_file[$idx]}" 2>/dev/null || true
        progress_log "grow ${dirs[$idx]} compile_budget=${old_budget[$idx]}->${node_budget[$idx]}"
    done
}

# app の出力ファイルの最後の行 (空白だけの行を除く) を last_output_line に設定する。
# 待ちの表示 (既定で 60 秒ごと) だけで使う。末尾だけを tail で読み、大きな出力ファイルも全体を読まない。
# 制御文字は空白に置き換え、長い行は先頭の 300 文字に切り詰める。
set_last_output_line() {
    local out_file="$1"
    local tail_text
    local line
    local -a tail_lines=()
    local idx

    last_output_line=""
    if [ ! -s "$out_file" ]; then
        return 0
    fi
    tail_text=$(tail -n 20 "$out_file" 2>/dev/null) || true
    mapfile -t tail_lines <<< "$tail_text"
    idx=$((${#tail_lines[@]} - 1))
    while [ "$idx" -ge 0 ]; do
        line="${tail_lines[$idx]//[[:cntrl:]]/ }"
        if [ -n "${line//[[:space:]]/}" ]; then
            if [ "${#line}" -gt 300 ]; then
                line="${line:0:300}..."
            fi
            last_output_line="$line"
            return 0
        fi
        idx=$((idx - 1))
    done
}

# 待ちの表示に続けて、走っている app ごとに、経過時間、予算、出力の最後の行を 1 行ずつ出す。
report_running_nodes() {
    local now="$1"
    local idx
    local msg

    for idx in "${dispatch_sequence[@]}"; do
        if [ "${state[$idx]}" != "running" ]; then
            continue
        fi
        set_node_elapsed_suffix "$idx" "$now"
        msg="running ${dirs[$idx]}$node_elapsed_suffix"
        if [ -n "$app_compile_budget" ]; then
            msg="$msg compile_budget=${node_budget[$idx]}"
        fi
        set_last_output_line "$tmp_root/node-$idx.out"
        if [ -n "$last_output_line" ]; then
            msg="$msg last=$last_output_line"
        else
            msg="$msg last=(no output)"
        fi
        progress_log "$msg"
    done
}

# app の make が終わった後に子プロセスが残っていれば、done の行に付ける文字列を node_children_suffix に設定する。
# 残っていない場合は空にし、done の行の書式を変えない。
# Linux では各 app を setsid で新しいセッション (セッション ID とプロセス グループ ID は起動した PID) にしているため、
# wait で app の make を回収した後もそのグループにプロセスがあれば、残った子プロセスである。
# kill -0 は組み込みでプロセスを起動しない。残っている場合だけ ps で PID とコマンド名を添える。
# see: https://man7.org/linux/man-pages/man2/kill.2.html
# Windows では判定の方法が定まっていないため、表示しない。
set_node_children_suffix() {
    local pid="$1"
    local members

    node_children_suffix=""
    if [ "$is_windows" -eq 1 ] || [ -z "$pid" ]; then
        return 0
    fi
    if ! kill -0 -- "-$pid" 2>/dev/null; then
        return 0
    fi
    members=$(ps -o pid= -o comm= -s "$pid" 2>/dev/null | awk '{ printf "%s%s:%s", (NR > 1 ? "," : ""), $1, $2 }') || true
    if [ -n "$members" ]; then
        node_children_suffix=" children=remaining[$members]"
    else
        node_children_suffix=" children=remaining"
    fi
}

# app の開始と終了を記録した箇所で呼び、短い間隔で確かめる期限を延ばす。
extend_short_wait() {
    short_wait_until=$((SECONDS + 2))
}

# app の終わりを次に確かめるまで待つ。引数は走っている app の数。
# app の開始か終了から 2 秒の間は 0.05 秒、それより後は 1 秒待つ。
# 短く終わる app が続くときの待ち時間を減らし、長く動く app を待つ間の負荷を抑えるためである。
# SECONDS は秒未満を切り捨てた値なので、期限を超えたときに、2 秒が必ず過ぎている。
# 走っている app がなく、残った子の処理だけを待つ間は、0.05 秒待つ。
wait_before_next_check() {
    if [ "$1" -gt 0 ] && [ "$SECONDS" -gt "$short_wait_until" ]; then
        sleep 1
    else
        sleep 0.05
    fi
}

run_ordered_nodes() {
    local next_print=0
    local running=0
    local completed=0
    local failed=0
    local progress_made
    local status_file
    local slot_file
    local out_file
    local status
    local dir
    local leaf
    local started=0
    local start_time
    local current_time
    local last_wait_report_at
    local pending_count
    local elapsed
    local pid
    local running_names
    local pending_names
    local completed_names
    local budget_free=0
    local ready=0
    local slots_left=0
    local startable=0
    local share=0
    local dispatch_msg
    local wait_msg
    local budget_file
    local -a budget_cmd=()

    if [ "$count" -eq 0 ]; then
        return 0
    fi

    if [ -n "$app_compile_budget" ]; then
        budget_free="$app_compile_budget"
    fi

    start_time=$(now_seconds)
    last_wait_report_at="$start_time"

    # 残った子の処理がある間は、すべての app が終わった後も、強制終了まで見届ける。
    while [ "$completed" -lt "$count" ] || [ "$leftover_count" -gt 0 ]; do
        progress_made=0
        reap_leftover_groups

        i=0
        while [ "$i" -lt "$count" ]; do
            # 子は作成と書き込みを続けて行うため、作成の直後は空のことがある。中身が書かれてから読む。
            if [ "${state[$i]}" = "running" ] && [ ! -s "$tmp_root/node-$i.status" ] &&
                [ "$abort" -eq 0 ] && node_is_lost "$i"; then
                status=0
                wait "${node_pids[$i]}" 2>/dev/null || status=$?
                if [ "$status" -eq 0 ]; then
                    status=1
                fi
                lost_status[$i]="$status"
            fi
            if [ "${state[$i]}" = "running" ] &&
                { [ -n "${lost_status[$i]}" ] || [ -s "$tmp_root/node-$i.status" ]; }; then
                if [ -n "${lost_status[$i]}" ]; then
                    status="${lost_status[$i]}"
                else
                    status=$(cat "$tmp_root/node-$i.status")
                fi
                status_values[$i]="$status"
                if [ "$status" -eq 0 ]; then
                    state[$i]=done
                else
                    state[$i]=failed
                    if [ "$failed" -eq 0 ]; then
                        failed="$status"
                    fi
                fi
                running=$((running - 1))
                extend_short_wait
                if [ -n "$app_compile_budget" ]; then
                    budget_free=$((budget_free + node_budget[i]))
                    node_budget[$i]=0
                fi
                completed=$((completed + 1))
                pid="${node_pids[$i]}"
                if [ -n "$pid" ]; then
                    wait "$pid" 2>/dev/null || true
                    node_pids[$i]=""
                fi
                progress_made=1
                last_wait_report_at=$(now_seconds)
                set_node_elapsed_suffix "$i" "$last_wait_report_at"
                node_children_suffix=""
                if [ "$progress" -eq 1 ]; then
                    set_node_children_suffix "$pid"
                fi
                progress_log "done [$completed/$count] ${dirs[$i]} rc=$status$node_elapsed_suffix$node_children_suffix"
                if [ -n "${lost_status[$i]}" ]; then
                    stop_leftover_processes "$i" "$pid"
                fi
            elif [ "${state[$i]}" = "running" ] && [ "$abort" -eq 1 ] && ! is_pid_alive "${node_pids[$i]}"; then
                status=$(status_for_signal "${signal_received:-INT}")
                out_file="$tmp_root/node-$i.out"
                status_file="$tmp_root/node-$i.status"
                printf 'ERROR: Stopped %s due to interrupt.\n' "${dirs[$i]}" >> "$out_file"
                printf '%s\n' "$status" > "$status_file"
                status_values[$i]="$status"
                state[$i]=interrupted
                if [ "$failed" -eq 0 ]; then
                    failed="$status"
                fi
                running=$((running - 1))
                extend_short_wait
                if [ -n "$app_compile_budget" ]; then
                    budget_free=$((budget_free + node_budget[i]))
                    node_budget[$i]=0
                fi
                completed=$((completed + 1))
                pid="${node_pids[$i]}"
                if [ -n "$pid" ]; then
                    wait "$pid" 2>/dev/null || true
                    node_pids[$i]=""
                fi
                progress_made=1
                last_wait_report_at=$(now_seconds)
                set_node_elapsed_suffix "$i" "$last_wait_report_at"
                progress_log "interrupted [$completed/$count] ${dirs[$i]} rc=$status$node_elapsed_suffix"
            fi
            i=$((i + 1))
        done

        i=0
        while [ "$i" -lt "$count" ]; do
            if [ "${state[$i]}" = "pending" ] && dep_failed "$i"; then
                out_file="$tmp_root/node-$i.out"
                status_file="$tmp_root/node-$i.status"
                printf 'ERROR: Skipping %s because a dependency failed.\n' "${dirs[$i]}" > "$out_file"
                printf '%s\n' 1 > "$status_file"
                status_values[$i]=1
                state[$i]=blocked
                if [ "$failed" -eq 0 ]; then
                    failed=1
                fi
                completed=$((completed + 1))
                progress_made=1
                progress_log "blocked ${dirs[$i]} (dependency failed)"
                last_wait_report_at=$(now_seconds)
            fi
            i=$((i + 1))
        done

        if [ -n "$app_compile_budget" ]; then
            ready=$(count_ready_nodes)
            slots_left=$((jobs - running))
        fi
        i=0
        while [ "$i" -lt "$count" ] && [ "$running" -lt "$jobs" ] && [ "$abort" -eq 0 ]; do
            if [ -n "$app_compile_budget" ] && { [ "$budget_free" -lt 1 ] || [ "$slots_left" -lt 1 ] || [ "$ready" -lt 1 ]; }; then
                break
            fi
            if [ "${state[$i]}" = "pending" ] && deps_done "$i"; then
                dir="${dirs[$i]}"
                leaf="${leaves[$i]}"
                out_file="$tmp_root/node-$i.out"
                status_file="$tmp_root/node-$i.status"
                slot_file="$tmp_root/node-$i.slot"
                started=$((started + 1))
                share=""
                budget_cmd=()
                dispatch_msg="dispatch [$started/$count] $dir"
                if [ -n "$app_compile_budget" ]; then
                    # 割り振りの数式 (正本: docs/build-configurations.md 「並列ビルド」):
                    #   startable = min(ready, slots_left, budget_free)
                    #   share = ceil(budget_free / startable) = (budget_free + startable - 1) / startable
                    startable="$ready"
                    if [ "$slots_left" -lt "$startable" ]; then
                        startable="$slots_left"
                    fi
                    if [ "$budget_free" -lt "$startable" ]; then
                        startable="$budget_free"
                    fi
                    share=$(((budget_free + startable - 1) / startable))
                    node_budget[$i]="$share"
                    budget_free=$((budget_free - share))
                    ready=$((ready - 1))
                    slots_left=$((slots_left - 1))
                    # 予算のファイルは、出力ファイルと同じ runner の一時ディレクトリに置く。
                    # 最初の行は起動時の予算で、途中で増やすときは grow_running_budgets が追記する。
                    budget_file="$tmp_root/node-$i.budget"
                    printf '%s\n' "$share" > "$budget_file"
                    node_budget_file[$i]="$budget_file"
                    budget_cmd=(env "MAKEFW_APP_COMPILE_BUDGET=$share" "MAKEFW_APP_COMPILE_BUDGET_FILE=$budget_file")
                    dispatch_msg="$dispatch_msg compile_budget=$share"
                fi
                progress_log "$dispatch_msg"
                if [ "$is_windows" -eq 1 ]; then
                    (
                        if [ -n "$share" ]; then
                            export MAKEFW_APP_COMPILE_BUDGET="$share"
                            export MAKEFW_APP_COMPILE_BUDGET_FILE="$budget_file"
                        fi
                        run_make_node "$dir" "$out_file" "$leaf" "$slot_file"
                        printf '%s\n' "$?" > "$status_file"
                    ) &
                else
                    "${budget_cmd[@]+"${budget_cmd[@]}"}" setsid --wait "$self_script" --run-node \
                        "$dir" "$out_file" "$leaf" "$status_file" \
                        "$make_cmd" "$target" "$test_run_jobs" "$slot_root" "$echo_command" "$slot_file" &
                fi
                node_pids[$i]="$!"
                state[$i]=running
                dispatch_sequence+=("$i")
                running=$((running + 1))
                extend_short_wait
                progress_made=1
                last_wait_report_at=$(now_seconds)
                node_started_at[$i]="$last_wait_report_at"
            fi
            i=$((i + 1))
        done

        grow_running_budgets

        if [ "$abort" -eq 1 ]; then
            begin_running_job_termination
            i=0
            while [ "$i" -lt "$count" ]; do
                if [ "${state[$i]}" = "pending" ]; then
                    out_file="$tmp_root/node-$i.out"
                    status_file="$tmp_root/node-$i.status"
                    printf 'ERROR: Skipping %s due to interrupt.\n' "${dirs[$i]}" > "$out_file"
                    printf '%s\n' 130 > "$status_file"
                    status_values[$i]=130
                    state[$i]=interrupted
                    if [ "$failed" -eq 0 ]; then
                        failed=130
                    fi
                    completed=$((completed + 1))
                    progress_made=1
                    progress_log "blocked ${dirs[$i]} (interrupt received)"
                    last_wait_report_at=$(now_seconds)
                fi
                i=$((i + 1))
            done
        fi

        if [ "$abort" -eq 1 ] && [ "$running" -gt 0 ]; then
            current_time=$(now_seconds)
            if [ "$force_terminate_requested" -eq 1 ] ||
                [ $((current_time - terminate_started_at)) -ge "$interrupt_grace_seconds" ]; then
                force_running_job_termination
                force_terminate_requested=0
            fi
        fi

        while [ "$next_print" -lt "$count" ] && [ -n "${status_values[$next_print]}" ]; do
            emit_node_output "$next_print"
            next_print=$((next_print + 1))
            progress_made=1
        done

        if [ "$completed" -lt "$count" ] && [ "$running" -eq 0 ] && [ "$progress_made" -eq 0 ]; then
            i=0
            while [ "$i" -lt "$count" ]; do
                if [ "${state[$i]}" = "pending" ]; then
                    out_file="$tmp_root/node-$i.out"
                    status_file="$tmp_root/node-$i.status"
                    printf 'ERROR: Dependency cycle or unresolved dependency around %s.\n' "${dirs[$i]}" > "$out_file"
                    printf '%s\n' 1 > "$status_file"
                    status_values[$i]=1
                    state[$i]=blocked
                    failed=1
                    completed=$((completed + 1))
                    progress_made=1
                    progress_log "blocked ${dirs[$i]} (dependency cycle or unresolved dependency)"
                    last_wait_report_at=$(now_seconds)
                    break
                fi
                i=$((i + 1))
            done
        fi

        if { [ "$completed" -lt "$count" ] || [ "$leftover_count" -gt 0 ]; } && [ "$progress_made" -eq 0 ]; then
            current_time=$(now_seconds)
            if [ "$running" -gt 0 ] && [ $((current_time - last_wait_report_at)) -ge "$progress_interval" ]; then
                pending_count=$(count_pending_nodes)
                elapsed=$(format_duration $((current_time - start_time)))
                running_names=$(join_dirs_by_state "running")
                pending_names=$(join_dirs_by_state "pending")
                completed_names=$(join_dirs_by_state "done failed blocked interrupted")
                wait_msg="waiting elapsed=$elapsed running=$running[$running_names] pending=$pending_count[$pending_names] completed=$completed/$count[$completed_names]"
                if [ -n "$app_compile_budget" ]; then
                    wait_msg="$wait_msg budget_free=$budget_free"
                fi
                progress_log "$wait_msg"
                if [ "$progress" -eq 1 ]; then
                    report_running_nodes "$current_time"
                fi
                last_wait_report_at="$current_time"
            fi

            wait_before_next_check "$running"
        fi
    done

    while [ "$next_print" -lt "$count" ]; do
        emit_node_output "$next_print"
        next_print=$((next_print + 1))
    done

    return "$failed"
}

run_nested_dirs() {
    local dir
    local nested_rc
    local wait_i

    for dir in "${nested_dirs[@]}"; do
        if ! has_makefile "$dir"; then
            echo "Skipping $dir (no makefile found)"
        elif [ "$is_windows" -eq 1 ]; then
            MAKEFLAGS= MFLAGS= MAKEFW_TEST_RUN_JOBS="$test_run_jobs" MAKEFW_TEST_SLOT_DIR="$slot_root" \
                "$make_cmd" -C "$dir" "$target" || return "$?"
        else
            MAKEFLAGS= MFLAGS= MAKEFW_TEST_RUN_JOBS="$test_run_jobs" MAKEFW_TEST_SLOT_DIR="$slot_root" \
                setsid --wait "$make_cmd" -C "$dir" "$target" &
            active_nested_pid="$!"
            if wait "$active_nested_pid"; then
                nested_rc=0
            else
                nested_rc=$?
            fi
            if [ "$abort" -eq 1 ]; then
                wait_i=0
                while is_pid_alive "$active_nested_pid" && [ "$wait_i" -lt 50 ]; do
                    sleep 0.1
                    wait_i=$((wait_i + 1))
                done
                if is_pid_alive "$active_nested_pid"; then
                    signal_pid_tree KILL "$active_nested_pid"
                fi
                wait "$active_nested_pid" 2>/dev/null || true
                active_nested_pid=""
                return "$(status_for_signal "${signal_received:-INT}")"
            fi
            active_nested_pid=""
            if [ "$nested_rc" -ne 0 ]; then
                return "$nested_rc"
            fi
        fi
    done
}

run_ordered_nodes
ordered_rc=$?
if [ -n "$signal_received" ]; then
    case "$signal_received" in
        INT) exit 130 ;;
        TERM) exit 143 ;;
        HUP) exit 129 ;;
        *) exit 130 ;;
    esac
fi
if [ "$ordered_rc" -ne 0 ]; then
    exit "$ordered_rc"
fi
run_nested_dirs
