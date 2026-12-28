# Windows リソース (.mc / .rc) のコンパイル
#
# ソース ディレクトリの *.mc / *.rc を自動収集し (_collect_srcs.mk)、
# $(OBJDIR)/<name>.res へコンパイルして LINK_INPUTS に追加する。
# LINK_INPUTS は EXE (makesrc) / DLL (makelibsrc) のリンクに直接渡され、
# 依存関係と再リンク判定にも乗る。
# static lib では .res を COFF object に変換し、RESOURCE_OBJS として lib.exe に渡す。
#
# .mc から mc.exe が生成する .h / .rc / .bin はコンパイル対象のソースに近い中間ファイルであり、
# $(GENDIR) に置く。rc.exe によるコンパイル結果 (.res / .res.obj) は他の .o/.obj と同様に
# $(OBJDIR) に置く。
#
# Windows 専用 (mc.exe / rc.exe は Windows SDK のツール)。
# Linux では SRCS_MC / SRCS_RC が空のため何も行わない。
#
# 前提: _collect_srcs.mk (SRCS_MC / SRCS_RC)、_flags.mk (OBJDIR / GENDIR)、
# _compile_conditions.mk (条件の記録と比較) の後に include する。

ifdef PLATFORM_WINDOWS

# メッセージ コンパイラ / リソース コンパイラのフラグ (上書き可)
# MCFLAGS の -U は Unicode メッセージ テーブルを生成する。
# -cp utf-8 は生成される .h / .rc の文字コードを UTF-8 (BOM 付き) に固定する。
# 既定 (ansi) はビルド環境のシステム ロケール (ANSI コード ページ) に依存し、
# 日本語コメントなどが環境によって文字化けするため指定する。
# see: https://learn.microsoft.com/en-us/windows/win32/wes/message-compiler--mc-exe-
MCFLAGS ?= -U -cp utf-8
RCFLAGS ?=
CVTRES ?= cvtres.exe

MAKEFW_CVTRES_ARCH := $(or $(ARCH),$(lastword $(subst _, ,$(TARGET_ARCH))))
MAKEFW_CVTRES_MACHINE ?= $(if $(filter x64,$(MAKEFW_CVTRES_ARCH)),X64,$(if $(filter arm64 aarch64,$(MAKEFW_CVTRES_ARCH)),ARM64,$(MAKEFW_CVTRES_ARCH)))

# 生成する .res の一覧 (cwd の *.mc / *.rc から導出)
RES_OUTPUTS := $(addprefix $(OBJDIR)/, $(SRCS_MC:.mc=.res) $(SRCS_RC:.rc=.res))
RESOURCE_OBJS := $(patsubst %.res,%.res.obj,$(RES_OUTPUTS))

ifneq ($(strip $(RES_OUTPUTS)),)

# リンク入力に追加する (EXE: makesrc / DLL: makelibsrc が消費する)
LINK_INPUTS += $(RES_OUTPUTS)

# .rc を .res にする。.rc が読むヘッダーやアイコンの変化にも気付くように、毎回 rc.exe を実行する。
# 結果は <名前>.new.res に書き、前回の .res と内容が違うときだけ置き換える。内容が同じなら .res の
# 更新時刻が変わらないため、make は .res に依存するリンクを行わない。失敗したときは、前回の .res を残す。
# rc.exe の表示はファイルに受け、中身があるときだけ整形する。make のたびに PowerShell を起動しないためである。
# 毎回動く処理なので、プロセスの起動を減らす。表示も同じシェルで行い、内容は 2 つのハッシュを 1 回で求めて比べる。
# 引数: $(1)=インクルードの探索の指定
define _makefw_compile_resource
@echo "rc.exe $<"; \
res_new="$(@:.res=.new.res)"; res_log="$(@:.res=.rc.log)"; \
MSYS_NO_PATHCONV=1 rc.exe /nologo $(RCFLAGS) $(1) /fo "$$res_new" $< > "$$res_log" 2>&1; \
_rc=$$?; \
if [ -s "$$res_log" ]; then \
    cat "$$res_log" | $(MAKEFW_POWERSHELL_COMMAND) -File "$(MSVC_OUTPUT_FILTER_SCRIPT)" -InputEncoding Ansi || [ "$$_rc" != 0 ] || _rc=1; \
fi; \
if [ "$$_rc" != 0 ]; then rm -f "$$res_log" "$$res_new"; exit "$$_rc"; fi; \
{ read -r hash_new _; read -r hash_old _; } <<< "$$(sha256sum "$$res_new" "$@" 2>/dev/null)"; \
if [ -z "$$hash_new" ] || [ "$$hash_new" != "$$hash_old" ]; then mv -f "$$res_new" "$@" || exit 1; fi; \
rm -f "$$res_log" "$$res_new"
endef

# .mc -> (mc.exe) ヘッダー / .rc / MSG00001.bin -> (rc.exe) .res
# mc.exe の生成物 (ヘッダー / .rc / .bin) は GENDIR に置く。
# rc.exe は生成 .rc が参照する .bin を /i $(GENDIR) で解決し、コンパイル結果 .res は OBJDIR に置く。
#
# 生成 (mc.exe) とコンパイル (rc.exe) を別の規則にし、_gen ゴールで生成だけを実行できるようにする。
# mc.exe は 1 回の実行で .rc / .h / .bin を出力する。複数のターゲットを 1 つの規則に並べると
# GNU Make が規則を複製して mc.exe を複数回起動するため、正本のターゲットを .rc だけにし、
# .h は .rc に依存させて存在だけを確認する。グループ化ターゲット (&:) は GNU Make 4.3 以降の
# 機能であり、本リポジトリの最低要件 (4.0) では使えない。
# see: https://www.gnu.org/software/make/manual/html_node/Multiple-Targets.html
GEN_MC_RC := $(addprefix $(GENDIR)/,$(SRCS_MC:.mc=.rc))
GEN_MC_H := $(addprefix $(GENDIR)/,$(SRCS_MC:.mc=.h))

