# 各 makefile から呼び出され、
# [責務境界]
# - __template.mk は prepare.mk を include するための最小ブートストラップのみを担う
# - 本ファイルは共有初期化と設定読み込みを担う
#
# 1. Python の版を確かめる
# 2. プラットフォームの判定を行う
# 3. testfw の配置パスを解決する
# 4. ソース ファイルのエンコード指定から LANG を得る
# 5. コンパイル コマンド関連を設定する
# 6. 親階層から makefile の存在する階層までに存在する makepart.mk を
#    親階層から makefile の存在する階層に向かって順次 include する
#    各 makepart.mk の直後に、同ディレクトリの makechild.mk が存在すれば include する
#    (カレント ディレクトリの makechild.mk は子階層以降にのみ適用されるため除く)
# 7. カレント ディレクトリの makelocal.mk を include する

WORKSPACE_DIR := $(strip $(WORKSPACE_DIR))
ifeq ($(WORKSPACE_DIR),)
    $(error WORKSPACE_DIR is required before including prepare.mk)
endif
export WORKSPACE_DIR

MAKEFW_HOME := $(strip $(MAKEFW_HOME))
ifeq ($(MAKEFW_HOME),)
    $(error MAKEFW_HOME is required. Export MAKEFW_HOME before running make)
endif
MAKEFW_HOME := $(call _makefw_path_abspath,$(MAKEFW_HOME))
ifneq ($(call _makefw_path_exists,$(MAKEFW_HOME)/makefiles/makemain.mk),)
else
    $(error MAKEFW_HOME is invalid: $(MAKEFW_HOME))
endif
export MAKEFW_HOME

# Python の版の確認。SHELL の既定値を見るため、SHELL への代入より前に置く。
include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_python_check.mk)

SHELL := /bin/bash

# Windows ネイティブ ツールの出力変換に使用する PowerShell 実装。
# pwsh を使用する場合は make MAKEFW_POWERSHELL=pwsh のように指定する。
MAKEFW_POWERSHELL ?= powershell
MAKEFW_POWERSHELL_COMMAND := $(MAKEFW_POWERSHELL) -NoProfile -ExecutionPolicy Bypass
MSVC_OUTPUT_FILTER_SCRIPT := $(MAKEFW_HOME)/bin_internal/msvc_output_filter.ps1

include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_parallel.mk)

# プラットフォーム判定
# すでに定義されているか確認
ifeq ($(origin PLATFORM), undefined)
    # 判定
    ifeq ($(OS),Windows_NT)
        PLATFORM := Windows
    else
        UNAME_S := $(shell uname -s 2>/dev/null)
        ifeq ($(UNAME_S),Linux)
            PLATFORM := Linux
        else
            PLATFORM := Unknown
        endif
    endif
endif

export PLATFORM

override undefine PLATFORM_WINDOWS
override undefine PLATFORM_LINUX
override undefine PLATFORM_UNKNOWN

ifeq ($(PLATFORM),Windows)
    override PLATFORM_WINDOWS := 1
    export PLATFORM_WINDOWS
else ifeq ($(PLATFORM),Linux)
    override PLATFORM_LINUX := 1
    export PLATFORM_LINUX
else
    override PLATFORM_UNKNOWN := 1
    export PLATFORM_UNKNOWN
endif

#$(info PLATFORM: $(PLATFORM))
#$(info PLATFORM_WINDOWS: $(PLATFORM_WINDOWS))
#$(info PLATFORM_LINUX: $(PLATFORM_LINUX))
#$(info PLATFORM_UNKNOWN: $(PLATFORM_UNKNOWN))

ifdef PLATFORM_UNKNOWN
    $(error Unsupported PLATFORM: $(PLATFORM). Supported platforms are Linux and Windows)
endif

# testfw の配置パスを解決
# Resolve testfw location
# 優先順位:
# 1. 明示指定された TESTFW_HOME
# 2. 統合プロジェクト配下の framework/testfw
# 3. 単独 CI / sibling 配置の testfw
ifeq ($(strip $(TESTFW_HOME)),)
    ifneq ($(call _makefw_path_exists,$(WORKSPACE_DIR)/framework/testfw),)
        TESTFW_HOME := $(WORKSPACE_DIR)/framework/testfw
    else ifneq ($(call _makefw_path_exists,$(WORKSPACE_DIR)/testfw),)
        TESTFW_HOME := $(WORKSPACE_DIR)/testfw
    endif
