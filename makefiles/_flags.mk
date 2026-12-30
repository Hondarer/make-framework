# _flags.mk 自身のディレクトリを include 時に確定 (後から MAKEFILE_LIST が変化するため)
_MAKEFW_MAKEFILES_DIR := $(MAKEFW_HOME)/makefiles

# ユーザー設定の既定値
C_STANDARD        ?= 17             # 90, 99, 11, 17, 23
CXX_STANDARD      ?= 17             # 14, 17, 20, 23
C_EXTENSIONS      ?= OFF            # ON or OFF (GNU 拡張)
CXX_EXTENSIONS    ?= OFF            # ON or OFF (GNU 拡張)
STRICT            ?= ON             # 規格準拠を強める補助フラグ
CONFIG            ?= RelWithDebInfo # ビルド構成

# 並列度の既定値と明示指定の判定は _parallel.mk で共有する。
_MAKEFW_MAKEFLAGS_ALL := $(strip $(MAKEFLAGS) $(MFLAGS))
_MAKEFW_MAKEFLAGS_JOBS_SHORT := $(patsubst -j%,%,$(filter -j%,$(_MAKEFW_MAKEFLAGS_ALL)))
_MAKEFW_MAKEFLAGS_JOBS_LONG := $(patsubst --jobs=%,%,$(filter --jobs=%,$(_MAKEFW_MAKEFLAGS_ALL)))
_MAKEFW_MAKEFLAGS_JOBS := $(firstword $(filter-out j,$(_MAKEFW_MAKEFLAGS_JOBS_SHORT)) $(_MAKEFW_MAKEFLAGS_JOBS_LONG))
MAKEFW_CL_MP_JOBS ?= $(or $(_MAKEFW_MAKEFLAGS_JOBS),$(if $(MAKEFW_HAS_USER_JOBS_EFFECTIVE),$(JOBS_EFFECTIVE)),$(if $(MAKEFW_HAS_USER_JOBS),$(JOBS)),$(if $(filter Windows_NT,$(OS)),$(_MAKEFW_SERIAL_CL_JOBS),$(JOBS)))
MAKEFW_MSBUILD_JOBS ?= $(or $(_MAKEFW_MAKEFLAGS_JOBS),$(if $(MAKEFW_HAS_USER_JOBS_EFFECTIVE),$(JOBS_EFFECTIVE)),$(if $(MAKEFW_HAS_USER_JOBS),$(JOBS)),1)
# GCC の自動 PCH は、新規作成の下限を並列数の 2 倍にする。0 は 1 とみなす。
_MAKEFW_GCC_PCH_JOBS := $(if $(filter-out 0,$(MAKEFW_CL_MP_JOBS)),$(MAKEFW_CL_MP_JOBS),1)
MAKEFW_GCC_PCH_MIN_SOURCES ?= $(shell expr 2 \* $(_MAKEFW_GCC_PCH_JOBS) 2>/dev/null || echo 2)
MAKEFW_CL_MPFLAG := /MP$(MAKEFW_CL_MP_JOBS)

# サブディレクトリを持つディレクトリの build は、前提 (makemain.mk の build: $(SUBDIRS)) で
# サブディレクトリを処理し終えてから、並列度を決めて同じディレクトリの make を起動し直す。
# 起動し直す make へ MAKEFW_SUBDIRS_DONE_DIR で自ディレクトリを渡し、その make では
# サブディレクトリを再びたどらない (_MAKEFW_SUBDIRS_DONE)。値をパスにするのは、
# コマンド ラインの変数が下位の make へ引き継がれても、パスが一致する make だけが該当するためである。
define _MAKEFW_RESTART_BUILD_RECIPE
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	$(MAKE) $$parallel_make_args $(if $(strip $(SUBDIRS)),"MAKEFW_SUBDIRS_DONE_DIR=$(CURDIR)") _build_impl
endef

