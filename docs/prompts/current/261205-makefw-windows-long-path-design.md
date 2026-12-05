<!--
生成元: agree-before-implement スキル
文書種別: 最終仕様 (design)
最終更新日時: 2026-12-05 11:05:32 JST
最終更新エージェント: claude code (Opus 5.5) / セッション ID: session_01KJc53QawnvdanraeLsNLWw
稼働 OS: Linux (WSL)
上流文書: `261205-makefw-windows-long-path-overview.md` (全体管理文書)、`261205-makefw-windows-long-path-discussion.md` (検討用 Markdown、合意版 5)、`261205-makefw-windows-long-path-lightadr.md` (簡易 ADR)。いずれも削除されている場合があります。
下流文書: `261205-makefw-windows-long-path-backlog.md` (残課題一覧)。未作成の場合や、削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書の全体管理文書が存在する場合は、その作業 WBS の `← **CURRENT**` の項目から再開します。この文書は確定した最終仕様です。変更が必要な場合は、検討用 Markdown を改版してから更新してください。
-->

# 261205 makefw の Windows の長いパス 最終仕様

ファイル名: `261205-makefw-windows-long-path-design.md`

## 目的

Windows で、ワークスペースを深い場所 (ルートが 100 文字まで) に置いてもビルドできるようにします。上限に近づいたことを Linux の CI で検出し、上限を超えた場合は原因が分かるエラーにします。あわせて、同じ全 app の再ビルドで確かめられる makefw の小さな残課題を解消します。

