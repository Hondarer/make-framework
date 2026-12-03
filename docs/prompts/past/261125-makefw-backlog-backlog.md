<!--
生成元: agree-before-implement スキル
文書種別: 残課題一覧 (backlog)
最終更新日時: 2026-12-02 09:40:00 JST
最終更新エージェント: claude code (Opus 5.5。主セッション session_01KJc53RXB6vnzTceeSeQ6NU から起動したサブエージェント)
稼働 OS: Linux (WSL)
上流文書: `261125-makefw-backlog-overview.md` (全体管理文書)、`261125-makefw-backlog-design.md` (最終仕様)、`261125-makefw-backlog-discussion.md` (検討用 Markdown)、`261125-makefw-backlog-lightadr.md` (簡易 ADR)。いずれも削除されている場合があります。
下流文書: この残課題一覧を対策する継続作業が開始された場合は、その全体管理文書・検討用 Markdown・最終仕様・残課題一覧のパスを追記します。BL-003 の移管先 (2026-12-03 の棚卸し): `../current/261203-past-backlog-inventory-backlog.md` の BL-001。BL-002 の継続作業: 継続案件 `261130-consumable-backlog-items-phase2` (`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-overview.md`、`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-discussion.md`、`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-design.md`、`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-backlog.md`) と、その移管先の案件 `261201-makefw-test-src-copy-regeneration` (`../current/261201-makefw-test-src-copy-regeneration-overview.md`、`../current/261201-makefw-test-src-copy-regeneration-design.md`、`../current/261201-makefw-test-src-copy-regeneration-backlog.md`)。未作成の場合や、削除されている場合があります。BL-001 の継続作業: 継続案件 `261130-consumable-backlog-items-phase2` (`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-overview.md`、`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-discussion.md`)。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。「整理状態」が「随時追記中」であれば、案件の作業中です。気付いた事項を追記し、第 3 ゲートの前に文書を再構築して整理します。上流文書が存在する場合は、各課題の背景と見送りの判断を上流文書で確認します。存在しない場合は、この文書を単体の残課題一覧として扱います。このファイルの残課題を参照して新たな成果物の作成または更新を始めるときは、元案件の再開とは別の作業として扱います。その開始には agree-before-implement を原則として使い、新しい全体管理文書と検討用 Markdown から開始してください。継続作業によってこのファイルの残課題を対策する場合は、このファイルや各項目の記載を削除することなく、継続作業の開始時 (全体管理文書と検討用 Markdown の作成時) から検討・設計・実装・整理の各段階において、このファイルのメタ情報、各項目の状態、および経緯と対処を随時更新することを原則とします。また、フェーズ分けした対策で対処できていない項目がある場合は、当該継続作業の backlog にも必ず転記し、最新作業の backlog を見れば残件が把握できるようにしてください。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261125 makefw 残課題 残課題一覧

ファイル名: `261125-makefw-backlog-backlog.md`

## 案件の識別

案件名: `makefw-backlog`  
作成日: `2026-11-25`  
整理状態: 整理済み

この文書は、見送る決定がなされた問題点や、作業中に潜在的な問題や別問題として判明したものの、今回は対策しなかった最終的な残渣 (残課題) を記録したものです。作業期間中は気付いた時点で随時追記し、設計および実装・検証作業がすべて完了した後に、再構築して整理しています。当該作業中に解消した問題や、仕様・制約として容認した問題点は整理時に除外しています。後続の継続作業でこの文書の残課題を対策する場合は、このファイルや記載を削除せず、継続作業の開始時から進行に応じて各項目の状態および経緯と対処を随時更新します。また、フェーズ分けした対策で未対処の項目がある場合は、最新作業の backlog にも転記します。

## 残課題一覧

| 課題 ID | 題名 | 区分 | 優先度 / 影響度 | 状態 |
| --- | --- | --- | --- | --- |
| BL-001 | makefw のスクリプトのテストが errors="replace" でデコード エラーを隠している | 検討時見送り | 低 | 対策済み (継続案件 `261130-consumable-backlog-items-phase2`。makefw fe44317 ほか) |
| BL-002 | Windows で inject ファイルやフィルター ファイルを削除しても、古いコピーが使われ続ける可能性がある | 作業中摘出 | 低 | 対策済み (makefw の案件 `261201-makefw-test-src-copy-regeneration` で対策。makefw df3c627) |
| BL-003 | mock のヘッダーを変えた後の MSVC の差分ビルドで、古いオブジェクトが残った事象が再現しない (再発時の調査) | 過去 backlog からの転記 | 低 | 移管済 (../current/261203-past-backlog-inventory-backlog.md の BL-001) |

## BL-001 makefw のスクリプトのテストが errors="replace" でデコード エラーを隠している

