# サブディレクトリの検出 (GNUmakefile/makefile/Makefile を含むディレクトリのみ)
# Detect subdirectories containing GNUmakefile/makefile
#
# SUBDIRS が makelocal.mk / makepart.mk で明示指定済みなら宣言順を尊重する
# (順序依存があるため、並列ビルド下でも宣言順に直列化する: 後段の連鎖を参照)。
# 未指定ならワイルドカードで自動検出する (兄弟は独立とみなし並列を許容)。
# ただし、検出したサブディレクトリに libsrc と src の双方がある場合は、src が
# libsrc の成果物 (ライブラリ) をリンクするため、libsrc の完了後に src を処理する。
# SUBDIRS explicitly set by makelocal.mk/makepart.mk -> honor declared order.
# Otherwise auto-detect via wildcard (siblings assumed independent -> allow parallel),
# except that src waits for libsrc when both are detected (src links libsrc's output).
ifeq ($(origin SUBDIRS),undefined)
    SUBDIRS := $(sort $(dir $(wildcard */GNUmakefile */makefile */Makefile)))
    _MAKEFW_SUBDIRS_ORDERED :=
    _MAKEFW_SUBDIRS_AUTO := 1
else
    _MAKEFW_SUBDIRS_ORDERED := 1
endif

# サブディレクトリの OS フィルタリング
# OS-based subdirectory filtering
#
# 最終ディレクトリ名 (大文字小文字無視) に基づくフィルター ルール:
# Filter rules based on the last directory component (case-insensitive):
#   "linux"   → Linux の場合のみ有効 / active only on Linux
#   "windows" → Windows の場合のみ有効 / active only on Windows
#   "shared"  → Linux, Windows どちらでも有効 / active on both
#   その他    → Linux, Windows どちらでも有効 / active on both (default)

# 小文字変換関数 (pure Make, no shell calls)
# Lowercase conversion function
_lc = $(subst A,a,$(subst B,b,$(subst C,c,$(subst D,d,$(subst E,e,$(subst F,f,$(subst G,g,$(subst H,h,$(subst I,i,$(subst J,j,$(subst K,k,$(subst L,l,$(subst M,m,$(subst N,n,$(subst O,o,$(subst P,p,$(subst Q,q,$(subst R,r,$(subst S,s,$(subst T,t,$(subst U,u,$(subst V,v,$(subst W,w,$(subst X,x,$(subst Y,y,$(subst Z,z,$(1)))))))))))))))))))))))))))

# ディレクトリ パスの最終コンポーネントを小文字で取得
# Get the last component of a directory path in lowercase
# e.g., "foo/Linux/" -> "linux", "Windows/" -> "windows"
_dir_lc_name = $(call _lc,$(notdir $(patsubst %/,%,$(1))))

# OS フィルター: 現在の OS に適合するサブディレクトリのみ残す
# OS filter: keep only subdirectories matching the current OS
#   "linux"   dir on Windows -> excluded
#   "windows" dir on Linux   -> excluded
#   others (including "shared") -> always included
define _os_filter_subdir
$(strip \
    $(if $(filter linux,$(call _dir_lc_name,$(1))),\
        $(if $(PLATFORM_LINUX),$(1),),\
    $(if $(filter windows,$(call _dir_lc_name,$(1))),\
        $(if $(PLATFORM_WINDOWS),$(1),),\
    $(1))))
endef

SUBDIRS := $(foreach d,$(SUBDIRS),$(call _os_filter_subdir,$(d)))

# カレント ディレクトリのパス判定による自動テンプレート選択
# MAKEFW_BUILD が未設定の場合は、直下のビルド対象ソース有無で自動判定する
# (明示設定は自動判定より優先される)

