<!--
生成元: agree-before-implement スキル
文書種別: 簡易 ADR (lightadr)
最終更新日時: 2026-12-05 11:05:32 JST
最終更新エージェント: claude code (Opus 5.5) / セッション ID: session_01KJc53QawnvdanraeLsNLWw
稼働 OS: Linux (WSL)
上流文書: `261205-makefw-windows-long-path-overview.md` (全体管理文書)、`261205-makefw-windows-long-path-discussion.md` (検討用 Markdown)。いずれも削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書の全体管理文書が存在する場合は、その再開手順に従って進行位置を確認します。存在しない場合は、この文書を単体の決定事項の記録として扱います。この文書は正式な ADR ではありません。正式な ADR への転記はユーザーが必要時に行うため、エージェントは依頼なしに転記や正式な ADR の作成・更新を行わないでください。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261205 makefw の Windows の長いパス 簡易 ADR

ファイル名: `261205-makefw-windows-long-path-lightadr.md`

この文書は、検討で得られた事実、ユーザーの選択とコメント、およびそれらに基づく決定事項を、決定 1 件ごとにまとめた簡易 ADR (Architecture Decision Record: 設計判断の記録) です。正式な ADR ではなく、対案の比較や決定の影響の評価は記載していません。  
各決定の「決定」は、方針が変わるたびに書き換え、常に最新の決定だけを示します。変更の推移は「経緯」に時系列で記録します。

## 決定事項一覧

