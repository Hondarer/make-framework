# make とコンパイラに割り当てる並列度を解決する共通処理。
# recipe 内で評価し、解決した CPU 予算を子 make へ引き継ぐ。
# 規則の正本は docs/build-configurations.md の「並列ビルド」を参照する。
#
# Windows の MSVC は、1 つのディレクトリのソースを MAKEFW_MSVC_SOURCES_PER_BATCH 個ずつの組に分け、
# 組ごとのターゲット (_msvc_compile_cpp_normal_1 など) が make -j の並列スロットを消費する (_msvc_compile.mk)。
# ソースの多いディレクトリでは、1 つのディレクトリだけで、すべてのスロットを使う。
# 単純に floor(CPU / make_j) を /MP に割り当てると、複数 app の並列ビルド時に
# 瞬間的な cl.exe プロセス数が想定を超え、メモリ不足を引き起こしやすい。
# そのため両 OS とも ceil(CPU / 2) をコンパイル予算とし、
# make 並列度と /MP・MSBuild -m の積がこの予算に収まるよう配分して、
# CPU 使用量とピーク時のメモリ圧力を下げている。
#
# app 直下の makefile (app/makefile) から並列実行する場合は、GNU make のジョブ サーバーを
# 採らず、runner が使われていないコンパイル予算を各 app へ割り振って環境変数
# MAKEFW_APP_COMPILE_BUDGET で渡す。MSVC の /MP と MSBuild の -m はジョブ サーバーの枠に
# 数えられず、Windows で上限を保証できないためである。
# see: https://www.gnu.org/software/make/manual/html_node/Job-Slots.html
# MAKEFW_APP_COMPILE_BUDGET は runner が子の app の make へ渡す内部のコンパイル予算であり、
# 指定された場合は ceil(CPU / 2) の代わりにこの値をコンパイル予算として使う。
# _MAKEFW_APP_BUDGET_SHELL は割り振り時に JOBS_EFFECTIVE / MAKEFW_CL_MP_JOBS /
# MAKEFW_MSBUILD_JOBS の export を外す。外さないと、子の app の make がこれらを
# 利用者指定とみなし、渡した MAKEFW_APP_COMPILE_BUDGET から並列度を解決し直さないためである。
# MAKEFW_CL_MP_JOBS を明示指定した場合はその値を優先する。
#
# runner は、app ごとの予算のファイルの場所を MAKEFW_APP_COMPILE_BUDGET_FILE で渡し、
# 空いた予算を途中で渡すときは、そのファイルへ新しい予算を 1 行追記する。
# ジョブ サーバーを持たない make (runner が起動した app の make と、-j1 で起動された make) は、
# 並列度を決めるたびにファイルを読み直し、改行で終わる行のうち形式が正しい最後の行の値を予算とする。
# 正しい行がない場合とファイルがない場合は MAKEFW_APP_COMPILE_BUDGET を使う。
# 読み直した make は、上位の make から引き継いだ -j1、JOBS_EFFECTIVE、MAKEFW_CL_MP_JOBS、
# MAKEFW_MSBUILD_JOBS を使わず、読み直した予算から並列度を解決し直す。
# これらは割り振りの下では利用者の指定ではなく、上位の make が起動時の予算から解決した値だからである。
# Windows の /MP と MSBuild の -m は make の起動ごとに決まるため、増えた予算は次に起動する make から効く。
# ジョブ サーバーを持つ make は、上位の make の並列度の中で動くため読み直さない。
# 読み直しは組み込みの read で行い、プロセスを起動しない。

ifndef _MAKEFW_PARALLEL_MK
_MAKEFW_PARALLEL_MK := 1

_MAKEFW_USER_SET_ORIGIN = $(filter command line environment environment override,$(1))
MAKEFW_HAS_USER_JOBS := $(if $(call _MAKEFW_USER_SET_ORIGIN,$(origin JOBS)),1,)
MAKEFW_HAS_USER_JOBS_EFFECTIVE := $(if $(call _MAKEFW_USER_SET_ORIGIN,$(origin JOBS_EFFECTIVE)),1,)
MAKEFW_HAS_USER_CL_MP_JOBS := $(if $(call _MAKEFW_USER_SET_ORIGIN,$(origin MAKEFW_CL_MP_JOBS)),1,)
MAKEFW_HAS_USER_MSBUILD_JOBS := $(if $(call _MAKEFW_USER_SET_ORIGIN,$(origin MAKEFW_MSBUILD_JOBS)),1,)
MAKEFW_HAS_USER_CPU_BUDGET := $(if $(call _MAKEFW_USER_SET_ORIGIN,$(origin MAKEFW_CPU_BUDGET)),1,)

