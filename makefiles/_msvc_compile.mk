# Windows 向け MSVC コンパイル ルール
# 複数ソース ファイルを一度に cl.exe に渡し、MSYS プロセス起動オーバーヘッドを削減する
#
# 依存関係抽出: /sourceDependencies <dir> (JSON, ロケール非依存)
# 必須環境: Visual Studio 2022 以上

ifdef PLATFORM_WINDOWS

# MSVC のプロセス内並列コンパイルを有効化
CFLAGS   += $(MAKEFW_CL_MPFLAG)
CXXFLAGS += $(MAKEFW_CL_MPFLAG)

# MSVC コンパイル スクリプトのパス
MSVC_COMPILE_SCRIPT := $(MAKEFW_HOME)/bin_internal/msvc_compile.ps1

# 1 回の cl.exe に渡すソース本数の上限。
# 大きな C/C++ ソース群を 1 プロセスへ渡すと、/MP の子プロセスごとの
# メモリ・スタック使用量が増え、Windows の多コア環境でビルドが不安定になる。
# 文字数上限も併用するため、長いパスのワークスペースでも安全側に分割される。
MAKEFW_MSVC_SOURCES_PER_BATCH ?= 32
MAKEFW_MSVC_BATCH_MAX_CHARS ?= 8000
# runner が MAKEFLAGS を消して再帰 make を起動しても、ユーザー指定値を維持する。
export MAKEFW_MSVC_SOURCES_PER_BATCH MAKEFW_MSVC_BATCH_MAX_CHARS

# 再コンパイルが必要なソースを抽出する外部スクリプト
FIND_DIRTY_SRCS_SCRIPT := $(MAKEFW_HOME)/bin_internal/find_dirty_srcs.sh

# 再コンパイルが必要なソースを、ファイルの有無と更新時刻から抽出
# - .obj が存在しない
# - .obj より .c/.cpp が新しい
# - .d が存在しない
# - .d 内のワークスペース内ヘッダーが .obj より新しい、またはなくなっている
# 注: ワークスペース外のヘッダー (Windows SDK 等) はチェックしない
# 作ったときの条件との違いは、make の関数だけで別に調べる (_makefw_config_changed_srcs)。
# 引数: $(1)=ソース リスト, $(2)=OBJDIR
# ソース リストが空のときはスクリプトを起動しない (C のみ、C++ のみの末端で片方が空になる)。
# OBJDIR がないときは .obj もないため、スクリプトを起動せずにすべてを対象にする。
# 通常の make では、ソース リストを引数にせず、$(file) でファイルに書いて渡す。MSYS は約 8,186 文字を超える
# コマンドを切り詰めるため (_run_msvc_compile_body の説明を参照)、引数にすると失敗する。
# スクリプトが失敗したときは、「変更なし」とみなさないように make を止める。
# 一覧のファイルは、変更のない make でも書く。スクリプトは毎回一覧を必要とし、前回と同じ内容かを
# プロセスを起動せずに調べる $(file <) は、最低要件の GNU Make 4.0 にない。更新時刻は判定に使わない。
# make -n では、ファイルを作って消すだけでも OBJDIR の更新時刻が変わるため、ファイルを使わない。
# MSYS が切り詰める長さ (約 8,186 文字) に届かないように、引数で 20 本ずつに分けて渡す。
_find_dirty_srcs = $(if $(strip $(1)),$(if $(wildcard $(2)/.),$(if $(_msvc_dry_run),$(call _makefw_dry_run_find_dirty_srcs,$(1),$(2)),$(call _makefw_run_find_dirty_srcs,$(1),$(2),$(2)/_find_dirty_srcs.list)),$(1)))
_makefw_run_find_dirty_srcs = $(file >$(3),$(1))$(shell bash "$(FIND_DIRTY_SRCS_SCRIPT)" "$(2)" "$(WORKSPACE_DIR)" --list "$(3)")$(_makefw_check_find_dirty_status)
_makefw_dry_run_find_dirty_srcs = $(if $(strip $(1)),$(shell bash "$(FIND_DIRTY_SRCS_SCRIPT)" "$(2)" "$(WORKSPACE_DIR)" -- $(patsubst %,'%',$(subst ','\'',$(wordlist 1,20,$(1)))))$(_makefw_check_find_dirty_status) $(call _makefw_dry_run_find_dirty_srcs,$(wordlist 21,$(words $(1)),$(1)),$(2)))
_makefw_check_find_dirty_status = $(if $(filter 0,$(.SHELLSTATUS)),,$(error Failed to check changed sources: $(FIND_DIRTY_SRCS_SCRIPT) (exit status $(.SHELLSTATUS))))