# サブディレクトリのないディレクトリの build は、並列度を受け取っていないときだけ、
# 並列度を決めて同じディレクトリの make を起動し直す。親の make から呼ばれたときと、-j を付けて
# 起動したときは、そのまま進む。app のビルドで、末端のディレクトリごとに make の起動が増えないようにする。
# GNU Make 4.3 以前は、makefile を読む間は、受け取った -j が MFLAGS に見えない。どの版でも見える
# 2 段階目の展開とレシピで判定するため、makelibsrc_c_cpp.mk と makesrc_c_cpp.mk が、
# .SECONDEXPANSION の宣言の後に $(eval $(value ...)) で規則にする。
# see: https://www.gnu.org/software/make/manual/html_node/Secondary-Expansion.html
# see: https://lists.gnu.org/archive/html/info-gnu/2022-10/msg00008.html
_MAKEFW_BUILD_RESTARTS = $(if $(MAKEFW_ALLOW_JOB_FALLBACK),$(if $(filter -j% --jobs% --jobserver-%,$(MFLAGS)),,1))
define _makefw_build_without_subdirs_rule
build: $$(if $$(_MAKEFW_BUILD_RESTARTS),,_build_impl)
	+$(if $(_MAKEFW_BUILD_RESTARTS),$(_MAKEFW_RESTART_BUILD_RECIPE))
endef

_MAKEFW_SUBDIRS_DONE :=
ifneq ($(MAKEFW_SUBDIRS_DONE_DIR),)
ifeq ($(MAKEFW_SUBDIRS_DONE_DIR),$(CURDIR))
    _MAKEFW_SUBDIRS_DONE := 1
endif
endif

# サブディレクトリのオブジェクトを、属するサブディレクトリの再帰 make の完了後に確認させる。
# リンクの規則はサブディレクトリの再帰 make ($(SUBDIRS)) とそのオブジェクトを同じ規則の前提に
# 並べるため、順序がないと並列ビルドで親が完了を待たずにオブジェクトの有無を確認する。
# GCC (as) は既存のオブジェクトを削除してから作り直すので、その瞬間に確認が当たると
# 親には作る規則がなく「make するルールがありません」で止まる。順序だけの前提で待たせる。
# $(1): サブディレクトリのオブジェクトの一覧 (./<subdir>/.../obj/*.o)
# see: https://www.gnu.org/software/make/manual/html_node/Prerequisite-Types.html
_makefw_subdir_objs_of = $(filter ./$(patsubst %/,%,$(1))/% $(patsubst %/,%,$(1))/%,$(2))
_makefw_order_subdir_objs = $(foreach _makefw_d,$(SUBDIRS),\
	$(if $(call _makefw_subdir_objs_of,$(_makefw_d),$(1)),\
		$(eval $(call _makefw_subdir_objs_of,$(_makefw_d),$(1)): | $(_makefw_d))))

# 標準フラグ生成 (C)
ifeq ($(C_EXTENSIONS),ON)
    GNU_C_PREFIX := gnu
else
    GNU_C_PREFIX := c
endif

# MSVC の C は c11/c17/clatest のみ想定。c90/c99 は警告扱い
define _c_std_msvc
$(if $(filter $(1),11 17),/std:c$(1),\
$(if $(filter $(1),23),/std:clatest,\
$(warning MSVC C$(1) は未サポートまたは非推奨。/std:clatest にフォールバックします) /std:clatest))
endef

# GCC の C は -std=cNN か -std=gnuNN
define _c_std_gnu
-std=$(GNU_C_PREFIX)$(1)
endef

ifdef PLATFORM_LINUX
    C_STDFLAG := $(call _c_std_gnu,$(C_STANDARD))
    ifeq ($(STRICT),ON)
        C_STDFLAG += -Wpedantic
    endif
else ifdef PLATFORM_WINDOWS
    C_STDFLAG := $(call _c_std_msvc,$(C_STANDARD)) /Zc:preprocessor
endif

# 標準フラグ生成 (C++)
ifeq ($(CXX_EXTENSIONS),ON)
    GNU_CXX_PREFIX := gnu++
else
    GNU_CXX_PREFIX := c++
endif

# MSVC の C++ は c++14/17/20/23/c++latest
define _cxx_std_msvc
$(if $(filter $(1),14 17 20 23),/std:c++$(1),/std:c++latest)
endef

# GCC の C++ は -std=c++NN か -std=gnu++NN
define _cxx_std_gnu
-std=$(GNU_CXX_PREFIX)$(1)
endef

ifdef PLATFORM_LINUX
    CXX_STDFLAG := $(call _cxx_std_gnu,$(CXX_STANDARD))
    ifeq ($(STRICT),ON)
        CXX_STDFLAG += -Wpedantic
    endif
else ifdef PLATFORM_WINDOWS
    CXX_STDFLAG := $(call _cxx_std_msvc,$(CXX_STANDARD)) /Zc:__cplusplus /Zc:preprocessor
    ifeq ($(STRICT),ON)
        CXX_STDFLAG += /permissive-
    endif