ifneq ($(strip $(GEN_MC_RC)),)

# 生成したときの条件 (_compile_conditions.mk) を読み込む。
# 記録はビルドの入力ではないため、MAKEFILE_LIST には残さない (_link_objects.mk と同じ)。
_MAKEFW_GENERATED_MAKEFILE_LIST := $(MAKEFILE_LIST)
include $(wildcard $(call _makefw_generated_records,$(notdir $(GEN_MC_RC))))
MAKEFILE_LIST := $(_MAKEFW_GENERATED_MAKEFILE_LIST)

# 条件に使う mc.exe のパス。Windows SDK の版を含むため、SDK の版の変化にも気付く。
# 解析のたびにプロセスを起動しないよう、PATH の各ディレクトリを make の関数だけで調べる。
# Windows のネイティブの make では、PATH の区切りは ; で、ディレクトリの区切りは \ である。
_MAKEFW_PATH_ENTRIES := $(subst $(if $(findstring ;,$(PATH)),;,:),$(_makefw_space),$(call _makefw_encode_path,$(subst ",,$(subst \,/,$(PATH)))))
_makefw_find_in_path = $(call _makefw_decode_path,$(firstword $(foreach dir,$(_MAKEFW_PATH_ENTRIES),$(call _makefw_encode_path,$(call _makefw_path_exists,$(call _makefw_decode_path,$(dir))/$(1))))))
ifndef MAKEFW_MC_PATH
MAKEFW_MC_PATH := $(call _makefw_find_in_path,mc.exe)
endif

# 生成の規則。.mc の更新のほか、mc.exe のパスと MCFLAGS の値が前回と違うときと、.rc か .h がないときに生成し直す。
# 同じパスの mc.exe の置き換えには気付かない。
# makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、.SECONDEXPANSION の宣言の後に規則にする (_flex_bison_compile.mk と同じ)。
define _makefw_message_rules
$(GEN_MC_RC): $(GENDIR)/%.rc: %.mc $$(call _makefw_generated_prerequisite,$$(@F),$$(call _makefw_generated_config,$$(MAKEFW_MC_PATH),$$(MCFLAGS)),$$@ $$(@:.rc=.h)) | $(GENDIR)
	@$(call _makefw_generated_start,$(@F),$(call _makefw_generated_config,$(MAKEFW_MC_PATH),$(MCFLAGS)))echo "mc.exe $(MCFLAGS) $<"
	@set -o pipefail; MSYS_NO_PATHCONV=1 mc.exe $(MCFLAGS) -h $(GENDIR) -r $(GENDIR) $< 2>&1 | $(MAKEFW_POWERSHELL_COMMAND) -File "$(MSVC_OUTPUT_FILTER_SCRIPT)" -InputEncoding Ansi
	@touch -c "$(@:.rc=.h)" && $(call _makefw_generated_finish,$(@F))
endef

$(GEN_MC_H): $(GENDIR)/%.h: $(GENDIR)/%.rc
	@test -f "$@"

$(patsubst $(GENDIR)/%.rc,$(OBJDIR)/%.res,$(GEN_MC_RC)): $(OBJDIR)/%.res: $(GENDIR)/%.rc _makefw_always_run | $(OBJDIR)
	$(call _makefw_compile_resource,/i $(GENDIR))

.PHONY: _gen
_gen: $(GEN_MC_RC) $(GEN_MC_H)

endif # GEN_MC_RC

# 単体 .rc -> (rc.exe) .res
# インクルード解決は OBJDIR、カレント ディレクトリ、INCDIR、SYSTEM_INCDIR を探索する。
$(OBJDIR)/%.res: %.rc _makefw_always_run | $(OBJDIR)
	$(call _makefw_compile_resource,/i $(OBJDIR) /i . $(addprefix /i ,$(INCDIR) $(SYSTEM_INCDIR)))

# 静的ライブラリでは、.res は .res.obj の生成過程でだけ作られる中間ファイルと見なされ、make の終了時に
# 削除される。前回の内容と比べるため、明示的に残す。
# see: https://www.gnu.org/software/make/manual/html_node/Chained-Rules.html
.SECONDARY: $(RES_OUTPUTS)

# 同名 stem の .mc と .rc を同一ディレクトリに置かないこと (どちらも %.res を生成し衝突する)。

$(OBJDIR)/%.res.obj: $(OBJDIR)/%.res | $(OBJDIR)
	@echo "$(CVTRES) /MACHINE:$(MAKEFW_CVTRES_MACHINE) /OUT:$@ $<"
	@set -o pipefail; MSYS_NO_PATHCONV=1 "$(CVTRES)" /MACHINE:$(MAKEFW_CVTRES_MACHINE) /OUT:$@ $< 2>&1 | $(MAKEFW_POWERSHELL_COMMAND) -File "$(MSVC_OUTPUT_FILTER_SCRIPT)" -InputEncoding Ansi

endif # RES_OUTPUTS

endif # PLATFORM_WINDOWS