else
    TESTFW_HOME := $(call _makefw_path_abspath,$(TESTFW_HOME))
endif
TESTFW_HOME_ERROR := testfw directory not found. Set TESTFW_HOME or place testfw under $(WORKSPACE_DIR)/framework/testfw or $(WORKSPACE_DIR)/testfw.
export TESTFW_HOME

_makefw_pack_path_roots = $(subst $(WORKSPACE_DIR),$(call _makefw_encode_path,$(WORKSPACE_DIR)),$(subst $(MAKEFW_HOME),$(call _makefw_encode_path,$(MAKEFW_HOME)),$(subst $(TESTFW_HOME),$(call _makefw_encode_path,$(TESTFW_HOME)),$(subst $(CURDIR),$(call _makefw_encode_path,$(CURDIR)),$(1)))))
_makefw_escape_paths = $(foreach path,$(call _makefw_pack_path_roots,$(1)),$(call _makefw_escape_path,$(call _makefw_decode_path,$(path))))

DEFINES :=

# ソース ファイルのエンコード指定から LANG を得る
# FILES_LANG is stable across recursive make invocations in the same workspace
ifeq ($(origin MAKEFW_FILES_LANG), undefined)
    MAKEFW_FILES_LANG := $(shell bash "$(MAKEFW_HOME)/bin_internal/get_files_lang.sh")
endif
export MAKEFW_FILES_LANG
FILES_LANG := $(MAKEFW_FILES_LANG)

#$(info FILES_LANG: $(FILES_LANG));

# FILES_LANG からエンコーディング部分を抽出
FILES_ENCODING := $(lastword $(subst ., ,$(FILES_LANG)))

# FILES_LANG が UTF-8 の場合は変換不要 (cat に置換)
ifneq (,$(filter utf8 UTF-8 utf-8 UTF8,$(FILES_ENCODING)))
    ICONV := cat
else
    # エンコーディング名のマッピング (VS Code files.encoding → iconv)
    ICONV_ENCODING_eucjp    := EUC-JP
    ICONV_ENCODING_eucJP    := EUC-JP
    ICONV_ENCODING_shiftjis := SHIFT_JIS
    ICONV_ENCODING_cp932    := CP932
    ICONV_ENCODING_iso2022jp := ISO-2022-JP

    ICONV_FROM := $(ICONV_ENCODING_$(FILES_ENCODING))
    ifeq ($(ICONV_FROM),)
        # マッピング未定義の場合はそのまま使用 (iconv が受け付ける可能性)
        ICONV_FROM := $(FILES_ENCODING)
    endif
    ICONV := iconv -c -f $(ICONV_FROM) -t UTF-8
endif

# アーキテクチャー判定
# Determine target architecture
ifeq ($(origin MAKEFW_TARGET_ARCH), undefined)
    # uname -m は Linux/Windows 共通で 1 回だけ呼ぶ
    # Call uname -m only once (shared between Linux and Windows)
    UNAME_ARCH := $(shell uname -m)
    # x86_64 を x64 に変換
    # Convert x86_64 to x64
    ifeq ($(UNAME_ARCH),x86_64)
        ARCH := x64
    else
        ARCH := $(UNAME_ARCH)
    endif

    ifdef PLATFORM_LINUX
        # RHEL 系 (Oracle Linux, RHEL, CentOS, Rocky Linux など) の場合
        # For RHEL-based distributions (Oracle Linux, RHEL, CentOS, Rocky Linux, etc.)
        # /etc/redhat-release の有無判定と sed を 1 つの shell 呼び出しに統合
        # Combine redhat-release check and sed into single shell invocation
        RHEL_VERSION := $(shell sed -n 's/.*release \([0-9]\+\).*/\1/p' /etc/redhat-release 2>/dev/null)
        ifneq ($(RHEL_VERSION),)
            OS_ID := el$(RHEL_VERSION)
        else
            # その他の Linux ディストリビューション
            # Other Linux distributions
            OS_ID := $(shell . /etc/os-release 2>/dev/null && echo $$ID || echo linux)
        endif
        MAKEFW_TARGET_ARCH := linux_$(OS_ID)_$(ARCH)
    else ifdef PLATFORM_WINDOWS
        MAKEFW_TARGET_ARCH := windows_$(ARCH)
    endif
endif
export MAKEFW_TARGET_ARCH
TARGET_ARCH := $(MAKEFW_TARGET_ARCH)

# 既定値設定 START ##############################################################

