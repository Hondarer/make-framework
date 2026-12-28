# TEST_SRCS / ADD_SRCS で引き込むソースの名前を .gitignore に書く規則
# Rules that write the names of the sources imported by TEST_SRCS / ADD_SRCS to .gitignore
#
# 前提: _path_functions.mk、_collect_srcs.mk (CP_SRCS / LINK_SRCS)、_flags.mk (OBJDIR)、
# _should_skip.mk の後に include する。
# makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、この定義を共有する。
#
# makefw が作る .gitignore は、Git に登録しない。先頭に自分自身の名前 (/.gitignore) を書き、
# git status にも出さない。この行があるファイルを、makefw が作ったものと見なす。
# 解析のときに、行う処理を「書く」「消す」「何もしない」のどれかに決め、「書く」か「消す」の場合だけ規則を加える。
#   引き込むソースがある: .gitignore がない、保存した一覧と違う、clean を同じ make で実行する、のどれかなら書く。
#   引き込むソースがない: .gitignore に /.gitignore の行があれば消す。手書きの .gitignore は残す。
# The .gitignore written by makefw ignores itself and is not tracked by Git.
# Decide at parse time whether to write it, remove it, or leave it alone.

_MAKEFW_GITIGNORE_NAMES := $(sort $(notdir $(CP_SRCS) $(LINK_SRCS)))
_MAKEFW_GITIGNORE_SELF := /.gitignore

# .gitignore に書いた一覧を変数の定義として保存し、次の make の解析で今回の一覧と比べる。
# ワイルドカードで引き込むソースは、makefile を変えなくても増減するため、一覧自体を比べる。
# 先頭の v2 は、.gitignore の書き方の版である。書き方を変えるときは、版を変えて作り直させる。
# 名前は _makefw_link_encode で 1 つずつ符号化し、区切りの空白だけをそのまま残す。
# 一覧は obj の直下に置く。.gitignore はディレクトリに 1 つで、Windows のビルド構成
# (obj/<CRT>) の間で共有されるため、構成ごとの OBJDIR には置かない。構成ごとに置くと、
# 別の構成が .gitignore を書き換えたことを検出できない。obj は clean が丸ごと削除する。
# Save the list written to .gitignore as a variable definition and compare it at the next parse.
# The list lives directly in obj, shared by all Windows build configurations.
_MAKEFW_GITIGNORE_LIST_FILE := obj/.gitignore_list.mk
_MAKEFW_GITIGNORE_ACTION :=

ifneq ($(_MAKEFW_GITIGNORE_NAMES),)

# 保存した一覧はビルドの入力ではないため、MAKEFILE_LIST には残さない (_link_objects.mk と同じ)。
_MAKEFW_GITIGNORE_ENCODED := v2 $(foreach name,$(_MAKEFW_GITIGNORE_NAMES),$(call _makefw_link_encode,$(name)))
_MAKEFW_GITIGNORE_SAVED :=
_MAKEFW_GITIGNORE_MAKEFILE_LIST := $(MAKEFILE_LIST)
include $(wildcard $(_MAKEFW_GITIGNORE_LIST_FILE))
MAKEFILE_LIST := $(_MAKEFW_GITIGNORE_MAKEFILE_LIST)

# clean を同じ make で実行する場合は、解析の後に .gitignore が消えるため、必ず書く。
ifeq ($(wildcard .gitignore),)
_MAKEFW_GITIGNORE_ACTION := write
else ifneq ($(_MAKEFW_GITIGNORE_SAVED),$(_MAKEFW_GITIGNORE_ENCODED))
_MAKEFW_GITIGNORE_ACTION := write
else ifneq ($(filter clean _clean_main rebuild,$(MAKECMDGOALS)),)
_MAKEFW_GITIGNORE_ACTION := write
endif

else ifneq ($(wildcard .gitignore),)

# 行の完全一致で調べる。.gitignore があるときだけ、プロセスを 1 回起動する。
ifneq ($(shell grep -m 1 -xF '$(_MAKEFW_GITIGNORE_SELF)' .gitignore),)
_MAKEFW_GITIGNORE_ACTION := remove
endif

endif

ifneq ($(_MAKEFW_GITIGNORE_ACTION),)

.PHONY: _makefw_update_gitignore
ifneq ($(call should_skip,$(SKIP_BUILD)),true)
build _test_build: _makefw_update_gitignore
endif

endif

ifeq ($(_MAKEFW_GITIGNORE_ACTION),write)

# 一覧をシェルのコマンド行に展開せず、file 関数で書く。make -n では書かない。
# file 関数はレシピのシェルより前に実行されるため、別名で書き、.gitignore の置換の後に改名する。
# 先に保存すると、.gitignore の置換に失敗したときに、次の make が違いを検出できない。
# see: https://www.gnu.org/software/make/manual/html_node/File-Function.html
_makefw_write_gitignore_list = $(if $(_makefw_dry_run),,$(file >$(_MAKEFW_GITIGNORE_LIST_FILE).expected,_MAKEFW_GITIGNORE_SAVED := $(_MAKEFW_GITIGNORE_ENCODED)))

# 既存の .gitignore を読まず、一覧から直接生成して mv で置換する。並列のビルドや中断のときの競合と破損を防ぐ。
# .gitignore の一覧はレシピに展開せず、target-specific の export で環境変数として渡す。
# Windows では MSYS の sh.exe が約 8,186 文字を超える -c の文字列を切り詰め (MSYS 3.6.10 で実測)、
# .gitignore を作らずに次のコマンドへ進むため。
# see: https://sourceware.org/pipermail/cygwin/2014-May/215364.html
# obj は、その配下の (Linux では同じ) OBJDIR を作る規則で用意する。
_makefw_update_gitignore: export MAKEFW_IN_GITIGNORE = $(_MAKEFW_GITIGNORE_SELF) $(addprefix /,$(_MAKEFW_GITIGNORE_NAMES))
_makefw_update_gitignore: | $(OBJDIR)
	@$(_makefw_write_gitignore_list)tmp=$$(mktemp .gitignore.tmp.XXXXXX); \
	printf '%s\n' $$MAKEFW_IN_GITIGNORE > "$$tmp" \
		&& mv "$$tmp" .gitignore \
		&& mv "$(_MAKEFW_GITIGNORE_LIST_FILE).expected" "$(_MAKEFW_GITIGNORE_LIST_FILE)" \
		|| { rc=$$?; rm -f "$$tmp" "$(_MAKEFW_GITIGNORE_LIST_FILE).expected"; exit $$rc; }

# 引き込むソースの配置は、.gitignore の置換の後に行う (order-only)。無視されないソースがディレクトリに現れないようにする。
# Place imported files only after .gitignore is up to date (order-only prerequisite).
$(notdir $(CP_SRCS) $(LINK_SRCS)): | _makefw_update_gitignore

else ifeq ($(_MAKEFW_GITIGNORE_ACTION),remove)

_makefw_update_gitignore:
	rm -f .gitignore $(_MAKEFW_GITIGNORE_LIST_FILE)

endif

# clean で .gitignore を消すレシピ行。引き込んだソースを消した後に実行する。
# 先に消すと、途中で止めたときに、引き込んだソースが git status に出る。
_MAKEFW_CLEAN_GITIGNORE = @if grep -qxF '$(_MAKEFW_GITIGNORE_SELF)' .gitignore 2>/dev/null; then echo "rm -f .gitignore"; rm -f .gitignore; fi
