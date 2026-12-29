# flex (.l) / bison (.y) を GENDIR で C ソースへ変換し、OBJDIR でコンパイルする。
#
# flex / bison はクロス プラットフォームな外部コマンドとして扱い、mc.exe/rc.exe の
# ような Windows 専用ツールと異なり PLATFORM_* によるコンパイル対象の出し分けは
# 行わない。Windows で win_flex/win_bison を使う場合は、BISON / FLEX で実行する
# コマンド名を指定する。
#
# bison の生成物 (.tab.c / .tab.h) と flex の生成物 (.lex.c) はコンパイル対象に近い
# 中間ファイルであり、$(GENDIR) に置く。コンパイル結果 (.o/.obj) は他の .o/.obj と
# 同様に $(OBJDIR) に置く。
#
# GENDIR_EXTRA_C: アプリ側の makepart.mk が、flex/bison 以外の手段 (ヘッダー解析
# ツール等) で $(GENDIR) に生成する C ソースを、このファイルのコンパイル機構に
# 合流させるための拡張点。$(GENDIR) は常に "gen" (ワークスペース共通の固定値、
# _flags.mk で定義) であり、makepart.mk はこのファイルより先に評価されるため
# makepart.mk 側では $(GENDIR) 変数をまだ参照できない。makepart.mk 側ではリテラル
# "gen" を直接使うこと (framework/makefw/docs/makeparts.md の例 6 を参照)。
#
# 前提: _collect_srcs.mk (SRCS_L / SRCS_Y)、_flags.mk (OBJDIR / GENDIR)、
# _compile_conditions.mk (条件の記録と比較) の後、
# Windows では _msvc_compile.mk (_makefw_msvc_batches) の後に include する。

BISON ?= bison
FLEX ?= flex
BISONFLAGS ?=
ifdef PLATFORM_WINDOWS
# win_flex の生成コードを MSVC でコンパイルできるように、unistd.h ではなく
# Windows 互換 API を使用させる。
# see: https://github.com/lexxmark/winflexbison
FLEXFLAGS ?= --wincompat
else ifdef PLATFORM_LINUX
FLEXFLAGS ?=
endif

GEN_TAB_C := $(addprefix $(GENDIR)/,$(SRCS_Y:.y=.tab.c))
GEN_TAB_H := $(addprefix $(GENDIR)/,$(SRCS_Y:.y=.tab.h))
GEN_LEX_C := $(addprefix $(GENDIR)/,$(SRCS_L:.l=.lex.c))

GENDIR_C := $(GEN_TAB_C) $(GEN_LEX_C) $(GENDIR_EXTRA_C)
GENDIR_OBJS := $(patsubst $(GENDIR)/%.c,$(OBJDIR)/%.o,$(GENDIR_C))
# 依存関係と条件の記録。DEPS と分けるのは、DEPS から IDENT のソースの一覧を求めるため (_ident.mk)。
GENDIR_DEPS := $(GENDIR_OBJS:.o=.d)

# _gen ゴールでは、生成ソースだけを作り、コンパイルは行わない (makemain.mk を参照)。
# GENDIR_EXTRA_C の規則が同じ app でビルドする実行体を前提にする場合、その app は
# appdeps.mk で APP_GEN_REQUIRES_BUILD := 1 を宣言する。宣言がなければ、実行体の規則が
# 見つからず make がエラーで止まる (framework/makefw/docs/makeparts.md を参照)。
.PHONY: _gen
_gen: $(GENDIR_C) $(GEN_TAB_H)

ifneq ($(strip $(GEN_TAB_C)$(GEN_LEX_C)),)

# 生成したときの条件 (_compile_conditions.mk) を読み込む。
# 記録はビルドの入力ではないため、MAKEFILE_LIST には残さない (_link_objects.mk と同じ)。
_MAKEFW_GENERATED_MAKEFILE_LIST := $(MAKEFILE_LIST)
include $(wildcard $(call _makefw_generated_records,$(notdir $(GEN_TAB_C) $(GEN_LEX_C))))
MAKEFILE_LIST := $(_MAKEFW_GENERATED_MAKEFILE_LIST)