endif

# 推奨の警告オプション
ifdef PLATFORM_LINUX
    CWARNS   ?= -Wall -Wextra
    CXXWARNS ?= -Wall -Wextra
else ifdef PLATFORM_WINDOWS
    CWARNS   ?= /W4
    CXXWARNS ?= /W4
endif

# 上位の CFLAGS/CXXFLAGS に取り込み
CFLAGS   += $(C_STDFLAG) $(CWARNS)
CXXFLAGS += $(CXX_STDFLAG) $(CXXWARNS)

# 文字コード
ifdef PLATFORM_WINDOWS
    ifneq (,$(filter %.utf8 %.UTF-8 %.utf-8 %.UTF8,$(FILES_LANG)))
        # UTF-8
        CFLAGS   += /utf-8
        CXXFLAGS += /utf-8
    endif
endif

# nologo
ifdef PLATFORM_WINDOWS
    CFLAGS   += /nologo
    CXXFLAGS += /nologo
    LDFLAGS  += /NOLOGO
endif

# subsystem
ifdef PLATFORM_WINDOWS
    # /SUBSYSTEM:CONSOLE は、main と wmain のどちらを採用するかにかかわる
    # 指定しないと、LINK : fatal error LNK1561: entry point must be defined となる場合がある
    LDFLAGS  += /SUBSYSTEM:CONSOLE
endif

# WIN32_MANIFEST: マニフェスト埋め込み (Windows EXE のみ)
# 使い方: makepart.mk に WIN32_MANIFEST = standard (または任意の .manifest ファイル パス) を記述
# standard は makefiles/standard.manifest を選び、次の 2 つを宣言する
#   activeCodePage=UTF-8: argv を含むプロセス全体を UTF-8 モードにする (Win10 1903+)
#   longPathAware=true: レジストリの LongPathsEnabled が 1 の環境で、長いパスを扱えるようにする
# 従来の値 utf8 は受け付けず、ビルドを止める
# DLL のリンクには埋め込まない。マニフェストを埋め込んだ DLL を 251 文字以上のパスに置くと、
# 依存する実行ファイルがローダーのアクティベーション コンテキスト作成時に 0xC0000106 で失敗する。
# activeCodePage と longPathAware はプロセス全体の設定であり、EXE のマニフェストだけが効く。
# see: https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation
ifdef PLATFORM_WINDOWS
  ifdef WIN32_MANIFEST
    ifeq ($(WIN32_MANIFEST),utf8)
      $(error WIN32_MANIFEST = utf8 is no longer supported. Use WIN32_MANIFEST = standard. See framework/makefw/docs/windows-utf8-console.md)
    else ifeq ($(WIN32_MANIFEST),standard)
      _WIN32_MANIFEST_FILE := $(_MAKEFW_MAKEFILES_DIR)/standard.manifest
    else
      _WIN32_MANIFEST_FILE := $(WIN32_MANIFEST)
    endif
    # link.exe には Windows パスが必要。MSYS 環境では cygpath -m で変換する
    # -w (バックスラッシュ形式) は sh 経由でコマンドを実行する際にエスケープされてパスが壊れるため
    # -m (フォワード スラッシュ形式: D:/a/...) を使用する
    # abspath の結果が既に D:/... 形式なら cygpath -m は同じ値を返すため、プロセスの起動を省く
    # 判定は _path_functions.mk の _makefw_path_is_absolute と同じく ":/" の有無で行う
    _WIN32_MANIFEST_ABS := $(call _makefw_path_abspath,$(_WIN32_MANIFEST_FILE))
    ifeq ($(findstring :/,$(_WIN32_MANIFEST_ABS)),)
      _WIN32_MANIFEST_WIN := $(shell cygpath -m "$(_WIN32_MANIFEST_ABS)" 2>/dev/null)
    else
      _WIN32_MANIFEST_WIN := $(_WIN32_MANIFEST_ABS)
    endif
    ifeq ($(_WIN32_MANIFEST_WIN),)
      _WIN32_MANIFEST_WIN := $(call _makefw_path_abspath,$(_WIN32_MANIFEST_FILE))
    endif
    # EXE のリンク時にだけ使う。_link_objects.mk の _makefw_link_flags で MAKEFW_LINK_KIND を見て追加する
    _WIN32_MANIFEST_LDFLAGS := /MANIFEST:EMBED /MANIFESTINPUT:"$(_WIN32_MANIFEST_WIN)"
    # EXE の規則の前提条件と、レシピの中の新旧の判定に使うパス (空白を保つ)。
    # makepart.mk の規則がファイルを生成する場合に、その規則のターゲットと一致するよう、書かれた値のまま使う。
    # MSYS 形式 (/d/...) のパスは、ネイティブの make が開けないため、変換した後のパスを使う。
    _WIN32_MANIFEST_INPUT := $(if $(filter /%,$(call _makefw_encode_path,$(_WIN32_MANIFEST_FILE))),$(_WIN32_MANIFEST_WIN),$(_WIN32_MANIFEST_FILE))
  endif