JOBS ?= 6
JOBS_EFFECTIVE ?= $(JOBS)

MAKEFW_AUTO_DEFAULT_PARALLEL := $(if $(strip $(MAKECMDGOALS)),$(if $(filter 1,$(words $(MAKECMDGOALS))),$(if $(filter default build clean rebuild gen _gen test quicktest _test_build,$(MAKECMDGOALS)),1,),),1)
MAKEFW_ALLOW_JOB_FALLBACK := $(or $(MAKEFW_AUTO_DEFAULT_PARALLEL),$(MAKEFW_HAS_USER_JOBS),$(MAKEFW_HAS_USER_JOBS_EFFECTIVE))

# 並列度の指定がなく、起動し直さない make (個別のターゲットを指定した make など) の /MP の値。
# make の並列度が 1 なので、下の規則のとおり、ceil(CPU 数 / 2) を 1 から 16 の範囲で使う。
# 対応表の <CPU 数>:<値> にない CPU 数は 16 とする。
_MAKEFW_SERIAL_CL_JOBS_TABLE := 1:1 2:1 3:2 4:2 5:3 6:3 7:4 8:4 9:5 10:5 11:6 12:6 13:7 14:7 15:8 16:8 \
	17:9 18:9 19:10 20:10 21:11 22:11 23:12 24:12 25:13 26:13 27:14 28:14 29:15 30:15
_MAKEFW_SERIAL_CPU = $(or $(MAKEFW_CPU_BUDGET),$(NUMBER_OF_PROCESSORS),6)
_MAKEFW_SERIAL_CL_JOBS = $(or $(patsubst $(_MAKEFW_SERIAL_CPU):%,%,$(filter $(_MAKEFW_SERIAL_CPU):%,$(_MAKEFW_SERIAL_CL_JOBS_TABLE))),16)

