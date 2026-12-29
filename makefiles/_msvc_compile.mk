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

# 1 回の cl.exe に渡すソース本数の上限。make は、この本数ごとの組を同時に進める。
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
_find_dirty_srcs = $(if $(strip $(1)),$(if $(wildcard $(2)/.),$(if $(_makefw_dry_run),$(call _makefw_dry_run_find_dirty_srcs,$(1),$(2)),$(call _makefw_run_find_dirty_srcs,$(1),$(2),$(2)/_find_dirty_srcs.list)),$(1)))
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

# ソースの組
# ディレクトリのソースを MAKEFW_MSVC_SOURCES_PER_BATCH 個ずつの組に分け、組ごとのターゲットを作る。
# make -j の空いた枠で、複数の組を同時に進める。
# 組の数は、makefile を読むときに、ディレクトリのすべてのソースの数から決める。コンパイルするソースは
# レシピの展開時に決まるため、各組は、その一覧から自分の番号の範囲を取り出す。余った組は何も起動しない。
# 最後の組は、残りをすべて受け持つ。
# Split the sources into batches; make runs the batches of a directory in parallel.

# 組の大きさ。正の整数でないときは空にし、1 つの組にまとめる。エラーは、組のレシピが表示する。
_makefw_without_digits = $(subst 0,,$(subst 1,,$(subst 2,,$(subst 3,,$(subst 4,,$(subst 5,,$(subst 6,,$(subst 7,,$(subst 8,,$(subst 9,,$(1)))))))))))
_MAKEFW_BATCH_SIZE := $(if $(call _makefw_without_digits,$(MAKEFW_MSVC_SOURCES_PER_BATCH))$(filter-out 1,$(words $(MAKEFW_MSVC_SOURCES_PER_BATCH))),,$(if $(subst 0,,$(MAKEFW_MSVC_SOURCES_PER_BATCH)),$(strip $(MAKEFW_MSVC_SOURCES_PER_BATCH))))

# 一覧から、先頭の 1 組を除く。引数: $(1)=ソースの一覧
_makefw_drop_batch = $(wordlist $(_MAKEFW_BATCH_SIZE),$(words $(1)),$(wordlist 2,$(words $(1)),$(1)))
# 組の番号の一覧 (1 2 3 ...)。ソースがなくても 1 組にする。引数: $(1)=ソースの一覧
_makefw_batch_numbers = $(or $(if $(_MAKEFW_BATCH_SIZE),$(strip $(call _makefw_count_batches,$(1)))),1)
_makefw_count_batches = $(if $(strip $(1)),$(words $(2) x) $(call _makefw_count_batches,$(call _makefw_drop_batch,$(1)),$(2) x))
# 組が受け持つソース。引数: $(1)=コンパイルするソースの一覧、$(2)=組の番号、$(3)=組の番号の一覧
_makefw_batch_srcs = $(if $(filter $(2),$(words $(3))),$(call _makefw_skip_batches,$(1),$(wordlist 2,$(2),$(3))),$(wordlist 1,$(_MAKEFW_BATCH_SIZE),$(call _makefw_skip_batches,$(1),$(wordlist 2,$(2),$(3)))))
# 一覧から、$(2) の語数だけ組を除く。
_makefw_skip_batches = $(if $(strip $(2)),$(call _makefw_skip_batches,$(call _makefw_drop_batch,$(1)),$(wordlist 2,$(words $(2)),$(2))),$(1))

# コンパイルするソースが 1 組に収まらないときは、組に分ける前に、必要な PCH をまとめて作る (_pch のターゲット)。
# 組が別々に PCH を調べて作ると、ほかの組の作成を待つだけの組が make の枠を使う。
# 組は、_pch のターゲットが書いたファイル (計画) のとおりにコンパイルするだけで、PCH の作成も作り直しの判断もしない。
# 1 組に収まるときは、計画を使わず、1 つの組が PCH の作成とコンパイルの両方を行う。
# 引数: $(1)=コンパイルするソースの一覧、$(2)=組の番号の一覧
_makefw_uses_pch_plan = $(if $(word 2,$(2)),$(strip $(call _makefw_drop_batch,$(1))))

# 1 種類のソースのターゲットを作る。ターゲットの一覧は、呼び出し側で前提条件を足すために変数に残す。
# 引数: $(1)=ターゲット名、$(2)=組の番号の一覧、$(3)=コンパイルするソースの変数名、$(4)=コンパイラの変数名、
#       $(5)=指定の変数名、$(6)=作ったときの条件の変数名、$(7)=msvc_compile.ps1 へ渡す追加の引数
_makefw_msvc_batches = $(eval $(call _makefw_msvc_batch_rules,$(1),$(call _makefw_batch_numbers,$(2)),$(3),$(4),$(5),$(6),$(7)))
define _makefw_msvc_batch_rules
_MAKEFW_BATCH_TARGETS_$(1) := $(addprefix $(1)_,$(2)) $(if $(word 2,$(2)),$(1)_pch)
.PHONY: $(1) $(addprefix $(1)_,$(2)) $(1)_pch
$(1): $(addprefix $(1)_,$(2))
$(if $(word 2,$(2)),$(addprefix $(1)_,$(2)): | $(1)_pch)
$(1)_pch:
	$$(if $$(call _makefw_uses_pch_plan,$$($(3)),$(2)),$$(call _run_msvc_pch_body,$$($(4)),$$($(5)),$$(OBJDIR),$$($(3)),-PchPlanFile "$$(OBJDIR)/$(1)_pch.plan" $(7),$$($(6))))
