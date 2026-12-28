# ビルド、テスト、文書の発行に必要な Python の版を確かめ、満たさなければ make を止める。
#
# makefile を読み込むときに確かめる。レシピで確かめると、確認の前にほかのレシピが動く場合があり、
# make -n では確認そのものが動かない。読み込むときに確かめれば、目標とオプションによらず、
# 何も実行しないうちに同じ動作で止まる。
#
# 最初の make が確かめた後は、環境変数 MAKEFW_PYTHON_CHECKED=1 を子の make へ渡し、確認を繰り返さない。
# VS Code の設定の同期のために設定だけを読み込む処理 (MAKEFW_SYNC_EVAL) では確かめない。
#
# 読み込む側の条件:
# - SHELL を代入する前に読み込む。Windows で make のシェルが bash になっていないことは、
#   SHELL の既定値に "/" がないことで見分ける。この場合は、確認のコマンドを実行できないため確かめない。
# - ほかの断片の定義を使わないため、_path_functions.mk より前でも読み込める。

# 必要な版。版の数値はこのファイルだけに書く。
_MAKEFW_PYTHON_REQUIRED := 3.12
_makefw_python_comma := ,

# 「名前:版」を、表示する文に変える。
_makefw_python_ng_text = $(firstword $(subst :, ,$(1))) $(if $(filter %:none,$(1)),を起動できません,は $(lastword $(subst :, ,$(1))) です)

ifndef MAKEFW_SYNC_EVAL
ifneq ($(MAKEFW_PYTHON_CHECKED),1)
ifneq ($(OS):$(findstring /,$(SHELL)),Windows_NT:)
    # 条件を満たさない名前を「名前:版」で返す。起動できない場合の版は none とする。
    # Windows の Python は改行を CRLF で書き出すため、改行を付けずに出力する。
    # see: https://docs.python.org/3/library/functions.html#open
    _MAKEFW_PYTHON_NG := $(shell for n in python3 python; do v=$$("$$n" -ES -c 'import sys; sys.stdout.write("%d.%d.%d" % sys.version_info[:3]); sys.exit(sys.version_info[:2] < ($(subst .,$(_makefw_python_comma) ,$(_MAKEFW_PYTHON_REQUIRED))))' 2>/dev/null) || echo "$$n:$${v:-none}"; done)
    ifneq ($(strip $(_MAKEFW_PYTHON_NG)),)
        $(foreach ng,$(_MAKEFW_PYTHON_NG),$(info ERROR: Python $(_MAKEFW_PYTHON_REQUIRED) 以降が必要です ($(call _makefw_python_ng_text,$(ng)))。))
        ifeq ($(OS),Windows_NT)
            $(info Windows では、devbin-win の Python を導入してください。)
        else
            $(info Oracle Linux 9 では、python3.12 か python3.14 を導入し、python3 と python で起動するようにしてください。)
        endif
        $(error Aborted.)
    endif
    export MAKEFW_PYTHON_CHECKED := 1
endif
endif
endif
