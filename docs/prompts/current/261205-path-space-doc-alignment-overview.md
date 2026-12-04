<!--
生成元: agree-before-implement スキル
文書種別: 全体管理文書 (overview)
最終更新日時: 2026-12-05 08:30:55 JST
最終更新エージェント: claude code (Fable 5.2) / セッション ID: session_01KJc53R2XfgT46ezF35ydEq
稼働 OS: Linux (WSL)
上流文書: 対策元の残課題一覧 `261205-makefw-windows-long-path-backlog.md` (BL-001)。削除されている場合があります。
下流文書: `261205-path-space-doc-alignment-discussion.md` (検討用 Markdown)、`261205-path-space-doc-alignment-lightadr.md` (簡易 ADR)、`261205-path-space-doc-alignment-design.md` (最終仕様)、`261205-path-space-doc-alignment-backlog.md` (残課題一覧)。未作成の場合や、削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。この文書と、ユーザーが編集した最新の検討用 Markdown を読み直し、作業 WBS の `← **CURRENT**` の項目から再開します。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。`← **CURRENT**` の項目は処理が中止された項目である場合があり、どこまで進んでいたかは文書だけでは分かりません。対象成果物の内容を確認して実施済みの範囲を特定してから、作業を再開してください。`← **CURRENT**` がなく、作業 WBS がすべて完了 (✅) であれば、この案件の合意フローは完了しています。
-->

# 261205 空白を含むパスの記載の整合 全体管理

ファイル名: `261205-path-space-doc-alignment-overview.md`

この文書は、案件の識別、作業 WBS、対象範囲、確認状況、経緯を管理します。質問と回答の本文は検討用 Markdown (`261205-path-space-doc-alignment-discussion.md`) に、決定事項は簡易 ADR (`261205-path-space-doc-alignment-lightadr.md`) に記載し、この文書には重複して記載しません。

## 案件の識別

検討 ID: 261205-path-space-doc-alignment

検討用 Markdown の版: 1

状態: 検討中

## 作業 WBS と進捗管理

小項目 (末端項目) 1 件ごとに、着手直前と完了直後にこの文書を更新します。決定事項は簡易 ADR に、見送り事項や範囲外の気付きは残課題一覧 (`261205-path-space-doc-alignment-backlog.md`) に記録します。対策元の残課題一覧 (`261205-makefw-windows-long-path-backlog.md` の BL-001) の状態と経緯も、進行に応じて随時更新します。

項目 4 の作業対象は、現時点の見込みです。Q&A の回答に応じて見直します。

> [!IMPORTANT]
> 対策元の残課題一覧は、進行中の案件 261205-makefw-windows-long-path のもので、整理状態が「随時追記中」です。この案件の項目 2 以降 (第 1 ゲート以降) は、案件 261205-makefw-windows-long-path の第 3 ゲートの通過後に着手します。対策元の残課題一覧が第 3 ゲートの前に再構築され、課題 ID が振り直された場合は、この文書の参照を更新します。

凡例: ⏸️ 未着手、🔄 実施中、🚫 ブロック中、⚠️ 要注意、✅ 完了。現在取り組んでいる項目の末尾に `← **CURRENT**` を付けます。