# 生成の規則。生成元の更新のほか、BISON / BISONFLAGS と FLEX / FLEXFLAGS の値が前回と違うときと、
# 出力がないときに生成し直す。比べるのは値だけで、同じ名前のコマンドの更新には気付かない。
# 条件の比較は、前提条件の 2 段階目の展開で行う。1 つの出力だけに足した指定
# (gen/<名前>.tab.c: BISONFLAGS += ...) も、比較に入れるためである。
# makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、.SECONDEXPANSION の宣言の後に $(eval $(value ...)) で規則にする。
# see: https://www.gnu.org/software/make/manual/html_node/Secondary-Expansion.html
#
# bison は 1 回の実行で .tab.c と .tab.h を出力する。正本のターゲットを .tab.c だけにし、
# .tab.h は .tab.c に依存させて存在だけを確認する。1 つの出力だけに足した指定は、.tab.c に書く。
# .tab.h の更新時刻を .tab.c より後にそろえ、確認の規則が make のたびに動かないようにする。
define _makefw_flex_bison_rules
# .y -> (bison) .tab.c / .tab.h
$(GENDIR)/%.tab.c: %.y $$(call _makefw_generated_prerequisite,$$*.tab.c,$$(call _makefw_generated_config,$$(BISON),$$(BISONFLAGS)),$(GENDIR)/$$*.tab.c $(GENDIR)/$$*.tab.h) | $(GENDIR)
	@$(call _makefw_generated_start,$(@F),$(call _makefw_generated_config,$(BISON),$(BISONFLAGS)))echo "bison $(BISONFLAGS) $<"
	$(BISON) -d $(BISONFLAGS) -o $@ $<
	@touch -c "$(@:.c=.h)" && $(call _makefw_generated_finish,$(@F))

$(GENDIR)/%.tab.h: $(GENDIR)/%.tab.c
	@test -f "$@"

# .l -> (flex) .lex.c
$(GENDIR)/%.lex.c: %.l $$(call _makefw_generated_prerequisite,$$*.lex.c,$$(call _makefw_generated_config,$$(FLEX),$$(FLEXFLAGS)),$(GENDIR)/$$*.lex.c) | $(GENDIR)
	@$(call _makefw_generated_start,$(@F),$(call _makefw_generated_config,$(FLEX),$(FLEXFLAGS)))echo "flex $(FLEXFLAGS) $<"
	$(FLEX) $(FLEXFLAGS) -o $@ $<
	@$(call _makefw_generated_finish,$(@F))
endef

# bison/flex の生成物は、obj/*.o の生成過程でだけ作られる中間ファイルと見なされ、
# GNU Make の既定では make の終了時に削除される。削除されると、サブディレクトリの
# オブジェクト収集 (bin_internal/filter_existing_source_objs.sh) が生成元のソースを見失い、
# リンクを行う親ディレクトリまでオブジェクトが届かない。
# 再生成の無駄も省けるため、明示的に残す。
.SECONDARY: $(GEN_TAB_C) $(GEN_TAB_H) $(GEN_LEX_C)

endif # GEN_TAB_C / GEN_LEX_C

ifneq ($(strip $(GENDIR_C)),)

# コンパイル結果を MAKEFW_EXTRA_OBJS へ合流させる。
# 実行体 / ライブラリのリンクは (Linux/Windows とも) SRCS_C から求めた既定の
# オブジェクト一覧とは別に MAKEFW_EXTRA_OBJS を明示的にリンク入力へ加える
# 仕組みを既に持つ (framework/makefw/makefiles/_ident.mk の _IDENT_MANIFEST_OBJ
# が同じ仕組みを使う先例)。GENDIR_OBJS は常に .o 拡張子で計算されるため、
# Windows では他のオブジェクトと同様に .obj へ変換する。
MAKEFW_EXTRA_OBJS += $(if $(PLATFORM_WINDOWS),$(patsubst %.o,%.obj,$(GENDIR_OBJS)),$(GENDIR_OBJS))

