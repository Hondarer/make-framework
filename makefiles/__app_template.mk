# app 直下 makefile テンプレート
# app/makefile で使用する標準テンプレート
# 本ファイルの直接編集は禁止する。
_makefw_empty :=
_makefw_space := $(_makefw_empty) $(_makefw_empty)
_makefw_escape_path = $(subst $(_makefw_space),\$(_makefw_space),$(1))
MAKEFW_HOME := $(subst \,/,$(strip $(MAKEFW_HOME)))
ifeq ($(MAKEFW_HOME),)
    $(error MAKEFW_HOME is required. Export MAKEFW_HOME before running make)
endif
include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_path_functions.mk)

# Python の版の確認。SHELL の既定値を見るため、SHELL への代入より前に置く。
include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_python_check.mk)

# "#!/bin/bash" のスクリプトを "$(SHELL)" で起動すると shebang は使われない。
# make の既定は /bin/sh なので、ここで bash を指定する。
SHELL := /bin/bash

include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_parallel.mk)

APP_ORDER_RESOLVER = $(MAKEFW_HOME)/bin_internal/resolve_app_deps.sh
SUBDIRS := $(shell bash "$(APP_ORDER_RESOLVER)" --app-order)
_MAKEFW_APP_RUNNER_GOALS := default with-cov gen clean test quicktest doxy

# 並列実行 (-j) 時に複数 app の出力が交錯しないよう、通常はターゲット単位で出力同期する。
# ただしランナー経由ターゲットは run_ordered_subdir_target.sh が出力順序と進捗表示を制御するため、親 make では出力同期を付与しない。
# 呼び出し側が --output-sync を明示している場合はそれを尊重する。
# GNU Make 4.0+ が前提 (本リポジトリの最低要件と一致)。
ifeq ($(strip $(MAKECMDGOALS)),)
    _MAKEFW_APP_NEEDS_OUTPUT_SYNC :=
else ifneq ($(filter $(_MAKEFW_APP_RUNNER_GOALS),$(MAKECMDGOALS)),)
    _MAKEFW_APP_NEEDS_OUTPUT_SYNC :=
else
    _MAKEFW_APP_NEEDS_OUTPUT_SYNC := 1
endif
ifeq ($(_MAKEFW_APP_NEEDS_OUTPUT_SYNC),1)
ifeq ($(filter --output-sync%,$(MAKEFLAGS)),)
    MAKEFLAGS += --output-sync=recurse
endif
endif

TESTFW_BANNER = $(TESTFW_HOME)/bin_internal/banner.sh
CPP_PROPERTIES_SYNC = $(MAKEFW_HOME)/bin/sync_c_cpp_properties.sh
DOXY_WARN_FILES = $(addsuffix /doxy.warn,$(SUBDIRS)) $(foreach d,$(SUBDIRS),$(wildcard $(d)/doxy_*.warn))
MAKEFW_SUBDIR_MAKE_CMD := $(MAKE)
export MAKEFW_HOME

define APP_POST_BUILD_CHECKS
	cpp_sync_status=0; \
	printf 'INFO: Checking c_cpp_properties.json sync...\n'; \
	bash "$(CPP_PROPERTIES_SYNC)" --check || cpp_sync_status=$$?; \
	if [ $$cpp_sync_status -ne 0 ] && [ $$cpp_sync_status -ne 3 ]; then \
		exit $$cpp_sync_status; \
	fi; \
	printf 'INFO: c_cpp_properties.json sync check completed.\n'; \
	warn_files=$$(find . -type f -name '*.warn' ! -name 'doxy.warn' ! -name 'doxy_*.warn' -size +0 | sort); \
	if [ -n "$$warn_files" ]; then \
		printf '\n'; \
		bash "$(TESTFW_BANNER)" WARNING "\e[33m"; \
		printf '\n'; \
		first_warn=1; \
		for warn_file in $$warn_files; do \
			if [ $$first_warn -eq 0 ]; then \
				printf '\n'; \
			fi; \
			first_warn=0; \
			printf '\033[33m===== %s =====\033[0m\n' "$$warn_file"; \
			while IFS= read -r line || [ -n "$$line" ]; do \
				printf '\033[33m%s\033[0m\n' "$$line"; \
			done < "$$warn_file"; \
		done; \
	fi
endef

.DEFAULT_GOAL := default

.PHONY: submodule
submodule :
	@if [ ! -d "$(MAKEFW_HOME)" ] || [ ! -f "$(MAKEFW_HOME)/.git" ]; then \
		echo "ERROR: makefw submodule is not initialized."; \
		echo "Please run the following command to initialize submodules:"; \
		echo "  git submodule update --init --recursive"; \
		exit 1; \
	fi