# コンフィグ設定 (RelWithDebInfo, Debug, Release)
# "make CONFIG=Debug" のように引数で指定するか、この先の makefile で置換する
CONFIG ?= RelWithDebInfo

# origin 関数は変数がどこから来たかを返します。
# - default: Make の組み込み既定値
# - environment: 環境変数から
# - file: makefile で定義
# - command line: コマンド ライン引数から
# 次は、make の既定値の場合のみ、値を置き換えます。
# 環境変数やコマンド ライン引数で指定された場合はそちらが優先されます。
ifdef PLATFORM_LINUX
    # Linux (gcc/g++)
    ifeq ($(origin CC),default)
        CC = gcc
    endif
    ifeq ($(origin CXX),default)
        CXX = g++
    endif
    ifeq ($(origin LD),default)
        LD = g++
    endif
    ifeq ($(origin AR),default)
        AR = ar
    endif
else ifdef PLATFORM_WINDOWS
    # Windows (MSVC)

    # Windows 環境のインターロック チェック
    # bash と cl の存在確認を 1 回の where 呼び出しにまとめて取得
    # Check bash and cl existence, consolidating where calls
    # 1. bash の存在確認と MinGW (MSYS) bash の検証
    ifeq ($(origin MAKEFW_BASH_PATH), undefined)
        MAKEFW_BASH_PATH := $(shell where bash 2>/dev/null | head -1)
    endif
    export MAKEFW_BASH_PATH
    BASH_PATH := $(MAKEFW_BASH_PATH)
    ifeq ($(BASH_PATH),)
        $(error bash へのパスが通っていません。MinGW (MSYS) へのパスを設定してください。)
    endif
    ifneq ($(findstring System32,$(BASH_PATH)),)
        $(error System32 の bash.exe が検出されました。MinGW (MSYS) の bash を優先してください。)
    endif
    ifneq ($(findstring WindowsApps,$(BASH_PATH)),)
        $(error WindowsApps の bash.exe が検出されました。MinGW (MSYS) の bash を優先してください。)
    endif

    # 2. cl.exe の存在確認 (結果を CL_PATH として再利用し、where cl の重複呼び出しを排除)
    # Check cl.exe existence (reuse result as CL_PATH to eliminate duplicate where cl calls)
    # Note: This file is evaluated by Bash even on Windows, so use /dev/null instead of nul.
    ifeq ($(origin MAKEFW_CL_PATH), undefined)
        MAKEFW_CL_PATH := $(shell where.exe cl 2>/dev/null | head -1)
    endif
    export MAKEFW_CL_PATH
    CL_PATH := $(MAKEFW_CL_PATH)
    ifeq ($(CL_PATH),)
        $(error cl.exe へのパスが通っていません。Visual Studio Build Tools へのパスを設定してください。)
    endif

    ifeq ($(origin CC),default)
        CC = cl
    endif
    ifeq ($(origin CXX),default)
        CXX = cl
    endif
    ifeq ($(origin LD),default)
        # MinGW の link ではなく MSVC の link を確実に選択させる
        # CL_PATH は上で取得済みのため再利用
        # CL_PATH is already obtained above, reuse it
        # 1. cl を link に置換する
        # 2. 可能なら 8.3 形式に変換
        # 3. 区切りを / に変換 (C:/...)
        # /c/... の形式にはしない。MSYS は、環境変数を子の make へ渡すときに /c/... を C:/... へ変換する。
        # 末端で直接 make したときと、上位のディレクトリから make したときとでパスの表記が変わり、
        # リンクの構成が変わったと判断して、毎回リンクし直すことになる。
        # see: https://www.msys2.org/docs/filesystem-paths/
        # 短縮名が取得できない環境でも、後段でクォートして実行できるパスを保持する
        # 変換結果は再帰 make で不変なので、親が export した値を再利用して cygpath の起動を省く
        ifeq ($(origin MAKEFW_LINK_PATH), undefined)
            MAKEFW_LINK_PATH_WIN := $(subst cl.exe,link.exe,$(CL_PATH))
            MAKEFW_LINK_PATH_SHORT := $(shell cygpath -d "$(MAKEFW_LINK_PATH_WIN)" 2>/dev/null)
            ifeq ($(MAKEFW_LINK_PATH_SHORT),)
                MAKEFW_LINK_PATH_SHORT := $(MAKEFW_LINK_PATH_WIN)
            endif
            MAKEFW_LINK_PATH := $(subst \,/,$(MAKEFW_LINK_PATH_SHORT))
        endif
        export MAKEFW_LINK_PATH
        LD = $(MAKEFW_LINK_PATH)
    endif
    ifeq ($(origin AR),default)
        AR = lib
    endif

    # 3. dotnet.exe の存在確認と実行パス解決
    ifeq ($(origin MAKEFW_DOTNET_PATH), undefined)
        MAKEFW_DOTNET_PATH_WIN := $(shell where.exe dotnet 2>/dev/null | head -1)
        ifneq ($(MAKEFW_DOTNET_PATH_WIN),)
            MAKEFW_DOTNET_PATH_UNIX := $(shell cygpath -u "$(MAKEFW_DOTNET_PATH_WIN)" 2>/dev/null)
            ifeq ($(MAKEFW_DOTNET_PATH_UNIX),)
                MAKEFW_DOTNET_PATH := $(MAKEFW_DOTNET_PATH_WIN)
            else
                MAKEFW_DOTNET_PATH := $(MAKEFW_DOTNET_PATH_UNIX)
            endif
        endif
    endif
    export MAKEFW_DOTNET_PATH