# GENDIR の C ソースをコンパイルする (SRCS_C の自動収集は経由しない)。
# 同一ディレクトリの .y に由来する .tab.h があれば、gen/*.c のコンパイル前に
# 揃える (flex 生成コードが #include "*.tab.h" するため)。
#
# 警告抑制について: flex/bison 自体が生成する .tab.c / .lex.c は上流ツールの
# 出力であり本リポジトリ側では改変できない。cJSON 等の外部 OSS 取り込みと同様に
# (see: app/cjson/makepart.mk)、生成コードに起因する警告に限り例外的に抑制する。
# GENDIR_EXTRA_C 経由でアプリが自前生成する .c (flex/bison 由来ではない) は、
# アプリ側のコード品質に責任があるため、ここでの抑制対象に含めない。
ifdef PLATFORM_LINUX
MAKEFW_FLEXBISON_WARN_SUPPRESS := -Wno-conversion -Wno-sign-conversion -Wno-sign-compare -Wno-switch-default -Wno-switch-enum -Wno-padded

# 生成したソース 1 つへの指定。引数: $(1)=生成したソース
_makefw_generated_flags = $(CFLAGS) -I. -I$(GENDIR)$(if $(filter $(GEN_TAB_C) $(GEN_LEX_C),$(1)), $(MAKEFW_FLEXBISON_WARN_SUPPRESS))

# 条件の比較に前提条件の 2 段階の展開を使うため、makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、
# .SECONDEXPANSION の宣言の後に $(eval) で規則にする。
# 始めた時刻は、オブジェクトと同じファイル システムに書いた印のファイル (.started) の更新時刻から得る。
define generated_source_compile_rule
$$(OBJDIR)/%.o: $$(GENDIR)/%.c $$(OBJDIR)/%.d $$(GEN_TAB_H) $$$$(call _makefw_config_prerequisite,$$$$*.o,$$$$(call _makefw_compile_config,CC,$$$$(call _makefw_generated_flags,$$(GENDIR)/$$$$*.c))) | $$(OBJDIR)
	@echo "$$(CC) -I. -I$$(GENDIR) -c -o $$@ $$<"
	@: > "$$(OBJDIR)/$$(notdir $$<).started" && \
	$$(CC) $$(DEPFLAGS) $$(call _makefw_generated_flags,$$<) -c -o $$@ $$< && \
	python3 "$$(MAKEFW_HOME)/bin_internal/gcc_pch.py" record \
		--dep "$$(OBJDIR)/$$*.d" \
		--target "$$@" \
		--started "$$(OBJDIR)/$$(notdir $$<).started" \
		--workspace "$$(WORKSPACE_DIR)" \
		--config '$$(call _makefw_compile_config,CC,$$(call _makefw_generated_flags,$$<))'
endef
endif # PLATFORM_LINUX

# Windows: SRCS_C 由来の MSVC 一括コンパイル (_msvc_compile.mk) と同じ機構
# (_makefw_msvc_batches) を GENDIR のソースにも適用する。cl.exe は /Fo にディレクトリを
# 指定すればソース側のサブディレクトリを問わず基底ファイル名で .obj を出力するため、
# gen/ 配下のソースをそのまま渡せる。
ifdef PLATFORM_WINDOWS
MAKEFW_FLEXBISON_WARN_SUPPRESS := /wd4702

