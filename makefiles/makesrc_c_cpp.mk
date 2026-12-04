# 成果物のディレクトリ名
# 未指定の場合、カレント ディレクトリ/bin に成果物を生成する
# _msvc_compile.mk と _flex_bison_compile.mk の order-only 依存関係 (| $(OUTPUT_DIR)) は
# 読み込み時に展開されるため、これらの include より前に確定させる
OUTPUT_DIR ?= bin

# テストの実行ファイルのビルド時の入力の署名 (obj/build_input.signature)
# テストのディレクトリ (CURDIR に /test/ を含む。MAKEFW_TEST_LEAF と同じ判定) の
# 実行ファイルのリンクだけで記録する。prod/ のビルドでは記録しない。
# 署名は testfw の compute_test_signature.sh が求め、exec_test_c_cpp.sh の test.stamp と共有する。
# 署名は、コンパイルの前 (TEST_SRCS / ADD_SRCS の配置の後) に _makefw_build_input_pre が計算し、
# リンクの成功後に記録する。リンクに失敗した場合は記録を削除する。make -n では作成も削除もしない。
# Record the build-time input signature only for test executables (not for prod/).
MAKEFW_BUILD_INPUT_PRE :=
ifneq ($(strip $(TESTFW_HOME)),)
    ifneq (,$(findstring /test/,$(CURDIR)))
        ifndef NO_LINK
            MAKEFW_BUILD_INPUT_PRE := _makefw_build_input_pre
            MAKEFW_BUILD_INPUT_SH := $(TESTFW_HOME)/bin_internal/compute_test_signature.sh
        endif
    endif
endif

include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_collect_srcs.mk)
include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_flags.mk)
include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_should_skip.mk)
include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_hooks.mk)
include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_msvc_compile.mk)
include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_resource_compile.mk)
include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_flex_bison_compile.mk)

# テスト ライブラリの設定
# Set test libraries
# LINK_TEST が 1 の場合にのみ設定する
ifneq ($(strip $(TESTFW_HOME)),)
    TESTFW_INCLUDE_OVERRIDE := -I$(call _makefw_normalize_path,$(TESTFW_HOME)/include_override,TESTFW_INCLUDE_OVERRIDE,build)
    TESTSH := $(TESTFW_HOME)/bin_internal/exec_test_c_cpp.sh
endif

ifneq (,$(findstring /test/,$(CURDIR)))
    ifndef NO_LINK
        MAKEFW_TEST_LEAF := 1
    endif
endif

# 自 app と依存 app の test/include_override のうち、存在するものをテスト対象用の優先 include override パスとして使用する。
# 依存 app が提供する override ヘッダーで、静的ライブラリなどリンク時に差し替えられない関数もテスト対象から置き換える。
# 順序は prepare.mk が求めた依存閉包の順 (自 app が先頭) とする。
# include_override は INCDIR と同じくビルドのパスとして扱う (Windows で長いパスの上限を避けるため、
# ワークスペースのパスが空白を含まない場合は畳んだ絶対パスで渡す。_path_functions.mk の _makefw_path_build_form)。
MYAPP_INCLUDE_OVERRIDE := $(foreach dir,$(MAKEFW_AUTO_TEST_INCLUDE_OVERRIDE),$(if $(call _makefw_path_exists,$(call _makefw_decode_path,$(dir))),-I$(call _makefw_normalize_path,$(call _makefw_decode_path,$(dir)),MYAPP_INCLUDE_OVERRIDE,build)))

ifeq ($(LINK_TEST), 1)
    ifeq ($(strip $(TESTFW_HOME)),)
        $(error $(TESTFW_HOME_ERROR))
    endif
    ifeq ($(call _makefw_path_exists,$(TESTFW_HOME)),)
        $(error $(TESTFW_HOME_ERROR))
    endif

    ifdef PLATFORM_LINUX
        LIBS += pthread gcov dl
        # ステップ実行/カバレッジに支障となるオプションを除去
        #   -flto: リンク時最適化 (GCC の LTO)
        LDFLAGS := $(filter-out -flto,$(LDFLAGS))
        # TARGET_ARCH を使用してプラットフォーム固有のパスを指定
        # Use TARGET_ARCH for platform-specific path (e.g., linux_el8_x64, linux_el9_x64, linux_el10_x64)
        LIBSDIR += $(call _makefw_normalize_path,$(TESTFW_HOME)/gtest/lib/$(TARGET_ARCH),LIBSDIR,build)
    else ifdef PLATFORM_WINDOWS
        # ステップ実行/カバレッジに支障となるオプションを除去
        #   /LTCG: リンク時コード生成 (プログラム全体最適化)
        LDFLAGS := $(filter-out /LTCG,$(LDFLAGS))
        # MSVC_CRT_SUBDIR は prepare.mk で CONFIG と MSVC_CRT から計算される
        # MSVC_CRT_SUBDIR is calculated in prepare.mk from CONFIG and MSVC_CRT
        # TARGET_ARCH を使用してプラットフォーム固有のパスを指定
        # Use TARGET_ARCH for platform-specific path (e.g., windows_x64/md)
        LIBSDIR += $(call _makefw_normalize_path,$(TESTFW_HOME)/gtest/lib/$(TARGET_ARCH)/$(MSVC_CRT_SUBDIR),LIBSDIR,build)
    endif

    ifneq ($(NO_GTEST_MAIN), 1)
        # gtest_main 有効
        ifeq ($(USE_WRAP_MAIN), 1)
            # gtest_main 有効 && wrap_main 有効
            LIBS += gtest_wrapmain
        else
            # testfw_gtest_main 有効 && wrap_main 無効
            # gtest_main は利用しない。(Windows 環境のコンソール初期化を testfw で行うため)
            LIBS += testfw_gtest_main
        endif
    endif

    LIBS += test_com gtest gmock
endif

