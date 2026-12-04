<!--
生成元: agree-before-implement スキル
文書種別: 全体管理文書 (overview)
最終更新日時: 2026-12-04 14:04:00 JST
最終更新エージェント: claude code (Opus 5.5。一括進行の統括 session_01KJc53RVYNGgfcitng7LYAm)
稼働 OS: Linux (WSL)
上流文書: なし (2026-12-01 の対話でのユーザーの決定から開始した案件です)。過去の残課題 `../past/261125-makefw-backlog-backlog.md` の BL-002 を、2026-12-01 からこの案件で対策します。
下流文書: `261201-makefw-test-src-copy-regeneration-discussion.md` (検討用 Markdown)、`261201-makefw-test-src-copy-regeneration-lightadr.md` (簡易 ADR)、`261201-makefw-test-src-copy-regeneration-design.md` (最終仕様)、`261201-makefw-test-src-copy-regeneration-backlog.md` (残課題一覧)。未作成の場合や、削除されている場合があります。
関連案件: `../../../../testfw/docs/prompts/current/261201-testfw-test-src-copy-rule-overview.md` (testfw 側の再発防止策 (案 C) の全体管理文書)。削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。この文書と、ユーザーが編集した最新の検討用 Markdown を読み直し、作業 WBS の `← **CURRENT**` の項目から再開します。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。`← **CURRENT**` の項目は処理が中止された項目である場合があり、どこまで進んでいたかは文書だけでは分かりません。対象成果物の内容を確認して実施済みの範囲を特定してから、作業を再開してください。`← **CURRENT**` がなく、作業 WBS がすべて完了 (✅) であれば、この案件の合意フローは完了しています。
-->

# 261201 テスト ソース複製の再生成 全体管理

ファイル名: `261201-makefw-test-src-copy-regeneration-overview.md`

この文書は、案件の識別、作業 WBS、対象範囲、確認状況、経緯を管理します。質問と回答の本文は検討用 Markdown (`261201-makefw-test-src-copy-regeneration-discussion.md`) に、決定事項は簡易 ADR (`261201-makefw-test-src-copy-regeneration-lightadr.md`) に記載し、この文書には重複して記載しません。

関連案件: testfw の文書と `AGENTS.md` に複製の編集規則を明記する案件 (案 C) は、[261201 テスト ソース複製の編集規則 全体管理](../../../../testfw/docs/prompts/current/261201-testfw-test-src-copy-rule-overview.md) で管理します。

## 案件の識別

検討 ID: `261201-makefw-test-src-copy-regeneration`

検討用 Markdown の版: 3

状態: 完了 (2026-12-04、第 3 ゲート通過。ユーザーが対話で一括進行の 8 案件の成果物を承認)

## 作業 WBS と進捗管理

この案件の作業 WBS です。各ゲートの通過・承認および作業の進行に従って、小項目 (末端項目) 1 件ごとに着手直前と完了直後に都度この文書を更新します。決定事項は、Q を解決済みにした時点、またはユーザーが決定を明示した時点で簡易 ADR へ反映します。見送りの決定や範囲外の気付きは、生じた時点で残課題一覧 (`261201-makefw-test-src-copy-regeneration-backlog.md`) に追記します。

凡例: ⏸️ 未着手、🔄 実施中、🚫 ブロック中、⚠️ 要注意、✅ 完了。現在取り組んでいる項目の末尾に `← **CURRENT**` を付けます。