endif

# LINK_VERSION_SCRIPT: Linux の共有ライブラリのリンクに渡すバージョン スクリプト
# LINK_DEF_FILE: Windows の DLL のリンクに渡すモジュール定義ファイル (.def)
# 使い方: makepart.mk に LINK_VERSION_SCRIPT = exports.map のように、ファイル 1 つを、make を実行する
# ディレクトリからの相対パスか絶対パスで記述する。半角空白を含むパスは使えない。
# 共有ライブラリの規則 (LIB_TYPE が shared と both) だけが使い、EXE と静的ライブラリでは無視する。
# LDFLAGS に加えないのは、EXE にも渡るためである。ファイルを規則の前提条件にし、内容の変化でもリンクし直す。
# see: https://sourceware.org/binutils/docs/ld/VERSION.html
# see: https://learn.microsoft.com/en-us/cpp/build/reference/def-specify-module-definition-file
_MAKEFW_SHARED_LINK_FILE := $(strip $(if $(PLATFORM_WINDOWS),$(LINK_DEF_FILE),$(LINK_VERSION_SCRIPT)))
_MAKEFW_VERSION_SCRIPT_OPTION := -Wl,--version-script=
_MAKEFW_SHARED_LINK_FILE_LDFLAGS := $(addprefix $(if $(PLATFORM_WINDOWS),/DEF:,$(_MAKEFW_VERSION_SCRIPT_OPTION)),$(_MAKEFW_SHARED_LINK_FILE))

# runtime
ifdef PLATFORM_LINUX
    # 多数のテスト実行体で複製される DWARF を、デバッグ情報を保ったまま圧縮する。
    # makepart.mk の警告設定を上書きせず、CI など容量制約のある環境から選択する。
    # see: https://gcc.gnu.org/onlinedocs/gcc-8.1.0/gcc/Debugging-Options.html
    ifeq ($(MAKEFW_GCC_DEBUG_COMPRESSION),zlib)
      CFLAGS   += -gz=zlib
      CXXFLAGS += -gz=zlib
      LDFLAGS  += -gz=zlib
    endif

    # 構成別フラグ
    ifeq ($(CONFIG),Debug)
      CPPFLAGS += -D_DEBUG
      CFLAGS   += -O0 -g
      CXXFLAGS += -O0 -g
    else ifeq ($(CONFIG),Release)
      CPPFLAGS += -DNDEBUG
      CFLAGS   += -O2 -g -flto
      CXXFLAGS += -O2 -g -flto
      LDFLAGS  += -flto
      ifeq ($(notdir $(AR)),ar)
        AR := gcc-ar
      endif
    else ifeq ($(CONFIG),RelWithDebInfo)
      CPPFLAGS += -DNDEBUG
      CFLAGS   += -O2 -g -fno-omit-frame-pointer
      CXXFLAGS += -O2 -g -fno-omit-frame-pointer
    else
      $(error CONFIG は Debug, Release, RelWithDebInfo のいずれか)
    endif

    # test/libsrc のモックは、多数の ON_CALL を並べたコンストラクターのように巨大な関数を持つ。
    # GCC は変数追跡の上限を超えた関数を追跡なしでコンパイルし直し、そのたびに備考を出力するため、
    # 最初から追跡しない。モック内部の変数表示を失う代わりに、コンパイル時間と成果物も小さくなる。
    # see: https://gcc.gnu.org/onlinedocs/gcc/Debugging-Options.html#index-fvar-tracking-assignments
    ifneq (,$(findstring /test/libsrc/,$(CURDIR)/))
      CFLAGS   += -fno-var-tracking-assignments
      CXXFLAGS += -fno-var-tracking-assignments
    endif