# MSVC コンパイル時の PDB 生成ルール
# - static lib: OUTPUT_DIR 配下のターゲット名 PDB
# - それ以外  : OBJDIR 配下のターゲット名 PDB
# _msvc_compile.mk は TARGET 決定前に include されるため遅延評価にする
MSVC_PDB = $(if $(filter static,$(LIB_TYPE)),$(OUTPUT_DIR)/$(basename $(TARGET)).pdb,$(if $(filter both,$(LIB_TYPE)),$(OUTPUT_DIR)/$(basename $(TARGET_STATIC)).pdb,$(OBJDIR)/$(basename $(TARGET)).pdb))

# 変更のあるソースを抽出
# ファイルの変化があるソースと、作ったときの条件が違うソース (_compile_conditions.mk) を合わせる。
# 条件は、通常のソースとテスト対象のソースで分けて比べる。
# 共有 PDB が欠落している場合は、関連ソースをすべて再コンパイルして再生成する
_makefw_normal_srcs = $(foreach src,$(1),$(if $(call _makefw_is_test_source,$(notdir $(src))),,$(src)))
_makefw_test_srcs = $(foreach src,$(1),$(if $(call _makefw_is_test_source,$(notdir $(src))),$(src)))
_MAKEFW_C_CONFIG_NORMAL = $(call _makefw_compile_config,CC,$(MSVC_CFLAGS))
_MAKEFW_C_CONFIG_TEST = $(call _makefw_compile_config,CC,$(MSVC_CFLAGS_TEST) -D_IN_TEST_SRC)
_MAKEFW_CPP_CONFIG_NORMAL = $(call _makefw_compile_config,CXX,$(MSVC_CXXFLAGS))
_MAKEFW_CPP_CONFIG_TEST = $(call _makefw_compile_config,CXX,$(MSVC_CXXFLAGS_TEST) -D_IN_TEST_SRC)
# 引数: $(1)=ソースの一覧、$(2)=通常のソースの条件、$(3)=テスト対象のソースの条件
_makefw_dirty_srcs = $(filter $(call _find_dirty_srcs,$(1),$(OBJDIR)) $(call _makefw_config_changed_srcs,$(call _makefw_normal_srcs,$(1)),$(2)) $(call _makefw_config_changed_srcs,$(call _makefw_test_srcs,$(1)),$(3)),$(1))
_MAKEFW_SRCS_C_DIRTY_EXPR = $(if $(wildcard $(MSVC_PDB)),$(call _makefw_dirty_srcs,$(SRCS_C),$(_MAKEFW_C_CONFIG_NORMAL),$(_MAKEFW_C_CONFIG_TEST)),$(SRCS_C))
_MAKEFW_SRCS_CPP_DIRTY_EXPR = $(if $(wildcard $(MSVC_PDB)),$(call _makefw_dirty_srcs,$(SRCS_CPP),$(_MAKEFW_CPP_CONFIG_NORMAL),$(_MAKEFW_CPP_CONFIG_TEST)),$(SRCS_CPP))

# 抽出結果を最初の参照時に 1 回だけ評価し、以降は再利用する。
# SRCS_*_DIRTY は NORMAL と TEST の双方から参照され、再帰展開のままでは
# 同じ判定スクリプトが 2 回起動される。
# LIB_TYPE・TARGET・SRCS_* の確定後 (レシピ展開時) に評価するため、:= にはしない。
# 引数: $(1)=キャッシュ変数名, $(2)=評価する式の変数名
_makefw_eval_once = $(if $(filter undefined,$(origin $(1))),$(eval $(1) := $$($(2))))$($(1))
SRCS_C_DIRTY = $(call _makefw_eval_once,_MAKEFW_SRCS_C_DIRTY_CACHE,_MAKEFW_SRCS_C_DIRTY_EXPR)
SRCS_CPP_DIRTY = $(call _makefw_eval_once,_MAKEFW_SRCS_CPP_DIRTY_CACHE,_MAKEFW_SRCS_CPP_DIRTY_EXPR)

