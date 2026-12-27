# TEST_SRCS / ADD_SRCS で引き込むソースを、カレント ディレクトリへ配置する規則
# Rules that place the sources imported by TEST_SRCS / ADD_SRCS into the current directory
#
# 前提: _collect_srcs.mk (LINK_SRCS / CP_SRCS / _MAKEFW_FORCED_LINK_TARGETS /
# _MAKEFW_FORCED_COPY_TARGETS / _MAKEFW_EDITED_COPY_TARGETS / _MAKEFW_PLACEMENT_RECORD_DIR /
# _MAKEFW_STALE_IMPORTS / _MAKEFW_EDITED_IMPORTS / _MAKEFW_DISCARDED_RECORDS) と
# prepare.mk (ICONV)、_flags.mk (OBJDIR) の後に include する。
# makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、この定義を共有する。

# 警告の文面で、関数の引数の区切りと区別するためのコンマ
_makefw_comma := ,

# 複数のレシピ行を組み立てるための改行
define _makefw_newline


endef

# 指定 (TEST_SRCS、ADD_SRCS) から外れた引き込みの片付け
# - 作ったままのコピーと、別のディレクトリの同じ名前のファイルを指すリンクを削除し、1 件ごとに表示する。
#   対応する <名前>.warn、.d、.ident、配置の記録も削除する。オブジェクトは残すが、対応するソースが
#   ないため、成果物には入らない (bin_internal/filter_existing_source_objs.sh)。
#   ソースを最後に削除し、途中で止まった場合は、次の make がもう一度片付ける。
# - 手で変更したコピーは、警告を表示して残す。記録を捨てるため、警告は 1 回だけになり、
#   次の make からは通常のソースとして扱う。
# - 削除に失敗した場合は make を止める。古いソースが入ったままの成果物を作らないためである。
# 配置、コンパイル、リンクより前に実行する。OBJDIR を順序だけの前提条件に持つ規則は、すべて後になる。
# 対象がないときは、規則も前提条件も加えない。
# 32 件ずつのレシピ行に分ける理由は、下の _makefw_clean_paths_chunked と同じである。
# Remove imports that are no longer listed in TEST_SRCS or ADD_SRCS before placement, compilation
# and linking. Copies edited by hand are kept as regular sources, with a one-time warning.
define _makefw_remove_stale_import
echo "INFO: Removing $$name (no longer listed in TEST_SRCS or ADD_SRCS)"; \
stem="$${name%.*}"; \
rm -f "$$name.warn" "obj/$$stem.d" obj/*/"$$stem.d" "obj/$$stem.ident" obj/*/"$$stem.ident" "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$$name.record" && \
rm -f "$$name" || exit 1
endef
define _makefw_warn_edited_import
printf '%s\n' "WARNING: $$name is no longer listed in TEST_SRCS or ADD_SRCS, but it was edited after it was generated; keeping it as a regular source in this directory." "         Delete it if it is not needed." >&2
endef
define _makefw_discard_record
rm -f "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$$name.record" || exit 1
endef
# 引数: $(1)=ファイル名の一覧、$(2)=1 件ごとの処理の変数名
_makefw_each_import = $(if $(strip $(1)),$(_makefw_newline)	@for name in $(wordlist 1,32,$(1)); do $($(2)); done$(call _makefw_each_import,$(wordlist 33,$(words $(1)),$(1)),$(2)))

ifneq ($(strip $(_MAKEFW_STALE_IMPORTS) $(_MAKEFW_DISCARDED_RECORDS)),)
.PHONY: _makefw_remove_stale_imports
_makefw_remove_stale_imports:
	$(call _makefw_each_import,$(_MAKEFW_STALE_IMPORTS),_makefw_remove_stale_import)$(call _makefw_each_import,$(_MAKEFW_EDITED_IMPORTS),_makefw_warn_edited_import)$(call _makefw_each_import,$(_MAKEFW_DISCARDED_RECORDS),_makefw_discard_record)

$(OBJDIR) $(notdir $(LINK_SRCS) $(CP_SRCS)) _build_main _test_build _clean_main _makefw_parent_artifact: | _makefw_remove_stale_imports

# 削除するソースと同じ名前で拡張子だけが違うソースがあると、同じオブジェクトの .d に、削除する
# ソースが前提条件として残っている。作り直すものとして扱い、オブジェクトを必ずコンパイルさせる。
# 削除するソースからコンパイルしないことは、コンパイルの規則の _makefw_reject_stale_source が決める。
$(_MAKEFW_STALE_IMPORTS): _makefw_remove_stale_imports ;
endif

