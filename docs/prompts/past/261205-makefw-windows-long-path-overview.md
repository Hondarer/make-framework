<!--
生成元: agree-before-implement スキル
文書種別: 全体管理文書 (overview)
最終更新日時: 2026-12-05 22:58:58 JST
最終更新エージェント: claude code (Opus 5.5) / セッション ID: session_01KJc53QawnvdanraeLsNLWw
稼働 OS: Linux (WSL)
上流文書: 対策元の残課題一覧は次の 2 つです。`../../../../../app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-backlog.md` (BL-007、BL-008、BL-009)、`../../../../../app/porter/docs/prompts/current/261203-past-backlog-inventory-backlog.md` (BL-006)。削除されている場合があります。
下流文書: `261205-makefw-windows-long-path-discussion.md` (検討用 Markdown)、`261205-makefw-windows-long-path-lightadr.md` (簡易 ADR)、`261205-makefw-windows-long-path-design.md` (最終仕様)、`261205-makefw-windows-long-path-backlog.md` (残課題一覧)。未作成の場合や、削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。この文書と、ユーザーが編集した最新の検討用 Markdown を読み直し、作業 WBS の `← **CURRENT**` の項目から再開します。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。`← **CURRENT**` の項目は処理が中止された項目である場合があり、どこまで進んでいたかは文書だけでは分かりません。対象成果物の内容を確認して実施済みの範囲を特定してから、作業を再開してください。`← **CURRENT**` がなく、作業 WBS がすべて完了 (✅) であれば、この案件の合意フローは完了しています。
-->

# 261205 makefw の Windows の長いパス 全体管理

ファイル名: `261205-makefw-windows-long-path-overview.md`

この文書は、案件の識別、作業 WBS、対象範囲、確認状況、経緯を管理します。質問と回答の本文は検討用 Markdown (`261205-makefw-windows-long-path-discussion.md`) に、決定事項は簡易 ADR (`261205-makefw-windows-long-path-lightadr.md`) に記載し、この文書には重複して記載しません。

## 案件の識別

検討 ID: 261205-makefw-windows-long-path

検討用 Markdown の版: 5

状態: 作業中

## 作業 WBS と進捗管理

小項目 (末端項目) 1 件ごとに、着手直前と完了直後にこの文書を更新します。決定事項は簡易 ADR に、見送り事項や範囲外の気付きは残課題一覧 (`261205-makefw-windows-long-path-backlog.md`) に記録します。対策元の残課題一覧 (consumable-phase2 の BL-007、BL-008、BL-009、porter 棚卸しの BL-006) の状態と経緯も、進行に応じて随時更新します。

凡例: ⏸️ 未着手、🔄 実施中、🚫 ブロック中、⚠️ 要注意、✅ 完了。現在取り組んでいる項目の末尾に `← **CURRENT**` を付けます。