else ifdef PLATFORM_WINDOWS
    # 共通フラグ
    # /FS は共有 PDB への同時書き込みをコンパイラ側で直列化し、静的ライブラリの並列ビルドで C1041 を防ぐ
    CFLAGS   += /EHsc /FS
    CXXFLAGS += /EHsc /FS

    # ランタイム ライブラリ フラグの設定
    # Set runtime library flags based on MSVC_CRT (defined in prepare.mk)
    ifeq ($(MSVC_CRT),shared)
        # Multi-threaded DLL (/MD, /MDd)
        RT_FLAG_DEBUG   := /MDd
        RT_FLAG_RELEASE := /MD
    else ifeq ($(MSVC_CRT),static)
        # Multi-threaded Static (/MT, /MTd)
        RT_FLAG_DEBUG   := /MTd
        RT_FLAG_RELEASE := /MT
    else
        $(error MSVC_CRT は shared または static のいずれか)
    endif

    # 構成別フラグ
    # LIB_LTCG: lib.exe に渡す /LTCG。CFLAGS の /GL とペアでなければ LNK4075 になるため
    #          Release のみ /LTCG を有効化する (makelibsrc_c_cpp.mk の lib.exe 呼び出しで参照)
    LIB_LTCG :=
    ifeq ($(CONFIG),Debug)
      CPPFLAGS += /D_DEBUG
      CFLAGS   += $(RT_FLAG_DEBUG) /Od /RTC1 /GS /Zi
      CXXFLAGS += $(RT_FLAG_DEBUG) /Od /RTC1 /GS /Zi
      LDFLAGS  += /DEBUG /INCREMENTAL
    else ifeq ($(CONFIG),Release)
      CPPFLAGS += /DNDEBUG
      CFLAGS   += $(RT_FLAG_RELEASE) /O2 /Ob2 /Oy /Zi /GL
      CXXFLAGS += $(RT_FLAG_RELEASE) /O2 /Ob2 /Oy /Zi /GL
      LDFLAGS  += /DEBUG /INCREMENTAL:NO /LTCG
      LIB_LTCG := /LTCG
    else ifeq ($(CONFIG),RelWithDebInfo)
      CPPFLAGS += /DNDEBUG
      CFLAGS   += $(RT_FLAG_RELEASE) /O2 /Ob2 /Zi
      CXXFLAGS += $(RT_FLAG_RELEASE) /O2 /Ob2 /Zi
      # 速度重視なら /DEBUG:FASTLINK、サイズ重視なら /DEBUG
      LDFLAGS  += /DEBUG /INCREMENTAL:NO
    else
      $(error CONFIG は Debug, Release, RelWithDebInfo のいずれか)
    endif

    # test/libsrc のモックは、多数の ON_CALL を並べたコンストラクターのように巨大な関数を持つ。
    # gmock のテンプレート展開でオブジェクトのセクション数が COFF の上限 (65535) を超え、
    # C1128 で停止するため、上限を約 4G に引き上げる。生成されるコードとデバッグ情報は変わらない。
    # see: https://learn.microsoft.com/cpp/build/reference/bigobj-increase-number-of-sections-in-dot-obj-file
    ifneq (,$(findstring /test/libsrc/,$(CURDIR)/))
      CFLAGS   += /bigobj
      CXXFLAGS += /bigobj
    endif
endif

# CPPFLAGS を CFLAGS/CXXFLAGS に適用
CFLAGS   += $(CPPFLAGS)
CXXFLAGS += $(CPPFLAGS)

# ビルド設定は基本的に固定のため、OBJDIR も obj に固定する
#OBJDIR  := obj/$(CONFIG)
ifdef PLATFORM_LINUX
    OBJDIR  := obj
else ifdef PLATFORM_WINDOWS
    # ランタイム ライブラリごとにサブディレクトリを分ける
    # Separate subdirectories for each runtime library to avoid mixing object files
    OBJDIR  := obj/$(MSVC_CRT_SUBDIR)
endif

# コード生成ツール (mc.exe / 将来の flex, bison 等) の中間出力専用ディレクトリ。
# コンパイル前のソース相当物 (.h, .c, .rc など) を置き、コンパイル結果 (.o/.obj/.res) の
# OBJDIR とは区別する。生成物自体は CRT 設定に依存しないため、OBJDIR と異なり
# CRT ごとのサブディレクトリは持たず、単一の gen を共有する。
GENDIR := gen