# ほかのソースと同じ判定 (ファイルの変化と、作ったときの条件) で、変化のあるソースだけをコンパイルする。
# ソースの一覧と条件のファイルはターゲットの名前から作るため、指定の違う 2 種類のソースを
# 別のターゲットに分ける。それぞれを、ほかのソースと同じ関数 (_makefw_msvc_batches) で組に分ける。
_MAKEFW_GENERATED_TOOL_FLAGS = $(CFLAGS) /I. /I$(GENDIR) $(MAKEFW_FLEXBISON_WARN_SUPPRESS)
_MAKEFW_GENERATED_EXTRA_FLAGS = $(CFLAGS) /I. /I$(GENDIR)
_MAKEFW_GENERATED_TOOL_CONFIG = $(call _makefw_compile_config,CC,$(_MAKEFW_GENERATED_TOOL_FLAGS))
_MAKEFW_GENERATED_EXTRA_CONFIG = $(call _makefw_compile_config,CC,$(_MAKEFW_GENERATED_EXTRA_FLAGS))
# 引数: $(1)=生成したソースの一覧、$(2)=作ったときの条件
_makefw_dirty_generated_srcs = $(filter $(call _find_dirty_srcs,$(1),$(OBJDIR)) $(call _makefw_config_changed_srcs,$(1),$(2)),$(1))
_MAKEFW_GENERATED_TOOL_DIRTY_EXPR = $(call _makefw_dirty_generated_srcs,$(GEN_TAB_C) $(GEN_LEX_C),$(_MAKEFW_GENERATED_TOOL_CONFIG))
_MAKEFW_GENERATED_EXTRA_DIRTY_EXPR = $(call _makefw_dirty_generated_srcs,$(GENDIR_EXTRA_C),$(_MAKEFW_GENERATED_EXTRA_CONFIG))
_MAKEFW_GENERATED_TOOL_DIRTY = $(call _makefw_eval_once,_MAKEFW_GENERATED_TOOL_DIRTY_CACHE,_MAKEFW_GENERATED_TOOL_DIRTY_EXPR)
_MAKEFW_GENERATED_EXTRA_DIRTY = $(call _makefw_eval_once,_MAKEFW_GENERATED_EXTRA_DIRTY_CACHE,_MAKEFW_GENERATED_EXTRA_DIRTY_EXPR)

_msvc_compile: _flex_bison_msvc_compile _generated_extra_msvc_compile
$(call _makefw_msvc_batches,_flex_bison_msvc_compile,$(GEN_TAB_C) $(GEN_LEX_C),_MAKEFW_GENERATED_TOOL_DIRTY,CC,_MAKEFW_GENERATED_TOOL_FLAGS,_MAKEFW_GENERATED_TOOL_CONFIG)
$(call _makefw_msvc_batches,_generated_extra_msvc_compile,$(GENDIR_EXTRA_C),_MAKEFW_GENERATED_EXTRA_DIRTY,CC,_MAKEFW_GENERATED_EXTRA_FLAGS,_MAKEFW_GENERATED_EXTRA_CONFIG)
$(_MAKEFW_BATCH_TARGETS__flex_bison_msvc_compile) $(_MAKEFW_BATCH_TARGETS__generated_extra_msvc_compile): $(GENDIR_C) $(GEN_TAB_H) | $(OBJDIR) $(OUTPUT_DIR)

# SRCS_C / SRCS_CPP 由来の一括コンパイルを、生成ソースとヘッダーの生成の後に行う。
# 一括コンパイルは obj ごとの規則を経由しないため、makepart.mk が obj へ付けた
# 生成ヘッダーへの依存 (例: obj/foo.obj: gen/foo_meta.h) は効かない。この順序づけがないと、
# 直列の make (-j1) では、生成より先に一括コンパイルが走り、生成ヘッダーを #include する
# ソースのコンパイルが失敗する (並列の make では、生成が先に終わるかどうかで結果が変わる)。
# 生成物の更新でソースの再コンパイルを引き起こさないよう、order-only にする
# (再コンパイルの要否は、一括コンパイルの側が /sourceDependencies で判定する)。
$(_MAKEFW_MSVC_COMPILE_TARGETS): | $(GENDIR_C) $(GEN_TAB_H)
endif # PLATFORM_WINDOWS

endif # GENDIR_C