.PHONY: default
default : submodule
    # 同時にビルドする app の数の上限は、既定では make の並列度と同じにする (MAKEFW_APP_BUILD_JOBS で変更できる)。
    # 明示の並列設定がなければ、runner が、使われていないコンパイルの予算を、起動できる app の数で分けて渡す。
    # 規則の正本は framework/makefw/docs/build-configurations.md の「並列ビルド」を参照する。
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	app_build_jobs=$${MAKEFW_APP_BUILD_JOBS:-$$jobs}; \
	if [ -z "$$app_build_jobs" ]; then app_build_jobs=1; fi; \
	$(call _MAKEFW_APP_BUDGET_SHELL) \
	MAKEFW_SUBDIR_MAKE="$(MAKEFW_SUBDIR_MAKE_CMD)" "$(SHELL)" \
		"$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" \
		--app-deps --silent-missing --echo-command --progress \
		$$app_budget_args "$$app_build_jobs" default $(SUBDIRS)
	@$(APP_POST_BUILD_CHECKS)

# with-cov は分析専用とし、prod/coverity.mk を持つ app と、それらが依存する (推移的) app だけを対象にする。
# 依存先の app は、生成ヘッダーやライブラリを供給するため、coverity.mk が無ければ prod だけを通常どおり make する。
# それ以外の app は make しない。実行時にだけ展開するため再帰展開 (=) にする。
_MAKEFW_WITH_COV_SUBDIRS = $(filter $(shell bash "$(APP_ORDER_RESOLVER)" --coverity-apps),$(SUBDIRS))

.PHONY: with-cov
with-cov : submodule
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	app_with_cov_jobs="$$jobs"; \
	if [ -z "$$app_with_cov_jobs" ]; then app_with_cov_jobs=1; fi; \
	$(call _MAKEFW_APP_BUDGET_SHELL) \
	with_cov_subdirs="$(_MAKEFW_WITH_COV_SUBDIRS)"; \
	if [ -z "$$with_cov_subdirs" ]; then \
		echo "INFO: Skipping with-cov (no app has prod/coverity.mk)"; \
	else \
		MAKEFW_SUBDIR_MAKE="$(MAKEFW_SUBDIR_MAKE_CMD)" "$(SHELL)" \
			"$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" \
			--app-deps --silent-missing --echo-command --progress \
			$$app_budget_args "$$app_with_cov_jobs" _makefw_with_cov_prod $$with_cov_subdirs; \
	fi
	@$(APP_POST_BUILD_CHECKS)

# gen は、各 app の prod 配下の生成ソースだけを作る (Doxygen の入力をフル ビルドなしでそろえる用途)。
# 自前でビルドした生成器が必要な app と、それらが依存する (推移的) app は prod を通常どおり make し、
# それ以外の app は生成だけを行う。対象の一覧は 1 回だけ解決し、MAKEFW_GEN_BUILD_APPS で各 app へ渡す。
# 該当が無いときも空の値を渡し、各 app が解決し直さないようにする。test はビルドしない。
.PHONY: gen
gen : submodule
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	app_gen_jobs="$$jobs"; \
	if [ -z "$$app_gen_jobs" ]; then app_gen_jobs=1; fi; \
	gen_build_apps=$$(bash "$(APP_ORDER_RESOLVER)" --gen-build-apps) || { \
		echo "ERROR: Failed to resolve apps that require a prod build for gen." >&2; \
		exit 1; \
	}; \
	gen_build_apps=$$(printf '%s' "$$gen_build_apps" | tr '\n' ' '); \
	MAKEFW_GEN_BUILD_APPS="$$gen_build_apps" \
	MAKEFW_SUBDIR_MAKE="$(MAKEFW_SUBDIR_MAKE_CMD)" "$(SHELL)" \
		"$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" \
		--app-deps --silent-missing --echo-command --progress \
		"$$app_gen_jobs" gen $(SUBDIRS)

.PHONY: clean
clean : submodule
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	app_clean_jobs="$$jobs"; \
	if [ -z "$$app_clean_jobs" ]; then app_clean_jobs=1; fi; \
	MAKEFW_SUBDIR_MAKE="$(MAKEFW_SUBDIR_MAKE_CMD)" "$(SHELL)" \
		"$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" \
		--app-deps --silent-missing --echo-command --progress \
		"$$app_clean_jobs" clean $(SUBDIRS)
	-find . -name "coverage.xml" -delete
	rm -f c_cpp_properties.warn
	rm -rf idir