# MAKEFW_BUILD 未設定時の自動判定
# Auto-detect MAKEFW_BUILD when not explicitly set.
# 直下にビルド対象ソース (*.c / *.cc / *.cpp / *.csproj)、Windows リソース
# (*.mc / *.rc)、または TEST_SRCS / ADD_SRCS が存在し、かつパスに /libsrc/
# または /src/ を含む場合のみ 1 とする。
# サブフォルダーのみにソースを持つライブラリ ルートは 0 と誤判定されるため、
# その場合は makelocal.mk で MAKEFW_BUILD := 1 を明示する。
ifeq ($(MAKEFW_BUILD),)
    ifneq (,$(findstring /libsrc/,$(CURDIR))$(findstring /src/,$(CURDIR)))
        ifneq ($(strip $(wildcard *.c) $(wildcard *.cc) $(wildcard *.cpp) $(wildcard *.csproj) $(if $(PLATFORM_WINDOWS),$(wildcard *.mc) $(wildcard *.rc)) $(TEST_SRCS) $(ADD_SRCS)),)
            MAKEFW_BUILD := 1
        else ifneq ($(wildcard $(if $(PLATFORM_WINDOWS),obj/*/*.obj obj/*/*.res obj/*/*.link.mk,obj/*.o obj/*.link.mk)),)
            # 最後のソースを削除した場合も、C/C++ テンプレートで古い成果物を処理する。
            # Windows は CRT 切り替え前の残存物も確認する。
            MAKEFW_BUILD := 1
        else
            MAKEFW_BUILD := 0
        endif
    else
        MAKEFW_BUILD := 0
    endif
endif

# app 直下 make が MAKEFW_SKIP_TEST_SRC=1 を渡した test/ でのみ src を外す。
# Drop src only at test/ when the app-root make passed MAKEFW_SKIP_TEST_SRC=1.
# Direct make under test/ or test/src is not skipped (escape hatch).
_MAKEFW_SKIP_TEST_SRC_NOTICE :=
ifeq ($(MAKEFW_SKIP_TEST_SRC),1)
ifeq ($(_MYAPP_IS_VALID),1)
ifeq ($(filter clean,$(MAKECMDGOALS)),)
    ifeq ($(CURDIR),$(MYAPP_DIR)/test)
        ifneq ($(filter src src/,$(SUBDIRS)),)
            SUBDIRS := $(filter-out src src/,$(SUBDIRS))
            _MAKEFW_SKIP_TEST_SRC_NOTICE := 1
        endif
    endif
endif
endif
endif

ifeq ($(MAKEFW_BUILD),1)

# パスに /libsrc/ を含む場合はライブラリ用テンプレート
ifneq (,$(findstring /libsrc/,$(CURDIR)))
    ifneq ($(wildcard *.csproj),)
        include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/makelibsrc_dotnet.mk)
    else
        include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/makelibsrc_c_cpp.mk)
    endif
# パスに /src/ を含む場合は実行ファイル用テンプレート
else ifneq (,$(findstring /src/,$(CURDIR)))
    ifneq ($(wildcard *.csproj),)
        include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/makesrc_dotnet.mk)
    else
        include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/makesrc_c_cpp.mk)
    endif
else
    $(error Cannot auto-select makefile template. MAKEFW_BUILD=1 requires /libsrc/ or /src/ in path: $(CURDIR))
endif

endif  # MAKEFW_BUILD

# テストの実行の入力の一覧 (データ、公開ヘッダー、製品のプログラムと共有ライブラリ、testfw の共有ライブラリ) を、
# make test 1 回につき 1 回だけ作る。
# 作るのは、環境変数 MAKEFW_TEST_INPUTS_FILE を受け取っていない _test_run (この階層から下で最初の _test_run) である。
# 一覧は resolve_app_deps.sh --test-inputs で一時ファイルに作り、そのパスを MAKEFW_TEST_INPUTS_FILE で下へ渡す。
# 下のディレクトリの _test_run は作り直さず、テストのディレクトリの exec_test_c_cpp.sh が比較に使う。
# テストを始める前に 1 回だけ調べるため、並行して動くテストが作る一時的なファイルの影響を受けない。
# 作れなかった場合は、警告を表示し、ファイルの代わりに unavailable を渡す。下のディレクトリは
# 作り直さずに「調べられなかった」と扱い、省略せずに実行する。
# 一時ファイルは、作ったシェルが終わるときに消す。失敗と中断 (INT、TERM、HUP) の場合も消すため、
# EXIT の trap で消し、シグナルは終了コードを付けて exit に置き換える。
# 一覧を作れるのは app/<name> と framework/testfw の中だけである。それ以外のディレクトリでは何もしない
# (失敗や警告を出さず、プロセスも起動しない)。
# List the test run inputs once per make test and pass them down via MAKEFW_TEST_INPUTS_FILE.
_MAKEFW_CURDIR_FROM_WS := $(patsubst $(call _makefw_encode_path,$(WORKSPACE_DIR))/%,%,$(call _makefw_encode_path,$(CURDIR)))
ifneq ($(_MYAPP_IS_VALID)$(filter framework/testfw framework/testfw/%,$(_MAKEFW_CURDIR_FROM_WS)),)
define _MAKEFW_PREPARE_TEST_INPUTS
	if [ -z "$${MAKEFW_TEST_INPUTS_FILE:-}" ]; then \
		MAKEFW_TEST_INPUTS_FILE=unavailable; \
		if makefw_test_inputs=$$(mktemp); then \
			trap 'rm -f "$$makefw_test_inputs"' EXIT; \
			trap 'exit 130' INT; \
			trap 'exit 143' TERM; \
			trap 'exit 129' HUP; \
			if bash "$(MAKEFW_HOME)/bin_internal/resolve_app_deps.sh" --test-inputs "$(CURDIR)" > "$$makefw_test_inputs"; then \
				MAKEFW_TEST_INPUTS_FILE=$$makefw_test_inputs; \
			fi; \
		fi; \
		if [ "$$MAKEFW_TEST_INPUTS_FILE" = "unavailable" ]; then \
			echo "Warning: failed to list the files used by tests. Running test without skip."; \
		fi; \
		export MAKEFW_TEST_INPUTS_FILE; \
	fi;
endef
else
_MAKEFW_PREPARE_TEST_INPUTS :=
endif

# サブディレクトリの再帰的 make 処理
# Recursive make for subdirectories
ifneq ($(SUBDIRS),)
    # 中間階層では引数なし `make` を default に向ける
    # Leaf build directories set their own default goal in make*_{c_cpp,dotnet}.mk
    ifneq ($(MAKEFW_BUILD),1)
        .DEFAULT_GOAL := default
    endif

    # サブディレクトリ自体をターゲット化し、指定されたターゲットを伝播
    # Make subdirectories as targets and propagate the specified goal
    .PHONY: $(SUBDIRS)
    $(SUBDIRS):
    #@echo "Making $(MAKECMDGOALS) in $@"
	@if [ ! -f "$@/makefile" ] && [ ! -f "$@/GNUmakefile" ] && [ ! -f "$@/Makefile" ]; then \
		echo "Skipping $@ (no makefile found)"; \
	else \
		$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
		if [ -n "$(MAKECMDGOALS)" ]; then \
			$(MAKE) $$parallel_make_args -C $@ $(MAKECMDGOALS); \
		else \
			$(MAKE) $$parallel_make_args -C $@; \
		fi; \
	fi

    # 明示指定された SUBDIRS は宣言順を並列ビルド (-j) 下でも維持する。
    # 各サブディレクトリを直前のサブディレクトリへ order-only 依存させ、
    # makelocal.mk / makepart.mk が決めた順序を直列化する。
    # 各ターゲットは依然 $(MAKE) -C $@ を -j 付きで実行するため、
    # サブディレクトリ内部のコンパイル並列は保たれる。
    # Honor declared SUBDIRS order even under parallel make (-j): serialize
    # siblings via order-only prerequisites so a dependent dir builds after its
    # dependency. Auto-detected (independent) siblings stay parallel.
    ifneq ($(_MAKEFW_SUBDIRS_ORDERED),)
        _MAKEFW_PREV_SUBDIR :=
        $(foreach d,$(SUBDIRS),\
            $(if $(_MAKEFW_PREV_SUBDIR),$(eval $(d): | $(_MAKEFW_PREV_SUBDIR)))\
            $(eval _MAKEFW_PREV_SUBDIR := $(d)))
    endif

    # SUBDIRS を自動検出し、libsrc と src の双方がある場合は、src を libsrc の完了後に
    # 処理する (order-only 依存)。ほかの兄弟は並列のままとする。
    # When SUBDIRS is auto-detected and both libsrc and src exist, process src after
    # libsrc completes (order-only). Other siblings stay parallel.
    ifneq ($(_MAKEFW_SUBDIRS_AUTO),)
        ifneq ($(filter libsrc/,$(SUBDIRS)),)
            ifneq ($(filter src/,$(SUBDIRS)),)
src/: | libsrc/
            endif
        endif
    endif

    # 主要なターゲットにサブディレクトリ依存を追加 (サブディレクトリを先に処理)
    # Add subdirectory dependencies to main targets (process subdirectories first)
    # test は 2 フェーズ エントリ (後述) が _test_build / _test_run を介して
    # 再帰する。_test_build は通常の SUBDIRS 依存で伝播し、_test_run は下の
    # direct test first ランナーで直下の末端テストを先に並列実行する。
    # Add subdirectory dependencies to main targets (process subdirectories first).
    # 'test' itself is a 2-phase entry (below); the phase targets recurse instead.
    default build clean run restore rebuild _gen _test_build: $(SUBDIRS)

    ifneq ($(MAKEFW_BUILD),1)
_test_run:
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	test_run_jobs="$(MAKEFW_TEST_RUN_JOBS)"; \
	if [ -z "$$test_run_jobs" ]; then test_run_jobs="$$jobs"; fi; \
	if [ -z "$$test_run_jobs" ]; then test_run_jobs=1; fi; \
	case "$$test_run_jobs" in *[!0-9]*|0) echo "ERROR: MAKEFW_TEST_RUN_JOBS must be a positive integer: $$test_run_jobs" >&2; exit 2 ;; esac; \
	$(_MAKEFW_PREPARE_TEST_INPUTS) \
	MAKEFW_SUBDIR_MAKE="$(MAKE)" "$(SHELL)" "$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" "$$test_run_jobs" _test_run $(SUBDIRS)
    endif
endif

# test エントリ: 配下を 2 フェーズで巡回する。
#   Phase 1 (_test_build): テスト バイナリのコンパイル/リンクのみ。ビルド並列。
#   Phase 2 (_test_run):   ビルド済みバイナリのテスト実行のみ。-j1 直列で出力順序維持。
# どの階層 (ルート / app モジュール / test 配下サブディレクトリ) で `make test` を
# 起動しても、その起動点がエントリとなり 2 フェーズが成立する。
# _test_build / _test_run 自体は単相で再帰するため、入れ子でも二重巡回は起きない。
#
# test entry: traverse the subtree in two phases (build in parallel, then run -j1).
# Any directory can be the entry point; the phase targets recurse single-phase.
.PHONY: test quicktest _test_build _test_run
test quicktest:
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	echo "$(MAKE) $$parallel_make_args _test_build"; \
	$(MAKE) $$parallel_make_args _test_build
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	if [ "$@" = "quicktest" ]; then export TESTFW_QUICKTEST=1; fi; \
	test_run_jobs="$(MAKEFW_TEST_RUN_JOBS)"; \
	if [ -z "$$test_run_jobs" ]; then test_run_jobs="$$jobs"; fi; \
	test_run_args="MAKEFW_CPU_BUDGET=$$cpu MAKEFW_CL_MP_JOBS=$$cl_jobs MAKEFW_MSBUILD_JOBS=$$msbuild_jobs"; \
	if [ -n "$$test_run_jobs" ]; then test_run_args="MAKEFW_TEST_RUN_JOBS=$$test_run_jobs $$test_run_args"; fi; \
	echo "$(MAKE) -j1 _test_run"; \
	$(MAKE) -j1 $$test_run_args _test_run

# 各フェーズの基底ターゲット。
# 中間集約ノードは上記の SUBDIRS 依存を、末端 (make*src*_*.mk) は実ビルド/実行を追加する。
# どちらも持たないディレクトリでも `make test` がエラーにならないよう空定義を置く。
# Phase base targets: intermediate nodes add SUBDIRS deps; leaf templates add the
# real build/run. Empty here so `make test` never errors in a bare directory.
_test_build:
_test_run:

# _gen: 生成ソースだけを作る。通常のソースはコンパイルしない。
# app 直下の `make gen` (__each_app_template.mk) が prod に対して起動する。
# 末端のディレクトリでは、ターゲット名 gen が生成物の置き場所 $(GENDIR) の作成規則と
# 重なるため、prod 配下のゴール名は _gen とする。
# 中間集約ノードは上記の SUBDIRS 依存で下位へ伝える。末端では、生成の規則を持つ断片
# (_flex_bison_compile.mk / _resource_compile.mk) が生成物を前提として追加する。
# 生成物を持たないディレクトリでも `make _gen` がエラーにならないよう空定義を置く。
# makepart.mk がパース時に実行する生成は、このゴールで makefile をパースした時点で完了する。
# _gen: generate sources only (no compilation). Fragments add their outputs as prerequisites.
.PHONY: _gen
_gen:

# ビルド対象もサブディレクトリも持たない階層 (例: 現在の OS に該当するソースがなく、
# Windows でのみ *.mc / *.rc をビルドするディレクトリの Linux 側) では、
# 主要ターゲットを何もしない空定義とし、上位からの再帰や直接の make を成功させる。
# Directories with neither build sources nor subdirectories (e.g. a Windows-only
# *.mc / *.rc directory on Linux): define the main targets as no-ops.
ifneq ($(MAKEFW_BUILD),1)
    ifeq ($(SUBDIRS),)
        .DEFAULT_GOAL := default
.PHONY: default build clean run restore rebuild
default build clean run restore rebuild:
    endif
endif

.PHONY: _makefw_is_test_leaf
_makefw_is_test_leaf:
	@if [ "$(MAKEFW_TEST_LEAF)" = "1" ]; then echo 1; else echo 0; fi

# app 直下 make から test/ へ降りたときだけ INFO を 1 回出す。
ifeq ($(_MAKEFW_SKIP_TEST_SRC_NOTICE),1)
.PHONY: _makefw_skip_test_src
_makefw_skip_test_src:
	@echo "INFO: Skipping test/src (assured.stamp matches the commit and the tree is clean)"
.PHONY: default build _test_build _test_run
default: _makefw_skip_test_src
build: _makefw_skip_test_src
_test_build: _makefw_skip_test_src
_test_run: _makefw_skip_test_src
    ifeq ($(MAKEFW_BUILD),0)
        ifeq ($(SUBDIRS),)
            .DEFAULT_GOAL := default
        endif
    endif
endif