- 🚫 1. 検討用 Markdown のための情報収集と質問の実施
    - ✅ 1.1. 前提条件と要求事項の調査 (`docs/path-restrictions.md` と `docs/makeparts.md` の記載、`makefiles/_path_functions.mk` の実装、`bin_test/test_path_spaces.py` などの既存の試験。対策元の BL-001 を「検討中」へ更新し、継続案件の開始を記録)
    - ✅ 1.2. 課題・論点の抽出と確認項目 ([Q-001](261205-path-space-doc-alignment-discussion.md#q-001-記載を合わせる向き) から [Q-003](261205-path-space-doc-alignment-discussion.md#q-003-詳細の記載の置き場所)) の作成
    - 🚫 1.3. Q&A ターンごとのユーザー回答の受付と記録。停止理由: [Q-001](261205-path-space-doc-alignment-discussion.md#q-001-記載を合わせる向き) から [Q-003](261205-path-space-doc-alignment-discussion.md#q-003-詳細の記載の置き場所) の回答待ち ← **CURRENT**
    - ⏸️ 1.4. 回答に基づく前提・制約の検証、簡易 ADR への決定事項の反映、WBS の見直し、対策元の残課題一覧への合意方針の反映
- ⏸️ 2. 前提合意と残懸念の解消 (第 1 ゲート: 最終仕様作成への着手。案件 261205-makefw-windows-long-path の第 3 ゲートの通過後)
    - ⏸️ 2.1. 全論点に対する未解決事項および質問の解消確認 (対策元の残課題一覧の再構築の結果と、`docs/path-restrictions.md` の最新の内容の再確認を含む)
    - ⏸️ 2.2. 方針・前提条件の合意確定
- ⏸️ 3. 最終決定事項 (最終仕様) の作成と承認の受付
    - ⏸️ 3.1. `261205-path-space-doc-alignment-design.md` の作成 (対策元の BL-001 の状態を「対応中」へ更新)
    - ⏸️ 3.2. 最終仕様における受入条件と整合性の確認
    - ⏸️ 3.3. 対話セッションにおける最終仕様の承認の受付 (第 2 ゲート)
- ⏸️ 4. 承認された最終仕様に従った作業の実施
    - ⏸️ 4.1. 動作の確認 ([Q-002](261205-path-space-doc-alignment-discussion.md#q-002-記載の前の動作確認の範囲) の回答に従う。既存の `bin_test/test_path_spaces.py` の実行、または空白を含む一時ディレクトリでの代表の app のビルド)
    - ⏸️ 4.2. `docs/path-restrictions.md` の「概要」と「make 共通の制約: スペースを含むパス」の書き直し
    - ⏸️ 4.3. `docs/makeparts.md` の「半角空白を含むパス」との相互の案内の調整 ([Q-003](261205-path-space-doc-alignment-discussion.md#q-003-詳細の記載の置き場所) の回答に従う)
    - ⏸️ 4.4. 機械的検証 (`text_style_jp.py`、文書内のリンクの確認)
    - ⏸️ 4.5. 受入条件への適合確認
    - ⏸️ 4.6. 簡易 ADR の最終確認
    - ⏸️ 4.7. 残課題一覧の再構築と整理、対策元の BL-001 の最終状態の確定
- ⏸️ 5. 成果物の承認の受付 (第 3 ゲート)
    - ⏸️ 5.1. 成果物・検証結果・残課題の提示
    - ⏸️ 5.2. 対話セッションにおける成果物の承認の受付

## 対象と参照資料

対象成果物: `framework/makefw/docs/path-restrictions.md`。回答しだいで、`framework/makefw/docs/makeparts.md` も対象になります。

今回の対象範囲: `framework/makefw/docs/prompts/current/261205-makefw-windows-long-path-backlog.md` の BL-001 (空白を含むワークスペースの扱いが、2 つの文書で食い違う)。makefw の実装と試験は変えません。マルチバイト文字を含むパスの制約 (同じ文書の「Windows 固有の制約」) は対象外です。

書き込み可能な検討文書: この文書、検討用 Markdown (`261205-path-space-doc-alignment-discussion.md`)、簡易 ADR (`261205-path-space-doc-alignment-lightadr.md`)

参照資料と版: ルート 6284ce14、makefw 4102f3c (2026-12-05 の作業ツリー)。案件 261205-makefw-windows-long-path が `docs/path-restrictions.md` に「Windows の長いパスの制約」の節を追記した後の内容です。

着手の時期: この文書は、次のイテレーションに向けて先行して作成しました。実装の着手は、いまのイテレーションの完了後で、かつ案件 261205-makefw-windows-long-path の第 3 ゲートの通過後です。

自走の前提: 特別な実機、管理者権限、別のユーザー、外部への送信は要りません。文書の変更が中心で、Linux (WSL) で完結します。空白を含む配置先の makefw の動作は、既存の `bin_test/test_path_spaces.py` が Linux と Windows の `make bin-test` (CI を含む) で確かめています。[Q-002](261205-path-space-doc-alignment-discussion.md#q-002-記載の前の動作確認の範囲) で統合ワークスペース全体の確認を選んだ場合は、ビルドの時間と、Windows の確認の依頼 (Windows 側のセッション) が加わります。

並行する案件との書き込み先の関係:

- 案件 261205-makefw-windows-long-path が、同じ `docs/path-restrictions.md` と `docs/makeparts.md` を変えています。この案件は、その案件の完了後に着手するため、書き込みは重なりません。
- 進行中の案件 261204-managed-system (cplat) とは、書き込み先が重なりません。
- 次のイテレーションのほかの案件のうち、makefw の文書を変える案件がある場合は、同じファイルへの書き込みを直列にします。

## 観点別の確認

| 観点 | 状態 | 根拠・関連 Q |
| --- | --- | --- |
| 目的・利用者 | 確認済み | makefw の利用者が、空白を含む場所にワークスペースを置けるかを、どの文書を読んでも同じに理解できるようにします (対策元の BL-001) |
| 範囲・境界 | 未解決 | [Q-002](261205-path-space-doc-alignment-discussion.md#q-002-記載の前の動作確認の範囲) (makefw の範囲の記載にとどめるか、統合ワークスペース全体の動作まで確かめるか) |
| 入力・根拠 | 確認済み | 2 つの文書、実装、既存の試験を 2026-12-05 の作業ツリーで確認しました (検討用 Markdown の [Q-001](261205-path-space-doc-alignment-discussion.md#q-001-記載を合わせる向き) の Context)。着手時に、案件 261205-makefw-windows-long-path の完了後の内容で再確認します |
| 整合性・依存関係 | 未解決 | [Q-001](261205-path-space-doc-alignment-discussion.md#q-001-記載を合わせる向き) (文書と実装のどちらへ合わせるか)、[Q-003](261205-path-space-doc-alignment-discussion.md#q-003-詳細の記載の置き場所) (2 つの文書の役割の分担) |
| 実現性・例外 | 確認済み | 文書の変更で実現できます。保護されない空白 (ワークスペース内のディレクトリ名、ワークスペース外のパス) の扱いは、`docs/makeparts.md` に記載済みです |
| 受入条件・検証 | 未解決 | [Q-002](261205-path-space-doc-alignment-discussion.md#q-002-記載の前の動作確認の範囲) |

## 質問一覧

各 Q の本文は検討用 Markdown にあります。

| Q-ID | 論点 | 状態 | 依存・関連 | 反映先の決定 |
| --- | --- | --- | --- | --- |
| [Q-001](261205-path-space-doc-alignment-discussion.md#q-001-記載を合わせる向き) | 記載を合わせる向き | 未回答 | なし | 未反映 |
| [Q-002](261205-path-space-doc-alignment-discussion.md#q-002-記載の前の動作確認の範囲) | 記載の前の動作確認の範囲 | 未回答 | Q-001 | 未反映 |
| [Q-003](261205-path-space-doc-alignment-discussion.md#q-003-詳細の記載の置き場所) | 詳細の記載の置き場所 | 未回答 | Q-001 | 未反映 |

## 対象成果物と合意版

最終決定事項 (最終仕様) の設計書: `261205-path-space-doc-alignment-design.md`

検討用 Markdown の合意版 (第 1 ゲート): 未確定 (残懸念なし確認時に確定)

最終仕様 (design.md) の合意版 (第 2 ゲート): 未承認

更新予定の成果物: 未確定 (作業 WBS の項目 4 が現時点の見込み)

受入条件: 未確定

## 経緯

| 日時 (JST) | 出来事 | 内容・参照先 |
| --- | --- | --- |
| 2026-12-05 08:30 | 案件の開始 | 次のイテレーションに向けて、統括の指示で全体管理文書と検討用 Markdown を先行して作成。実装の着手は、いまのイテレーションの完了後で、案件 261205-makefw-windows-long-path の第 3 ゲートの通過後 |

## 反映と検証の記録

未着手。作業後の対応箇所、検証結果、未完了項目を記録します。