# シンボリック リンク対象のソース ファイルをシンボリック リンク
# 以前の引き込み (コピーと、別のファイルを指すリンク) を置き換えるときは、対応するオブジェクトを
# 作り直させる。make はリンクの参照先の更新日時でオブジェクトの新旧を判定するため、何もしないと、
# 以前のコピー (フィルターや inject を反映した内容) や以前のリンク先から作ったオブジェクトが、
# 参照先より新しいものとして残り、再コンパイルされない。
# - オブジェクトにも _makefw_force_placement を前提条件として加え、同じビルドで必ず再コンパイルさせる
#   (下の foreach)。レシピでの削除だけでは、make が実行の前に調べたオブジェクトの状態を
#   使い続けるため、同じビルドでは再コンパイルされない。
# - リンクを作る前にオブジェクトを削除する。リンクを作った後にビルドが止まっても、
#   次のビルドでオブジェクトがないため再コンパイルされる。
# Create symbolic links for LINK_SRCS
# When a leftover copy is replaced by a link, the object built from the copy must be rebuilt:
# make compares the object with the link target, which is older than the object.
# The object gets the forced prerequisite (rebuilt in the same run) and is removed before the
# link is created (rebuilt in the next run even if this run stops after the link was created).
define generate_link_src_rule
$(1): $(if $(filter $(1),$(_MAKEFW_FORCED_LINK_TARGETS)),_makefw_force_placement)
	$(if $(filter $(1),$(_MAKEFW_FORCED_LINK_TARGETS)),rm -f "$(OBJDIR)/$(basename $(1)).o" && )ln -sf $(2) $(1)
endef

# ファイルごとの依存関係を動的に定義
# ただし、from, to が同じになる場合 (一般的には makefile の定義ミス) はスキップ
# Dynamically define file-by-file dependencies
$(foreach link_src,$(LINK_SRCS), \
    $(if \
        $(filter-out $(notdir $(link_src)),$(link_src)), \
        $(eval $(call generate_link_src_rule,$(notdir $(link_src)),$(link_src))) \
    ) \
)
$(foreach link_name,$(_MAKEFW_FORCED_LINK_TARGETS),$(eval $(OBJDIR)/$(basename $(link_name)).o: _makefw_force_placement))

# 作り直しが必要な引き込みを置き換えるため、配置の規則を必ず実行させる
# 対象は解析時に _collect_srcs.mk が検出する。解析時はファイルを変更せず、
# 置き換えはレシピの中だけで行うため、make -n でファイルは変わらない。
# Force placement rules to run so that imports that need regeneration are replaced.
# They are detected at parse time by _collect_srcs.mk; files are changed only in recipes,
# so make -n never modifies files.
.PHONY: _makefw_force_placement
_makefw_force_placement:

# コピー対象のソース ファイルをコピーして
# 1. フィルター処理をする
# 2. inject 処理をする
# 3. 配置の記録を書く
# 記録に書くコピー元とフィルター ファイルの更新日時とサイズは、コピーを始める前に調べる。
# コピーの途中で変わったコピー元を、次の make で見つけるためである。
# 先頭でコピー先と記録を削除する。コピー先が以前の引き込みのリンクの場合に、
# cp が同じファイルと判定して失敗することと、フィルターのリダイレクトがリンクを辿って
# コピー元を書き換えることを防ぐ。記録は、生成が最後まで成功したときだけ残す。
# コピーの更新日時は生成した時刻にする (cp -p を使わない)。作り直したコピーを、
# 以前のコピーから作ったオブジェクトより新しくして、必ず再コンパイルさせるため。
# 記録は 1 コピーにつき 1 ファイルとし、並列実行で書き込みが競合しないようにする。
# 記録の形式は bin_internal/placement_scan.sh と対で保つ。
# inject の結合では、コピーが改行で終わっていない場合だけ改行を補い、空行 1 行をはさんで結合の行を加える。
# レシピの中でシェルが展開する $ は 4 個書く ($(call) と、$(eval) が読み込んだレシピの実行時の
# 2 回の展開を経て、シェルへ $ が 1 個渡る)。
# Copy target source files, then apply filter processing and inject, then write the placement record
# The destination and its record are removed first: if the destination is a leftover link, cp would
# fail as "same file" and the filter redirect would follow the link and overwrite the source.
# The copy gets the generation time (no cp -p) so that it is newer than objects built from the old copy.
define generate_cp_src_rule
$(1): $(2) $(call _makefw_kept_file,$(1).filter.sh) $(call _makefw_kept_file,$(basename $(1)).inject$(suffix $(1))) $(filter $(1).filter.sh,$(notdir $(LINK_SRCS))) $(filter $(basename $(1)).inject$(suffix $(1)),$(notdir $(LINK_SRCS))) $(if $(filter $(1),$(_MAKEFW_FORCED_COPY_TARGETS)),_makefw_force_placement)
	@$(if $(filter $(1),$(_MAKEFW_EDITED_COPY_TARGETS)),printf '%s\n' "WARNING: $(1) was edited after it was generated; regenerating it from $(2)." "         Edit the source$(_makefw_comma) $(basename $(1)).inject$(suffix $(1)) or $(1).filter.sh instead." >&2;) \
	rm -f $(1) "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$(1).record" || exit 1; \
	makefw_filter=absent; \
	makefw_inject=absent; \
	makefw_source_stat=$$$$(stat -c '%Y %s' -- $(2)) || exit 1; \
	makefw_filter_stat=; \
	if [ -f "$(1).filter.sh" ]; then \
		makefw_filter=present; \
		makefw_filter_stat=$$$$(stat -c '%Y %s' -- "$(1).filter.sh") || exit 1; \
		echo "cat $(2) | sh -e $(1).filter.sh > $(1)"; \
		cat $(2) | sh -e $(1).filter.sh > $(1) || exit 1; \
		diff $(2) $(1) | $(ICONV) || true; \
	else \
		echo "cp $(2) $(1)"; \
		cp $(2) $(1) || exit 1; \
	fi; \
	if [ -f "$(basename $(1)).inject$(suffix $(1))" ]; then \
		makefw_inject=present; \
		if [ "$$$$(tail -c 1 $(1) | od -An -tx1)" != " 0a" ]; then \
			echo "echo \"\" >> $(1)"; \
			echo "" >> $(1); \
		fi; \
		echo "echo \"\" >> $(1)"; \
		echo "" >> $(1); \
		echo "echo \"/* Inject from test framework */\" >> $(1)"; \
		echo "/* Inject from test framework */" >> $(1); \
		echo "echo \"#ifdef _IN_TEST_SRC\" >> $(1)"; \
		echo "#ifdef _IN_TEST_SRC" >> $(1); \
		echo "echo \"#include \"$(basename $(1)).inject$(suffix $(1))\"\" >> $(1)"; \
		echo "#include \"$(basename $(1)).inject$(suffix $(1))\"" >> $(1); \
		echo "echo \"#endif // _IN_TEST_SRC\" >> $(1)"; \
		echo "#endif // _IN_TEST_SRC" >> $(1); \
	fi; \
	[ -d "$(_MAKEFW_PLACEMENT_RECORD_DIR)" ] || mkdir -p "$(_MAKEFW_PLACEMENT_RECORD_DIR)" || exit 1; \
	{ printf '%s\n' "makefw-placement 1" "source $(2)" "inject $$$$makefw_inject" "filter $$$$makefw_filter" "$$$$makefw_source_stat" && \
	  stat -c '%Y %s' -- $(1) && \
	  { [ -z "$$$$makefw_filter_stat" ] || printf '%s\n' "$$$$makefw_filter_stat"; }; } > "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$(1).record" \
	  || { rm -f "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$(1).record"; exit 1; }
endef

# ファイルごとの依存関係を動的に定義
# Dynamically define file-by-file dependencies
$(foreach cp_src,$(CP_SRCS),$(eval $(call generate_cp_src_rule,$(notdir $(cp_src)),$(cp_src))))

# 引き込んだソースなどの多数のパスを削除するレシピを、32 語ずつの複数のレシピ行に分けて組み立てる。
# 1 行に展開すると、Windows では MSYS の sh.exe が約 8,186 文字を超える -c の文字列を切り詰め
# (MSYS 3.6.10 で実測)、後ろのパスが削除されないまま残るため。
# レシピ行ごとに先頭の - を付け、失敗しても clean を続ける。
# 引数: $(1)=削除するパスの一覧
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
# Build a removal recipe as multiple lines of up to 32 words each (MSYS truncates long -c arguments).
_makefw_clean_paths_chunked = $(if $(strip $(1)),-rm -rf $(wordlist 1,32,$(1))$(if $(word 33,$(1)),$(_makefw_newline)$(call _makefw_clean_paths_chunked,$(wordlist 33,$(words $(1)),$(1)))))