# makeflags、明示設定、自動設定の順で外側と内側の並列度を解決する。
# runner が MAKEFLAGS を消して再帰 make を起動しても、解決済みの並列度を維持するため、
# recipe 内で MAKEFW_CPU_BUDGET / MAKEFW_CL_MP_JOBS / MAKEFW_MSBUILD_JOBS を export する。
# コンパイル予算は ceil(CPU 数 / 2) とし、CPU 使用量の目安を半分程度へ抑える。
# Linux の make はコンパイル予算と 8 の小さい方を使う。
# Windows の make は ceil(sqrt(2 * CPU 数))、12、コンパイル予算の最小値を使う。
# MSVC と MSBuild は floor(コンパイル予算 / make 並列度) を 1 から 16 の範囲で使う。
# 8 論理 CPU の Linux では -j4、MSBuild -m:1 になる。
# 72 論理 CPU の Windows では -j12、/MP3、MSBuild -m:3 になる。
define _MAKEFW_RESOLVE_PARALLEL_SHELL
	makeflags="$${MAKEFLAGS:-} $${MFLAGS:-}"; \
	jobs=""; \
	inner_jobs=""; \
	cl_jobs=""; \
	msbuild_jobs=""; \
	has_parallel=""; \
	has_jobserver=""; \
	unlimited_parallel=""; \
	allow_job_fallback="$(MAKEFW_ALLOW_JOB_FALLBACK)"; \
	for arg in $$makeflags; do \
		case "$$arg" in \
			-j|--jobs) has_parallel=1; unlimited_parallel=1 ;; \
			-j[0-9]*) has_parallel=1; jobs="$${arg#-j}" ;; \
			--jobs=[0-9]*) has_parallel=1; jobs="$${arg#--jobs=}" ;; \
			--jobserver-auth=*|--jobserver-fds=*) has_parallel=1; has_jobserver=1 ;; \
		esac; \
	done; \
	app_compile_budget="$${MAKEFW_APP_COMPILE_BUDGET:-}"; \
	case "$$app_compile_budget" in \
		*[!0-9]*|0) echo "ERROR: MAKEFW_APP_COMPILE_BUDGET must be a positive integer: $$app_compile_budget" >&2; exit 2 ;; \
	esac; \
	app_budget_reread=""; \
	if [ -n "$${MAKEFW_APP_COMPILE_BUDGET_FILE:-}" ] && [ -n "$$app_compile_budget" ] && [ -z "$$has_jobserver" ] && [ -z "$$unlimited_parallel" ]; then \
		app_budget_reread=1; \
		if [ -f "$${MAKEFW_APP_COMPILE_BUDGET_FILE}" ]; then \
			while IFS= read -r app_budget_line; do \
				case "$$app_budget_line" in ''|0*|*[!0-9]*) ;; *) app_compile_budget="$$app_budget_line" ;; esac; \
			done < "$${MAKEFW_APP_COMPILE_BUDGET_FILE}"; \
		fi; \
		jobs=""; \
		has_parallel=""; \
	fi; \
	if [ -z "$$app_budget_reread" ] && [ -z "$$jobs" ] && [ -z "$$unlimited_parallel" ] && [ "$(MAKEFW_HAS_USER_JOBS_EFFECTIVE)" = "1" ]; then jobs="$(JOBS_EFFECTIVE)"; fi; \
	if [ -z "$$app_budget_reread" ] && [ -z "$$jobs" ] && [ -z "$$unlimited_parallel" ] && [ "$(MAKEFW_HAS_USER_JOBS)" = "1" ]; then jobs="$(JOBS)"; fi; \
	cpu="$(MAKEFW_CPU_BUDGET)"; \
	if [ -z "$$cpu" ] && [ "$(OS)" = "Windows_NT" ]; then cpu="$${NUMBER_OF_PROCESSORS:-}"; fi; \
	if [ -z "$$cpu" ] && [ "$(OS)" != "Windows_NT" ]; then cpu=$$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || true); fi; \
	case "$$cpu" in \
		''|*[!0-9]*|0) \
			if [ "$(MAKEFW_HAS_USER_CPU_BUDGET)" = "1" ]; then echo "ERROR: MAKEFW_CPU_BUDGET must be a positive integer: $(MAKEFW_CPU_BUDGET)" >&2; exit 2; fi; \
			cpu=6 ;; \
	esac; \
	compile_budget=$$(((cpu + 1) / 2)); \
	if [ -n "$$app_compile_budget" ]; then compile_budget="$$app_compile_budget"; fi; \
	if [ -z "$$jobs" ] && [ -z "$$unlimited_parallel" ] && [ -n "$$allow_job_fallback" ]; then \
		if [ "$(OS)" = "Windows_NT" ]; then \
			jobs=1; \
			while [ $$((jobs * jobs)) -lt $$((cpu * 2)) ] && [ $$jobs -lt 12 ]; do jobs=$$((jobs + 1)); done; \
			if [ $$jobs -gt $$compile_budget ]; then jobs=$$compile_budget; fi; \
		else \
			jobs=$$compile_budget; \
			if [ $$jobs -gt 8 ]; then jobs=8; fi; \
		fi; \
	fi; \
	if [ -z "$$jobs" ] && [ -z "$$unlimited_parallel" ] && [ -n "$$allow_job_fallback" ]; then jobs="$(JOBS_EFFECTIVE)"; fi; \
	if [ -z "$$jobs" ] && [ -z "$$unlimited_parallel" ] && [ -n "$$allow_job_fallback" ]; then jobs="$(JOBS)"; fi; \
	case "$$jobs" in '') ;; *[!0-9]*|0) echo "ERROR: make jobs must be a positive integer: $$jobs" >&2; exit 2 ;; esac; \
	if [ -n "$$unlimited_parallel" ]; then \
		inner_jobs=1; \
	elif [ -n "$$jobs" ]; then \
		inner_jobs=$$((compile_budget / jobs)); \
		if [ $$inner_jobs -lt 1 ]; then inner_jobs=1; fi; \
		if [ $$inner_jobs -gt 16 ]; then inner_jobs=16; fi; \
	else \
		inner_jobs=1; \
	fi; \
	if [ -z "$$app_budget_reread" ] && [ "$(MAKEFW_HAS_USER_CL_MP_JOBS)" = "1" ]; then cl_jobs="$(MAKEFW_CL_MP_JOBS)"; fi; \
	if [ -z "$$cl_jobs" ]; then cl_jobs="$$inner_jobs"; fi; \
	if [ -z "$$app_budget_reread" ] && [ "$(MAKEFW_HAS_USER_MSBUILD_JOBS)" = "1" ]; then msbuild_jobs="$(MAKEFW_MSBUILD_JOBS)"; fi; \
	if [ -z "$$msbuild_jobs" ]; then msbuild_jobs="$$inner_jobs"; fi; \
	case "$$cl_jobs" in *[!0-9]*|0|'') echo "ERROR: MAKEFW_CL_MP_JOBS must be a positive integer: $$cl_jobs" >&2; exit 2 ;; esac; \
	case "$$msbuild_jobs" in *[!0-9]*|0|'') echo "ERROR: MAKEFW_MSBUILD_JOBS must be a positive integer: $$msbuild_jobs" >&2; exit 2 ;; esac; \
	parallel_make_args="MAKEFW_CPU_BUDGET=$$cpu MAKEFW_CL_MP_JOBS=$$cl_jobs MAKEFW_MSBUILD_JOBS=$$msbuild_jobs"; \
	if [ -n "$$jobs" ]; then parallel_make_args="JOBS_EFFECTIVE=$$jobs $$parallel_make_args"; fi; \
	if [ -z "$$has_parallel" ] && [ -n "$$jobs" ] && [ -n "$$allow_job_fallback" ]; then parallel_make_args="-j$$jobs $$parallel_make_args"; fi; \
	parallel_user_explicit=""; \
	if [ -n "$$has_parallel" ] || [ "$(MAKEFW_HAS_USER_JOBS)" = "1" ] || [ "$(MAKEFW_HAS_USER_JOBS_EFFECTIVE)" = "1" ] || [ "$(MAKEFW_HAS_USER_CL_MP_JOBS)" = "1" ] || [ "$(MAKEFW_HAS_USER_MSBUILD_JOBS)" = "1" ]; then parallel_user_explicit=1; fi; \
	export MAKEFW_CPU_BUDGET="$$cpu" MAKEFW_CL_MP_JOBS="$$cl_jobs" MAKEFW_MSBUILD_JOBS="$$msbuild_jobs"; \
	if [ -n "$$jobs" ]; then export JOBS_EFFECTIVE="$$jobs"; fi;