# std::filesystem 使用時の -lstdc++fs は、これを必要とする静的ライブラリ (test_com 等) を
# LIBS へ追加し終えた後に追加する。GNU ld はライブラリ探索が左から右への 1 パスであるため、
# -lstdc++fs が要求元より前にあると未定義参照になる (GCC 8 / Oracle Linux 8 で確認)。
ifeq ($(NEED_STDCXXFS),1)
    LIBS += stdc++fs
endif

# LIBS で要求されたライブラリの実体パスのみを解決する (.a/.so/.lib)
# LINK_TEST ブロック後なので gtest のパスも含まれる。
# Resolve LIBSFILES from only the libraries requested by LIBS (.a/.so/.lib).
# (After LINK_TEST block so gtest path is included.)
ifdef PLATFORM_LINUX
    # .a を優先し、なければ .so にフォールバック (.a → .so はリンカーの探索順と一致)
    # Prefer .a; fall back to .so if not found (mirrors linker search order)
    LIBSFILES := $(foreach lib,$(LIBS),\
        $(or \
            $(firstword $(foreach dir,$(LIBSDIR),$(wildcard $(dir)/lib$(lib).a))),\
            $(firstword $(foreach dir,$(LIBSDIR),$(wildcard $(dir)/lib$(lib).so)))))
else ifdef PLATFORM_WINDOWS
    # まず lib なしで検索、なければ lib 付きで再検索
    # (advapi32 等のフレームワーク ライブラリは lib が付かないための対策)
    # First search without lib prefix, then retry with lib prefix
    # (because framework libraries like advapi32 don't have lib prefix)
    LIBSFILES := $(foreach lib,$(LIBS),\
        $(or \
            $(firstword $(foreach dir,$(LIBSDIR),$(wildcard $(dir)/$(lib).lib))),\
            $(firstword $(foreach dir,$(LIBSDIR),$(wildcard $(dir)/lib$(lib).lib)))))
endif

#$(info NO_GTEST_MAIN: $(NO_GTEST_MAIN))
#$(info USE_WRAP_MAIN: $(USE_WRAP_MAIN))
#$(info LIBS: $(LIBS))

GCOVDIR := gcov
LCOVDIR := lcov
COVERAGEDIR := coverage

# DEFINES を -D として追加する
CFLAGS   += $(addprefix -D,$(DEFINES))
CXXFLAGS += $(addprefix -D,$(DEFINES))

# NOTE: テスト対象の場合は、CFLAGS の後、通常の include の前に include_override を追加する
#       CFLAGS に追加した include パスは、include_override より前に評価されるので
#       個別のテストでの include 注入に対応できる
# NOTE: For test targets, add include_override after CFLAGS but before normal includes, so that test-specific includes can override

# テスト対象
# For test targets
CFLAGS_TEST := $(CFLAGS) $(TESTFW_INCLUDE_OVERRIDE) $(MYAPP_INCLUDE_OVERRIDE) $(addprefix -I, $(INCDIR)) $(MAKEFW_SYSTEM_INCLUDE_FLAGS)
CXXFLAGS_TEST := $(CXXFLAGS) $(TESTFW_INCLUDE_OVERRIDE) $(MYAPP_INCLUDE_OVERRIDE) $(addprefix -I, $(INCDIR)) $(MAKEFW_SYSTEM_INCLUDE_FLAGS)
ifdef PLATFORM_LINUX
    # ステップ実行/カバレッジに支障となるオプションを除去
    #   -O1, -O2, -O3, -Os, -Ofast: 最適化レベル
    #   -finline-functions: インライン展開
    #   -fomit-frame-pointer: フレーム ポインター省略
    CFLAGS_TEST := $(filter-out -O1 -O2 -O3 -Os -Ofast -finline-functions -fomit-frame-pointer,$(CFLAGS_TEST))
    CXXFLAGS_TEST := $(filter-out -O1 -O2 -O3 -Os -Ofast -finline-functions -fomit-frame-pointer,$(CXXFLAGS_TEST))
    # ステップ実行/カバレッジに必要なオプションを追加 (未定義の場合のみ)
    #   -O0: 最適化無効
    #   -g: デバッグ情報生成
    ifeq ($(findstring -O0,$(CFLAGS_TEST)),)
        CFLAGS_TEST += -O0
    endif
    ifeq ($(findstring -g,$(CFLAGS_TEST)),)
        CFLAGS_TEST += -g
    endif
    ifeq ($(findstring -O0,$(CXXFLAGS_TEST)),)
        CXXFLAGS_TEST += -O0
    endif
    ifeq ($(findstring -g,$(CXXFLAGS_TEST)),)
        CXXFLAGS_TEST += -g
    endif
    # カバレッジ計測用オプション
    #   -coverage: gcov/lcov 用のインストルメンテーション
    #   -fprofile-update=atomic: 多スレッド テストでカウンター更新が競合し、
    #     gcov が負の実行回数を出力して gcovr が読み取りに失敗するのを防ぐ
    #     see: https://gcc.gnu.org/bugzilla/show_bug.cgi?id=68080
    CFLAGS_TEST += -coverage -fprofile-update=atomic
    CXXFLAGS_TEST += -coverage -fprofile-update=atomic
