# TEST_SRCS / ADD_SRCS で引き込むソースの名前を .gitignore に書く規則
# Rules that write the names of the sources imported by TEST_SRCS / ADD_SRCS to .gitignore
#
# 前提: _path_functions.mk、_collect_srcs.mk (CP_SRCS / LINK_SRCS)、_flags.mk (OBJDIR)、
# _should_skip.mk の後、かつ、オブジェクトの依存関係 ($(DEPS)) の読み込みより前に include する。
# MAKEFILE_LIST を前提条件に使うため、$(DEPS) の後に include すると、コンパイルのたびに
# .gitignore を作り直してしまう。
# makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、この定義を共有する。

_MAKEFW_GITIGNORE_NAMES := $(sort $(notdir $(CP_SRCS) $(LINK_SRCS)))

ifneq ($(_MAKEFW_GITIGNORE_NAMES),)

# .gitignore に書いた一覧を変数の定義として保存し、次の make の解析で今回の一覧と比べる。
# ワイルドカードで引き込むソースは、makefile を変えなくても増減する。
# MAKEFILE_LIST の更新だけでは、この変化を検出できない。
# 名前は _makefw_link_encode で 1 つずつ符号化し、区切りの空白だけをそのまま残す。
# 保存した一覧はビルドの入力ではないため、MAKEFILE_LIST には残さない (_link_objects.mk と同じ)。
# 残すと、一覧の更新が、次の .gitignore の作り直しや IDENT の生成の契機になる。
# 一覧とスタンプは obj の直下に置く。.gitignore はディレクトリに 1 つで、Windows のビルド構成
# (obj/<CRT>) の間で共有されるため、構成ごとの OBJDIR には置かない。構成ごとに置くと、
# 別の構成が .gitignore を書き換えたことを検出できない。obj は clean が丸ごと削除する。
# Save the list written to .gitignore as a variable definition and compare it at the next parse.
# The list and the stamp live directly in obj, shared by all Windows build configurations.
_MAKEFW_GITIGNORE_LIST_FILE := obj/.gitignore_list.mk
_MAKEFW_GITIGNORE_STAMP := obj/.gitignore_stamp
_MAKEFW_GITIGNORE_ENCODED := $(foreach name,$(_MAKEFW_GITIGNORE_NAMES),$(call _makefw_link_encode,$(name)))
_MAKEFW_GITIGNORE_SAVED :=
_MAKEFW_GITIGNORE_MAKEFILE_LIST := $(MAKEFILE_LIST)
include $(wildcard $(_MAKEFW_GITIGNORE_LIST_FILE))
MAKEFILE_LIST := $(_MAKEFW_GITIGNORE_MAKEFILE_LIST)

# 一覧をシェルのコマンド行に展開せず、file 関数で書く。make -n では書かない。
# file 関数はレシピのシェルより前に実行されるため、別名で書き、.gitignore の置換の後に改名する。
# 先に保存すると、.gitignore の置換に失敗したときに、次の make が違いを検出できない。
# MAKEFLAGS の先頭の語は、1 文字のオプションがあるときだけ - で始まらない。
# - で始まる語を除き、-Oline などの n を -n と区別する。
# see: https://www.gnu.org/software/make/manual/html_node/File-Function.html
# see: https://www.gnu.org/software/make/manual/html_node/Options_002fRecursion.html
_makefw_gitignore_dry_run = $(findstring n,$(filter-out -%,$(firstword $(MAKEFLAGS))))
_makefw_write_gitignore_list = $(if $(_makefw_gitignore_dry_run),,$(file >$(_MAKEFW_GITIGNORE_LIST_FILE).expected,_MAKEFW_GITIGNORE_SAVED := $(_MAKEFW_GITIGNORE_ENCODED)))

# .gitignore は CP_SRCS / LINK_SRCS の取り込みより前に原子的に再生成する。
# 既存 .gitignore を読まず、ターゲット一覧から直接生成して mv で置換することで、
# 並列ビルドや中断時の競合・破損を防ぎ、かつファイル配置前に ignore を反映できる。
# Atomically regenerate .gitignore before placing CP/LINK targets:
# write to a temp file and rename, so concurrent writers and partial writes are avoided
# and the ignore is in place before any imported file appears in the directory.
ifeq ($(call should_skip,$(SKIP_BUILD)),true)
else
build: $(_MAKEFW_GITIGNORE_STAMP)
endif

# 保存した一覧が今回の一覧と違うか、保存した一覧がない場合だけ、必ず作り直させる。
# Force regeneration only when the saved list differs from the current one or does not exist.
.PHONY: _makefw_gitignore_list_changed
_makefw_gitignore_list_changed: ;
ifneq ($(_MAKEFW_GITIGNORE_SAVED),$(_MAKEFW_GITIGNORE_ENCODED))
$(_MAKEFW_GITIGNORE_STAMP): _makefw_gitignore_list_changed
endif

# スタンプは、一覧が変わったときのほか、makepart.mk / makefile 群が更新されたときにも作り直す。
# .gitignore の作り方自体が変わった場合に反映するため、MAKEFILE_LIST を依存に置く。
# 一覧はレシピに展開せず、target-specific の export で環境変数として渡す。
# Windows では MSYS の sh.exe が約 8,186 文字を超える -c の文字列を切り詰め (MSYS 3.6.10 で実測)、
# .gitignore を作らずにスタンプだけが更新されるため。
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
# obj は、その配下の (Linux では同じ) OBJDIR を作る規則で用意する。
$(_MAKEFW_GITIGNORE_STAMP): export MAKEFW_IN_GITIGNORE = $(addprefix /,$(_MAKEFW_GITIGNORE_NAMES))
$(_MAKEFW_GITIGNORE_STAMP): $(foreach path,$(call _makefw_pack_path_roots,$(MAKEFILE_LIST)),$(call _makefw_escape_path,$(call _makefw_decode_path,$(path)))) | $(OBJDIR)
	@$(_makefw_write_gitignore_list)tmp=$$(mktemp .gitignore.tmp.XXXXXX); \
	printf '%s\n' $$MAKEFW_IN_GITIGNORE > "$$tmp" \
		&& mv "$$tmp" .gitignore \
		&& mv "$(_MAKEFW_GITIGNORE_LIST_FILE).expected" "$(_MAKEFW_GITIGNORE_LIST_FILE)" \
		|| { rc=$$?; rm -f "$$tmp" "$(_MAKEFW_GITIGNORE_LIST_FILE).expected"; exit $$rc; }
	@touch $@
# CP / LINK 対象ファイルの配置は .gitignore_stamp の完了後に行う (order-only)。
# Place imported files only after .gitignore_stamp is up to date (order-only prerequisite).
$(notdir $(CP_SRCS) $(LINK_SRCS)): | $(_MAKEFW_GITIGNORE_STAMP)

endif