| 決定 ID | 題名 | 最終更新日 | 源泉 |
| --- | --- | --- | --- |
| [LADR-001](#ladr-001-案件の開始と対象) | 案件の開始と対象 | 2026-12-05 | 対話での指示 (2026-12-05) |
| [LADR-002](#ladr-002-対策の範囲とパスの渡し方) | 対策の範囲とパスの渡し方 | 2026-12-05 | [Q-010](261205-makefw-windows-long-path-discussion.md#q-010-include_override-の渡し方)、[Q-001](261205-makefw-windows-long-path-discussion.md#q-001-長いパスへの対策の範囲)、[Q-003](261205-makefw-windows-long-path-discussion.md#q-003-空白を含むワークスペースの扱い) |
| [LADR-003](#ladr-003-保証するルートの長さ) | 保証するルートの長さ | 2026-12-05 | [Q-011](261205-makefw-windows-long-path-discussion.md#q-011-上限の検査での-obj-の数え方)、[Q-004](261205-makefw-windows-long-path-discussion.md#q-004-保証するワークスペースのルートの長さ) |
| [LADR-004](#ladr-004-testfw-の試験のファイル名) | testfw の試験のファイル名 | 2026-12-05 | [Q-002](261205-makefw-windows-long-path-discussion.md#q-002-testfw-の試験のファイル名を短くするか) |
| [LADR-005](#ladr-005-束ねる小項目) | 束ねる小項目 | 2026-12-05 | [Q-005](261205-makefw-windows-long-path-discussion.md#q-005-bom-のない-ps1-を束ねるか)、[Q-006](261205-makefw-windows-long-path-discussion.md#q-006-libsrc-と-src-の順序の直し方)、[Q-007](261205-makefw-windows-long-path-discussion.md#q-007-msvc-のコマンド行の問題を束ねるか) |
| [LADR-006](#ladr-006-検証の範囲と-ci) | 検証の範囲と CI | 2026-12-05 | [Q-008](261205-makefw-windows-long-path-discussion.md#q-008-windows-での長いルートの検証の範囲)、[Q-009](261205-makefw-windows-long-path-discussion.md#q-009-案件-b-と-ci-を共有するか) |
| [LADR-007](#ladr-007-windows-のリンクのレシピを応答ファイルで短くする) | Windows のリンクのレシピを応答ファイルで短くする | 2026-12-05 | [Q-012](261205-makefw-windows-long-path-discussion.md#q-012-windows-のリンクのレシピの長さの上限への対処) |

## LADR-001 案件の開始と対象

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

前のイテレーションの完了後、current に残る未解決の残課題から、次のイテレーションで実施する案件を選ぶ必要がありました。Fable による選定 (2026-12-04) は、Windows の MAX_PATH に対する makefw の恒久対処 (案件 A) と、空行の規則の一括の移行 (案件 B) の並行を推奨しました。

### 得られた事実

- consumable-phase2 の BL-009 は、2026-12-04 の第 3 ゲートでユーザーが優先度を中へ上げた項目です (`app/general/docs/prompts/current/261130-consumable-backlog-items-phase2-backlog.md`)。
- CI のワークスペースのルートは 45 文字で、最も厳しい app (process-orchestration-sample) で通るルートの上限は 63 文字です (同 BL-009 の調査、2026-12-04)。

### 決定

consumable-phase2 の BL-009 (Windows の MAX_PATH に対する makefw の恒久対処) を主対象とする案件を開始します。束ねる小項目 (同 BL-007、BL-008、porter 棚卸しの BL-006) と対策の範囲は、検討用 Markdown の Q&A で決めます。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 00:50 | 対話での指示 | 案件 A と B で進める | 「未解決の残課題がない案件、実際には終わっているが実施中となっている案件を修正し、案件 A と B で進める」 | 新規に決定 |

## LADR-002 対策の範囲とパスの渡し方

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

Windows の MAX_PATH の制約に対し、makefw でどこまで対策するかと、空白を含むワークスペースでのパスの渡し方を決める必要がありました。

### 得られた事実

- longPathAware を宣言していない make.exe、cl.exe、link.exe は、相対パスを作業ディレクトリと連結した長さが 260 文字以上で失敗します (BL-009 の調査、2026-12-04)。
- make は空白を区切りとして扱い、makefw は空白を含むワークスペースでも相対パスでビルドできるようにしています (`framework/makefw/makefiles/_path_functions.mk`)。

### 決定

Windows で、ワークスペースのパスが空白を含まない場合、INCDIR、SYSTEM_INCDIR、LIBSDIR、TEST_SRCS、ADD_SRCS を、`..` を畳んだ絶対パスで渡します (E)。通るルートの長さの上限を計算する検査 (F) と、E の後も 260 文字以上になるソースを止める検査 (C) を加えます。空白を含む場合は相対パスのままとし、制約を `framework/makefw/docs/` に記載します。 テストの include_override のディレクトリ (`TESTFW_INCLUDE_OVERRIDE`、`MYAPP_INCLUDE_OVERRIDE`) も、同じ条件で畳んだ絶対パスで渡します。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 02:13 | [Q-001](261205-makefw-windows-long-path-discussion.md#q-001-長いパスへの対策の範囲) | A: E、F、C の 3 つを行う | なし | 新規に決定 |
| 2026-12-05 02:13 | [Q-003](261205-makefw-windows-long-path-discussion.md#q-003-空白を含むワークスペースの扱い) | A: 相対パスのままとし、制約を文書に記載する | なし | 新規に決定 |
| 2026-12-05 08:07 | [Q-010](261205-makefw-windows-long-path-discussion.md#q-010-include_override-の渡し方) | A: 畳んだ絶対パスで渡す | なし | 決定を補足 |

## LADR-003 保証するルートの長さ

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

F の検査で保証する Windows のワークスペースのルートの長さを決める必要がありました。

### 得られた事実

- CI のルートは 45 文字です。E の後の最も厳しい上限の見込みは 150 文字台です (BL-009 の調査の概算)。

### 決定

保証するワークスペースのルートの長さは 100 文字です。 F の検査は、`obj/` の配下の成果物に、Windows のランタイム別の階層の 4 文字と、拡張子の差の 2 文字を加えて数えます。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 02:13 | [Q-004](261205-makefw-windows-long-path-discussion.md#q-004-保証するワークスペースのルートの長さ) | A: 100 文字 | なし | 新規に決定 |
| 2026-12-05 08:07 | [Q-011](261205-makefw-windows-long-path-discussion.md#q-011-上限の検査での-obj-の数え方) | A: ランタイム別の階層の 4 文字も加える | なし | 決定を補足 |

## LADR-004 testfw の試験のファイル名

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

testfw の `test_long_add_srcs_keeps_recipes_short` は一時ディレクトリ (空白を含む) で動くため、E では直りません。試験自体を直すかを決める必要がありました。

### 得られた事実

- この試験は TEMP が 81 文字以上で失敗します (BL-009、2026-12-04)。

### 決定

一時ファイルの名前を 40 文字程度に短くし、本数を増やして、一覧の長さ (8,192 文字超) を保ちます。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 02:13 | [Q-002](261205-makefw-windows-long-path-discussion.md#q-002-testfw-の試験のファイル名を短くするか) | A: 行う | なし | 新規に決定 |

## LADR-005 束ねる小項目

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

同じ全 app の再ビルドで確かめられる makefw の小さな残課題 (BL-007、BL-008、porter の BL-006) を、この案件に含めるかと、その直し方を決める必要がありました。

### 得られた事実

- `.editorconfig` は ps1 と mc を UTF-8 BOM 付きと定めています。2026-12-05 の確認で、BOM のない第一者の ps1 は 4 本でした (`msvc_output_filter.ps1`、testfw と gtest の `Add-VSBT-Env-x64.ps1`、`git_binary_paths_selftest.ps1`)。
- `makemain.mk` は、`SUBDIRS` が未指定の場合、サブディレクトリを並列に実行します。
- 現在の `_msvc_compile.mk` は、ソースの一覧を `$(file)` でリスト ファイルへ書く方式です。

### 決定

BOM のない ps1 に BOM を付け、`.editorconfig` が BOM 付きと定める拡張子の BOM を検出する検査を加えます。makefw の `makemain.mk` で、`SUBDIRS` が未指定でも `libsrc` を `src` より先に処理します。E の確認の中で MSVC のコンパイルのレシピの長さを確かめ、porter の BL-006 を閉じるか残すかを判定します。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 02:13 | [Q-005](261205-makefw-windows-long-path-discussion.md#q-005-bom-のない-ps1-を束ねるか) | A: 含める。BOM を付け、検査も加える | なし | 新規に決定 |
| 2026-12-05 02:13 | [Q-006](261205-makefw-windows-long-path-discussion.md#q-006-libsrc-と-src-の順序の直し方) | B: makefw で libsrc を src より先に処理する | なし | 新規に決定 |
| 2026-12-05 02:13 | [Q-007](261205-makefw-windows-long-path-discussion.md#q-007-msvc-のコマンド行の問題を束ねるか) | A: 含める。確かめた結果で BL-006 を判定する | なし | 新規に決定 |

## LADR-006 検証の範囲と CI

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

Windows での長いルートの検証の範囲と、案件 B と CI を共有するかを決める必要がありました。

### 得られた事実

- CI は同時に 1 本までで、Windows の CI は 3〜4 時間かかります。

### 決定

Windows では、100 文字のルートで、makefw と testfw の bin_test、および全 app のビルドだけを行い、テストは CI の通常のルートに任せます。案件 B の変更とまとめて、CI を 1 回で確かめます。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 02:13 | [Q-008](261205-makefw-windows-long-path-discussion.md#q-008-windows-での長いルートの検証の範囲) | A: bin_test と全 app のビルドだけ | なし | 新規に決定 |
| 2026-12-05 02:13 | [Q-009](261205-makefw-windows-long-path-discussion.md#q-009-案件-b-と-ci-を共有するか) | A: まとめて 1 回で確かめる | なし | 新規に決定 |

## LADR-007 Windows のリンクのレシピを応答ファイルで短くする

### 状況

E (ビルドのパスを畳んだ絶対パスで渡す) の後、ルートが 100 文字のワークスペースで、Windows のリンクのレシピが 8,370 文字になり、sh へ渡す上限 (約 8,191 文字) を超えて切り詰められました。

### 決定

Windows の実行体とライブラリのリンクの引数全体と、更新の判定に使う依存の一覧を、make の `$(file >...)` でファイルへ書き出し、レシピを短くします。表示する内容は変えません。

### 経緯

| 日時 | 根拠 | 選択 | 却下した案 | 変更の種類 |
| --- | --- | --- | --- | --- |
| 2026-12-05 11:05 | [Q-012](261205-makefw-windows-long-path-discussion.md#q-012-windows-のリンクのレシピの長さの上限への対処) | A: 応答ファイルでレシピを短くする | B: リンクのパスだけ相対パスに戻す (260 文字の上限に再び当たる)、C: 保証の長さを下げる (合意済みの 100 文字を変える) | 新規 |