else ifdef PLATFORM_WINDOWS
    # ステップ実行/カバレッジに支障となるオプションを除去
    #   /O1, /O2: 最適化 (コード再配置・省略が発生)
    #   /Ob1, /Ob2: インライン展開 (関数呼び出しが消える)
    #   /Oi: 組み込み関数 (標準関数がインライン化)
    #   /Oy: フレーム ポインター省略 (スタック トレース不正確)
    #   /GL: リンク時最適化 (LTCG)
    #   /Gw: グローバル データ最適化
    CFLAGS_TEST := $(filter-out /O1 /O2 /Ob1 /Ob2 /Oi /Oy /GL /Gw,$(CFLAGS_TEST))
    CXXFLAGS_TEST := $(filter-out /O1 /O2 /Ob1 /Ob2 /Oi /Oy /GL /Gw,$(CXXFLAGS_TEST))
    # ステップ実行/カバレッジに必要なオプションを追加 (未定義の場合のみ)
    #   /Od: 最適化無効 (コードが元のまま保持)
    #   /Ob0: インライン展開無効 (全関数呼び出しを保持)
    #   /Zi: デバッグ情報生成 (PDB ファイル)
    #   /EHsc: C++ 例外処理
    ifeq ($(findstring /Od,$(CFLAGS_TEST)),)
        CFLAGS_TEST += /Od
    endif
    ifeq ($(findstring /Ob0,$(CFLAGS_TEST)),)
        CFLAGS_TEST += /Ob0
    endif
    ifeq ($(findstring /Zi,$(CFLAGS_TEST)),)
        CFLAGS_TEST += /Zi
    endif
    ifeq ($(findstring /EHsc,$(CFLAGS_TEST)),)
        CFLAGS_TEST += /EHsc
    endif
    ifeq ($(findstring /Od,$(CXXFLAGS_TEST)),)
        CXXFLAGS_TEST += /Od
    endif
    ifeq ($(findstring /Ob0,$(CXXFLAGS_TEST)),)
        CXXFLAGS_TEST += /Ob0
    endif
    ifeq ($(findstring /Zi,$(CXXFLAGS_TEST)),)
        CXXFLAGS_TEST += /Zi
    endif
    ifeq ($(findstring /EHsc,$(CXXFLAGS_TEST)),)
        CXXFLAGS_TEST += /EHsc
    endif
endif

# テスト対象以外
# For non-test targets
CFLAGS   += $(addprefix -I, $(INCDIR))
CXXFLAGS += $(addprefix -I, $(INCDIR))
CFLAGS   += $(MAKEFW_SYSTEM_INCLUDE_FLAGS)
CXXFLAGS += $(MAKEFW_SYSTEM_INCLUDE_FLAGS)

# リンク ライブラリ ファイル名の解決
ifdef PLATFORM_LINUX
    LIBS := $(addprefix -l, $(LIBS))
else ifdef PLATFORM_WINDOWS
    # まず lib なしでファイルを探索し、無い場合は lib を付けて再探索
    # (advapi32 等のフレームワーク ライブラリは lib が付かないための対策)
    # First search without lib prefix, then retry with lib prefix
    # (because framework libraries like advapi32 don't have lib prefix)
    LIBS := $(foreach lib,$(LIBS),\
        $(if $(firstword $(foreach dir,$(LIBSDIR),$(wildcard $(dir)/$(lib).lib))),\
            $(lib).lib,\
            $(if $(firstword $(foreach dir,$(LIBSDIR),$(wildcard $(dir)/lib$(lib).lib))),\
                lib$(lib).lib,\
                $(lib).lib)))
endif

# リンク ライブラリ フォルダー名の解決
ifdef PLATFORM_LINUX
    # -L は直接リンクする -l<name> の探索にしか使われず、共有ライブラリが
    # DT_NEEDED として要求する間接依存の探索には使われない。間接依存の探索先は
    # -rpath-link / -rpath / LD_LIBRARY_PATH に限られるため、-L と同じ場所を
    # -rpath-link にも与えて、リンクの成否が LD_LIBRARY_PATH に依存しないようにする。
    # -rpath-link はリンク時の探索にのみ使われ、生成物に RUNPATH としては記録されない。
    # see: https://sourceware.org/binutils/docs/ld/Options.html (-rpath-link)
    LDFLAGS := $(LDFLAGS) $(addprefix -L, $(LIBSDIR)) $(foreach dir,$(LIBSDIR),-Wl,-rpath-link,$(dir))
else ifdef PLATFORM_WINDOWS
    LDFLAGS := $(LDFLAGS) $(addprefix /LIBPATH:, $(LIBSDIR))
endif

# OBJS
# 直下の obj ディレクトリのオブジェクト ファイル
# Object files in the current obj directory
OBJS := $(filter-out $(OBJDIR)/%.inject.o, \
	$(sort $(addprefix $(OBJDIR)/, \
	$(notdir $(patsubst %.c, %.o, $(patsubst %.cc, %.o, $(patsubst %.cpp, %.o, $(SRCS_C) $(SRCS_CPP))))))))
# DEPS
DEPS := $(patsubst %.o, %.d, $(OBJS))
ifdef PLATFORM_WINDOWS
    # Windows の場合は .o を .obj に置換
    OBJS := $(patsubst %.o, %.obj, $(OBJS))
endif

# サブディレクトリの obj ディレクトリを再帰的に検索して、対応するソースがある
# オブジェクト ファイルだけを収集する。
# Recursively collect object files from subdirectories' obj directories only when
# the matching source file still exists.
ifdef PLATFORM_LINUX
    # Linux: .o ファイルを検索
    SUBDIR_OBJS := $(shell bash "$(MAKEFW_HOME)/bin_internal/filter_existing_source_objs.sh" linux subdirs)
endif
OBJS += $(SUBDIR_OBJS)

# flex/bison (および GENDIR_EXTRA_C 経由のアプリ独自コード生成) 由来のオブジェクトを、
# ビルド対象として Make の依存グラフへ組み込む (_flex_bison_compile.mk)。
# 実際のリンク コマンドへの合流は同ファイルが MAKEFW_EXTRA_OBJS 経由で別途行う
# (filter_existing_source_objs.sh は SRCS_C 由来のオブジェクトしか検出しないため)。
# GENDIR_OBJS は常に .o 拡張子で計算されるため、Windows では他の OBJS と同様に .obj へ変換する。
OBJS += $(if $(PLATFORM_WINDOWS),$(patsubst %.o,%.obj,$(GENDIR_OBJS)),$(GENDIR_OBJS))

