# .NET ライブラリ作成用 makefile

include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_flags.mk)
include $(call _makefw_escape_path,$(WORKSPACE_DIR)/framework/makefw/makefiles/_hooks.mk)

# カレント ディレクトリ配下の絶対パスを相対パスに変換する (make の出力を読みやすくする)
# Convert absolute paths under $(CURDIR) to relative paths (for readable make output)
_relpath = $(call _makefw_decode_path,$(patsubst $(call _makefw_encode_path,$(CURDIR))/%,%,$(call _makefw_pack_path_roots,$(1))))

# 成果物のディレクトリ名
# 未指定の場合、カレント ディレクトリ/lib に成果物を生成する
OUTPUT_DIR ?= lib

# プロジェクト名 (カレント ディレクトリ名から取得)
PROJECT_NAME := $(call _makefw_path_notdir,$(patsubst %/,%,$(CURDIR)))

# ライブラリ名の解決
ifeq ($(TARGET),)
    TARGET := $(PROJECT_NAME).dll
endif

.DEFAULT_GOAL := default

.PHONY: default
default: build

# dotnet build ラッパー スクリプト (warning/error のみ着色)
# dotnet build wrapper script (colorizes only warnings/errors)
DOTNET_BUILD := $(WORKSPACE_DIR)/framework/makefw/bin_internal/dotnet_build.sh

.PHONY: build _build_main
build: _pre_build_hook _build_main _post_build_hook

# 実際のビルド処理
# Actual build process
# 毎回 dotnet build を実行し、作り直すかどうかは MSBuild の判断に任せる。構成の切り替え、参照する DLL の更新、
# ソースの削除は、ファイルの更新時刻の比較では検出できないためである。変化がなければ DLL は書き換わらない。
# パッケージの参照が変わったときに復元が必要なため、--no-restore は付けない。
# see: https://learn.microsoft.com/en-us/visualstudio/msbuild/incremental-builds
_build_main:
    # dotnet_build.sh 側にてビルド コマンドは echo される
	@WARN_FILE="$(OUTPUT_DIR)/$(TARGET).warn" DOTNET="$(DOTNET)" "$(SHELL)" "$(DOTNET_BUILD)" -m:$(MAKEFW_MSBUILD_JOBS) -c $(CONFIG) -o $(OUTPUT_DIR)

.PHONY: clean _clean_main
clean: _pre_clean_hook _clean_main _post_clean_hook

# 実際のクリーン処理
# Actual clean process
_clean_main:
	rm -rf $(call _relpath,$(OUTPUT_DIR)/$(PROJECT_NAME).*) $(call _relpath,$(OUTPUT_DIR)/$(TARGET).warn) bin obj
    # $(OUTPUT_DIR) に配下がなければ、$(OUTPUT_DIR) を削除する (rmdir は非空なら失敗するので直接試行)
    # Remove $(OUTPUT_DIR) if it's empty (rmdir fails on non-empty, so just try it)
	@rmdir "$(call _relpath,$(OUTPUT_DIR))" 2>/dev/null && echo "rmdir \"$(call _relpath,$(OUTPUT_DIR))\"" || true

.PHONY: restore
restore:
	"$(DOTNET)" restore

.PHONY: rebuild
rebuild: clean build