# TEST_SRCS との分離 (-D_IN_TEST_SRC 付与のため)
# TEST_SRCS: -D_IN_TEST_SRC 付きでコンパイル
# その他: フラグなしでコンパイル
# → 混在時は cl.exe 呼び出しを分割
SRCS_C_NORMAL = $(call _makefw_normal_srcs,$(SRCS_C_DIRTY))
SRCS_C_TEST = $(call _makefw_test_srcs,$(SRCS_C_DIRTY))
SRCS_CPP_NORMAL = $(call _makefw_normal_srcs,$(SRCS_CPP_DIRTY))
SRCS_CPP_TEST = $(call _makefw_test_srcs,$(SRCS_CPP_DIRTY))

MSVC_CFLAGS = $(filter-out /Fd:%,$(CFLAGS)) /Fd:$(MSVC_PDB)
MSVC_CXXFLAGS = $(filter-out /Fd:%,$(CXXFLAGS)) /Fd:$(MSVC_PDB)
MSVC_CFLAGS_TEST = $(filter-out /Fd:%,$(CFLAGS_TEST)) /Fd:$(MSVC_PDB)
MSVC_CXXFLAGS_TEST = $(filter-out /Fd:%,$(CXXFLAGS_TEST)) /Fd:$(MSVC_PDB)

# MSVC コンパイル ターゲット
.PHONY: _msvc_compile _msvc_compile_c_normal _msvc_compile_c_test _msvc_compile_cpp_normal _msvc_compile_cpp_test

_msvc_compile: _msvc_compile_c_normal _msvc_compile_c_test _msvc_compile_cpp_normal _msvc_compile_cpp_test

# ソース本数とコマンド文字数の上限で分割して MSVC コンパイルを実行するヘルパー
# 引数: compiler, flags, objdir, sources, extra_flags (optional), 作ったときの条件
# 対象ソースが空のときはレシピを空に展開し、シェルを起動しない。
# 1 つの末端で最大 4 つのサブターゲットが空になり、Windows では起動ごとに数十 [ms] かかるため。
# PowerShell に渡す /FI・/external:I なども MSYS のパス変換から除外する。
# see: https://www.msys2.org/docs/filesystem-paths/#automatic-unix-windows-path-conversion
_run_msvc_compile = $(if $(strip $(4)),$(call _run_msvc_compile_body,$(1),$(2),$(3),$(4),$(5),$(6)))

# ソースの一覧はレシピに展開せず、レシピの展開時に $(file) でリスト ファイルへ書き、シェルが読む。
# Windows のネイティブの make はレシピを MSYS の sh.exe へ -c の引数として渡し、
# MSYS のランタイムはこれを約 8,186 文字で切り詰める (MSYS 3.6.10 で実測)。
# 一覧をレシピに展開すると、ソースが多いディレクトリで引用符の対応が崩れて失敗する。
# target-specific の export は使わない。make は、前提条件のレシピの環境を作るときにも
# 継承した変数を展開するため、SRCS_*_DIRTY (_makefw_eval_once) が生成ソースの作成の前に
# 評価されて固定され、生成ソースがコンパイルから漏れる。$(file) はレシピの展開時
# (前提条件の完了後) に評価されるため、一覧をレシピに書いていたときと同じ時点で求まる。
# Windows の $(file) は改行を CRLF で書くため、読むときに CR を除く。
# 作ったときの条件も、同じ理由でファイル (<ターゲット名>.condition) に書いて渡す。
# msvc_compile.ps1 が、コンパイルに成功したソースの .d に書き込む。
# make -n でもレシピは展開されるため、-n では書かない (未作成の OBJDIR への書き込みで止まり、副作用も残る)。
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
# see: https://www.gnu.org/software/make/manual/html_node/File-Function.html
# Write the source list with $(file) at recipe expansion time (after prerequisites) and read it in the shell.
_msvc_dry_run = $(findstring n,$(filter-out --%,$(firstword $(MAKEFLAGS))))