endif

ifeq ($(origin DOTNET), undefined)
    ifneq ($(strip $(MAKEFW_DOTNET_PATH)),)
        DOTNET := $(MAKEFW_DOTNET_PATH)
    else
        DOTNET := dotnet
    endif
endif
export DOTNET

C_STANDARD   := 17
CXX_STANDARD := 17

# 最初にユーザーから要求された make ディレクトリ。
# Recursive make inherits this value so lower directories can distinguish
# a direct make request from a parent-driven traversal.
ifeq ($(origin MAKEFW_REQUEST_ROOT), undefined)
    MAKEFW_REQUEST_ROOT := $(CURDIR)
endif
export MAKEFW_REQUEST_ROOT

#$(info ----)
#$(info CONFIG: $(CONFIG))
#$(info OS: $(OS))
#$(info CC: $(CC))
#$(info CXX: $(CXX))
#$(info LD: $(LD))
#$(info AR: $(AR))
#$(info C_STANDARD: $(C_STANDARD))
#$(info CXX_STANDARD: $(CXX_STANDARD))

# 既定値設定 END ################################################################

# MYAPP_DIR: app/<appname> のルート絶対パス
# APP_DIR: app/ のルート絶対パス
# Define MYAPP_DIR: absolute path to the app/<appname> root directory
# Define APP_DIR: absolute path to the app/ root directory
# makepart.mk / makechild.mk / makelocal.mk から $(MYAPP_DIR) / $(APP_DIR) で app 内を参照可能にする
# Allows makepart.mk / makechild.mk / makelocal.mk to reference apps via $(MYAPP_DIR) / $(APP_DIR)
#
# 有効条件: CURDIR が $(WORKSPACE_DIR)/app/<appname>/... 配下であること
# Valid when: CURDIR is under $(WORKSPACE_DIR)/app/<appname>/...
# 無効条件: ワークスペース ルート、$(WORKSPACE_DIR)/app 直下、app 外ディレクトリ
# Invalid at: workspace root, directly under $(WORKSPACE_DIR)/app, or outside app/
#
# cross-app 参照は $(APP_DIR)/otherapp/... を使用する
# Cross-app references use $(APP_DIR)/otherapp/...
# 内部で realpath -m により正規化され、.. は除去される
# Internally normalized via realpath -m to remove ..
#
# 性能: 親 make が export した値を子 make が環境変数として継承した場合、
#        CURDIR が同一 app 配下であれば再計算をスキップする
# Performance: when inherited from parent via environment, skip re-evaluation
#              if CURDIR is still under the same app directory

# 親 make から継承した MYAPP_DIR が有効か判定
# Check if MYAPP_DIR inherited from parent make is still valid
_MYAPP_IS_VALID :=
_MYAPP_NEEDS_EVAL := 1
ifeq ($(origin MYAPP_DIR),environment)
    ifneq ($(findstring $(MYAPP_DIR)/,$(CURDIR)/),)
        # CURDIR は継承された MYAPP_DIR 配下 — キャッシュ ヒット、再計算不要
        # CURDIR is under inherited MYAPP_DIR — cache hit, skip re-evaluation
        APP_DIR := $(WORKSPACE_DIR)/app
        export APP_DIR
        _MYAPP_NEEDS_EVAL :=
        _MYAPP_IS_VALID := 1
    endif
endif

ifneq ($(_MYAPP_NEEDS_EVAL),)

