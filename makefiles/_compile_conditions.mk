# オブジェクトを作ったときの条件の記録と比較、テスト対象の判定
# Record and compare the conditions each object was compiled with; classify test sources
#
# 前提: _path_functions.mk (_makefw_link_encode、_makefw_same_value)、_collect_srcs.mk (TEST_SRCS)、
# _flags.mk (コンパイラの版) の後、かつ、_msvc_compile.mk より前に include する。
# CFLAGS などは、参照するときに展開する。ここより後で加わる指定も、条件に入る。
# makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、この定義を共有する。
#
# 条件は、オブジェクトごとの依存関係のファイル (.d) の末尾に、変数の定義として残す。
#   _MAKEFW_COMPILED_CONFIG_<オブジェクトのファイル名> := v1|compiler=...|version=...|env=...|flags=...
# 書き込むのは、Linux では gcc_pch.py の record、Windows では msvc_compile.ps1 である。
# make は .d を読み込むだけで前回の条件を得られるため、比較のためのプロセスを起動しない。
# 記録のないオブジェクトは、条件が違うものとして扱う。
# IDENT の一覧のオブジェクト (_ident_manifest) だけは、_ident.mk が make の file 関数で書き込む。

# テスト対象 (TEST_SRCS) かどうかは、ファイル名の完全一致で判定する。
# 引数: $(1)=ソースのファイル名 (複数可)。テスト対象の名前だけを返す。
_MAKEFW_TEST_SOURCE_NAMES := $(notdir $(TEST_SRCS))
_makefw_is_test_source = $(filter $(_MAKEFW_TEST_SOURCE_NAMES),$(1))

# ソース 1 つへの指定。引数: $(1)=フラグの変数名 (CFLAGS / CXXFLAGS)、$(2)=ソースのファイル名
_makefw_source_flags = $(if $(call _makefw_is_test_source,$(2)),$($(1)_TEST) -D_IN_TEST_SRC,$($(1)))

# 指定と同じ働きをする環境変数。環境変数の値に含まれる $ を展開しないように、value で読む。
# see: https://gcc.gnu.org/onlinedocs/cpp/Environment-Variables.html
# see: https://learn.microsoft.com/en-us/cpp/build/reference/cl-environment-variables
_MAKEFW_COMPILE_ENV_NAMES := $(if $(PLATFORM_WINDOWS),CL _CL_ INCLUDE,CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH)
_MAKEFW_COMPILE_ENV := $(subst $(_makefw_space),;,$(foreach name,$(_MAKEFW_COMPILE_ENV_NAMES),$(name)=$(call _makefw_link_encode,$(value $(name)))))

# コンパイラの版。Windows では、ツールセットの版を含む cl.exe のパスを使う。
_makefw_compiler_version = $(if $(PLATFORM_WINDOWS),$(MAKEFW_CL_PATH),$(_MAKEFW_COMPILER_VERSION_$(1)))

# 並列数 (/MP<数>) は成果物の内容を変えないため、比較から除く。
_makefw_config_flags = $(if $(PLATFORM_WINDOWS),$(subst $(MAKEFW_CL_MPFLAG),/MP,$(1)),$(1))

# 条件の 1 行。空白を含まない。引数: $(1)=コンパイラの変数名 (CC / CXX)、$(2)=指定
_makefw_compile_config = v1|compiler=$(call _makefw_link_encode,$($(1)))|version=$(call _makefw_link_encode,$(call _makefw_compiler_version,$(1)))|env=$(_MAKEFW_COMPILE_ENV)|flags=$(call _makefw_link_encode,$(call _makefw_config_flags,$(2)))

# 前回の条件と同じなら、空でない値を返す。引数: $(1)=オブジェクトのファイル名、$(2)=今回の条件
_makefw_config_unchanged = $(call _makefw_same_value,$(_MAKEFW_COMPILED_CONFIG_$(1)),$(2))

# Linux の規則に足す前提条件。条件が違うときだけ、必ず実行させるターゲットを返す。
# 引数: $(1)=オブジェクトのファイル名、$(2)=今回の条件
_makefw_config_prerequisite = $(if $(call _makefw_config_unchanged,$(1),$(2)),,_makefw_compile_config_changed)
.PHONY: _makefw_compile_config_changed
_makefw_compile_config_changed: ;

# Linux のパターン規則を、指定から外れて片付けるソース (_collect_srcs.mk) に当てはめない。
# 規則の選択は片付けより先に行われるため、作れない前提条件を足して、別の拡張子の規則を選ばせる。
# 引数: $(1)=ソースのファイル名
# see: https://www.gnu.org/software/make/manual/html_node/Implicit-Rule-Search.html
_makefw_reject_stale_source = $(if $(filter $(1),$(_MAKEFW_STALE_IMPORTS)),_makefw_stale_source_is_not_compiled)

# Windows のソースの一覧から、前回と条件が違うものを返す。
# 引数: $(1)=ソースの一覧、$(2)=今回の条件 (一覧のソースに共通)
_makefw_config_changed_srcs = $(foreach src,$(1),$(if $(call _makefw_config_unchanged,$(basename $(notdir $(src))).obj,$(2)),,$(src)))

# これを前提条件に加えた規則は、必ず実行される。
.PHONY: _makefw_always_run
_makefw_always_run: ;

# flex、bison、mc.exe で生成するファイルの条件の記録と比較
# Record and compare the conditions each generated file was produced with
#
# 条件は、出力ごとの $(GENDIR)/<出力のファイル名>.condition.mk に、変数の定義として残す。
#   _MAKEFW_GENERATED_CONFIG_<出力のファイル名> := v1|tool=...|flags=...
# GENDIR は Windows のビルド構成の間で共有されるため、構成ごとに分かれる OBJDIR には置かない。
# 記録を使う規則は、_flex_bison_compile.mk と _resource_compile.mk にある。
# 記録は解析のときに読み込み、make の関数だけで比べる (プロセスを起動しない)。

# 記録のファイル。引数: $(1)=出力のファイル名 (複数可)
_makefw_generated_records = $(patsubst %,$(GENDIR)/%.condition.mk,$(1))

# 条件の 1 行。空白を含まない。引数: $(1)=コマンド、$(2)=指定
_makefw_generated_config = v1|tool=$(call _makefw_link_encode,$(1))|flags=$(call _makefw_link_encode,$(2))

# 生成の規則に足す前提条件。条件が前回と違うときと、出力が 1 つでもないときだけ、必ず実行させるターゲットを返す。
# 引数: $(1)=出力のファイル名、$(2)=今回の条件、$(3)=1 回の実行で作る出力の一覧
_makefw_generated_prerequisite = $(if $(and $(call _makefw_same_value,$(_MAKEFW_GENERATED_CONFIG_$(1)),$(2)),$(if $(filter-out $(wildcard $(3)),$(3)),,1)),,_makefw_always_run)

# 生成の前に記録を空にし、成功した後に新しい記録へ置き換える。
# 失敗した後や、途中で止めた後の make は、必ず生成し直す。
# file 関数は、レシピのシェルより前に実行される。make -n では書かない。
# 引数: $(1)=出力のファイル名、$(2)=今回の条件
# see: https://www.gnu.org/software/make/manual/html_node/File-Function.html
_makefw_generated_start = $(if $(_makefw_dry_run),,$(file >$(_makefw_generated_records),)$(file >$(_makefw_generated_records).expected,_MAKEFW_GENERATED_CONFIG_$(1) := $(2)))
_makefw_generated_finish = mv -f "$(_makefw_generated_records).expected" "$(_makefw_generated_records)"