MAKEFW_ARTIFACT_ROOT := $(shell \
	dir="$(CURDIR)"; \
	while [ -n "$$dir" ] && [ "$$dir" != "/" ]; do \
		parent="$${dir%/*}"; \
		if [ "$$parent" = "$$dir" ]; then break; fi; \
		if [ -f "$$parent/makechild.mk" ] && grep -Eq '^[[:space:]]*NO_LINK[[:space:]]*[?:+]?=' "$$parent/makechild.mk"; then \
			printf '%s\n' "$$parent"; \
			exit 0; \
		fi; \
		dir="$$parent"; \
	done; \
	printf '%s\n' "$(CURDIR)" | sed 's@^\(.*\/src\/[^/]*\).*@\1@' \
)
# build のレシピが起動し直した make (_MAKEFW_SUBDIRS_DONE) は、サブディレクトリを処理済みなので
# 再びたどらず、リンクの要否はレシピ内の日時の比較に任せる (_flags.mk の _MAKEFW_LEAF_PARALLEL_RECIPE)。
MAKEFW_ARTIFACT_DEPS := $(if $(MAKEFW_ARTIFACT_ONLY)$(_MAKEFW_SUBDIRS_DONE),_makefw_artifact_recheck,$(SUBDIRS))
MAKEFW_ARTIFACT_OBJS := $(if $(MAKEFW_ARTIFACT_ONLY),,$(OBJS))
# サブディレクトリをたどる make だけ、そのオブジェクトを再帰 make の完了後に確認させる。
ifeq ($(MAKEFW_ARTIFACT_ONLY)$(_MAKEFW_SUBDIRS_DONE),)
    $(call _makefw_order_subdir_objs,$(SUBDIR_OBJS))
endif
MAKEFW_ARTIFACT_MSVC_COMPILE := $(if $(MAKEFW_ARTIFACT_ONLY),,_msvc_compile)
MAKEFW_SHOULD_BUILD_PARENT_ARTIFACT :=
ifeq ($(CURDIR),$(MAKEFW_REQUEST_ROOT))
ifneq ($(CURDIR),$(MAKEFW_ARTIFACT_ROOT))
ifneq ($(origin NO_LINK),command line)
    MAKEFW_SHOULD_BUILD_PARENT_ARTIFACT := 1
endif
endif
endif

.PHONY: _makefw_artifact_recheck _makefw_parent_artifact
_makefw_artifact_recheck: ;

_makefw_parent_artifact:
	$(MAKE) -C "$(MAKEFW_ARTIFACT_ROOT)" MAKEFW_ARTIFACT_ONLY=1 _build_main
# 親の成果物の更新は、このディレクトリのコンパイルの完了後に行う。_build_main は両者を順序なしで
# 前提に並べるため、並列 make では親が更新前のオブジェクトを見てリンクを省略してしまう。
_makefw_parent_artifact: | $(if $(PLATFORM_WINDOWS),_msvc_compile,$(OBJS))

# ディレクトリ名を実行体名にする (Make 関数の notdir でプロセス生成を削減)
# Use directory name as executable name if TARGET is not specified (use Make's notdir to avoid process)
ifeq ($(TARGET),)
    TARGET := $(call _makefw_path_notdir,$(CURDIR))
endif
ifdef PLATFORM_WINDOWS
    TARGET := $(TARGET).exe
endif

# 既定ターゲットの設定
# Default target setting
ifeq ($(call should_skip,$(SKIP_BUILD)),true)
    .DEFAULT_GOAL := skip_build
else
    ifndef NO_LINK
        .DEFAULT_GOAL := default
    else
        .DEFAULT_GOAL := default
    endif
endif

.PHONY: skip_build
skip_build:
	@echo "Build skipped (SKIP_BUILD=$(SKIP_BUILD))"

# default および build ターゲットの定義
# makemain.mk で default: $(SUBDIRS) および build: $(SUBDIRS) が定義されるため、
# ここでは実際のビルド ターゲットへの依存関係のみを追加
# Define default and build targets
.PHONY: default
default: build

.PHONY: build _build_impl _build_main
ifeq ($(call should_skip,$(SKIP_BUILD)),true)
build: skip_build
else ifeq ($(MAKEFW_IS_LEAF),1)
build:
	+$(call _MAKEFW_LEAF_PARALLEL_RECIPE,build,_build_impl)
else
build: _build_impl
endif

_build_impl: _pre_build_hook _build_main _post_build_hook

# 実際のビルド処理
# Actual build process
# Windows では _msvc_compile が完了してから _build_main を実行
ifeq ($(call should_skip,$(SKIP_BUILD)),true)
_build_main: _msvc_compile ;
else
    ifndef NO_LINK
_build_main: $(MAKEFW_ARTIFACT_MSVC_COMPILE) $(OUTPUT_DIR)/$(TARGET)
    else
_build_main: $(if $(PLATFORM_WINDOWS),_msvc_compile,$(OBJS)) $(LIBSFILES) $(if $(MAKEFW_SHOULD_BUILD_PARENT_ARTIFACT),_makefw_parent_artifact)
    endif
endif

# .gitignore は CP_SRCS / LINK_SRCS の取り込みより前に原子的に再生成する。
# 既存 .gitignore を読まず、ターゲット一覧から直接生成して mv で置換することで、
# 並列ビルドや中断時の競合・破損を防ぎ、かつファイル配置前に ignore を反映できる。
# Atomically regenerate .gitignore before placing CP/LINK targets:
# write to a temp file and rename, so concurrent writers and partial writes are avoided
# and the ignore is in place before any imported file appears in the directory.
ifneq ($(strip $(notdir $(CP_SRCS) $(LINK_SRCS))),)
ifeq ($(call should_skip,$(SKIP_BUILD)),true)
else
build: $(OBJDIR)/.gitignore_stamp
endif
# スタンプは makepart.mk / makefile 群が更新されたときに再評価する。
# CP_SRCS / LINK_SRCS のリストは makefile 側で静的に決まるため、
# MAKEFILE_LIST を依存に置けばリスト変化を捕捉できる。
# 一覧はレシピに展開せず、target-specific の export で環境変数として渡す。
# Windows では MSYS の sh.exe が約 8,186 文字を超える -c の文字列を切り詰め (MSYS 3.6.10 で実測)、
# .gitignore を作らずにスタンプだけが更新されるため。
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
$(OBJDIR)/.gitignore_stamp: export MAKEFW_IN_GITIGNORE = $(addprefix /,$(sort $(notdir $(CP_SRCS) $(LINK_SRCS))))
$(OBJDIR)/.gitignore_stamp: $(foreach path,$(call _makefw_pack_path_roots,$(MAKEFILE_LIST)),$(call _makefw_escape_path,$(call _makefw_decode_path,$(path)))) | $(OBJDIR)
	@tmp=$$(mktemp .gitignore.tmp.XXXXXX); \
	printf '%s\n' $$MAKEFW_IN_GITIGNORE > "$$tmp" \
		&& mv "$$tmp" .gitignore \
		|| { rc=$$?; rm -f "$$tmp"; exit $$rc; }
	@touch $@