# CURDIR からワークスペース ルートを除いた相対パスを取得
# Get relative path from CURDIR by removing the workspace root prefix
_MYAPP_REL_FROM_WS := $(call _makefw_decode_path,$(patsubst $(call _makefw_encode_path,$(WORKSPACE_DIR))/%,%,$(call _makefw_encode_path,$(CURDIR))))

# app/ で始まるか判定
# Check if the relative path starts with app/
_MYAPP_STARTS_WITH_APP := $(filter app/%,$(_MYAPP_REL_FROM_WS))

ifneq ($(_MYAPP_STARTS_WITH_APP),)
    # app/ プレフィックスを除去して残りのパスを取得
    # Remove app/ prefix to get the remaining path
    _MYAPP_AFTER_APP := $(patsubst app/%,%,$(_MYAPP_REL_FROM_WS))

    # 最初のパス セグメント (appname) を抽出
    # Extract the first path segment (appname)
    # word 1 of subst /,<space>,path → 最初のセグメント
    _MYAPP_APPNAME := $(firstword $(subst /, ,$(_MYAPP_AFTER_APP)))

    # app 直下 (appname のみ = セグメントが 1 つ) かどうかを判定
    # Check if we're directly under app/ (only one segment = appname itself)
    _MYAPP_SEGMENTS := $(words $(subst /, ,$(_MYAPP_AFTER_APP)))

    ifneq ($(_MYAPP_APPNAME),)
        APP_DIR := $(WORKSPACE_DIR)/app
        export APP_DIR
        MYAPP_DIR := $(WORKSPACE_DIR)/app/$(_MYAPP_APPNAME)
        export MYAPP_DIR
        _MYAPP_IS_VALID := 1
    else
        # app/ 直下 (appname が空)
        # Directly under app/ (appname is empty)
        APP_DIR = $(error APP_DIR is not available at $(CURDIR). It is only valid under app/<appname>/ directories)
        MYAPP_DIR = $(error MYAPP_DIR is not available at $(CURDIR). It is only valid under app/<appname>/ directories)
    endif
else
    # app/ 配下でない (ワークスペース ルート、framework/ 等)
    # Not under app/ (workspace root, framework/, etc.)
    APP_DIR = $(error APP_DIR is not available at $(CURDIR). It is only valid under app/<appname>/ directories)
    MYAPP_DIR = $(error MYAPP_DIR is not available at $(CURDIR). It is only valid under app/<appname>/ directories)
endif

endif # _MYAPP_NEEDS_EVAL

ifeq ($(_MYAPP_IS_VALID),1)
-include $(call _makefw_escape_path,$(MYAPP_DIR)/appdeps.mk)
endif

# makepart.mk / makechild.mk の検索
# dirname コマンドの代わりにシェルのパラメーター展開を使用してプロセス生成を削減
# Use shell parameter expansion instead of dirname command to reduce process creation
_MAKEFW_CONFIG_PARENT_DIR := $(patsubst %/,%,$(call _makefw_path_dir,$(CURDIR)))

ifeq ($(MAKEFW_CONFIG_CACHE_DIR),$(CURDIR))
    # 同じディレクトリを並列化のために再実行した場合は、そのまま再利用する。
    MAKE_INCLUDE_MK := $(MAKEFW_CONFIG_CACHE_FILES)
else ifeq ($(MAKEFW_CONFIG_CACHE_DIR),$(_MAKEFW_CONFIG_PARENT_DIR))
    # 直下の子 make では親までの探索結果に親 makechild と自身の makepart を追加する。
    MAKE_INCLUDE_MK := $(MAKEFW_CONFIG_CACHE_FILES)
    ifneq ($(call _makefw_path_exists,$(_MAKEFW_CONFIG_PARENT_DIR)/makechild.mk),)
        MAKE_INCLUDE_MK += $(call _makefw_encode_path,$(_MAKEFW_CONFIG_PARENT_DIR)/makechild.mk)
    endif
    ifneq ($(call _makefw_path_exists,$(CURDIR)/makepart.mk),)
        MAKE_INCLUDE_MK += $(call _makefw_encode_path,$(CURDIR)/makepart.mk)
    endif