- ✅ 1. 検討用 Markdown のための情報収集と質問の実施
    - ✅ 1.1. 前提条件と要求事項の調査 (対策元の BL-007、BL-008、BL-009、porter 棚卸しの BL-006 を「検討中」へ更新し、継続案件の開始を記録)
    - ✅ 1.2. 課題・論点の抽出と確認項目 ([Q-001](261205-makefw-windows-long-path-discussion.md#q-001-長いパスへの対策の範囲) から [Q-009](261205-makefw-windows-long-path-discussion.md#q-009-案件-b-と-ci-を共有するか)) の作成
    - ✅ 1.3. Q&A ターンごとのユーザー回答の受付と記録 (2026-12-05 02:13 から 02:14 に保存された回答を記録。全 Q が解決済み)
    - ✅ 1.4. 回答に基づく前提・制約の検証、簡易 ADR への決定事項の反映、WBS の見直し、対策元 backlog への反映
- ✅ 2. 前提合意と残懸念の解消 (第 1 ゲート)
    - ✅ 2.1. 全論点に対する未解決事項および質問の解消確認
    - ✅ 2.2. 方針・前提条件の合意確定
- ✅ 3. 最終仕様の作成と承認の受付
    - ✅ 3.1. `261205-makefw-windows-long-path-design.md` の作成 (対策元 backlog の状態を「対応中」へ更新)
    - ✅ 3.2. 最終仕様における受入条件と整合性の確認
    - ✅ 3.3. 最終仕様の承認の受付 (第 2 ゲート。2026-12-05 02:27 に承認)
- ✅ 4. 承認された最終仕様に従った作業の実施 (Linux の実装はサブエージェント A1 と A2 が並行し、統括がレビューする。Windows の検証は Windows 側のセッションが担当)
    - ✅ 4.1. [A1] 着手前の調査: 相対パスを前提とする処理の洗い出し (修正は testfw の `compute_test_signature.sh` の 1 か所)。CI のランナーの make.exe のマニフェストは Windows の検証で確かめる
    - ✅ 4.2. [A1] E: `_path_functions.mk`、`prepare.mk` で 5 つの変数を畳んだ絶対パスで渡す (Windows、空白なし)
    - ✅ 4.3. [A1] C: TEST_SRCS と ADD_SRCS の 260 文字以上のソースの停止
    - ✅ 4.4. [A1] F: `framework/makefw/bin/` の上限の検査スクリプトと `bin_test` の試験
    - ✅ 4.5. [A1] porter の BL-006 の判定 (MSVC のコンパイルのレシピの長さ)
    - ✅ 4.6. [A1] 正本文書 (`framework/makefw/docs/path-restrictions.md` など) とコメントへの反映
    - ✅ 4.7. [A2] BOM のない ps1 の 4 本への BOM の付与と、`app/general/bin/` の BOM の検査と試験
    - ✅ 4.8. [A2] `makemain.mk` の libsrc と src の順序 (cjson、lua、sqlite の clean 直後の make -j4 の確認)
    - ✅ 4.9. [A2] testfw の `test_long_add_srcs_keeps_recipes_short` のファイル名の短縮
    - ✅ 4.10. [A2] `.github/workflows/ci.yml` の Linux のジョブへの F と BOM の検査の追加
    - ✅ 4.10a. [A1] Q-010 と Q-011 の反映 (include_override の 2 か所、F の obj の数え方)
    - ✅ 4.11. Linux の局所検証 (makefw と testfw の bin_test、app/general の bin_test、影響する app のビルド) と統括のレビュー (makefw の bin_test 8 グループ、testfw の bin_test 133 件、app/general の bin_test 174 件、F の検査 (最大長 155 文字、上限 103 文字)、process-orchestration-sample のテストが成功)
    - ✅ 4.12. Windows の検証 (100 文字のルートで makefw と testfw の bin_test、全 app のビルド、TEMP 81 文字以上の testfw の試験) (1 回目は全 app のビルドがリンクのレシピの上限で失敗。ほかは成功)
    - ✅ 4.12a. [A1] Q-012 の反映 (Windows のリンクのレシピの応答ファイル化) と Linux の bin_test (makefw 952520d。統括のレビューで、空白を含む /MANIFESTINPUT の値が行に分かれる問題を直した)
    - ✅ 4.12b. Windows の再検証 (長いルートの全 app のビルド) (全 app のビルドが成功。表示の 2 重化を修正し、実行体と DLL のリンクの表示と省略を確認)
    - ✅ 4.13. コミット、push、CI の確認 (案件 261205-blank-line-migration と共有の 1 回)。CI 47496021686 (ルート 0e590392) が全ジョブ成功。警告のまとめの注釈と *-warns はなし
    - ✅ 4.14. 受入条件への適合確認 (9 項目すべて適合)
    - ✅ 4.15. 簡易 ADR の最終確認 (LADR-001 から LADR-007 が実装と一致)
    - ✅ 4.16. 残課題一覧の再構築と整理、対策元 backlog の最終状態の確定 (BL-001 は案件 261205-path-space-doc-alignment へ移管、BL-002 は `../current/261205-makefw-windows-long-path-remaining-backlog.md` へ移管。対策元の BL-007、BL-008、BL-009、porter 棚卸しの BL-006 は対策済み)
- ✅ 5. 成果物の承認の受付 (第 3 ゲート)
    - ✅ 5.1. 成果物・検証結果・残課題の提示
    - ✅ 5.2. 成果物の承認の受付 (2026-12-05 22:54 にユーザーが対話で承認)

## 対象と参照資料

対象成果物: `framework/makefw/makefiles/` のパスの正規化と検査、`framework/makefw/bin_test/` の試験、`framework/makefw/docs/` の該当文書。束ねる小項目の回答しだいで、`framework/makefw/bin_internal/msvc_output_filter.ps1`、`framework/testfw/.github/scripts/Add-VSBT-Env-x64.ps1`、`app/cjson/test`、`app/lua/test`、`app/sqlite/test`、`framework/makefw/makefiles/makemain.mk`、`framework/makefw/makefiles/_msvc_compile.mk` も対象になります。

今回の対象範囲: consumable-phase2 の BL-009 (主対象)。束ねる候補は、同 BL-007、BL-008 と、porter 棚卸しの BL-006 です。cplat の製品コードの長いパス (general 棚卸しの BL-018 から BL-022) は対象外です。

書き込み可能な検討文書: この文書、検討用 Markdown (`261205-makefw-windows-long-path-discussion.md`)、簡易 ADR (`261205-makefw-windows-long-path-lightadr.md`)

参照資料と版: ルート 57dc5f94、makefw 7f4158c、testfw f20d3bc (2026-12-05)。BL-009 の調査結果 (2026-12-04、Windows ビルド 26300) は対策元の残課題一覧の「着手前の調査」にあります。

## 観点別の確認

| 観点 | 状態 | 根拠・関連 Q |
| --- | --- | --- |
| 目的・利用者 | 確認済み | 開発者と CI が、Windows で深いパスに置いたワークスペースをビルドできること。ユーザーの指示 (2026-12-05「案件 A と B で進める」) と BL-009 の優先度の見直し (2026-12-04) |
| 範囲・境界 | 確認済み | [Q-001](261205-makefw-windows-long-path-discussion.md#q-001-長いパスへの対策の範囲)、[Q-002](261205-makefw-windows-long-path-discussion.md#q-002-testfw-の試験のファイル名を短くするか)、[Q-005](261205-makefw-windows-long-path-discussion.md#q-005-bom-のない-ps1-を束ねるか)、[Q-006](261205-makefw-windows-long-path-discussion.md#q-006-libsrc-と-src-の順序の直し方)、[Q-007](261205-makefw-windows-long-path-discussion.md#q-007-msvc-のコマンド行の問題を束ねるか) |
| 入力・根拠 | 確認済み | 対策元 BL-009 の実測 (境界 260 文字、app ごとの上限、マニフェスト) |
| 整合性・依存関係 | 確認済み | [Q-003](261205-makefw-windows-long-path-discussion.md#q-003-空白を含むワークスペースの扱い) (相対パスへ正規化する現行の設計との関係) |
| 実現性・例外 | 確認済み | [Q-004](261205-makefw-windows-long-path-discussion.md#q-004-保証するワークスペースのルートの長さ) |
| 受入条件・検証 | 確認済み | [Q-008](261205-makefw-windows-long-path-discussion.md#q-008-windows-での長いルートの検証の範囲)、[Q-009](261205-makefw-windows-long-path-discussion.md#q-009-案件-b-と-ci-を共有するか) |

## 質問一覧

| Q-ID | 論点 | 状態 | 依存・関連 | 反映先の決定 |
| --- | --- | --- | --- | --- |
| [Q-001](261205-makefw-windows-long-path-discussion.md#q-001-長いパスへの対策の範囲) | 長いパスへの対策の範囲 | 解決済み | なし | LADR-002 |
| [Q-002](261205-makefw-windows-long-path-discussion.md#q-002-testfw-の試験のファイル名を短くするか) | testfw の試験のファイル名を短くするか | 解決済み | Q-001、Q-003 | LADR-004 |
| [Q-003](261205-makefw-windows-long-path-discussion.md#q-003-空白を含むワークスペースの扱い) | 空白を含むワークスペースの扱い | 解決済み | Q-001 | LADR-002 |
| [Q-004](261205-makefw-windows-long-path-discussion.md#q-004-保証するワークスペースのルートの長さ) | 保証するワークスペースのルートの長さ | 解決済み | Q-001 | LADR-003 |
| [Q-005](261205-makefw-windows-long-path-discussion.md#q-005-bom-のない-ps1-を束ねるか) | BOM のない ps1 を束ねるか | 解決済み | なし | LADR-005 |
| [Q-006](261205-makefw-windows-long-path-discussion.md#q-006-libsrc-と-src-の順序の直し方) | libsrc と src の順序の直し方 | 解決済み | なし | LADR-005 |
| [Q-007](261205-makefw-windows-long-path-discussion.md#q-007-msvc-のコマンド行の問題を束ねるか) | MSVC のコマンド行の問題を束ねるか | 解決済み | なし | LADR-005 |
| [Q-008](261205-makefw-windows-long-path-discussion.md#q-008-windows-での長いルートの検証の範囲) | Windows での長いルートの検証の範囲 | 解決済み | Q-004 | LADR-006 |
| [Q-009](261205-makefw-windows-long-path-discussion.md#q-009-案件-b-と-ci-を共有するか) | 案件 B と CI を共有するか | 解決済み | 案件 B (`app/general/docs/prompts/past/261205-blank-line-migration-overview.md`) | LADR-006 |
| [Q-010](261205-makefw-windows-long-path-discussion.md#q-010-include_override-の渡し方) | include_override の渡し方 | 解決済み | Q-001、Q-004 | LADR-002 |
| [Q-011](261205-makefw-windows-long-path-discussion.md#q-011-上限の検査での-obj-の数え方) | 上限の検査での obj の数え方 | 解決済み | Q-004 | LADR-003 |
| [Q-012](261205-makefw-windows-long-path-discussion.md#q-012-windows-のリンクのレシピの長さの上限への対処) | Windows のリンクのレシピの長さの上限への対処 | 解決済み | Q-004 | LADR-007 |

## 対象成果物と合意版

最終決定事項 (最終仕様) の設計書: `261205-makefw-windows-long-path-design.md`

検討用 Markdown の合意版 (第 1 ゲート): 版 2 (2026-12-05 02:18)

最終仕様 (design.md) の合意版 (第 2 ゲート): 2026-12-05 02:24 版 (2026-12-05 02:27 に承認)。2026-12-05 08:10 に Q-010、Q-011 の回答を反映して改版

更新予定の成果物: 最終仕様の「対象と範囲」のとおり

受入条件: 最終仕様の「受入条件」のとおり

## 経緯

| 日時 (JST) | 出来事 | 内容・参照先 |
| --- | --- | --- |
| 2026-12-05 01:10 | 案件の開始 | ユーザーの指示「案件 A と B で進める」(2026-12-05、対話)。案件 A は、Fable による次のイテレーションの案件の選定 (2026-12-04) の推奨案。全体管理文書、検討用 Markdown、簡易 ADR を作成し、対策元の残課題一覧の状態を「検討中」へ更新 |
| 2026-12-05 02:18 | 回答の記録と第 1 ゲートの通過 | Q-001 から Q-009 の回答 (すべて推奨案) を記録し、全 Q を解決済みにした。簡易 ADR に LADR-002 から LADR-006 を追加。検討用 Markdown の版を 2 とした |
| 2026-12-05 02:25 | 最終仕様の作成 | `261205-makefw-windows-long-path-design.md` を作成。BOM のない第一者の ps1 が 4 本 (BL-007 の記載は 2 本) あることを確認し、検査を通すため 4 本を対象にした。第 2 ゲートの承認待ち |
| 2026-12-05 02:27 | 第 2 ゲートの通過 | ユーザーが対話で「承認します。claude シリーズのサブエージェントで作業を進めてあなたは管理とレビュー。別 OS で待機している claude も用意してあります」と指示。作業 WBS の 4 を担当付きで詳細化 |
| 2026-12-05 07:55 | 作業の中断と追加の Q | 実装の担当 A1 の報告で、仕様の 5 つの変数に入らない include_override が 100 文字のルートで上限に当たること、F の obj の数え方が Windows の深さより短いことが判明。Q-010、Q-011 を追加し、WBS 4.11 をブロック中にした |
| 2026-12-05 08:10 | 追加の Q の回答と最終仕様の改版 | Q-010 A (include_override も畳んだ絶対パス)、Q-011 A (obj にランタイム別の階層の 4 文字を加える) を記録し、最終仕様の「パスの渡し方」と「上限の検査」を改めた。回答はユーザーが選択した推奨案で、合意済みの方針の範囲内のため、第 2 ゲートの承認を改めて求めずに作業を再開した |
| 2026-12-05 08:40 | Linux の検証の完了とコミット | A1 が Q-010、Q-011 を反映し、Linux の検証がすべて成功。統括のレビューの後、gtest、testfw、makefw、ルートへコミットして push ([skip ci])。Windows 側のセッションへ検証を依頼 |
| 2026-12-05 10:59 | Windows の検証で上限を検出 | Windows 側のセッションの長いルート (100 文字) の検証で、makefw の bin_test の試験の不備 1 件 (Windows で 260 文字以上のソースを作れない試験。修正して makefw 1056333 で push) と、全 app のビルドでのリンクのレシピの切り詰め (cplat のテストの 10 のターゲット。レシピ 8,370 文字) を検出。最終仕様に従って作業を止め、対処の Q-012 を追加し、検討用 Markdown を版 5 にした |
| 2026-12-05 11:05 | Q-012 の回答と最終仕様の改版 | Q-012 A を記録し、LADR-007 を追加、最終仕様の「MSVC のコマンド行の判定」と受入条件 6 を改めた。Windows 側のセッションの最終報告: makefw、testfw、app/general の bin_test と TEMP 100 文字の試験は成功、`obj/` の最長の相対パスは 118 文字 (見積もりの上限 158 文字の内)。全 app のビルドは、修正の後に再検証する |
| 2026-12-05 11:38 | リンクのレシピの修正と CI | A1 が Q-012 を実装 (実行体と DLL のリンクの引数、依存、表示を $(file) で書き出す)。統括のレビューで、引数を空白で行に分けると空白を含む `/MANIFESTINPUT:"..."` が link.exe で 2 つに分かれるため、前後の引数を 1 行で書くよう直し、試験に空白を含むマニフェストのパスを加えた。makefw の bin_test 8 グループが成功。makefw 952520d、ルート 7c50e1d7 で push し、ユーザーの許可 (CI は 2 本まで並列) により、修正の前の版 (d6d2e573) と並行して CI を起動。Windows 側のセッションへ長いルートの再検証を依頼 |
| 2026-12-05 15:55 | Windows の再検証の完了 | 長いルート (100 文字) で、全 app のビルドが成功 (1 時間 02 分、内容のある .warn は 0 件)。リンクの表示が引数を 2 重に示す事象を Windows 側のセッションが検出し、表示を「リンカー @応答ファイル」にする修正 (makefw b09744b) で解消。実行体と DLL のリンク、表示、2 回目の make での省略を確認。`obj/` の配下の最長の相対パスは 152 文字 (process-orchestration-sample の `.exe.link.mk.output`) で、見積もりの上限 158 文字に対する残りは 6 文字。F の検査が Windows だけにある成果物を 2 文字短く数える点を残課題 BL-002 に記録 |
| 2026-12-05 22:16 | CI の確認と受入条件の照合 | 先の 2 本の CI (47466858584、47468704646) は、Windows の bin_test で、`test_linux_does_not_stop` の skip が「予期しない skip」と数えられて失敗した。bin_test の集計は理由が `[Linux]` で始まる skip を想定どおりとするため、理由に `[Linux]` を付けた (makefw b42a05d)。修正の後の CI 47496021686 は全ジョブが成功し、警告はない。受入条件の 9 項目に適合 (1 と 8 は CI、2、3、6 は Windows 側のセッションの長いルートでの検証、4、5、7 は試験と CI の検査、9 は porter の BL-006 を最長のレシピ約 4,720 文字で「閉じてよい」と判定)。残課題 BL-001 を案件 261205-path-space-doc-alignment へ移管し、対策元の 4 件を対策済みにした |
| 2026-12-05 22:54 | 第 3 ゲートの承認 | ユーザーが対話で「A と B の完了を承認します」と承認。案件を完了とし、文書を past へ移す |
| 2026-12-05 22:58 | 未着手の残課題の移管 | past へ移した後、残課題一覧に未着手の BL-002 が残っていたことをユーザーが指摘 (past へ移すのは、全項目が対策済み、対策不要、または移管済の案件だけ)。BL-002 を `../current/261205-makefw-windows-long-path-remaining-backlog.md` の BL-001 として移管し、残課題一覧の状態を移管済にした |

## 反映と検証の記録

未着手。