endef

# 明示の並列設定がない場合に限り、コンパイルの予算を各 app へ割り振る。
# 割り振る場合は、app 側の解決値の export を外し、各 app の make が、渡された予算から並列度を解決し直すようにする。
# 規則の正本は docs/build-configurations.md の「並列ビルド」を参照する。
# --app-compile-budget-cap は、1 つの app の予算をこれ以上増やしてもコンパイルの並列度が上がらない値である。
# runner が空いた予算を途中で渡すときに使う。上の解決の規則から求め、
# Linux は make の並列度の上限 8、Windows は make の並列度の上限と /MP の上限 16 の積とする。
define _MAKEFW_APP_BUDGET_SHELL
	app_budget_args=""; \
	if [ -z "$$parallel_user_explicit" ]; then \
		app_budget_cap=8; \
		if [ "$(OS)" = "Windows_NT" ]; then \
			app_budget_cap=1; \
			while [ $$((app_budget_cap * app_budget_cap)) -lt $$((cpu * 2)) ] && [ $$app_budget_cap -lt 12 ]; do app_budget_cap=$$((app_budget_cap + 1)); done; \
			app_budget_cap=$$((app_budget_cap * 16)); \
		fi; \
		app_budget_args="--app-compile-budget $$compile_budget --app-compile-budget-cap $$app_budget_cap"; \
		unset JOBS_EFFECTIVE MAKEFW_CL_MP_JOBS MAKEFW_MSBUILD_JOBS; \
	fi;
endef

endif