# 警告キャプチャ スクリプト (コンパイラ/リンカー出力から .warn ファイルを生成)
# Warning capture script (generates .warn files from compiler/linker output)
CAPTURE_WARNINGS := "$(SHELL)" "$(WORKSPACE_DIR)/framework/makefw/bin_internal/capture_warnings.sh"

# std::filesystem サポート (GCC < 9 では -lstdc++fs が必須)
# ここでは要否のフラグ (NEED_STDCXXFS) のみを設定する。
# _flags.mk はテスト用ライブラリ (test_com 等) が LIBS に積まれるより前に
# include されるため、ここで直接 LIBS += stdc++fs すると、
# -lstdc++fs が要求元の静的ライブラリより前に置かれてしまう。
# GNU ld はライブラリ探索が左から右への 1 パスであるため、この順序では
# 未定義参照になる (GCC 8 / Oracle Linux 8 で確認)。
# 実際の LIBS += stdc++fs は、LIBS へのライブラリ追加が出揃った後段
# (makesrc_c_cpp.mk の LIBSFILES 解決直前) で行う。
ifdef PLATFORM_LINUX
    # CC と CXX の版を、1 回のシェルの起動でまとめて調べる。条件の記録 (_compile_conditions.mk) にも使う。
    # -dumpversion だけでは、GCC の構成によって先頭の数字しか返らない。
    # see: https://gcc.gnu.org/onlinedocs/gcc/Developer-Options.html
    _MAKEFW_COMPILER_VERSIONS := $(shell $(CC) -dumpfullversion -dumpversion 2>/dev/null || echo 0; $(CXX) -dumpfullversion -dumpversion 2>/dev/null || echo 0)
    _MAKEFW_COMPILER_VERSION_CC := $(word 1,$(_MAKEFW_COMPILER_VERSIONS))
    _MAKEFW_COMPILER_VERSION_CXX := $(word 2,$(_MAKEFW_COMPILER_VERSIONS))

    ifdef CXX_STDFLAG
        _GCC_MAJOR := $(word 1,$(subst ., ,$(_MAKEFW_COMPILER_VERSION_CXX)))

        # GCC < 9 では C++17/20 の std::filesystem 使用時に -lstdc++fs が必須
        # (GCC 9.0 以降では libstdc++.so に統合されている)
        ifeq ($(shell [ $(_GCC_MAJOR) -lt 9 ] 2>/dev/null && echo 1),1)
            ifneq ($(filter -std=c++17 -std=c++20 -std=gnu++17 -std=gnu++20,$(CXX_STDFLAG)),)
                NEED_STDCXXFS := 1
            endif
        endif
    endif
endif

# wrap-main
ifeq ($(USE_WRAP_MAIN),1)
    # リンク オプションの追加
    ifdef PLATFORM_LINUX
        # -Wl,--wrap=main により、エントリ ポイントを __wrap_main() に、元々のエントリ ポイントを __real_main() に変更
        LDFLAGS += -Wl,--wrap=main
    else ifdef PLATFORM_WINDOWS
        # /Dmain=__real_main により、元々のエントリ ポイントを __real_main() に変更 (エントリ ポイントは main のまま)
        DEFINES += main=__real_main
        # wrapmain.lib により、main() から __wrap_main() をコール
        LIBS += wrapmain
    endif
endif

# 依存関係出力用フラグ
# -MMD は -isystem のヘッダーを書かないため、-MD ですべてのヘッダーを書かせる。
# コンパイルの後に gcc_pch.py の record が、ワークスペースの中のヘッダーだけを残す。
# see: https://gcc.gnu.org/onlinedocs/gcc/Preprocessor-Options.html
ifdef PLATFORM_LINUX
    DEPFLAGS = -MT $@ -MD -MP -MF $(OBJDIR)/$*.d
endif

# デバッグ出力
#$(info ----)
#$(info C_STANDARD: $(C_STANDARD), C_EXTENSIONS: $(C_EXTENSIONS))
#$(info CXX_STANDARD: $(CXX_STANDARD), CXX_EXTENSIONS: $(CXX_EXTENSIONS))
#$(info DEPFLAGS: $(DEPFLAGS))
#$(info CFLAGS: $(CFLAGS))
#$(info CXXFLAGS: $(CXXFLAGS))
#$(info LDFLAGS: $(LDFLAGS))