$(addprefix $(1)_,$(2)):
	$$(call _run_msvc_compile,$$($(4)),$$($(5)),$$(OBJDIR),$$(call _makefw_batch_srcs,$$($(3)),$$(patsubst $(1)_%,%,$$@),$(2)),$$(if $$(call _makefw_uses_pch_plan,$$($(3)),$(2)),-PchPlanFile "$$(OBJDIR)/$(1)_pch.plan") $(7),$$($(6)))
endef

# 1 つの組の MSVC コンパイルを実行するヘルパー。文字数の上限を超える一覧は、組の中で分けて順に進める。
# 引数: compiler, flags, objdir, sources, extra_arguments (optional), 作ったときの条件
# 対象ソースが空のときはレシピを空に展開し、シェルを起動しない。
# 変更のない make では、すべての組が空になり、Windows では起動ごとに数十 [ms] かかるため。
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
# 組のターゲットごとに名前が違うため、同時に進む組は、別のファイルを使う。
# make -n でもレシピは展開されるため、-n では書かない (未作成の OBJDIR への書き込みで止まり、副作用も残る)。
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
# see: https://www.gnu.org/software/make/manual/html_node/File-Function.html
# Write the source list with $(file) at recipe expansion time (after prerequisites) and read it in the shell.
_makefw_write_msvc_inputs = $(if $(_makefw_dry_run),,$(file >$(1)/$@.srcs,$(2))$(file >$(1)/$@.condition,$(3)))
_makefw_msvc_script = MSYS_NO_PATHCONV=1 $(MAKEFW_POWERSHELL_COMMAND) -File "$(MSVC_COMPILE_SCRIPT)" \
	-Compiler "$(1)" -Flags "$(2)" -ObjDir "$(3)" \
	-PchRoot "$(if $(MAKEFW_ARTIFACT_ROOT),$(MAKEFW_ARTIFACT_ROOT),$(CURDIR))" \
	-ConditionFile "$(3)/$@.condition" -WorkspaceDir "$(WORKSPACE_DIR)"

define _run_msvc_compile_body
	@$(call _makefw_write_msvc_inputs,$(3),$(4),$(6))srcs=$$(tr -d '\r' < "$(3)/$@.srcs"); \
	if [ -n "$$srcs" ]; then \
		max_sources="$(MAKEFW_MSVC_SOURCES_PER_BATCH)"; \
		max_chars="$(MAKEFW_MSVC_BATCH_MAX_CHARS)"; \
		case "$$max_sources" in *[!0-9]*|0|'') echo "ERROR: MAKEFW_MSVC_SOURCES_PER_BATCH must be a positive integer: $$max_sources" >&2; exit 2 ;; esac; \
		case "$$max_chars" in *[!0-9]*|0|'') echo "ERROR: MAKEFW_MSVC_BATCH_MAX_CHARS must be a positive integer: $$max_chars" >&2; exit 2 ;; esac; \
		chunk=""; chunk_sources=0; \
		flush_chunk() { \
			if [ -n "$$chunk" ]; then \
				$(call _makefw_msvc_script,$(1),$(2),$(3)) -Sources "$$chunk" $(5) || return $$?; \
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

# 組に分ける前の処理。すべての組のソースを 1 回で渡すため、一覧はファイルのまま渡す。
# 引数は _run_msvc_compile と同じ。
define _run_msvc_pch_body
	@$(call _makefw_write_msvc_inputs,$(3),$(4),$(6))$(call _makefw_msvc_script,$(1),$(2),$(3)) -SourcesFile "$(3)/$@.srcs" -PreparePch $(5)
endef

# MSVC コンパイル ターゲット
_MAKEFW_MSVC_COMPILE_GROUPS := _msvc_compile_c_normal _msvc_compile_c_test _msvc_compile_cpp_normal _msvc_compile_cpp_test
.PHONY: _msvc_compile
_msvc_compile: $(_MAKEFW_MSVC_COMPILE_GROUPS)

$(call _makefw_msvc_batches,_msvc_compile_c_normal,$(call _makefw_normal_srcs,$(SRCS_C)),SRCS_C_NORMAL,CC,MSVC_CFLAGS,_MAKEFW_C_CONFIG_NORMAL)
$(call _makefw_msvc_batches,_msvc_compile_c_test,$(call _makefw_test_srcs,$(SRCS_C)),SRCS_C_TEST,CC,MSVC_CFLAGS_TEST,_MAKEFW_C_CONFIG_TEST,-ExtraFlags "-D_IN_TEST_SRC")
$(call _makefw_msvc_batches,_msvc_compile_cpp_normal,$(call _makefw_normal_srcs,$(SRCS_CPP)),SRCS_CPP_NORMAL,CXX,MSVC_CXXFLAGS,_MAKEFW_CPP_CONFIG_NORMAL)
$(call _makefw_msvc_batches,_msvc_compile_cpp_test,$(call _makefw_test_srcs,$(SRCS_CPP)),SRCS_CPP_TEST,CXX,MSVC_CXXFLAGS_TEST,_MAKEFW_CPP_CONFIG_TEST,-ExtraFlags "-D_IN_TEST_SRC")

# MSVC コンパイルの実行前に、引き込むソースを配置し、必要なディレクトリを作成する。
# static lib では /Fd が OUTPUT_DIR 配下を指すため、make -j でも OUTPUT_DIR を先に作成する必要がある。
_MAKEFW_MSVC_COMPILE_TARGETS := $(foreach group,$(_MAKEFW_MSVC_COMPILE_GROUPS),$(_MAKEFW_BATCH_TARGETS_$(group)))
$(_MAKEFW_MSVC_COMPILE_TARGETS): $(notdir $(LINK_SRCS)) $(notdir $(CP_SRCS)) | $(OBJDIR) $(OUTPUT_DIR) $(MAKEFW_BUILD_INPUT_PRE)

else
.PHONY: _msvc_compile
_msvc_compile: ;

endif # PLATFORM_WINDOWS
