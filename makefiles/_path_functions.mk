# GNU Make の単語用関数はバックスラッシュで保護した空白も分割する。
# 単一パスは関数の内部だけ空白を符号化し、include の構文では空白をエスケープする。
# see: https://www.gnu.org/software/make/manual/html_node/File-Name-Functions.html
# see: https://www.gnu.org/software/make/manual/html_node/Include.html
_makefw_empty :=
_makefw_space := $(_makefw_empty) $(_makefw_empty)
_makefw_encode_path = $(subst $(_makefw_space),__MAKEFW_SPACE__,$(1))
_makefw_decode_path = $(subst __MAKEFW_SPACE__,$(_makefw_space),$(1))
_makefw_escape_path = $(subst $(_makefw_space),\$(_makefw_space),$(1))
_makefw_path_dir = $(call _makefw_decode_path,$(dir $(call _makefw_encode_path,$(1))))
_makefw_path_notdir = $(call _makefw_decode_path,$(notdir $(call _makefw_encode_path,$(1))))
# $(abspath) は長い語を黙って捨てるため使わず、_makefw_path_encoded_abspath (下記) で字句的に畳む。
_makefw_path_abspath = $(call _makefw_decode_path,$(call _makefw_path_encoded_abspath,$(call _makefw_encode_path,$(subst \,/,$(1)))))
_makefw_path_exists = $(wildcard $(call _makefw_escape_path,$(1)))