- ✅ 1. 検討用 Markdown のための情報収集と質問の実施
    - ✅ 1.1. 前提条件と要求事項の調査 (`makefiles/_collect_srcs.mk`、`makefiles/makesrc_c_cpp.mk` と `makefiles/makelibsrc_c_cpp.mk` の `generate_cp_src_rule`、`makefiles/_msvc_compile.mk`、`docs/makeparts.md` の「TEST_SRCS / ADD_SRCS の留意事項」、`bin_test/source_classification_selftest.py`、過去案件 `261125-makefw-backlog`)
    - ✅ 1.2. 課題・論点の抽出と明確化のための確認項目 ([Q-001](261201-makefw-test-src-copy-regeneration-discussion.md#q-001-複製を作り直すかの判定方式) から [Q-006](261201-makefw-test-src-copy-regeneration-discussion.md#q-006-検証の範囲)) の作成
    - ✅ 1.3. Q&A ターン 1 ([Q-001](261201-makefw-test-src-copy-regeneration-discussion.md#q-001-複製を作り直すかの判定方式) から [Q-006](261201-makefw-test-src-copy-regeneration-discussion.md#q-006-検証の範囲)) のユーザー回答の受付と記録 (2026-12-01 18:52:56 JST、Tetsuo Honda)
    - ✅ 1.4. ターン 1 の回答の検証、簡易 ADR への決定事項の反映 (LADR-001 の変更、LADR-003 から LADR-005 の追加)、WBS の見直し
    - ✅ 1.5. 過去の残課題 BL-002 の取り込み (対象範囲と受入条件への追加、LADR-006 の追加、対策元 `../past/261125-makefw-backlog-backlog.md` の経緯への追記)
    - ✅ 1.6. 追加の確認項目 ([Q-007](261201-makefw-test-src-copy-regeneration-discussion.md#q-007-日付とサイズを比べる相手) から [Q-009](261201-makefw-test-src-copy-regeneration-discussion.md#q-009-判定を行う場所)) の作成
    - ✅ 1.7. Q&A ターン 2 ([Q-007](261201-makefw-test-src-copy-regeneration-discussion.md#q-007-日付とサイズを比べる相手) から [Q-009](261201-makefw-test-src-copy-regeneration-discussion.md#q-009-判定を行う場所)) のユーザー回答の受付と記録 (2026-12-01 19:22:27 JST 保存、Tetsuo Honda)
    - ✅ 1.8. ターン 2 の回答の検証、[Q-001](261201-makefw-test-src-copy-regeneration-discussion.md#q-001-複製を作り直すかの判定方式)、[Q-002](261201-makefw-test-src-copy-regeneration-discussion.md#q-002-手で編集された複製を検出したときの扱い)、[Q-004](261201-makefw-test-src-copy-regeneration-discussion.md#q-004-_makefw_forced_copy_targets-の扱い) の解決、記録の場所の調査 ([Q-007](261201-makefw-test-src-copy-regeneration-discussion.md#q-007-日付とサイズを比べる相手) の補足への対応)、一時ディレクトリでの試作による実現性の確認、簡易 ADR への決定事項の反映 (LADR-001 の変更、LADR-004 の事実の追記、LADR-007 と LADR-008 の追加)、WBS の見直し
- ✅ 2. 前提合意と残懸念の解消 (第 1 ゲート: 最終仕様作成への着手)
    - ✅ 2.1. 全論点に対する未解決事項および質問の解消確認 ([Q-001](261201-makefw-test-src-copy-regeneration-discussion.md#q-001-複製を作り直すかの判定方式) から [Q-009](261201-makefw-test-src-copy-regeneration-discussion.md#q-009-判定を行う場所) のすべてが解決済み。観点別の確認のすべてが確認済み)
    - ✅ 2.2. 方針・前提条件の合意確定 (簡易 ADR の決定事項と、根拠となった解決済み Q の回答またはユーザーの明示的な指示との一致を確認。検討用 Markdown の合意版は 3)
- ✅ 3. 最終決定事項 (最終仕様) の作成と承認の受付
    - ✅ 3.1. `261201-makefw-test-src-copy-regeneration-design.md` の作成 (作成の時点で、対策元 `../past/261125-makefw-backlog-backlog.md` の BL-002 に最終仕様のパスと対策方針を追記)
    - ✅ 3.2. 最終仕様における受入条件と整合性の確認
    - ✅ 3.2a. 対象範囲の追加 (残課題一覧の BL-001 と BL-002。2026-12-01 の対話でのユーザーの指示) に伴う、原因の確定、一時ディレクトリでの試作、簡易 ADR (LADR-009 の追加、LADR-001 の変更) と最終仕様の改訂、残課題一覧の状態の更新
    - ✅ 3.3. 対話セッションにおける最終仕様の承認の受付 (第 2 ゲート: 作業着手の合意)。2026-12-02 の対話で、ユーザーが承認
- ✅ 4. 承認された最終仕様に従った作業の実施 (単位の番号は最終仕様の作業単位)
    - ✅ 4.1. U1: 記録の照合スクリプトの追加 (`bin_internal/placement_scan.sh`)
    - ✅ 4.2. U2: 解析時の検出処理の置き換え (`makefiles/_collect_srcs.mk`)
    - ✅ 4.3. U3: 配置の規則の共通の断片への集約と、複製の規則の変更、リンクへ戻るときのオブジェクトの作り直し、inject の結合の改行の判定の修正 (`makefiles/_place_srcs.mk` の追加、`makefiles/makesrc_c_cpp.mk` と `makefiles/makelibsrc_c_cpp.mk` の置き換え)
    - ✅ 4.4. U4: 局所テストの拡張 (`bin_test/source_classification_selftest.py`。リンクへ戻った後の再コンパイルと、結合の結果の改行の確認を含む)
    - ✅ 4.5. U5: 正本ドキュメントへの永続的知見の反映 (`docs/makeparts.md`)
    - ✅ 4.6. U6: Linux での局所テストと機械的検証 (`source_classification_selftest.py`、`test_path_spaces.py`、`text_style_jp.py`)
    - ✅ 4.7. U7: Windows 側のセッションでの局所テスト
    - ✅ 4.8. U8: Linux での inject を使う app のテスト ディレクトリ 1 つ (app/cplat の `shutdownTest`) のビルドとテスト (別の作業の make の完了後)
    - ✅ 4.9. testfw 側の案件 (`261201-testfw-test-src-copy-rule`) の U6 と U7 の着手条件の通知と、同じ時期の反映 (主エージェント)
    - ✅ 4.10. 対策元 `../past/261125-makefw-backlog-backlog.md` の BL-002 の状態と対処結果の更新
    - ✅ 4.11. 受入条件への適合確認 (全作業の完了確認)
    - ✅ 4.12. 簡易 ADR の最終確認
    - ✅ 4.13. 残課題一覧の再構築と整理 (BL-001 と BL-002 を対策済みへ更新。新たな残課題なし)
- ✅ 5. 成果物の承認の受付 (第 3 ゲート)
    - ✅ 5.1. 成果物・検証結果・残課題の提示
    - ✅ 5.2. 対話セッションにおける成果物の承認の受付 (「承認」または「完了」の受領によるスキル完了) (2026-12-04、ユーザーが対話で承認)

## 対象と参照資料

対象成果物: framework/makefw の、`TEST_SRCS` / `ADD_SRCS` をテスト (またはライブラリ) のディレクトリへ複製する規則 (`CP_SRCS` の配置の規則) と、その局所テスト、正本文書

今回の対象範囲:

- 複製を手で編集しても、次のビルドで生成した内容へ戻るようにすること (案 A。2026-12-01 の対話でユーザーが採用を決定)。作り直すかは、生成のたびに書く記録と現在の日付とサイズの不一致で判定します ([LADR-001](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-001-複製の規則をビルドのたびに製品と一致させる))
- inject ファイルやフィルター ファイルを追加・削除した次のビルドで、複製がその時点の構成で作り直されるようにすること (過去の残課題 `261125-makefw-backlog` の BL-002。2026-12-01 にこの案件へ移管。[LADR-006](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-006-inject-とフィルターの削除後の古い複製をこの案件で対策する))
- Linux で、inject ファイルやフィルター ファイルを削除して引き込みが複製からリンクへ戻ったときに、以前の複製から作ったオブジェクトを再コンパイルさせること (この案件の残課題一覧の BL-001。2026-12-01 の対話でのユーザーの指示で対象に追加。[LADR-009](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-009-試作で見つけた-2-件をこの案件で直す))
- inject の結合の末尾の改行の判定を直し、空行が余分に入らないようにすること (同 BL-002。同上)
- 対象外: シンボリック リンクの経路 (`LINK_SRCS`) のうち、複製からリンクへ戻るとき以外の動作、複製の読み取り専用化 (案 B)、複製の末尾への編集禁止コメント (案 D)、testfw の文書と `AGENTS.md` (関連案件で扱う)

書き込み可能な検討文書: この文書、検討用 Markdown (`261201-makefw-test-src-copy-regeneration-discussion.md`)、簡易 ADR (`261201-makefw-test-src-copy-regeneration-lightadr.md`)、残課題一覧 (`261201-makefw-test-src-copy-regeneration-backlog.md`)

参照資料と版 (2026-12-01 時点の作業ツリー):

- `framework/makefw/makefiles/_collect_srcs.mk` (`CP_SRCS`、`LINK_SRCS`、`EXTERNAL_SRCS`、`_MAKEFW_FORCED_COPY_TARGETS`、`_MAKEFW_FORCED_LINK_TARGETS` の判定)
- `framework/makefw/makefiles/makesrc_c_cpp.mk` (`generate_link_src_rule`、`_makefw_force_placement`、`generate_cp_src_rule`。536〜574 行目付近)
- `framework/makefw/makefiles/makelibsrc_c_cpp.mk` (同じ内容の `generate_cp_src_rule`。640〜678 行目付近)
- `framework/makefw/makefiles/_msvc_compile.mk` (Windows の一括コンパイルの擬似ターゲットが `$(notdir $(CP_SRCS))` を前提条件に持つ)
- `framework/makefw/makefiles/prepare.mk` (`SHELL := /bin/bash`)
- `framework/makefw/docs/makeparts.md` の「TEST_SRCS / ADD_SRCS の留意事項」
- `framework/makefw/bin_test/source_classification_selftest.py` (リンクとコピーの切り替わり、ドライ ラン、元ソースの更新を確認する既存の局所テスト)
- `framework/makefw/docs/prompts/past/261125-makefw-backlog-design.md` (`_MAKEFW_FORCED_COPY_TARGETS` と `_MAKEFW_FORCED_LINK_TARGETS` を導入した過去案件)
- `framework/makefw/docs/prompts/past/261125-makefw-backlog-backlog.md` の BL-002 (この案件で対策する過去の残課題)
- `app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-design.md` の U17 と、同案件の検討用 Markdown の Q-013 (BL-002 の移管元。U17 の仕様と完了の判定)
- `framework/makefw/makefiles/_flags.mk` の 279 行目から 293 行目 (`OBJDIR` は Linux で `obj`、Windows でビルド構成ごとの `obj/$(MSVC_CRT_SUBDIR)`。`GENDIR` は `gen`)
- `framework/makefw/makefiles/_path_functions.mk` (解析時のリンク名の走査と、ソースの一覧をシェルのコマンド行へ展開しない方針)
- `framework/makefw/bin_internal/find_dirty_srcs.sh` (Windows の再コンパイルの判定)
- `framework/makefw/bin_test/test_path_spaces.py` (空白を含む配置先でのテンプレートの確認)
- `framework/testfw/docs/prompts/current/261201-testfw-test-src-copy-rule-design.md` の U6 と U7 (この案件の実装と同じ時期に反映する testfw 側の単位)
- 各 app の `.gitignore` と `framework/testfw/.gitignore` (`obj/` と `gen/` を対象外にしている)

## 観点別の確認

| 観点 | 状態 | 根拠・関連 Q |
| --- | --- | --- |
| 目的・利用者 | 確認済み | 目的は、テストのディレクトリにある複製を手で編集しても、次のビルドで製品ソース、inject ファイル、フィルター ファイルから生成した内容へ戻し、ローカルのテストが製品と異なるコードで成功する事態をなくすことです。利用者は、makefw でテストやライブラリをビルドする開発者とエージェントです。2026-12-01 の対話で、ユーザーが案 A の採用を決定しました ([LADR-001](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-001-複製の規則をビルドのたびに製品と一致させる))。[Q-001](261201-makefw-test-src-copy-regeneration-discussion.md#q-001-複製を作り直すかの判定方式) の補足により、判定は 100% でなくてよく (救えない場合は `make clean`)、速度を優先することを確認しました。 |
| 範囲・境界 | 確認済み | シンボリック リンクの経路は対象外です ([LADR-001](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-001-複製の規則をビルドのたびに製品と一致させる))。規則の定義の重複は、共通の断片へ集約します ([Q-005](261201-makefw-test-src-copy-regeneration-discussion.md#q-005-複製の規則の定義を-1-か所へ集約するか)、[LADR-004](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-004-配置の規則を共通の断片へ集約する))。過去の残課題 BL-002 を対象範囲に加えました ([LADR-006](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-006-inject-とフィルターの削除後の古い複製をこの案件で対策する))。既存の強制置き換えの仕組み (`_MAKEFW_FORCED_COPY_TARGETS`) は、変数を残して検出処理を 1 つに統合します ([Q-009](261201-makefw-test-src-copy-regeneration-discussion.md#q-009-判定を行う場所)、[LADR-008](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-008-作り直しの検出を-1-つの処理に統合する))。試作で見つけた 2 件 (Linux でリンクへ戻った後のオブジェクトの再コンパイル、inject の結合時の改行の判定) は、2026-12-01 の対話でのユーザーの指示により、この案件の対象範囲に加えました ([LADR-009](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-009-試作で見つけた-2-件をこの案件で直す))。シンボリック リンクの経路は、この 1 点を除いて対象外のままです。 |
| 入力・根拠 | 確認済み | 参照資料は上記のとおりです。現在の規則は、前提条件 (コピー元、フィルター ファイル、inject ファイル) より複製の更新日時が新しければ作り直しません。`docs/makeparts.md` は「`make test` のたびに … `CP_SRCS` は再生成されます」と記載していますが、現在の規則の動作と一致していません。記録の場所は、実際のソースの調査から `obj/.placement/<複製のファイル名>.record` に決まりました ([Q-007](261201-makefw-test-src-copy-regeneration-discussion.md#q-007-日付とサイズを比べる相手) の Assessment)。 |
| 整合性・依存関係 | 確認済み | 回答同士の関係を確認しました。[Q-002](261201-makefw-test-src-copy-regeneration-discussion.md#q-002-手で編集された複製を検出したときの扱い) の回答 (ハッシュを記録) は、検出に使う情報だけが [Q-008](261201-makefw-test-src-copy-regeneration-discussion.md#q-008-手編集の検出に使う情報) の回答 (日付とサイズ) に置き換わり、警告を出して置き換える振る舞いは有効です ([LADR-007](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-007-手で編集された複製は警告を出して作り直す))。[Q-004](261201-makefw-test-src-copy-regeneration-discussion.md#q-004-_makefw_forced_copy_targets-の扱い) の回答 (変数の削除) は、[Q-009](261201-makefw-test-src-copy-regeneration-discussion.md#q-009-判定を行う場所) の回答 (1 つの検出処理として残す) に置き換わります ([LADR-008](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-008-作り直しの検出を-1-つの処理に統合する))。どちらも、後の質問が置き換えを Context に明記しており、解釈に曖昧さはありません。2 つのテンプレートの定義の差 (`sh -e` と `$(ICONV)`) は、事実 ([LADR-004](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-004-配置の規則を共通の断片へ集約する) の「得られた事実」) から `sh -e` と `$(ICONV)` にそろえる形を最終仕様に明記し、第 2 ゲートで確認を受けます ([Q-005](261201-makefw-test-src-copy-regeneration-discussion.md#q-005-複製の規則の定義を-1-か所へ集約するか) の Assessment)。testfw 側の案件の U6 と U7 は、この案件の実装と局所テストの完了を着手の条件とし、同じ時期に反映します。`docs/makeparts.md` と動作の食い違いは、最終仕様の作業単位で直します。 |
| 実現性・例外 | 確認済み | 一時ディレクトリへ複製した makefw で試作し、Linux で、既存の局所テストと追加の段階 (ドライ ラン、変化のないビルド、手編集、コピー元の変更、記録の削除、フィルター ファイルと inject ファイルの削除と追加、clean)、および `test_path_spaces.py` が成功することを確認しました (2026-12-01)。Windows は未確認で、最終仕様の作業単位 (Windows 側のセッションでの局所テスト) で確かめます。未確認の事項 (Windows の `stat` の精度) も同じ単位で確かめます。解析時は読み取りだけを行い、`make -n` でファイルを変えません。記録は複製 1 つにつき 1 ファイルで、並列実行で競合しません。判定で救えない場合 (日付とサイズを保った編集) は `make clean` で救済します ([Q-001](261201-makefw-test-src-copy-regeneration-discussion.md#q-001-複製を作り直すかの判定方式) の補足)。この変更を取り込んだ最初のビルドでは、記録がないため、すべての複製が 1 回作り直されます。追加した 2 件の修正も試作に加え、Linux で局所テスト (リンクへ戻った後の再コンパイル、結合の結果の改行の確認を含む) が成功することを確認しました。リンクの規則のレシピでオブジェクトを削除するだけでは同じビルドで再コンパイルされないことも、試作で確認しました。inject の結合の修正による既存の複製への影響 (空行が 1 行減る) は、行番号に依存するものがないことを調べ、最終仕様に記載しました。 |
| 受入条件・検証 | 確認済み | 検証の範囲は [Q-006](261201-makefw-test-src-copy-regeneration-discussion.md#q-006-検証の範囲) の回答 ([LADR-005](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-005-検証の範囲)) のとおりです。受入条件は「対象成果物と合意版」に記載し、最終仕様の受入条件と作業単位ごとの検証コマンドに展開しました。BL-002 の受入条件 ([LADR-006](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-006-inject-とフィルターの削除後の古い複製をこの案件で対策する)) と、追加した 2 件の受入条件 ([LADR-009](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-009-試作で見つけた-2-件をこの案件で直す)) を含みます。 |

## 質問一覧

各 Q の本文は検討用 Markdown にあります。Q-ID には検討用 Markdown の該当見出しへのリンクを設けます。

| Q-ID | 論点 | 状態 | 依存・関連 | 反映先の決定 |
| --- | --- | --- | --- | --- |
| [Q-001](261201-makefw-test-src-copy-regeneration-discussion.md#q-001-複製を作り直すかの判定方式) | 複製を作り直すかの判定方式 | 解決済み | Q-002、Q-003、Q-004、Q-007、Q-008、Q-009 | LADR-001 |
| [Q-002](261201-makefw-test-src-copy-regeneration-discussion.md#q-002-手で編集された複製を検出したときの扱い) | 手で編集された複製を検出したときの扱い | 解決済み (検出に使う情報は Q-008 の回答が優先) | Q-001、Q-003、Q-008 | LADR-007 |
| [Q-003](261201-makefw-test-src-copy-regeneration-discussion.md#q-003-内容が一致したときの出力) | 内容が一致したときの出力 | 解決済み | Q-001、Q-002 | LADR-003 |
| [Q-004](261201-makefw-test-src-copy-regeneration-discussion.md#q-004-_makefw_forced_copy_targets-の扱い) | `_MAKEFW_FORCED_COPY_TARGETS` の扱い | 解決済み (変数の扱いは Q-009 の回答が優先) | Q-001、Q-009 | LADR-008 |
| [Q-005](261201-makefw-test-src-copy-regeneration-discussion.md#q-005-複製の規則の定義を-1-か所へ集約するか) | 複製の規則の定義を 1 か所へ集約するか | 解決済み | なし | LADR-004 |
| [Q-006](261201-makefw-test-src-copy-regeneration-discussion.md#q-006-検証の範囲) | 検証の範囲 | 解決済み | Q-001、Q-002、Q-004、Q-005 | LADR-005 |
| [Q-007](261201-makefw-test-src-copy-regeneration-discussion.md#q-007-日付とサイズを比べる相手) | 日付とサイズを比べる相手 | 解決済み | Q-001、Q-002、Q-008、Q-009 | LADR-001 |
| [Q-008](261201-makefw-test-src-copy-regeneration-discussion.md#q-008-手編集の検出に使う情報) | 手編集の検出に使う情報 | 解決済み | Q-001、Q-002、Q-007 | LADR-007 |
| [Q-009](261201-makefw-test-src-copy-regeneration-discussion.md#q-009-判定を行う場所) | 判定を行う場所 | 解決済み | Q-001、Q-004、Q-007 | LADR-001、LADR-008 |

## 対象成果物と合意版

最終決定事項 (最終仕様) の設計書: `261201-makefw-test-src-copy-regeneration-design.md`

検討用 Markdown の合意版 (第 1 ゲート): 3 (2026-12-01。Q-001 から Q-009 がすべて解決済みで、残懸念がないことを確認)

最終仕様 (design.md) の合意版 (第 2 ゲート): 2026-12-01 20:01 の改訂版 (2026-12-02、対話で承認)

更新予定の成果物: `bin_internal/placement_scan.sh` (新規)、`makefiles/_place_srcs.mk` (新規)、`makefiles/_collect_srcs.mk`、`makefiles/makesrc_c_cpp.mk`、`makefiles/makelibsrc_c_cpp.mk`、`bin_test/source_classification_selftest.py`、`docs/makeparts.md`

受入条件:

- 複製を手で編集した後のビルドで、警告が表示され、複製が製品ソース、inject ファイル、フィルター ファイルから生成した内容へ戻り、再コンパイルされること。
- inject ファイルやフィルター ファイルを追加・削除した次のビルドで、引き込んだソースがその時点の構成で置き換わること (BL-002。Linux と Windows)。Linux では、削除の後にリンクへ戻ること (既存の局所テストの段階 7 の性質の維持) と、フィルター ファイルだけを削除して inject ファイルが残る場合に複製が作り直されること。フィルターを通しても複製のサイズが変わらない場合を含むこと。Windows 側のセッションで、inject ファイルを追加してビルドし、削除して再びビルドした後のビルドが成功し、複製の内容が現在の構成と一致すること。フィルター ファイルでも同じであること。
- Linux で、inject ファイルやフィルター ファイルを削除して引き込みがリンクへ戻った次のビルドで、以前の複製から作ったオブジェクトが再コンパイルされること。
- inject を結合した複製が、コピー元が改行で終わる場合も終わらない場合も、コピー元、空行 1 行、結合の行の順になること (Linux と Windows)。
- コピー元を変更した次のビルドで、警告なしで複製へ反映されること。
- 作り直さなかった複製について、make の出力に何も表示されないこと。変化のないビルドで、複製の更新日時が変わらず、再コンパイルが起きないこと。
- `make -n` でファイル (複製と記録) が作られず、変わらないこと。
- 記録が `obj/.placement/<複製のファイル名>.record` にあり、`make clean` で消えること。
- 配置の規則の定義が 1 か所にあること。作り直しの検出処理が 1 つであること。
- 拡張した局所テストが Linux と Windows の両方で成功すること。Linux で inject を使う app のテスト ディレクトリ 1 つのビルドとテストが成功すること。

## 経緯

| 日時 (JST) | 出来事 | 内容・参照先 |
| --- | --- | --- |
| 2026-12-01 | 再発防止策の決定 | 対話で、ユーザーが案 A (makefw) と案 C (testfw) の採用、案 B と案 D の不採用を決定 ([LADR-001](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-001-複製の規則をビルドのたびに製品と一致させる)、[LADR-002](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-002-読み取り専用化と編集禁止コメントを採用しない)) |
| 2026-12-01 09:51 | 案件の開始 | 全体管理文書、検討用 Markdown (版 1、Q-001 から Q-006)、簡易 ADR を作成 |
| 2026-12-01 18:52 | ターン 1 の回答 | ユーザーが Q-001 から Q-006 に回答して保存 |
| 2026-12-01 19:01 | 過去の残課題の移管 | 案件 `261130-consumable-backlog-items-phase2` の Q-013 で、ユーザーが BL-002 の対策をこの案件へ移すことを選択。対象範囲と受入条件に追加 ([LADR-006](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-006-inject-とフィルターの削除後の古い複製をこの案件で対策する))。対策元の残課題一覧の BL-002 は、移管元の案件が移管を記録済み (状態は「次フェーズへ転記」)。この案件の検討の状況を経緯に追記 |
| 2026-12-01 19:30 | ターン 1 の検証と追加の確認 | Q-003、Q-005、Q-006 を解決済みとし、LADR-003 から LADR-005 を追加。Q-001 の補足 (日付とサイズの不一致で判定、速度を優先) により方針を変更 ([LADR-001](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-001-複製の規則をビルドのたびに製品と一致させる))。補足と Q-002、Q-004 の回答の前提との食い違いを確認するため、Q-007 から Q-009 を追加 (版 2)。作業 WBS を見直し (1.5 から 1.8 の追加、4 の項目の再構成)。第 1 ゲートは未通過 |
| 2026-12-01 19:22 | ターン 2 の回答 | ユーザーが Q-007 から Q-009 に回答して保存 (いずれも選択肢 A。Q-007 に補足「どこに記録するかを明確にする必要があろう」) |
| 2026-12-01 19:42 | ターン 2 の検証と第 1 ゲートの通過 | Q-007 から Q-009 を解決済みとし、Q-001、Q-002、Q-004 を解決済みに変更 (版 3)。Q-002 と Q-004 の回答のうち、後の回答で置き換わった部分を [LADR-007](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-007-手で編集された複製は警告を出して作り直す) と [LADR-008](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-008-作り直しの検出を-1-つの処理に統合する) に記録。記録の場所を実際のソースで調べ、`obj/.placement/<複製のファイル名>.record` に決定 ([LADR-001](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-001-複製の規則をビルドのたびに製品と一致させる))。一時ディレクトリでの試作で、Linux での実現性を確認。対象範囲の外で見つけた 2 件を残課題一覧 (`261201-makefw-test-src-copy-regeneration-backlog.md`) に記録。作業 WBS の 4 を最終仕様の作業単位に合わせて見直し。残懸念がないことを確認し、第 1 ゲートを通過 |
| 2026-12-01 19:42 | 全体管理文書の修復 | 「観点別の確認」の表の後半 (「整合性・依存関係」の行の途中から「受入条件・検証」の行まで) と、「質問一覧」の見出しと表の見出し行が、前回までの更新で欠落していたため、現在の状態で書き直した。欠落した記載の元の文面は復元していない |
| 2026-12-01 19:50 | 最終仕様の作成 | `261201-makefw-test-src-copy-regeneration-design.md` を作成し、対策元の残課題一覧の BL-002 に最終仕様のパスと対策方針を追記。第 2 ゲート (最終仕様の承認) の受付待ち |
| 2026-12-01 20:01 | 対象範囲の追加と最終仕様の改訂 | 対話でのユーザーの指示 (主エージェント経由。「makefw の再発防止の BL-001、002 は今回対処したい。」) により、この案件の残課題一覧の BL-001 と BL-002 を対象範囲に追加 ([LADR-009](261201-makefw-test-src-copy-regeneration-lightadr.md#ladr-009-試作で見つけた-2-件をこの案件で直す))。原因を実際のソースと試作で確定し、修正の方式が事実から決まったため、追加の質問は作らず、最終仕様を改訂 (検討用 Markdown の版は 3 のまま)。残課題一覧の 2 件を「対応中」に変更。第 2 ゲート (改訂した最終仕様の承認) の受付待ち |
| 2026-12-02 | 第 2 ゲートの通過 | 対話で、ユーザーが最終仕様を承認 (testfw 側の案件と同時)。作業の実施に着手 |
| 2026-12-02 06:40 | 実装の反映 | U1 から U6、U8 の完了後に、makefw df3c627 (実装) と 5525066 (記録)、testfw 54e178a (testfw 側の U6)、ルート 1ed57c5f (サブモジュールの参照) を push |
| 2026-12-02 | CI の確認 | ルート 1ed57c5f の CI (実行 46748364797) の全ジョブが成功。warnings-summary の注釈と `*-warns` の成果物はなし |
| 2026-12-02 | Windows の確認と第 3 ゲートの手前 | Windows 側のセッションで U7 が成功。対策元の BL-002 とこの案件の残課題を対策済みへ更新し、成果物の承認待ちで停止 |

## 反映と検証の記録

U6 (2026-12-02 05:35、Linux (WSL)):

- `source_classification_selftest.py`: 最終仕様の 7 行がこの順にすべて PASS。
- `test_path_spaces.py`: 8 件を実行し `OK (skipped=1)`。省略は MSVC の 1 件 (`os.name == "nt"` に限る試験) だけです。最終仕様の「Linux では 2 件が省略されます」は、省略の条件 (Windows 限定の試験が 1 件) から 1 件が正しく、記載の誤りです。
- `docs/makeparts.md`: `text_style_jp.py --dry-run` の出力が空 (`--in-place` も変更なし)。
- U1 から U5 の検証コマンドを再実行し、すべて期待どおり (`_collect_srcs.mk` は追加 35 行・削除 12 行、2 つのテンプレートはそれぞれ追加 3 行・削除 67 行)。
- 変更したファイルは最終仕様の 7 つと案件の文書だけ。

testfw 側の案件の U6 と U7 は、U6 の成功を受けて同じ時期に実施しました。

U8 (2026-12-02 06:20〜06:22、Linux (WSL)、`app/cplat/test/src/libcplatTest/runtime/shutdownTest`):

- 手順 2: 最初のビルドで `shutdown.c` が作り直され、テスト 11 件がすべて PASSED。
- 手順 3: 記録の 6 行を確認 (`makefw-placement 1`、`inject present`、`filter absent`)。変化のないビルドで `cp ` の行と WARNING がなく、`_test_build` は「行うべき事はありません」。
- 手順 4: 手編集の後のビルドで `WARNING: shutdown.c was edited after it was generated` が表示され、複製が作り直されて `shutdown.o` が再コンパイルされ、再リンクされた。手で加えた行は 0 件。テストの実行は、testfw の既存の判定 (依存が変わらず前回が成功) により省略された (`INFO: Skipping test (dependencies are unchanged and clean)`)。複製の内容が前回と同じため、この省略は正しい動作です。
- 手順 5、手順 6: 内容がある `.warn` ファイルはなく、作業ツリーの `shutdownTest` 配下に差分はない。

U7 (2026-12-02、Windows 側のセッション。ルート 1ed57c5f、makefw 5525066、testfw 54e178a):

- `source_classification_selftest.py`: 最終仕様の 6 行 (5 件の PASS と、引き込み方の切り替わりの SKIP) がこの順に出力され、終了コード 0 (約 218 秒)。
- `test_path_spaces.py`: 8 件を実行し `OK (skipped=1)` (約 81 秒)。省略は Linux 限定の ELF のバージョン スクリプトの 1 件。
- テストの後の `git status --short` は空。コミットと push はなし。

受入条件: 「対象成果物と合意版」の受入条件のすべてに、U4 の局所テスト (Linux と Windows)、U8、U2 と U3 の検証コマンドで適合することを確かめました。簡易 ADR の決定 (LADR-001 から LADR-009) と実装の食い違いはありません。

CI (ルート 1ed57c5f、実行 46748364797): build-and-test-linux (ol8、ol9、ol10)、build-and-test-windows、docs の 5 ジョブが成功。ビルド ログの成果物 (`windows-logs`、`linux-ol8-logs`、`linux-ol9-logs`、`linux-ol10-logs`) に、内容がある `.warn` ファイルと複製の手編集の警告はありません。Windows のログの警告 2 行は外部配布物の OpenSSL (`ms\uplink.c` の C4311) のもので、この変更とは無関係です。verify-gen、warnings-summary、deploy-pages も成功し、全ジョブが成功しました。warnings-summary の注釈と `*-warns` の成果物はありません。

未完了項目: なし。残課題一覧の BL-001 と BL-002 は対策済みです。対策元 `../past/261125-makefw-backlog-backlog.md` の BL-002 を対策済みへ更新しました。
