<!--
生成元: agree-before-implement スキル
文書種別: 残課題一覧 (backlog)
最終更新日時: 2026-12-07 06:31:13 JST
最終更新エージェント: claude code (Opus 5.5) / セッション ID: session_01KJc53R2XfgT46ezF35ydEq
稼働 OS: Linux (WSL)
上流文書: `261205-makefw-windows-long-path-overview.md` (全体管理文書)、`261205-makefw-windows-long-path-discussion.md` (検討用 Markdown)、`261205-makefw-windows-long-path-lightadr.md` (簡易 ADR)、`261205-makefw-windows-long-path-design.md` (最終仕様)。いずれも削除されている場合があります。
下流文書: この残課題一覧を対策する継続作業が開始された場合は、その全体管理文書・検討用 Markdown・最終仕様・残課題一覧のパスを追記します。未作成の場合や、削除されている場合があります。 未着手の BL-002 は `../current/261205-makefw-windows-long-path-remaining-backlog.md` へ移管しました。 継続案件 (BL-001): `261205-path-space-doc-alignment-overview.md` (全体管理文書)、`261205-path-space-doc-alignment-design.md` (最終仕様)、`261205-path-space-doc-alignment-backlog.md` (残課題一覧)。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。「整理状態」が「随時追記中」であれば、案件の作業中です。気付いた事項を追記し、第 3 ゲートの前に文書を再構築して整理します。
-->

# 261205 makefw の Windows の長いパス 残課題一覧

ファイル名: `261205-makefw-windows-long-path-backlog.md`

## 案件の識別

案件名: `261205-makefw-windows-long-path`  
作成日: `2026-12-05`  
整理状態: 第 3 ゲートの前に整理済み

この文書は、作業中に気付いた範囲外の事項を随時記録しています。第 3 ゲートの前に再構築して整理します。

## 残課題一覧

| 課題 ID | 題名 | 区分 | 優先度 / 影響度 | 状態 |
| --- | --- | --- | --- | --- |
| BL-001 | 空白を含むワークスペースの扱いが、path-restrictions.md と makeparts.md で食い違う | 作業中摘出 | 低 | 移管済 (案件 261205-path-space-doc-alignment) |
| BL-002 | 上限の検査が、Windows だけにある obj の成果物を短く数える | 作業中摘出 | 低 | 移管済 (`../current/261205-makefw-windows-long-path-remaining-backlog.md` の BL-001) |

## BL-001 空白を含むワークスペースの扱いが、path-restrictions.md と makeparts.md で食い違う

### 概要と問題点

- **現状の事象**: `framework/makefw/docs/path-restrictions.md` の既存の節「make 共通の制約: スペースを含むパス」は、ワークスペースの配置先の空白を禁止する記載です。一方、`framework/makefw/docs/makeparts.md` と makefw の実装 (`_makefw_path_space_error` のメッセージ「Spaces are supported only in the workspace location」) は、ワークスペースの配置先の空白を許し、自動で保護するとしています (2026-12-05、実装の担当 A1 の報告)。
- **本来あるべき姿**: 2 つの文書と実装が、ワークスペースの配置先の空白の扱いで一致している状態です。

### 経緯と見送り理由

- **摘出契機**: この案件で `path-restrictions.md` に長いパスの節を追記した際に気付きました。
- **今回の見送り理由**: 長いパスの対策とは別の記載の整合で、この案件の範囲外です。

- **継続作業での経緯と対処**: 2026-12-05 に継続案件 `261205-path-space-doc-alignment` (全体管理文書 `261205-path-space-doc-alignment-overview.md`) で検討を開始しました。合意した方針は、半角空白を含む場所へ複製した統合ワークスペースでビルドとテストを確かめてから、`path-restrictions.md` の「概要」、半角空白の節、マルチバイト文字の節の冒頭を、配置先の半角空白は使える内容へ書き直すことです (最終仕様 `261205-path-space-doc-alignment-design.md`。2026-12-06 に承認)。 2026-12-07 に継続案件の成果物が承認され、`path-restrictions.md` を書き直して対処しました (makefw 4317e08)。継続案件の文書は `../past/` へ移しました。

### 影響範囲とリスク

- **影響対象**: `framework/makefw/docs/path-restrictions.md`、`framework/makefw/docs/makeparts.md`。
- **放置した場合のリスク**: 利用者が、空白を含む場所に置けるかを誤解します。

### 推奨される対応策

- **恒久対応案**: 実装の動作を確かめ、`path-restrictions.md` の既存の節を実装に合わせて書き直します。

## BL-002 上限の検査が、Windows だけにある obj の成果物を短く数える

### 概要と問題点

- **現状の事象**: 上限の検査 (`framework/makefw/bin/check_windows_path_budget.py`) は、Linux の作業ツリーの成果物の長さに、ランタイム別の階層の 4 文字と、`.o` の 2 文字を加えて数えます。Windows だけにある成果物 (`<実行体>.exe.link.mk.output`、`.link-head` などのリンクの引数のファイル) は、Linux に対応するファイルがないか、実行体の名前に `.exe` を含まないため、実際より短く数えます。2026-12-05 の Windows の実測では、最長の相対パスは `app/process-orchestration-sample/test/src/libprocess_orchestrationTest/ipcTransportPipeWindowsTest/obj/md/ipcTransportPipeWindowsTest.exe.link.mk.output` の 152 文字でした。同じ時点の検査の最大長は 155 文字で、上限 158 文字の内に収まっています。
- **本来あるべき姿**: 検査が、Windows だけにある成果物の名前の形も数えに入れ、実測より短く見積もらない状態です。

### 経緯と見送り理由

- **摘出契機**: この案件の Windows の再検証で、`obj/` の配下の最長のパスを測った際に気付きました。
- **今回の見送り理由**: 現時点の実測は上限の内にあり、余裕は 6 文字です。検査の数え方の見直しは、成果物の名前の規則の一覧化を伴うため、別に扱います。

### 影響範囲とリスク

- **影響対象**: `check_windows_path_budget.py`、CI の Linux のジョブの検査。
- **放置した場合のリスク**: テストのディレクトリ名が数文字長くなると、検査は通っても Windows の長いルートで上限に当たる可能性があります。

### 推奨される対応策

- **恒久対応案**: 実行体の成果物の名前に `.exe` を加えた長さと、Windows だけにある成果物の接尾辞 (`.link.mk.output`、`.link-head` など) の長さを、検査の数え方に加えます。