# CP / LINK 対象ファイルの配置は .gitignore_stamp の完了後に行う (order-only)。
# Place imported files only after .gitignore_stamp is up to date (order-only prerequisite).
$(notdir $(CP_SRCS) $(LINK_SRCS)): | $(OBJDIR)/.gitignore_stamp
endif

# テストの入力の一覧 (TEST_SRCS、ADD_SRCS、リンクするライブラリ) を、環境変数でレシピへ渡す。
# 一覧をレシピの文字列に展開すると、ADD_SRCS が多いテストでコマンド行が長くなる。
# Windows のネイティブの make は、レシピを MSYS の sh.exe へ -c の引数として渡す。
# MSYS (Cygwin 由来) のランタイムは、ネイティブのプロセスから受け取った引数を約 8,186 文字で切り詰め
# (MSYS 3.6.10 で実測)、引用符の対応が崩れて sh が構文エラーで終わる。
# 環境変数で渡し、レシピの長さを入力の数に依存させない。
# 名前を TEST_SRCS などと分けるのは、レシピの中の再帰 make が環境変数を make の変数として取り込み、
# makepart.mk の += が環境変数の値へ追記するのを避けるためである。
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
# Pass the test input lists to recipes via the environment so that the recipe length does not
# depend on the number of inputs (MSYS truncates long -c arguments from native processes).
_MAKEFW_INPUT_LIST_TARGETS := _test_main _makefw_build_input_pre
$(_MAKEFW_INPUT_LIST_TARGETS): export MAKEFW_IN_TEST_SRCS = $(TEST_SRCS)
$(_MAKEFW_INPUT_LIST_TARGETS): export MAKEFW_IN_ADD_SRCS = $(ADD_SRCS)
$(_MAKEFW_INPUT_LIST_TARGETS): export MAKEFW_IN_TEST_LIBS = $(LIBSFILES)

# ビルド時の入力の署名 (テストのディレクトリの実行ファイルのリンクだけ)
# Build-time input signature (test executable links only)
ifneq ($(MAKEFW_BUILD_INPUT_PRE),)
MAKEFW_BUILD_INPUT_FILE := $(OBJDIR)/build_input.signature
MAKEFW_BUILD_INPUT_PENDING := $(OBJDIR)/build_input.signature.pending
# compute_test_signature.sh へ、exec_test_c_cpp.sh と同じ環境変数を渡す。
# 値はレシピに展開せず、_MAKEFW_INPUT_LIST_TARGETS の環境変数 (MAKEFW_IN_*) から受け取る。
_MAKEFW_BUILD_INPUT_ENV = TEST_SRCS="$$MAKEFW_IN_TEST_SRCS" ADD_SRCS="$$MAKEFW_IN_ADD_SRCS" MAKEFW_TEST_LIBS="$$MAKEFW_IN_TEST_LIBS"

# コンパイルの前に入力の署名を計算する。TEST_SRCS / ADD_SRCS の配置の後に実行する。
# 計算に失敗した場合は、署名を残さない (リンクの後に記録を削除し、make test が毎回作り直す)。
# make -n ではレシピを実行しないため、何も作成しない。
.PHONY: _makefw_build_input_pre
_makefw_build_input_pre: $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) | $(OBJDIR)
	@rm -f "$(MAKEFW_BUILD_INPUT_PENDING)"; \
	if $(_MAKEFW_BUILD_INPUT_ENV) "$(SHELL)" "$(MAKEFW_BUILD_INPUT_SH)" > "$(MAKEFW_BUILD_INPUT_PENDING).tmp" 2>/dev/null \
		&& [ -s "$(MAKEFW_BUILD_INPUT_PENDING).tmp" ]; then \
		mv -f "$(MAKEFW_BUILD_INPUT_PENDING).tmp" "$(MAKEFW_BUILD_INPUT_PENDING)"; \
	else \
		rm -f "$(MAKEFW_BUILD_INPUT_PENDING).tmp"; \
	fi

# リンクの成功後に、コンパイルの前に計算した署名を記録する。失敗した場合は記録を削除する。
# 署名が求められなかった場合も、古い記録を残さない。実際にリンクしたときだけ使う。
define _MAKEFW_RECORD_BUILD_INPUT
if [ "$$_rc" = 0 ] && [ -s "$(MAKEFW_BUILD_INPUT_PENDING)" ]; then \
	mv -f "$(MAKEFW_BUILD_INPUT_PENDING)" "$(MAKEFW_BUILD_INPUT_FILE)" || _rc=$$?; \
else \
	rm -f "$(MAKEFW_BUILD_INPUT_FILE)" "$(MAKEFW_BUILD_INPUT_PENDING)"; \
fi
endef