.PHONY: test quicktest
test quicktest : submodule
    # 各 app の test を依存関係に従って並列ディスパッチしつつ、コンソール出力は
    # SUBDIRS の宣言順に揃える。leaf テスト実行は共有スロットで全体上限を守る。
    # 明示の並列設定がなければ、コンパイルの予算も各 app へ割り振る (正本: docs/build-configurations.md)。
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	if [ "$@" = "quicktest" ]; then export TESTFW_QUICKTEST=1; fi; \
	app_test_jobs=$${MAKEFW_APP_TEST_JOBS:-$$jobs}; \
	test_run_jobs=$${MAKEFW_TEST_RUN_JOBS:-$$jobs}; \
	$(call _MAKEFW_APP_BUDGET_SHELL) \
	MAKEFW_SUBDIR_MAKE="$(MAKE)" MAKEFW_TEST_RUN_JOBS="$$test_run_jobs" "$(SHELL)" \
		"$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" \
		--app-deps --silent-missing --echo-command --progress \
		$$app_budget_args "$$app_test_jobs" $@ $(SUBDIRS)
    # このフォルダー配下の coverage.xml をマージする
	-python "$(TESTFW_HOME)/bin_internal/cobertura_merge.py" . > /dev/null

.PHONY: doxy
doxy : submodule
	@for warn_file in $(DOXY_WARN_FILES); do \
		rm -f "$$warn_file"; \
	done
	@$(call _MAKEFW_RESOLVE_PARALLEL_SHELL) \
	app_doxy_jobs=$${MAKEFW_APP_DOXY_JOBS:-$$jobs}; \
	if [ -z "$$app_doxy_jobs" ]; then app_doxy_jobs=1; fi; \
	MAKEFW_SUBDIR_MAKE="$(MAKEFW_SUBDIR_MAKE_CMD)" "$(SHELL)" \
		"$(MAKEFW_HOME)/bin_internal/run_ordered_subdir_target.sh" \
		--app-deps --silent-missing --echo-command --progress \
		"$$app_doxy_jobs" doxy $(SUBDIRS); \
	doxy_status=$$?; \
	warn_files=$$(find . -mindepth 2 -maxdepth 2 -type f \( -name 'doxy.warn' -o -name 'doxy_*.warn' \) -size +0 | sort); \
	if [ -n "$$warn_files" ]; then \
		printf '\n'; \
		bash "$(TESTFW_BANNER)" WARNING "\e[33m"; \
		printf '\n'; \
		first_warn=1; \
		for warn_file in $$warn_files; do \
			if [ $$first_warn -eq 0 ]; then \
				printf '\n'; \
			fi; \
			first_warn=0; \
			printf '\033[33m===== %s =====\033[0m\n' "$$warn_file"; \
			while IFS= read -r line || [ -n "$$line" ]; do \
				printf '\033[33m%s\033[0m\n' "$$line"; \
			done < "$$warn_file"; \
		done; \
	fi; \
	exit $$doxy_status

.PHONY: $(SUBDIRS)
$(SUBDIRS) :
	@if [ -f $@/makefile ]; then \
		if [ -n "$(filter-out $(SUBDIRS),$(MAKECMDGOALS))" ]; then \
			echo $(MAKE) -C $@ $(filter-out $(SUBDIRS),$(MAKECMDGOALS)); \
			$(MAKE) -C $@ $(filter-out $(SUBDIRS),$(MAKECMDGOALS)) || exit 1; \
		else \
			echo $(MAKE) -C $@; \
			$(MAKE) -C $@ || exit 1; \
		fi; \
	else \
		:; # echo "Skipping directory '$@' (no makefile)"; \
	fi

# app 間の依存関係 (appdeps.mk の APP_DEPS) に基づき、並列ビルド (-j) 下でも
# 依存先 app の先行完了を保証する。1 段鎖ではなく実際の依存グラフを使うため、
# 依存関係のない app 同士は並列に実行できる (cplat を経由した複数 app の同時実行など)。
# Honor per-app dependencies (appdeps.mk APP_DEPS) under parallel make (-j):
# add order-only prerequisites along the actual dep graph so independent apps
# build/test in parallel.
define _MAKEFW_LOAD_APP_DEPS
APP_DEPS :=
-include $(1)/appdeps.mk
_MAKEFW_APP_DEPS_$(1) := $$(APP_DEPS)
endef
$(foreach d,$(SUBDIRS),$(eval $(call _MAKEFW_LOAD_APP_DEPS,$(d))))
APP_DEPS :=

$(foreach d,$(SUBDIRS),\
	$(foreach dep,$(_MAKEFW_APP_DEPS_$(d)),\
		$(if $(filter $(dep),$(SUBDIRS)),$(eval $(d): | $(dep)))))