# 一覧を単一のコマンドへ展開せず、実体確認が必要なパスだけを個別に照合する。
# abspath だけでは、リンクや Windows の短い名前経由の同一ディレクトリを判定できない。
# see: https://www.gnu.org/software/bash/manual/html_node/Bash-Conditional-Expressions.html
_makefw_shell_quote = '$(subst ','"'"',$(1))'
_makefw_source_lexical_local = $(if $(findstring ../,$(1)),,$(findstring |$(call _makefw_path_abspath,$(CURDIR))|,|$(call _makefw_path_abspath,$(call _makefw_path_dir,$(1)))|))
_makefw_source_directory_probe = $(shell if ! cd -- $(call _makefw_shell_quote,$(call _makefw_path_dir,$(1))) 2>/dev/null; then printf missing; elif [ . -ef $(call _makefw_shell_quote,$(CURDIR)) ]; then printf local; else printf external; fi)
_makefw_source_directory_checked = $(if $(filter local external missing,$(1)),$(1),$(error Failed to classify source directory: $(2)))
_makefw_source_directory_kind = $(if $(call _makefw_source_lexical_local,$(1)),local,$(call _makefw_source_directory_checked,$(call _makefw_source_directory_probe,$(1)),$(1)))
# シェル内の glob で走査するため、ソース一覧をプロセスの引数へ展開しない。
_makefw_source_link_scan = $(shell for makefw_src in ./* ./.[!.]* ./..?*; do if [ -L "$$makefw_src" ]; then printf '%s\n' "$$makefw_src"; fi; done; printf '__MAKEFW_LINK_SCAN_OK__')
_makefw_source_link_names = $(if $(filter __MAKEFW_LINK_SCAN_OK__,$(1)),$(filter-out __MAKEFW_LINK_SCAN_OK__,$(1)),$(error Failed to inspect source links))
# 同じ参照先ディレクトリの実体確認を、ソースの数だけ繰り返さない。
_makefw_source_dirs_of_kind = $(foreach dir,$(sort $(dir $(1))),$(if $(filter $(2),$(call _makefw_source_directory_kind,$(dir).makefw_probe)),$(dir)))
_makefw_sources_in_dirs = $(foreach src,$(1),$(if $(filter $(dir $(src)),$(2)),$(src)))
_makefw_clean_external_sources = $(sort $(notdir $(call _makefw_sources_in_dirs,$(TEST_SRCS) $(ADD_SRCS),$(call _makefw_source_dirs_of_kind,$(TEST_SRCS) $(ADD_SRCS),external))))

# Windows でソースを開くパスの長さを、make の関数だけで数える (解析のたびにプロセスを起動しない)。
# make には文字数を数える関数がないため、各文字の後ろに空白を入れて語の数を数える。
# 数える文字は ASCII に限る。Windows の配置先は ASCII に限られる (docs/path-restrictions.md)。
# 一覧にない文字は前後の文字と同じ語になり、少なく数えられる。
_makefw_length_chars := a b c d e f g h i j k l m n o p q r s t u v w x y z \
	A B C D E F G H I J K L M N O P Q R S T U V W X Y Z 0 1 2 3 4 5 6 7 8 9 \
	/ . - _ : ~ + = @ ! ' & [ ] { } ^ ; % ` , ( ) \#
# 引数: $(1)=文字列、$(2)=残りの文字の一覧
_makefw_length_split = $(if $(2),$(call _makefw_length_split,$(subst $(firstword $(2)),$(firstword $(2)) ,$(1)),$(wordlist 2,$(words $(2)),$(2))),$(1))
# 符号化済みのパスを、1 文字を 1 語とする一覧にする。符号化した空白は 1 文字として数える。
_makefw_path_chars = $(call _makefw_length_split,$(subst __MAKEFW_SPACE__,_,$(1)),$(_makefw_length_chars))

# 長いパスを宣言していないプロセス (make.exe、cl.exe、link.exe) は、開くパスの長さ
# (相対パスは作業ディレクトリと \ で連結した長さ) が 260 文字以上になると、ファイルを開けない。
# make は前提条件を見つけられず「No rule to make target」で止まり、原因が分からない。
# see: https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation
# $(1): ソースのパス 1 つ。開くパス (符号化済み) を返す。
_makefw_source_open_path = $(if $(call _makefw_path_is_absolute,$(1)),$(1),$(call _makefw_encode_path,$(CURDIR))/$(1))
# $(1): 開くパス (符号化済み)、$(2): その文字の一覧。260 文字以上なら「パス (長さ characters)」を返す。
_makefw_long_source_entry = $(if $(word 260,$(2)),$(call _makefw_decode_path,$(1)) ($(words $(2)) characters))
# $(1): ソースの一覧。開くパスが 260 文字以上のソースを、パスと長さの表示の形で返す。
_makefw_long_source_paths = $(strip $(foreach src,$(1),$(call _makefw_long_source_entry,$(call _makefw_source_open_path,$(src)),$(call _makefw_path_chars,$(call _makefw_source_open_path,$(src))))))

# 設定ファイルで \ により保護した空白を、パス リストの分割前に符号化する。
# 保護のない空白は make が読み込んだ時点で区切りと区別できないため、検出できない。
_makefw_encode_escaped_spaces = $(subst \$(_makefw_space),__MAKEFW_SPACE__,$(1))
_makefw_unescape_path = $(subst \$(_makefw_space),$(_makefw_space),$(1))

# 符号化済みのパスを、CURDIR からの相対パスへ make の関数だけで変換する。
# 解析のたびに bash と realpath を起動すると、Windows では 1 回あたり 0.5 [s] 前後かかる。
# 相対パスにするのはワークスペース内のパスだけとし、外のパスは絶対パスのまま返す。
# 先頭の要素が CURDIR と一致しない場合 (別ドライブなど) も絶対パスのまま返す。
# 要素の比較は区切り文字 | で囲んだ完全一致とし、filter の % の解釈を避ける。
_makefw_path_same_head = $(and $(firstword $(1)),$(firstword $(2)),$(findstring |$(firstword $(1))|,|$(firstword $(2))|))
_makefw_path_rest = $(wordlist 2,$(words $(1)),$(1))
_makefw_path_rest_base = $(if $(call _makefw_path_same_head,$(1),$(2)),$(call _makefw_path_rest_base,$(call _makefw_path_rest,$(1)),$(call _makefw_path_rest,$(2))),$(1))
_makefw_path_rest_target = $(if $(call _makefw_path_same_head,$(1),$(2)),$(call _makefw_path_rest_target,$(call _makefw_path_rest,$(1)),$(call _makefw_path_rest,$(2))),$(2))
_makefw_path_join_relative = $(or $(subst $(_makefw_space),/,$(strip $(patsubst %,..,$(1)) $(2))),.)
_makefw_path_relative_from = $(if $(call _makefw_path_same_head,$(1),$(2)),$(call _makefw_path_join_relative,$(call _makefw_path_rest_base,$(1),$(2)),$(call _makefw_path_rest_target,$(1),$(2))),$(3))
_makefw_path_relative_abs = $(call _makefw_path_relative_from,$(subst /, ,$(call _makefw_encode_path,$(CURDIR))),$(subst /, ,$(1)),$(1))
_makefw_path_in_workspace = $(or $(if $(WORKSPACE_DIR),,1),$(filter $(call _makefw_encode_path,$(WORKSPACE_DIR))/%,$(1)/))
_makefw_path_relative_in_workspace = $(if $(call _makefw_path_in_workspace,$(1)),$(call _makefw_path_relative_abs,$(1)),$(1))

# Windows で、ワークスペースのパスが空白を含まない場合は、ビルドのパス (INCDIR、SYSTEM_INCDIR、
# LIBSDIR、TEST_SRCS、ADD_SRCS、テストの include_override) のワークスペース内のパスも、
# . と .. を畳んだ絶対パスのまま渡す。
# 長いパスを宣言していないプロセス (make.exe、cl.exe、link.exe) は、相対パスを作業ディレクトリと
# 連結した、.. を畳む前の長さが 260 文字以上になると、ファイルを開けない。
# 畳んだ絶対パスの長さは、連結した長さを上回らない。
# 空白を含むワークスペースでは、make の単語の区切りと区別するため相対パスのままとする。
# see: https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation
_makefw_path_keep_absolute = $(and $(PLATFORM_WINDOWS),$(if $(findstring __MAKEFW_SPACE__,$(call _makefw_encode_path,$(WORKSPACE_DIR))),,1))
# 符号化済みの絶対パスを、ビルドのパスの形にする。$(2) が空でなければビルドのパスとして扱う。
_makefw_path_build_form = $(if $(and $(2),$(_makefw_path_keep_absolute)),$(1),$(call _makefw_path_relative_in_workspace,$(1)))
_makefw_path_is_absolute = $(or $(filter /%,$(1)),$(findstring :/,$(1)))

# 符号化済みの絶対パスの . と .. を、make の関数だけで字句的に畳む。
# GNU make の $(abspath) は、PATH_MAX 以上の長さの語を黙って捨てる (mingw の make では 260)。
# 空白の符号化で長くなった語や、../ を含む長い相対パスが消え、ADD_SRCS などが空のまま進む。
# see: https://git.savannah.gnu.org/cgit/make.git/tree/src/function.c?h=4.4.1 (func_abspath)
# ルートは /、// (UNC。サーバー名と共有名も残す)、ドライブ (C:) とし、ルートより上へ戻る .. は
# $(abspath) と同じくルートで止める。. は先に除き、.. があるときだけ要素を順にたどる。
# 引数: $(1)=処理済みの要素、$(2)=残りの要素
_makefw_path_drop_last = $(wordlist 2,$(words $(1)),. $(1))
_makefw_path_collapse = $(if $(2),$(call _makefw_path_collapse,$(if $(findstring |$(firstword $(2))|,|..|),$(call _makefw_path_drop_last,$(1)),$(1) $(firstword $(2))),$(call _makefw_path_rest,$(2))),$(1))
_makefw_path_collapse_dots = $(if $(filter ..,$(1)),$(strip $(call _makefw_path_collapse,,$(1))),$(1))
_makefw_path_join = $(subst $(_makefw_space),/,$(strip $(1)))
_makefw_path_root_unc = $(if $(filter //%,$(1)),$(wordlist 1,2,$(2)))
_makefw_path_root_drive = $(if $(filter /%,$(1)),,$(if $(findstring :,$(firstword $(2))),$(firstword $(2))))
_makefw_path_lexical_join = $(if $(filter //%,$(1)),//$(call _makefw_path_join,$(2) $(3)),$(if $(filter /%,$(1)),/$(call _makefw_path_join,$(3)),$(if $(2),$(2)/$(call _makefw_path_join,$(3)),$(call _makefw_path_join,$(3)))))
_makefw_path_lexical_split = $(call _makefw_path_lexical_join,$(1),$(2),$(call _makefw_path_collapse_dots,$(filter-out .,$(wordlist $(words x $(2)),$(words $(3)),$(3)))))
_makefw_path_lexical_abspath = $(call _makefw_path_lexical_split,$(1),$(or $(call _makefw_path_root_unc,$(1),$(subst /, ,$(1))),$(call _makefw_path_root_drive,$(1),$(subst /, ,$(1)))),$(subst /, ,$(1)))
_makefw_path_abspath_error = $(error Failed to resolve an absolute path: $(call _makefw_decode_path,$(1)))
_makefw_path_encoded_abspath = $(if $(strip $(1)),$(or $(call _makefw_path_lexical_abspath,$(if $(call _makefw_path_is_absolute,$(1)),$(1),$(call _makefw_encode_path,$(CURDIR))/$(1))),$(call _makefw_path_abspath_error,$(1))))

# 正規化後も空白が残るパスは、ビルド グラフやコマンドで分割されるため使えない。
# Windows では 8.3 形式の短い名前を試す。短い名前はボリュームの設定で生成されない場合があり、
# 存在しないパスにも付かないため、得られなければ Linux と同じく停止する。
# see: https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/fsutil-8dot3name
_makefw_path_space_error = $(error $(if $(2),$(2): )path contains spaces$(if $(PLATFORM_WINDOWS), and no 8.3 short name is available): $(call _makefw_decode_path,$(1)). Spaces are supported only in the workspace location. See framework/makefw/docs/makeparts.md)
_makefw_path_checked_short_name = $(if $(and $(1),$(if $(findstring __MAKEFW_SPACE__,$(1)),,1)),$(1),$(call _makefw_path_space_error,$(2),$(3)))
_makefw_path_short_name = $(call _makefw_path_checked_short_name,$(call _makefw_encode_path,$(shell cygpath -s -m "$(call _makefw_decode_path,$(call _makefw_path_encoded_abspath,$(1)))" 2>/dev/null)),$(1),$(2))
_makefw_path_without_space = $(if $(findstring __MAKEFW_SPACE__,$(1)),$(if $(PLATFORM_WINDOWS),$(call _makefw_path_short_name,$(1),$(2)),$(call _makefw_path_space_error,$(1),$(2))),$(1))

# Windows で MSYS 形式 (/d/...) が明示された場合だけ、cygpath を使う補助スクリプトへ委ねる。
# $(1): 符号化済みのパス 1 つ、$(2): エラー表示用の変数名 (省略可)
# $(3): 空でなければビルドのパス (_makefw_path_build_form) として扱う (省略可)
_makefw_normalize_encoded_path = $(call _makefw_path_without_space,$(if $(and $(PLATFORM_WINDOWS),$(filter /%,$(1))),$(call _makefw_encode_path,$(shell bash "$(MAKEFW_NORMALIZE_PATHS)" $(if $(and $(3),$(_makefw_path_keep_absolute)),,--relative) "$(call _makefw_decode_path,$(1))")),$(call _makefw_path_build_form,$(call _makefw_path_encoded_abspath,$(subst \,/,$(1))),$(3))),$(2))
# $(1): 単一のパス (空白は保護の有無を問わない)、$(2): エラー表示用の変数名 (省略可)
# $(3): 空でなければビルドのパスとして扱う (省略可)
_makefw_normalize_path = $(call _makefw_decode_path,$(call _makefw_normalize_encoded_path,$(call _makefw_encode_path,$(call _makefw_unescape_path,$(strip $(1)))),$(2),$(3)))

# make が試し実行 (-n) で動いているときだけ、空でない値を返す。file 関数で書くかどうかの判定などに使う。
# MAKEFLAGS の先頭の語は、1 文字のオプションがあるときだけ - で始まらない。
# - で始まる語を除き、-Oline や -Iinclude などの値に含まれる n を、-n と区別する。
# see: https://www.gnu.org/software/make/manual/html_node/Options_002fRecursion.html
# see: https://www.gnu.org/software/make/manual/html_node/Testing-Flags.html
_makefw_dry_run = $(findstring n,$(filter-out -%,$(firstword $(MAKEFLAGS))))

# 値を変数の定義としてファイルに保存し、次の make で読み直して比べるための符号化。
# リンクの構成 (_link_objects.mk)、コンパイルと生成の条件 (_compile_conditions.mk)、
# .gitignore に書いた一覧 (_gitignore.mk) の保存に使う。
# % を先に保護し、Make の再読取で意味が変わらない表現へ変換する。
# strip/sort は引数内の空白やリンク順を変えるため使用しない。
_makefw_link_empty :=
_makefw_link_space := $(_makefw_link_empty) $(_makefw_link_empty)
_makefw_link_hash := \#
_makefw_link_dollar := $$
define _makefw_link_newline


endef
_makefw_link_tab := $(_makefw_link_empty)	$(_makefw_link_empty)
_makefw_link_encode = $(subst $(_makefw_link_newline),%0A,$(subst $(_makefw_link_tab),%09,$(subst $(_makefw_link_space),%20,$(subst |,%7C,$(subst ',%27,$(subst ",%22,$(subst $(_makefw_link_hash),%23,$(subst $(_makefw_link_dollar),%24,$(subst \,%5C,$(subst %,%25,$(1)))))))))))

# 2 つの値が同じなら、空でない値を返す。値の全体を区切り文字 | で囲み、互いに含むことで判定する。
# filter と異なり、% と空白を特別に扱わない。
_makefw_same_value = $(and $(findstring |$(1)|,|$(2)|),$(findstring |$(2)|,|$(1)|))