define _run_msvc_compile_body
	@$(if $(_msvc_dry_run),,$(file >$(3)/$@.srcs,$(4))$(file >$(3)/$@.condition,$(6)))srcs=$$(tr -d '\r' < "$(3)/$@.srcs"); \
	if [ -n "$$srcs" ]; then \
		max_sources="$(MAKEFW_MSVC_SOURCES_PER_BATCH)"; \
		max_chars="$(MAKEFW_MSVC_BATCH_MAX_CHARS)"; \
		case "$$max_sources" in *[!0-9]*|0|'') echo "ERROR: MAKEFW_MSVC_SOURCES_PER_BATCH must be a positive integer: $$max_sources" >&2; exit 2 ;; esac; \
		case "$$max_chars" in *[!0-9]*|0|'') echo "ERROR: MAKEFW_MSVC_BATCH_MAX_CHARS must be a positive integer: $$max_chars" >&2; exit 2 ;; esac; \
		chunk=""; chunk_sources=0; \
		flush_chunk() { \
			if [ -n "$$chunk" ]; then \
				MSYS_NO_PATHCONV=1 $(MAKEFW_POWERSHELL_COMMAND) -File "$(MSVC_COMPILE_SCRIPT)" \
					-Compiler "$(1)" -Flags "$(2)" -ObjDir "$(3)" \
					-PchRoot "$(if $(MAKEFW_ARTIFACT_ROOT),$(MAKEFW_ARTIFACT_ROOT),$(CURDIR))" \
					-ConditionFile "$(3)/$@.condition" \
					-Sources "$$chunk" -WorkspaceDir "$(WORKSPACE_DIR)" $(5) || return $$?; \
				chunk=""; chunk_sources=0; \
			fi; \
		}; \
		for src in $$srcs; do \
			if [ -n "$$chunk" ] && { [ "$$chunk_sources" -ge "$$max_sources" ] || [ $$(($${#chunk} + $${#src} + 1)) -gt "$$max_chars" ]; }; then \
				flush_chunk || exit $$?; \
			fi; \
			if [ -n "$$chunk" ]; then chunk="$$chunk $$src"; else chunk="$$src"; fi; \
			chunk_sources=$$((chunk_sources + 1)); \
		done; \
		flush_chunk || exit $$?; \
	fi
endef

# MSVC コンパイルの実行前に必要なディレクトリを作成する。
# static lib では /Fd が OUTPUT_DIR 配下を指すため、make -j でも OUTPUT_DIR を先に作成する必要がある。
_msvc_compile_c_normal: $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) | $(OBJDIR) $(OUTPUT_DIR) $(MAKEFW_BUILD_INPUT_PRE)
	$(call _run_msvc_compile,$(CC),$(MSVC_CFLAGS),$(OBJDIR),$(SRCS_C_NORMAL),,$(_MAKEFW_C_CONFIG_NORMAL))

_msvc_compile_c_test: $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) | $(OBJDIR) $(OUTPUT_DIR) $(MAKEFW_BUILD_INPUT_PRE)
	$(call _run_msvc_compile,$(CC),$(MSVC_CFLAGS_TEST),$(OBJDIR),$(SRCS_C_TEST),-ExtraFlags "-D_IN_TEST_SRC",$(_MAKEFW_C_CONFIG_TEST))

_msvc_compile_cpp_normal: $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) | $(OBJDIR) $(OUTPUT_DIR) $(MAKEFW_BUILD_INPUT_PRE)
	$(call _run_msvc_compile,$(CXX),$(MSVC_CXXFLAGS),$(OBJDIR),$(SRCS_CPP_NORMAL),,$(_MAKEFW_CPP_CONFIG_NORMAL))

_msvc_compile_cpp_test: $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) | $(OBJDIR) $(OUTPUT_DIR) $(MAKEFW_BUILD_INPUT_PRE)
	$(call _run_msvc_compile,$(CXX),$(MSVC_CXXFLAGS_TEST),$(OBJDIR),$(SRCS_CPP_TEST),-ExtraFlags "-D_IN_TEST_SRC",$(_MAKEFW_CPP_CONFIG_TEST))

else
.PHONY: _msvc_compile
_msvc_compile: ;

endif # PLATFORM_WINDOWS