### 概要と問題点

- **現状の事象**: `framework/makefw/bin_test/` の Python テストの 8 ファイル、17 か所が、テキストの読み取りや子プロセスの出力の受け取りで `errors="replace"` を指定しています。リポジトリの規範 `app/general/docs/python-text-encoding-guideline.md` は、デコード エラーを隠す目的で `errors="ignore"` や `errors="replace"` を指定することを禁じています。2026-11-25 時点の該当箇所は次のとおりです。
    - `app_paths_selftest.py` 29 行目
    - `app_compile_budget_selftest.py` 286 行目
    - `gcc_pch_selftest.py` 509、511 行目
    - `test_app_compile_budget.py` 112、282、367 行目
    - `test_build_signature.py` 67 行目
    - `test_nested_parallel.py` 77 行目
    - `test_path_spaces.py` 59、123、145、156、174、223、264 行目
    - `test_stage_elapsed.py` 70 行目
- **本来あるべき姿**: テキストは `encoding="utf-8"` を明示して厳密にデコードし、UTF-8 以外を出しうる子プロセス (Windows の `cl.exe` など) の出力は、バイト列で受け取って、出力の仕様に合わせて個別にデコードする状態です。

### 経緯と見送り理由

- **摘出契機**: 前提検討時に見送り。継続作業 `261125-makefw-backlog` で BL-029 (`encoding` の指定漏れ) を調べた際に、構文木の走査で見つけました。
- **今回の見送り理由**: BL-029 の範囲 (`encoding` の指定漏れ) の外です。子プロセスの出力のデコード方式の変更を伴い、Windows での検証が要るため、ユーザーの回答 (検討用 Markdown `261125-makefw-backlog-discussion.md` の Q-005、選択肢 A) により、別の残課題として残しました。
- **継続作業での経緯と対処**:
    - 2026-12-01: 継続案件 `261130-consumable-backlog-items-phase2` (全体管理文書 `../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-overview.md`) が、この課題を対象の 1 つとして検討を始めました。ユーザーの許可を受け、この課題の状態を「未着手」から「検討中」へ更新しました。
    - 2026-12-02: 継続案件 `261130-consumable-backlog-items-phase2` の最終仕様がユーザーに承認されました (2026-12-02、対話)。この課題の状態を「検討中」から「対応中」へ更新しました。対策は同案件の最終仕様の作業の単位 U11 から U16 で行います。
    - 2026-12-03: 継続案件 `261130-consumable-backlog-items-phase2` の作業の単位 U11 から U16 で対策しました。第一者の Python の `errors=` を、解釈できないバイトが入りえない箇所からは外し (分類 1)、文字コードが決まっている入力は厳密にデコードし (分類 2)、任意のバイト列を表示や素通しに使う箇所だけ理由のコメント付きで残しました (分類 3)。makefw は fe44317、testfw は fd9f702、docsfw は 4c68269、doxyfw は bbb34d0、ルートは 5af33ba7、cjson は 2e95d58、porter は 3b92b21 です。makefw と testfw の `make bin-test` は Linux と Windows で成功しました。2026-12-03 の時点で、残っている `errors=` の 23 か所は、すべて直前に理由のコメントがあります。

### 影響範囲とリスク

- **影響対象**: 上記の `framework/makefw/bin_test/` の 8 ファイル。
- **放置した場合のリスク**: 文字コードの誤りが置換文字に化けて隠れ、テストの失敗の原因の調査で、出力の内容を正しく読めない場合があります。優先度を低としたのは、テストの合否の判定そのものは主に終了コードとファイルの有無で行っており、製品のビルドには影響しないためです。

### 推奨される対応策

- **恒久対応案**: 子プロセスの出力は `capture_output=True` のバイト列で受け取り、Linux では UTF-8、Windows の MSVC の出力はその仕様に合わせた文字コードで、`errors` を指定せずにデコードします。ファイルの読み取りは `encoding="utf-8"` だけを指定します。Windows 側で `bin_test` を実行して確認します。
- **参考情報**: `app/general/docs/python-text-encoding-guideline.md` の「子プロセスとのテキスト通信」、検討用 Markdown `261125-makefw-backlog-discussion.md` の Q-005。

## BL-002 Windows で inject ファイルやフィルター ファイルを削除しても、古いコピーが使われ続ける可能性がある

### 概要と問題点