# make test の実行前に、現在の入力の署名とビルド時の記録を比べる。
# 異なる場合、または記録がない場合は、このディレクトリのオブジェクトと実行ファイルを削除して
# 作り直す。署名を求められない場合は、比べずにそのまま実行する (実行側も省略しない)。
# make -n ではレシピを実行しない。ここは再帰 make を含むため、-n のときは空に展開する。
define _MAKEFW_CHECK_BUILD_INPUT
build_input_now=$$(mktemp); \
if $(_MAKEFW_BUILD_INPUT_ENV) "$(SHELL)" "$(MAKEFW_BUILD_INPUT_SH)" > "$$build_input_now" 2>/dev/null && [ -s "$$build_input_now" ]; then \
	if [ ! -f "$(MAKEFW_BUILD_INPUT_FILE)" ] || ! cmp -s "$$build_input_now" "$(MAKEFW_BUILD_INPUT_FILE)"; then \
		echo "INFO: Rebuilding test (the build-time input signature differs from the current inputs or is missing)"; \
		rm -f "$(OUTPUT_DIR)/$(TARGET)" "$(MAKEFW_BUILD_INPUT_FILE)" "$(OBJDIR)"/*.o "$(OBJDIR)"/*.obj; \
		rm -f "$$build_input_now"; \
		echo "$(MAKE) _test_build"; \
		$(MAKE) _test_build || exit $$?; \
	fi; \
fi; \
rm -f "$$build_input_now"; 
endef
else
_MAKEFW_RECORD_BUILD_INPUT = :
_MAKEFW_CHECK_BUILD_INPUT =
endif
ifneq ($(findstring n,$(filter-out --%,$(firstword $(MAKEFLAGS)))),)
_MAKEFW_CHECK_BUILD_INPUT =
endif

ifndef NO_LINK
    # 実行体の生成
    # Build the executable
    ifdef PLATFORM_LINUX
$(OUTPUT_DIR)/$(TARGET): $(MAKEFW_ARTIFACT_DEPS) $(MAKEFW_ARTIFACT_OBJS) $(LINK_INPUTS) $(LIBSFILES) | $(OUTPUT_DIR) $(OBJDIR)
				@$(_MAKEFW_OBJLIST_LINUX); \
				if [ ! -s "$$objs_file" ] && [ -z "$(strip $(filter-out $(_IDENT_MANIFEST_OBJ),$(MAKEFW_EXTRA_OBJS)) $(LINK_INPUTS))" ]; then \
					$(_MAKEFW_REMOVE_EMPTY_ARTIFACT); \
				else \
				if [ "$$rebuild" = 0 ]; then \
					for dep in $(MAKEFW_EXTRA_OBJS) $(LINK_INPUTS) $(LIBSFILES); do \
						if [ "$$dep" -nt "$@" ]; then rebuild=1; break; fi; \
					done; \
				fi; \
				if [ "$$rebuild" = 1 ]; then \
					all_objs=$$(tr '\n' ' ' < "$$objs_file" | xargs); \
					extra_objs="$(strip $(MAKEFW_EXTRA_OBJS))"; \
					if [ -n "$$extra_objs" ]; then all_objs="$$all_objs $$extra_objs"; fi; \
					printf '%s\n' "$(strip $(LD) $(LDFLAGS) -o $(call _relpath,$@) $$all_objs $(LINK_INPUTS) $(LIBS))"; \
					set -o pipefail; LANG=$(FILES_LANG) $(LD) $(LDFLAGS) -o $@ $$all_objs $(LINK_INPUTS) $(LIBS) -fdiagnostics-color=always 2>&1 | $(ICONV) | $(CAPTURE_WARNINGS) $(OUTPUT_DIR)/$(TARGET).warn; \
					_rc=$$?; \
					$(_MAKEFW_SAVE_LINK_OBJECTS); \
					$(_MAKEFW_RECORD_BUILD_INPUT); \
				else \
					_rc=0; \
				fi; fi; \
				if [ ! -s "$(OUTPUT_DIR)/$(TARGET).warn" ]; then rm -f "$(OUTPUT_DIR)/$(TARGET).warn"; fi; \
				exit $$_rc
    else ifdef PLATFORM_WINDOWS
$(OUTPUT_DIR)/$(TARGET): $(MAKEFW_ARTIFACT_DEPS) $(MAKEFW_ARTIFACT_MSVC_COMPILE) $(LINK_INPUTS) $(LIBSFILES) | $(OUTPUT_DIR) $(OBJDIR)
				@$(_MAKEFW_OBJLIST_WINDOWS); \
				if [ ! -s "$$objs_file" ] && [ -z "$(strip $(filter-out $(_IDENT_MANIFEST_OBJ),$(MAKEFW_EXTRA_OBJS)) $(LINK_INPUTS))" ]; then \
					$(_MAKEFW_REMOVE_EMPTY_ARTIFACT); \
				else \
				if [ "$$rebuild" = 0 ]; then \
					for dep in $(MAKEFW_EXTRA_OBJS) $(LINK_INPUTS) $(LIBSFILES); do \
						if [ "$$dep" -nt "$@" ]; then rebuild=1; break; fi; \
					done; \
				fi; \
				if [ "$$rebuild" = 1 ]; then \
					rsp_file="$(OBJDIR)/link_$$.rsp"; \
					cp "$$objs_file" "$$rsp_file"; \
					printf '%s\n' $(MAKEFW_EXTRA_OBJS) >> "$$rsp_file"; \
					printf '%s\n' $(LINK_INPUTS) >> "$$rsp_file"; \
					echo "$(strip $(basename $(notdir $(LD))) $(LDFLAGS) /PDB:$(call _relpath,$(patsubst %.exe,%.pdb,$@)) /ILK:$(OBJDIR)/$(patsubst %.exe,%.ilk,$@) /OUT:$(call _relpath,$@) @$(call _relpath,$(OBJDIR))/link_$$.rsp $(LIBS))" | $(MAKEFW_POWERSHELL_COMMAND) -File "$(MAKEFW_HOME)/bin_internal/msvc_format_cmd.ps1"; \
					set -o pipefail; MSYS_NO_PATHCONV=1 "$(LD)" $(LDFLAGS) /PDB:$(patsubst %.exe,%.pdb,$@) /ILK:$(OBJDIR)/$(patsubst %.exe,%.ilk,$@) /OUT:$@ @$$rsp_file $(LIBS) 2>&1 | $(MAKEFW_POWERSHELL_COMMAND) -File "$(MAKEFW_HOME)/bin_internal/msvc_link_filter.ps1" | $(CAPTURE_WARNINGS) $(OUTPUT_DIR)/$(TARGET).warn; \
					_rc=$$?; \
					$(_MAKEFW_SAVE_LINK_OBJECTS); \
					$(_MAKEFW_RECORD_BUILD_INPUT); \
				else \
					_rc=0; \
				fi; fi; \
				if [ ! -s "$(OUTPUT_DIR)/$(TARGET).warn" ]; then rm -f "$(OUTPUT_DIR)/$(TARGET).warn"; fi; \
				exit $$_rc
    endif
else
# コンパイルのみ
# Compile only
$(OBJS): $(LIBSFILES)
endif

.PHONY: show-exepath
show-exepath:
	@echo $(OUTPUT_DIR)/$(TARGET)

# コンパイル時の依存関係に $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) を定義しているのは
# ヘッダー類などを引き込んでおく必要がある場合に、先に処理を行っておきたいため
# We define $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) as compile-time dependencies to ensure all headers are processed first

# コンパイル ルールのテンプレート定義
# Compile rule template definition
# 引数: $(1)=拡張子 (c/cc/cpp), $(2)=コンパイラ変数名 (CC/CXX), $(3)=フラグ変数名 (CFLAGS/CXXFLAGS), $(4)=同言語のソース (SRCS_C/SRCS_CPP)
# Arguments: $(1)=extension, $(2)=compiler variable, $(3)=flags variable, $(4)=same-language sources
# Windows のコンパイルは _msvc_compile で処理するため、パターン ルールは Linux のみ定義する
# Linux では gcc_pch.py が共通 include の .gch を用意し、コンパイルへ -include を足す
define compile_rule_template
ifdef PLATFORM_LINUX
$$(OBJDIR)/%.o: %.$(1) $$(OBJDIR)/%.d $$(notdir $$(LINK_SRCS)) $$(notdir $$(CP_SRCS)) | $$(OBJDIR) $$(MAKEFW_BUILD_INPUT_PRE)
		@set -o pipefail; \
		if echo $$(TEST_SRCS) | grep -q $$(notdir $$<); then \
			_makefw_pch_for_test=1; \
			_makefw_pch_flags=($$($(3)_TEST) -D_IN_TEST_SRC); \
		else \
			_makefw_pch_for_test=0; \
			_makefw_pch_flags=($$($(3))); \
		fi; \
		_makefw_pch_args="$$(OBJDIR)/$$(notdir $$<).pchargs"; \
		_makefw_pch_deps="$$(OBJDIR)/$$(notdir $$<).pchdeps"; \
		LANG=$$(FILES_LANG) python3 "$$(MAKEFW_HOME)/bin_internal/gcc_pch.py" prepare \
			--compiler "$$($(2))" \
			--objdir "$$(OBJDIR)" \
			--pch-root "$$(MAKEFW_ARTIFACT_ROOT)" \
			--source "$$<" \
			--arg-file "$$$$_makefw_pch_args" \
			--dep-list "$$$$_makefw_pch_deps" \
			--for-test "$$$$_makefw_pch_for_test" \
			--min-sources "$$(MAKEFW_GCC_PCH_MIN_SOURCES)" \
			$$(foreach p,$$($(4)),--peer "$$(p)") \
			$$(foreach n,$$(notdir $$(TEST_SRCS)),--test-name "$$(n)") \
			-- $$$${_makefw_pch_flags[@]} || exit $$$$?; \
		mapfile -t _makefw_pch_extra < "$$$$_makefw_pch_args"; \
		echo $$($(2)) $$(DEPFLAGS) "$$$${_makefw_pch_flags[@]}" "$$$${_makefw_pch_extra[@]}" -c -o $$@ $$<; \
		LANG=$$(FILES_LANG) $$($(2)) $$(DEPFLAGS) "$$$${_makefw_pch_flags[@]}" "$$$${_makefw_pch_extra[@]}" -c -o $$@ $$< -fdiagnostics-color=always 2>&1 | $$(ICONV) | $$(CAPTURE_WARNINGS) $$<.warn; \
		_rc=$$$$?; \
		if [ $$$$_rc -eq 0 ]; then \
			python3 "$$(MAKEFW_HOME)/bin_internal/gcc_pch.py" record \
				--dep "$$(OBJDIR)/$$*.d" \
				--dep-list "$$$$_makefw_pch_deps" \
				--target "$$(OBJDIR)/$$*.o" || exit $$$$?; \
		fi; \
		exit $$$$_rc
endif
endef

# C ソース ファイルのコンパイル
# Compile C source files
$(eval $(call compile_rule_template,c,CC,CFLAGS,SRCS_C))

# C++ ソース ファイルのコンパイル (*.cc)
# Compile C++ source files (*.cc)
$(eval $(call compile_rule_template,cc,CXX,CXXFLAGS,SRCS_CPP))

# C++ ソース ファイルのコンパイル (*.cpp)
# Compile C++ source files (*.cpp)
$(eval $(call compile_rule_template,cpp,CXX,CXXFLAGS,SRCS_CPP))

# TEST_SRCS / ADD_SRCS で引き込むソースの配置の規則 (リンクとコピー)
# Placement rules (link and copy) for the sources imported by TEST_SRCS / ADD_SRCS
include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_place_srcs.mk)

# The empty rule is required to handle the case where the dependency file is deleted.
$(DEPS):

include $(wildcard $(DEPS))

$(OUTPUT_DIR):
	mkdir -p $(call _relpath,$@)

$(OBJDIR):
	mkdir -p $@

$(GENDIR):
	mkdir -p $@

# 削除対象の定義
# Define files/directories to clean
# カレント ディレクトリ配下の絶対パスを相対パスに変換する (make の出力を読みやすくする)
# Convert absolute paths under $(CURDIR) to relative paths (for readable make output)
_relpath = $(call _makefw_decode_path,$(patsubst $(call _makefw_encode_path,$(CURDIR))/%,%,$(call _makefw_pack_path_roots,$(1))))

# clean 時に .gitignore へ反映する対象:
# TEST_SRCS/ADD_SRCS のうち、カレント ディレクトリ外のソース
ifneq (,$(filter clean _clean_main rebuild,$(MAKECMDGOALS)))
MAKEFW_CLEAN_GITIGNORE_SRCS := $(call _makefw_clean_external_sources)
else
MAKEFW_CLEAN_GITIGNORE_SRCS :=
endif

MAKEFW_CLEAN_IMPORTED_SRCS := $(strip $(sort $(notdir $(CP_SRCS) $(LINK_SRCS)) $(MAKEFW_CLEAN_GITIGNORE_SRCS)))

CLEAN_COMMON := $(strip $(call _relpath,$(OUTPUT_DIR)/$(TARGET)) $(call _relpath,$(OUTPUT_DIR)/$(TARGET).warn) $(OBJDIR) $(GENDIR) $(GCOVDIR) $(COVERAGEDIR) $(MAKEFW_CLEAN_IMPORTED_SRCS) results test.stamp)
ifdef PLATFORM_LINUX
    CLEAN_OS := core $(LCOVDIR)
else ifdef PLATFORM_WINDOWS
    CLEAN_OS := $(call _relpath,$(patsubst %.exe,%.pdb,$(OUTPUT_DIR)/$(TARGET)))
endif

.PHONY: clean _clean_main
clean: _pre_clean_hook _clean_main _post_clean_hook

# .gitignore の一覧は .gitignore_stamp と同じ理由で環境変数として渡し、削除の一覧はレシピ行を分ける。
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
_clean_main: export MAKEFW_IN_CLEAN_GITIGNORE = $(addprefix /,$(MAKEFW_CLEAN_GITIGNORE_SRCS))

# 実際のクリーン処理
# Actual clean process
_clean_main:
    # .gitignore の再生成 (コミット差分が出ないように)
    # Regenerate .gitignore (avoid commit diffs)
    # 一意な一時ファイルを使って .gitignore を置換する
    # Replace .gitignore through a unique temporary file
    ifneq ($(strip $(MAKEFW_CLEAN_GITIGNORE_SRCS)),)
		@tmp=$$(mktemp .gitignore.tmp.XXXXXX); \
		printf '%s\n' $$MAKEFW_IN_CLEAN_GITIGNORE > "$$tmp" && mv "$$tmp" .gitignore || { rc=$$?; rm -f "$$tmp"; exit $$rc; }
    endif
	$(call _makefw_clean_paths_chunked,$(strip $(CLEAN_COMMON) $(CLEAN_OS)) *.warn)
    # 空ディレクトリを削除する。obj は全 CRT サブディレクトリを含めて削除する
    # Remove directories. Remove obj entirely including all CRT subdirs
	@rmdir "$(call _relpath,$(OUTPUT_DIR))" 2>/dev/null; rm -rf obj 2>/dev/null; true

# test は makemain.mk の 2 フェーズ エントリが所有する。
# ここでは末端のフェーズ ターゲットだけを定義する。
#   _test_build: テスト バイナリのコンパイル/リンクのみ (実行しない)
#   _test_run:   ビルド済みバイナリのテスト実行のみ (ビルド依存は引かない)
# 'test' is owned by the 2-phase entry in makemain.mk; define only the leaf phases.
.PHONY: _test_build _test_run _test_main

# ビルド フェーズ: テスト バイナリのコンパイル/リンクのみ
# Build phase: compile/link the test binary only
ifeq ($(call should_skip,$(SKIP_BUILD)),true)
_test_build:
				@echo "Build skipped (SKIP_BUILD=$(SKIP_BUILD))"
else
    ifndef NO_LINK
_test_build: $(OUTPUT_DIR)/$(TARGET)
    else
        # コンパイルのみ。Windows のコンパイルは _msvc_compile がまとめて行い、
        # $(OBJS) の個別の規則を持たないため、build の経路と同じく OS で切り替える。
        # Compile only (Windows compiles via _msvc_compile, as in the build path)
_test_build: $(if $(PLATFORM_WINDOWS),_msvc_compile,$(OBJS))
    endif
endif

# 実行フェーズ: ビルド済みバイナリのテスト実行のみ
# Run phase: run the already-built test binary only
ifeq ($(call should_skip,$(SKIP_BUILD)),true)
    # そもそもビルドがスキップされているためテスト対象がない
    # Build was skipped, so there is nothing to test
_test_run:
				@echo "Test skipped because it is not included in the build (SKIP_BUILD=$(SKIP_BUILD))"
_test_main: ;
else ifeq ($(call should_skip,$(SKIP_TEST)),true)
    # テストのスキップ (ビルドは Phase 1 で実施済み)
    # Skip tests (the build is already done in Phase 1)
_test_run:
				@echo "Test skipped (SKIP_TEST=$(SKIP_TEST))"
_test_main: ;
else
_test_run: _pre_test_hook _test_main _post_test_hook
    ifndef NO_LINK
        # テストの実行
        # Run tests
_test_main: $(call _makefw_escape_path,$(TESTSH))
				@if [ -z "$(TESTSH)" ]; then \
					echo "$(TESTFW_HOME_ERROR)"; \
					exit 1; \
				fi; \
				status=0; \
				$(_MAKEFW_CHECK_BUILD_INPUT) \
				export TEST_SRCS="$$MAKEFW_IN_TEST_SRCS" && export ADD_SRCS="$$MAKEFW_IN_ADD_SRCS" && export MAKEFW_TEST_LIBS="$$MAKEFW_IN_TEST_LIBS" && "$(SHELL)" "$(TESTSH)" > >($(ICONV)) 2> >($(ICONV) >&2) || status=$$?; \
				exit $$status
    else
        # コンパイルのみ (実行するテストはない)
        # Compile only (nothing to run)
        # 空レシピにすると _test_run 全体で実行するコマンドが無くなり、
        # make が "Nothing to be done for '_test_run'" を出力するため、何もしないコマンドを残す。
_test_main:
				@:
    endif
endif

ifeq ($(IDENT_ENABLED),1)
include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_ident.mk)
endif

MAKEFW_LINK_KIND := executable
include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_link_objects.mk)