else
MAKE_INCLUDE_MK := $(shell \
	cur=`pwd`; \
	dir=$$cur; \
	while [ "$$dir" != "/" ]; do \
		if [ "$$dir" != "$$cur" ] && [ -f "$$dir/makechild.mk" ]; then \
			if command -v cygpath > /dev/null 2>&1; then \
				cygpath -m "$$dir/makechild.mk"; \
			else \
				printf '%s\n' "$$dir/makechild.mk"; \
			fi; \
		fi; \
		if [ -f "$$dir/makepart.mk" ]; then \
			if command -v cygpath > /dev/null 2>&1; then \
				cygpath -m "$$dir/makepart.mk"; \
			else \
				printf '%s\n' "$$dir/makepart.mk"; \
			fi; \
		fi; \
		if [ -f "$$dir/.workspaceRoot" ]; then \
			break; \
		fi; \
		dir=$${dir%/*}; \
		if [ -z "$$dir" ]; then dir=/; fi; \
	done | sed 's/ /__MAKEFW_SPACE__/g' \
)

# 逆順にする (seq コマンドの代わりに Make の関数で実現してプロセス生成を削減)
# Reverse order using Make functions instead of seq command to reduce process creation
_reverse = $(if $(1),$(call _reverse,$(wordlist 2,$(words $(1)),$(1))) $(firstword $(1)))
MAKE_INCLUDE_MK := $(strip $(call _reverse,$(MAKE_INCLUDE_MK)))
endif

MAKEFW_CONFIG_CACHE_DIR := $(CURDIR)
MAKEFW_CONFIG_CACHE_FILES := $(MAKE_INCLUDE_MK)
export MAKEFW_CONFIG_CACHE_DIR
export MAKEFW_CONFIG_CACHE_FILES

# Windows の場合、MSVC C ランタイム ライブラリの設定
# Set MSVC C runtime library configuration for Windows
ifdef PLATFORM_WINDOWS
    # MSVC C ランタイム ライブラリの種類 (shared または static)
    # MSVC C runtime library type (shared or static)
    # shared: Multi-threaded DLL (/MD, /MDd)
    # static: Multi-threaded Static (/MT, /MTd)
    MSVC_CRT ?= shared

    # MSVC C ランタイム ライブラリのサブディレクトリを CONFIG と MSVC_CRT から計算
    # Calculate MSVC C runtime library subdirectory from CONFIG and MSVC_CRT
    ifeq ($(CONFIG),Debug)
        ifeq ($(MSVC_CRT),shared)
            MSVC_CRT_SUBDIR := mdd
        else
            MSVC_CRT_SUBDIR := mtd
        endif
    else ifeq ($(CONFIG),Release)
        ifeq ($(MSVC_CRT),shared)
            MSVC_CRT_SUBDIR := md
        else
            MSVC_CRT_SUBDIR := mt
        endif
    else ifeq ($(CONFIG),RelWithDebInfo)
        ifeq ($(MSVC_CRT),shared)
            MSVC_CRT_SUBDIR := md
        else
            MSVC_CRT_SUBDIR := mt
        endif
    else
        $(error CONFIG は Debug, Release, RelWithDebInfo のいずれか)
    endif

    export MSVC_CRT
    export MSVC_CRT_SUBDIR
endif

# makepart.mk / makechild.mk をインクルード
# Include makepart.mk / makechild.mk
# (カレント ディレクトリの makechild.mk は子階層以降のみに適用するため除く)
# (The current directory's makechild.mk applies only to child directories, so it is excluded here)
define _include_make_config
$(eval include $(call _makefw_escape_path,$(call _makefw_decode_path,$(1))))
endef

$(foreach make_config, $(MAKE_INCLUDE_MK), $(call _include_make_config,$(make_config)))

# makelocal.mk の読み込み (カレント ディレクトリのみ)
# prepare.mk は各ディレクトリの makefile から include されるため、
# ここでカレント ディレクトリの makelocal.mk を読み込めばよい
-include $(call _makefw_escape_path,$(CURDIR)/makelocal.mk)

MAKEFW_APPDEP_RESOLVER := $(MAKEFW_HOME)/bin_internal/resolve_app_deps.sh

ifeq ($(_MYAPP_IS_VALID),1)

# 依存閉包を 1 度だけ解決し、INCDIR / LIBSDIR 系のパスを全種別まとめて取得する。
# --paths を種別ごとに呼ぶと bash 起動と collect_app_closure が重複するため、
# 1 回の --paths-all 呼び出しに集約する。出力は "KIND:path" トークンで、
# 種別ごとに $(filter)/$(patsubst) で展開する。
# (INCDIR / LIBSDIR は後段 (sort) で重複除去・整列されるため、追加順序は結果に影響しない)
ifeq ($(MAKEFW_APP_PATHS_CACHE_APP),$(MYAPP_DIR))
    _MAKEFW_PATHS_ALL := $(MAKEFW_APP_PATHS_CACHE)
else
    ifneq (,$(findstring /test/,$(CURDIR)))
        _MAKEFW_PATHS_ALL := $(shell bash "$(MAKEFW_APPDEP_RESOLVER)" --paths-all "$(MYAPP_DIR)" test)
    else
        _MAKEFW_PATHS_ALL := $(shell bash "$(MAKEFW_APPDEP_RESOLVER)" --paths-all "$(MYAPP_DIR)")
    endif
    ifneq ($(strip $(.SHELLSTATUS)),0)
        $(error Failed to resolve app dependencies for $(MYAPP_DIR))
    endif
endif

_MAKEFW_PATHS_ALL := $(call _makefw_pack_path_roots,$(_MAKEFW_PATHS_ALL))

MAKEFW_AUTO_INCDIR := $(patsubst INCLUDE:%,%,$(filter INCLUDE:%,$(_MAKEFW_PATHS_ALL)))
ifneq ($(MAKEFW_AUTO_INCDIR),)
    INCDIR += $(MAKEFW_AUTO_INCDIR)
endif

MAKEFW_AUTO_SYSTEM_INCDIR := $(patsubst SYSTEM_INCLUDE:%,%,$(filter SYSTEM_INCLUDE:%,$(_MAKEFW_PATHS_ALL)))
ifneq ($(MAKEFW_AUTO_SYSTEM_INCDIR),)
    SYSTEM_INCDIR += $(MAKEFW_AUTO_SYSTEM_INCDIR)
endif

MAKEFW_AUTO_INCLUDE_INTERNAL := $(patsubst INTERNAL:%,%,$(filter INTERNAL:%,$(_MAKEFW_PATHS_ALL)))
ifneq ($(MAKEFW_AUTO_INCLUDE_INTERNAL),)
    INCDIR += $(MAKEFW_AUTO_INCLUDE_INTERNAL)
endif

MAKEFW_AUTO_LIBSDIR := $(patsubst LIB:%,%,$(filter LIB:%,$(_MAKEFW_PATHS_ALL)))
ifneq ($(MAKEFW_AUTO_LIBSDIR),)
    LIBSDIR += $(MAKEFW_AUTO_LIBSDIR)
endif

ifneq (,$(findstring /test/,$(CURDIR)))
    MAKEFW_AUTO_TEST_INCDIR := $(patsubst TESTINC:%,%,$(filter TESTINC:%,$(_MAKEFW_PATHS_ALL)))
    ifneq ($(MAKEFW_AUTO_TEST_INCDIR),)
        INCDIR += $(MAKEFW_AUTO_TEST_INCDIR)
    endif

    # 自 app と依存 app の test/include_override。テスト対象 (TEST_SRCS) のコンパイルだけに使うため、
    # INCDIR へは加えず、makesrc_c_cpp.mk が存在するものを依存閉包の順で -I に展開する。
    MAKEFW_AUTO_TEST_INCLUDE_OVERRIDE := $(patsubst TESTOVR:%,%,$(filter TESTOVR:%,$(_MAKEFW_PATHS_ALL)))

    MAKEFW_AUTO_TESTFW_INCDIR := $(TESTFW_HOME)/include
    MAKEFW_AUTO_GTEST_SYSTEM_INCDIR := $(TESTFW_HOME)/gtest/include
    INCDIR += $(MAKEFW_AUTO_TESTFW_INCDIR)
    SYSTEM_INCDIR += $(MAKEFW_AUTO_GTEST_SYSTEM_INCDIR)

    MAKEFW_AUTO_TEST_LIBSDIR := $(patsubst TESTLIB:%,%,$(filter TESTLIB:%,$(_MAKEFW_PATHS_ALL)))
    ifneq ($(MAKEFW_AUTO_TEST_LIBSDIR),)
        LIBSDIR += $(MAKEFW_AUTO_TEST_LIBSDIR)
    endif
endif

endif # _MYAPP_IS_VALID

# パス リスト内のワークスペースなどの共通接頭辞だけを符号化してから分割する。
# 従来の makepart.mk の $(MYAPP_DIR)/... などの記法を維持する。
MAKEFW_NORMALIZE_PATHS := $(MAKEFW_HOME)/bin_internal/normalize_paths.sh
# \ で保護された空白も符号化してから分割する。$(2) はエラー表示用の変数名。
# $(3) が空でなければビルドのパスとして扱う (_path_functions.mk の _makefw_path_build_form)。
_makefw_normalize_paths = $(foreach path,$(call _makefw_pack_path_roots,$(call _makefw_encode_escaped_spaces,$(1))),$(call _makefw_decode_path,$(call _makefw_normalize_encoded_path,$(path),$(2),$(3))))

# ビルド グラフやコマンドのパス リストは、ワークスペース内を相対パスで保持する。
# ただし、Windows で、ワークスペースのパスが空白を含まない場合は、INCDIR、SYSTEM_INCDIR、LIBSDIR、
# TEST_SRCS、ADD_SRCS を、畳んだ絶対パスで保持する。長いパスの上限 (作業ディレクトリと連結した長さ) を避けるため。
# 出力先は単一パスなので、空白を含む値全体を 1 つのパスとして扱う。出力先は相対パスのままとする。
ifneq ($(INCDIR),)
    INCDIR := $(sort $(call _makefw_normalize_paths,$(INCDIR),INCDIR,build))
endif
ifneq ($(SYSTEM_INCDIR),)
    SYSTEM_INCDIR := $(sort $(call _makefw_normalize_paths,$(SYSTEM_INCDIR),SYSTEM_INCDIR,build))
    INCDIR := $(filter-out $(SYSTEM_INCDIR),$(INCDIR))
endif
ifneq ($(LIBSDIR),)
    LIBSDIR := $(sort $(call _makefw_normalize_paths,$(LIBSDIR),LIBSDIR,build))
endif
ifneq ($(OUTPUT_DIR),)
    OUTPUT_DIR := $(call _makefw_normalize_path,$(OUTPUT_DIR),OUTPUT_DIR)
endif
ifneq ($(TEST_SRCS),)
    TEST_SRCS := $(call _makefw_normalize_paths,$(TEST_SRCS),TEST_SRCS,build)
endif
ifneq ($(ADD_SRCS),)
    ADD_SRCS := $(call _makefw_normalize_paths,$(ADD_SRCS),ADD_SRCS,build)
endif

ifdef PLATFORM_LINUX
    MAKEFW_SYSTEM_INCLUDE_FLAGS := $(foreach dir,$(SYSTEM_INCDIR),-isystem $(dir))
else ifdef PLATFORM_WINDOWS
    MAKEFW_SYSTEM_INCLUDE_FLAGS := $(foreach dir,$(SYSTEM_INCDIR),/external:I$(dir)) $(if $(strip $(SYSTEM_INCDIR)),/external:W0)
endif

# TARGET_ARCH をコンパイル時定数として C/C++ コードに渡す
# Pass TARGET_ARCH as a compile-time constant to C/C++ code
# 値はアンダースコア区切り (例: windows_x64, linux_el8_x64, linux_el9_x64, linux_el10_x64) でクォート不要なシンプルな識別子
# Value uses underscore separators (e.g. windows_x64, linux_el8_x64, linux_el9_x64, linux_el10_x64) — no quoting needed
# DEFINES に既存の TARGET_ARCH 定義 (代入・宣言のみを問わず) があれば除去してから追加
# Remove any existing TARGET_ARCH definition from DEFINES (assignment or declaration) before adding
DEFINES := $(filter-out TARGET_ARCH%,$(DEFINES)) TARGET_ARCH=$(TARGET_ARCH)

# DEFINES の各エントリを make 変数として定義する (makepart.mk などから参照可能にする)
# キーのみ: KEY → KEY := 1
# KEY=値 / KEY="値" / KEY='"値"' → KEY := 値 (シングル・ダブル クォートを除去)
define _def_var_from_defines
$(firstword $(subst =, ,$(1))) := $(if $(findstring =,$(1)),$(subst ',$(empty),$(subst ",,$(patsubst $(firstword $(subst =, ,$(1)))=%,%,$(1)))),1)
endef
$(foreach _d,$(DEFINES),$(eval $(call _def_var_from_defines,$(_d))))

# IDENT: ソース トレーサビリティ (opt-in: make IDENT=1)
# Source traceability feature (opt-in: make IDENT=1)
# /prod/ パスのみ有効。/test/ パスは自然除外される。
# Enabled only for /prod/ paths. /test/ paths are excluded automatically.
ifeq ($(strip $(IDENT)),1)
    ifneq (,$(findstring /prod/,$(CURDIR)))
        IDENT_ENABLED := 1
    endif
endif
export IDENT_ENABLED