- **現状の事象 (読解による推定、未検証)**: Windows は、テスト ディレクトリへ引き込むソースをすべてコピーで引き込みます。コピーの規則 (`makesrc_c_cpp.mk` と `makelibsrc_c_cpp.mk` の `generate_cp_src_rule`) の前提条件は、コピー元と、存在する inject ファイルとフィルター ファイルだけです。inject ファイルやフィルター ファイルを削除しても、コピー先 (inject の結合やフィルターの適用で、コピー元より新しい更新時刻を持つ) が最新と判定され、コピーの規則は再実行されないと考えられます。その結果、コピー元を次に編集するか `make clean` を実行するまで、次の状態が続く可能性があります。
    - `TEST_SRCS` の inject ファイルを削除した場合: 古いコピーに残る `#include "<名前>.inject.c"` のため、コンパイルが失敗する。
    - フィルター ファイルを削除した場合: フィルターを通した古い内容のままコンパイルされる。
- **本来あるべき姿**: inject ファイルやフィルター ファイルを追加・削除した次のビルドで、コピーがその時点の構成で作り直される状態です。

### 経緯と見送り理由

- **摘出契機**: 継続作業 `261125-makefw-backlog` で、Linux の逆向きの切り替わり (検討用 Markdown の Q-009) の扱いを決めた後、Windows の規則を読解して気付きました。
- **今回の見送り理由**: この案件で合意した範囲は、Linux の切り替わり (BL-001) です。Windows では未検証で、作り直しの判定には、コピー時の構成 (inject とフィルターの有無) の記録が要るため、別途の設計が必要です。
- **継続作業での経緯と対処**:
    - 2026-11-30: 継続案件 `261130-consumable-backlog-items-phase2` (全体管理文書 `../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-overview.md`) が、この課題を対象の 1 つとして検討を始めました。同案件の Q-007 の回答 (選択肢 A) で、Windows で再現を確かめ、再現した場合はコピー時の構成を記録する方式で直すと決めました。
    - 2026-12-01: makefw の案件 `261201-makefw-test-src-copy-regeneration` (全体管理文書 `../current/261201-makefw-test-src-copy-regeneration-overview.md`) が、同じ `generate_cp_src_rule` と `_MAKEFW_FORCED_COPY_TARGETS` を作り直すことが分かりました。ユーザーの回答 (継続案件の Q-013、選択肢 A、2026-12-01 19:01:33) により、この課題の対策を makefw の案件へ移管し、継続案件での対策 (再現の確認と構成の記録) を取りやめました。再現の確認は行っていません。継続案件の残課題一覧 (`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-backlog.md`) には BL-003 として転記しています。対策の内容と結果は、移管先の案件が記録します。
    - 2026-12-01 19:30: 移管先の案件 `261201-makefw-test-src-copy-regeneration` が、「inject ファイルやフィルター ファイルを追加・削除した次のビルドで、複製がその時点の構成で作り直されること (Linux と Windows)」を受入条件に加え、Windows での確認を局所テストに加えることを決めました (同案件の簡易 ADR の LADR-006)。対策の方式 (日付とサイズの不一致の判定で、この事象を検出できる形にすること) は、同案件の検討用 Markdown の Q-007 から Q-009 で確認中です。最終仕様は未作成です。
    - 2026-12-01 19:50: 移管先の案件が、ユーザーの回答 (同案件の検討用 Markdown の Q-007 から Q-009。いずれも選択肢 A) を受けて対策の方式を決め、最終仕様 `../current/261201-makefw-test-src-copy-regeneration-design.md` を作成しました。対策の方式は次のとおりです。複製を生成するたびに、入力 (コピー元とフィルター ファイル) と複製の更新日時とサイズ、inject ファイルとフィルター ファイルの有無を、`obj/.placement/<複製のファイル名>.record` (Windows のビルド構成の間で共有され、`make clean` で消える場所) に記録します。make の解析時に、1 回のシェルの起動で記録と現在の状態を照合し (読み取りだけ。`make -n` でファイルを変えません)、一致しない複製だけ規則を必ず実行させます。inject ファイルやフィルター ファイルの削除は、有無の不一致として検出します。作り直した複製は更新日時を生成した時刻にし (`cp -p` を使いません)、古い複製から作ったオブジェクトを再コンパイルさせます。Linux の一時ディレクトリでの試作では、フィルター ファイルだけの削除と inject ファイルの削除と追加の後に、複製がその時点の構成で置き換わることを確認しました。Windows での確認は、最終仕様の作業単位 U7 (Windows 側のセッションでの局所テスト) で行います。最終仕様は、ユーザーの承認待ち (第 2 ゲート) です。実装は未着手です。

    - 2026-12-02: 移管先の案件が、最終仕様のとおりに実装しました (makefw df3c627、ルート 1ed57c5f)。Linux の局所テスト、Windows 側のセッションでの局所テスト (inject ファイルとフィルター ファイルの追加と削除の後のビルドの成功と、複製の内容がその時点の構成と一致することを含む)、Linux の app のテスト ディレクトリ (`app/cplat` の `shutdownTest`) での確認が、すべて成功しました。この課題は対策済みです。