> [!NOTE]
> Windows の Win32 API は、長いパスを宣言していないプロセス (make.exe、cl.exe、link.exe) では、相対パスを「作業ディレクトリ + `\` + 相対パス」に連結した長さが 260 文字以上になると、`..` を畳む前の長さでファイルを開くことを拒みます。makefw は `../` を含む相対パスを渡すため、畳んだ後の長さが 260 文字未満でも失敗していました。  
> see: https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation

## 対象と範囲

| 区分 | 対象 |
| --- | --- |
| パスの渡し方 (E) | `framework/makefw/makefiles/_path_functions.mk`、`framework/makefw/makefiles/prepare.mk` |
| 上限の検査 (F) | `framework/makefw/bin/` の新しい検査スクリプト、`framework/makefw/bin_test/` の試験、`.github/workflows/ci.yml` の Linux のジョブ |
| ソースの長さの停止 (C) | TEST_SRCS と ADD_SRCS を扱う makefw の処理 |
| testfw の試験 | `framework/testfw/bin_test/test_build_input_signature.py` の `test_long_add_srcs_keeps_recipes_short` |
| BOM | 第一者の ps1 で BOM がない 4 本、`app/general/bin/` の新しい検査スクリプト、`app/general/bin_test/` の試験、`.github/workflows/ci.yml` |
| libsrc と src の順序 | `framework/makefw/makefiles/makemain.mk` |
| MSVC のコマンド行の判定 | `framework/makefw/makefiles/_msvc_compile.mk` (確認だけ。必要な場合に限り修正)、`framework/makefw/makefiles/makesrc_c_cpp.mk` と `makelibsrc_c_cpp.mk` の Windows のリンクのレシピ |
| 正本文書 | `framework/makefw/docs/path-restrictions.md` ほか該当文書 |

対象外: cplat などの製品コードが実行時に扱う長いパス。既存の app の `SUBDIRS` の記述の削除。make.exe の差し替え。

## 仕様

### パスの渡し方 (E)

- Windows で、ワークスペースのパスが空白を含まない場合、INCDIR、SYSTEM_INCDIR、LIBSDIR、TEST_SRCS、ADD_SRCS のワークスペース内のパスを、`..` と `.` を字句的に畳んだ絶対パス (`D:/...` の形) で保持し、make と MSVC へ渡します。
- テストのコンパイルで最優先に探す include_override のディレクトリ (`makesrc_c_cpp.mk` の `TESTFW_INCLUDE_OVERRIDE` と `MYAPP_INCLUDE_OVERRIDE`) も、同じ条件で畳んだ絶対パスで渡します。
- ワークスペースのパスが空白を含む場合は、現行どおり CURDIR からの相対パスとします。この場合、長いパスの上限は広がりません。
- Linux の動作は変えません (相対パスのまま)。
- ワークスペースの外のパスは、現行どおり絶対パスのままです。
- 上記以外のパス (OUTPUT_DIR、`obj/` の配下など) は変えません。長いルートでの検証で上限に当たる箇所が見つかった場合は、作業を止めて報告します。
- 相対パスを前提とする既存の処理 (ADD_SRCS の引き込み、PCH の共有、`.warn` やログの表示、clean の対象の列挙など) は、絶対パスでも同じ結果になるよう対応させます。

### 上限の検査 (F)

- 保証するワークスペースのルートの長さは 100 文字です (`\` を除く)。
- 検査は、ビルドの後の作業ツリーにある、ビルドが開くファイルのワークスペースからの相対パスの最大長を求めます。対象は次のとおりです。
    - C/C++ のソースとヘッダー (`.c`、`.cc`、`.cpp`、`.h`、`.hpp`)。Git の管理外の展開ソースと、テストへ引き込んだ複製を含みます。
    - `obj/` の配下の成果物。Windows の OBJDIR はランタイム別の階層 (`obj/md`、`obj/mdd` など) を持つため、4 文字を加えます。さらに、Linux の `.o` は Windows の `.obj` として 2 文字を加えて数えます。
- 条件は「100 + 1 + 最大長 ≤ 259」です。満たさない場合は、該当するパスと長さ、通るルートの長さの上限を示して失敗します。
- 検査スクリプトはワークスペースのルートと保証の長さを引数に取る汎用のもので、特定の app を前提にしません。
- CI の Linux のジョブで、ビルドの後に実行します。
- 試験は `framework/makefw/bin_test/` に、一時的なディレクトリの構成で、上限の内外を判定できることを確かめるものを置きます。

### ソースの長さの停止 (C)

- Windows で、TEST_SRCS と ADD_SRCS の各ソースについて、make と MSVC が開くパスの長さ (絶対パスの場合はその長さ、相対パスの場合は CURDIR と連結した長さ) が 260 文字以上になる場合は、パスと長さを示してビルドを止めます。
- インクルードのヘッダーは、ビルドの解析時に長さが分からないため対象外です (F で検出します)。
- 検査のためにプロセスを増やしません。既存のシェルの処理の中か、make の関数だけで行います。

### testfw の試験

- `test_long_add_srcs_keeps_recipes_short` の一時ファイルの名前を 40 文字程度に短くし、本数を増やして、ADD_SRCS の一覧の長さが 8,192 文字を超えることを保ちます。TEMP が 100 文字程度まで成功することを目標とします。

### BOM

- BOM のない第一者の ps1 の 4 本に UTF-8 の BOM を付けます。内容は変えません。
    - `framework/makefw/bin_internal/msvc_output_filter.ps1`
    - `framework/testfw/.github/scripts/Add-VSBT-Env-x64.ps1`
    - `framework/testfw/gtest/.github/scripts/Add-VSBT-Env-x64.ps1` (testfw の中の gtest の配布リポジトリ)
    - `app/general/bin_test/git_binary_paths_selftest.ps1`
- `.editorconfig` が `charset = utf-8-bom` と定める拡張子 (`.ps1`、`.mc`) の Git 管理下のファイルに BOM があるかを検査するスクリプトを、`app/general/bin/` に加えます。対象の拡張子は `.editorconfig` から読みます。
- 検査は CI の Linux のジョブで、既存の NBSP の検査と同じ位置で実行します。試験は `app/general/bin_test/` に置きます。

### libsrc と src の順序

- `makemain.mk` は、`SUBDIRS` が未指定で、検出したサブディレクトリに `libsrc` と `src` の双方がある場合、`libsrc` の完了後に `src` を処理します。そのほかのサブディレクトリの並列の扱いは変えません。
- `SUBDIRS` を明示した場合の動作 (宣言の順に直列化) は変えません。

### MSVC のコマンド行の判定

- Windows の実行体とライブラリのリンクのレシピは、リンクの引数全体 (`$(LDFLAGS)`、出力先、オブジェクト、`$(LIBS)`) と、更新の判定に使う依存の一覧を、make の `$(file >...)` で `$(OBJDIR)` の下のファイルへ書き出し、レシピにはファイルの参照だけを残します。`make -n` のときは書き出しません (既存の `_msvc_compile.mk` と同じ扱い)。表示する内容は変えません。これにより、レシピの長さがルートの長さとライブラリの数によらず、sh へ渡せる上限 (約 8,191 文字) に収まるようにします。
- E の後の MSVC のコンパイルのレシピの長さ (sh の `-c` へ渡る文字列) と、リスト ファイルの方式を確かめます。最も長いレシピが MSYS の切り詰め (約 8,186 文字) に達しなければ、porter 棚卸しの BL-006 を対策済みとして閉じます。達する場合は、インクルードの指定を応答ファイルで渡す修正を、この案件で行います。

## 知見の反映計画

| 反映先 | 内容 |
| --- | --- |
| `framework/makefw/docs/path-restrictions.md` | Windows の長いパスの制約 (連結した長さで判定されること)、保証するルートの長さ (100 文字)、空白を含むワークスペースでは上限が広がらないこと、F と C の検査 |
| `framework/makefw/docs/` のサブディレクトリの走査の説明 | `SUBDIRS` が未指定のとき `libsrc` が `src` より先に処理されること |
| `framework/makefw/makefiles/_path_functions.mk` のコメント | 絶対パスで渡す理由と `see:` の根拠 URL |

## 受入条件

1. Linux で、makefw と testfw の bin_test がすべて成功します。
2. Windows で、ワークスペースのルートを 100 文字にした環境で、makefw と testfw の bin_test、および全 app のビルドが成功します。
3. Windows で、`test_long_add_srcs_keeps_recipes_short` が TEMP の 81 文字以上 (100 文字程度) で成功します。
4. F の検査が、現在の作業ツリーで成功します。長さの条件を満たさない構成で失敗することを、試験で確かめます。
5. C の検査が、260 文字以上になるソースでビルドを止めることを、試験で確かめます。
6. Windows で、ルートを 100 文字にした環境の全 app のビルドで、リンクのレシピが切り詰められません (受入条件 2 に含めて確かめます)。cjson、lua、sqlite で、`make clean` の直後の `make -j4` が 1 回で成功します (Linux)。
7. BOM の検査が現在の作業ツリーで成功し、BOM のない ps1 で失敗することを試験で確かめます。
8. CI (案件 B と共有の 1 回) の全ジョブが成功し、警告のまとめと `*-warns` に新しい警告がありません。
9. porter 棚卸しの BL-006 の判定結果が記録されています。