### 影響範囲とリスク

- **影響対象**: Windows の既存の作業ツリーで、テスト ディレクトリの inject ファイルやフィルター ファイルを削除する変更を取り込んだ利用者。新しく取得した作業ツリーと CI では起きません。
- **放置した場合のリスク**: 原因の分かりにくいコンパイルの失敗や、古い内容のままのテストの実行が起き、`make clean` を要します。

### 推奨される対応策

- **恒久対応案**: まず Windows で、inject ファイルを追加してビルドした後に削除し、次のビルドの結果を確認します。再現した場合は、コピー時の構成 (inject とフィルターの有無) を `OBJDIR` に記録し、解析時に現在の構成と比べて異なればコピーの規則を必ず実行させます (記録の読み取りだけを解析時に行い、`make -n` ではファイルを変えない)。
- **参考情報**: `framework/makefw/makefiles/_collect_srcs.mk`、`makesrc_c_cpp.mk` と `makelibsrc_c_cpp.mk` の `generate_cp_src_rule`、継続作業 `261125-makefw-backlog` の最終仕様 (Linux の切り替わりの処理)。

## BL-003 mock のヘッダーを変えた後の MSVC の差分ビルドで、古いオブジェクトが残った事象が再現しない (再発時の調査)

### 概要と問題点

- **現状の事象**: 2026-11-25 に、`app/cplat/test/include/mock_cplat.h` から関数 (`cplat_socket_shutdown_receive`) を消した後の Windows の差分ビルドで、`app/cplat/test/libsrc/mock_cplat/obj/md/mock_cplat_expand_format.obj` などが作り直されず、古い `/include:_mock_impl_cplat_socket_shutdown_receive` が残ってリンクが `LNK2001` で失敗したと報告されました。`make -C app/cplat clean` の後のビルドでは解消しました。継続作業 `261125-makefw-backlog` で Windows 側で再現を試みましたが、再現しませんでした。
    - ヘッダーの更新時刻だけを進めると、`find_dirty_srcs.sh` が `mock_cplat.cc` と `mock_cplat_expand_format.cc` を作り直しの対象として出力し、両方が再コンパイルされました。
    - ヘッダーに `MOCK_CPLAT_LINK_IMPL(makefw_bl002_probe)` を加えると、期待どおり `LNK2001` になりました。元に戻した後の差分ビルドとテストは成功し、古い記号を持つ `.obj` と `.pch` は 0 件でした。
- **本来あるべき姿**: ヘッダーを変えた後の差分ビルドで、そのヘッダーを取り込むオブジェクトが必ず作り直される状態です。

### 経緯と見送り理由

- **摘出契機**: 過去 backlog からの転記 (`app/general/docs/prompts/past/261123-remaining-backlog-items-backlog.md` の BL-002)。
- **今回の見送り理由**: 再現しないため、原因を特定できず、修正と再現テストを作れません。最終仕様では、再現しない場合の扱いをユーザーに確認するとしていましたが、ユーザーの指示 (2026-11-25 21:48 頃の対話「決定した最終仕様が実現できない場合は、ユーザーに問い合わせることなく backlog に送る」) により、再発時の調査に残す残課題として送りました。
- **継続作業での経緯と対処**: なし。

### 影響範囲とリスク

- **影響対象**: Windows の手元の差分ビルド。`framework/makefw` の MSVC の依存の記録 (`bin_internal/msvc_compile.ps1`、`_msvc_pch.ps1`、`find_dirty_srcs.sh`、`makefiles/_msvc_compile.mk`)。CI は毎回作り直すため影響しません。
- **放置した場合のリスク**: 再発すると、原因の分かりにくいリンクの失敗が起き、`clean` を要します。優先度を低としたのは、再現手順で再現せず、`clean` で回避できるためです。

### 推奨される対応策

- **恒久対応案**: 再発した時点で、`clean` の前に次を保存し、継続作業 `261125-makefw-backlog` の全体管理文書の「Windows 側への依頼手順 (BL-002)」の仮説 H1 から H5 に当てはめます。
    - 該当の `obj/md/*.d`、`*.cc.json`、`auto_*.pch.deps.json`
    - ヘッダー、`.obj`、`.d`、`.pch` の更新時刻 (`ls -l --time-style=full-iso`)
    - `find_dirty_srcs.sh` の単独の実行結果と `make -n` の出力
    - 直前に行った Git の操作 (ブランチの切り替えや、サブモジュールの更新による更新時刻の巻き戻りの有無)
- **参考情報**: 継続作業 `261125-makefw-backlog` の最終仕様 `261125-makefw-backlog-design.md` の「BL-002」の章 (仮説と見分け方、再現の結果)。
