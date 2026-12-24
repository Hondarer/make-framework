<!--
生成元: agree-before-implement スキル
文書種別: 残課題一覧 (backlog)
最終更新日時: 2026-12-25 04:56:31 JST
最終更新エージェント: claude code (session_01KJc53T1R1GDcwNHSVt5a4a)
稼働 OS: Linux (WSL)
上流文書: 転記元の past の残課題一覧 `../past/261205-makefw-windows-long-path-backlog.md`。この文書は、完了した案件 `261205-makefw-windows-long-path` の未着手の残課題を移管したもので、専用の全体管理文書・最終仕様はありません。
下流文書: この残課題一覧を対策する継続作業が開始された場合は、その全体管理文書・検討用 Markdown・最終仕様・残課題一覧のパスを追記します。未作成の場合や、削除されている場合があります。 推進計画 (261211-remaining-backlog-plan): `../../../../../app/general/docs/prompts/current/261211-remaining-backlog-plan-overview.md` (全体管理文書)、`../../../../../app/general/docs/prompts/current/261211-remaining-backlog-plan-design.md` (最終仕様)。 継続案件 (P04): `../../../../../app/cplat/docs/prompts/current/261213-windows-long-path-cplat-overview.md` (全体管理文書)、`../../../../../app/cplat/docs/prompts/current/261213-windows-long-path-cplat-discussion.md` (検討用 Markdown)。 継続案件 261213-windows-long-path-cplat の最終仕様: `../../../../../app/cplat/docs/prompts/current/261213-windows-long-path-cplat-design.md`。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書で各課題の背景と見送りの判断を確認します。このファイルの残課題を参照して新たな成果物の作成または更新を始めるときは、元案件の再開とは別の作業として扱い、新しい全体管理文書と検討用 Markdown から開始してください。継続作業によって残課題を対策する場合は、このファイルや各項目の記載を削除せず、各項目の状態と経緯を随時更新してください。
-->

# 261205 makefw の Windows の長いパス 移管した残課題一覧

ファイル名: `261205-makefw-windows-long-path-remaining-backlog.md`

## 案件の識別

案件名: `261205-makefw-windows-long-path`  
作成日: `2026-12-05`  
整理状態: 整理済み

この文書は、完了した案件 `261205-makefw-windows-long-path` の残課題一覧 (`../past/261205-makefw-windows-long-path-backlog.md`) のうち、未着手の項目を current へ移管したものです。

## 残課題一覧

| 課題 ID | 題名 | 区分 | 優先度 / 影響度 | 状態 |
| --- | --- | --- | --- | --- |
| BL-001 | 上限の検査が、Windows だけにある obj の成果物を短く数える | `../past/261205-makefw-windows-long-path-backlog.md` の BL-002 | 低 | 対応済み (継続案件 261213-windows-long-path-cplat) |

## BL-001 上限の検査が、Windows だけにある obj の成果物を短く数える

### 概要と問題点

- **現状の事象**: 上限の検査 (`framework/makefw/bin/check_windows_path_budget.py`) は、Linux の作業ツリーの成果物の長さに、ランタイム別の階層の 4 文字と、`.o` の 2 文字を加えて数えます。Windows だけにある成果物 (`<実行体>.exe.link.mk.output`、`.link-head` などのリンクの引数のファイル) は、Linux に対応するファイルがないか、実行体の名前に `.exe` を含まないため、実際より短く数えます。2026-12-05 の Windows の実測では、最長の相対パスは `app/process-orchestration-sample/test/src/libprocess_orchestrationTest/ipcTransportPipeWindowsTest/obj/md/ipcTransportPipeWindowsTest.exe.link.mk.output` の 152 文字でした。同じ時点の検査の最大長は 155 文字で、上限 158 文字の内に収まっています。
- **本来あるべき姿**: 検査が、Windows だけにある成果物の名前の形も数えに入れ、実測より短く見積もらない状態です。

### 経緯と見送り理由

- **摘出契機**: この案件の Windows の再検証で、`obj/` の配下の最長のパスを測った際に気付きました。
- **今回の見送り理由**: 現時点の実測は上限の内にあり、余裕は 6 文字です。検査の数え方の見直しは、成果物の名前の規則の一覧化を伴うため、別に扱います。
- **継続作業での経緯と対処**: 2026-12-11: 推進計画 (261211-remaining-backlog-plan) の案件 P04 に割り当てました (状態: 未着手)。 2026-12-13 00:17: 推進計画の P04 として継続案件 261213-windows-long-path-cplat (全体管理文書 `../../../../../app/cplat/docs/prompts/current/261213-windows-long-path-cplat-overview.md`) で検討を開始しました (状態: 検討中)。 2026-12-13 08:26: 継続案件 261213-windows-long-path-cplat の版 1 の回答で、上限の検査に Windows だけの成果物の最長の差分を一律に加える方針に合意しました (LADR-008)。 2026-12-13 09:15: 継続案件の最終仕様 (`../../../../../app/cplat/docs/prompts/current/261213-windows-long-path-cplat-design.md`) を作成し、対策の方針を確定しました。状態を「対応中」にしました (最終仕様の承認待ち)。 2026-12-25 04:56: 上限の検査が、`obj/` の `*.link.mk` に、Windows だけにある成果物の差の 11 文字を一律に加えて数えるようにしました。CI が成功しました。状態を「対応済み」にしました。

### 影響範囲とリスク

- **影響対象**: `check_windows_path_budget.py`、CI の Linux のジョブの検査。
- **放置した場合のリスク**: テストのディレクトリ名が数文字長くなると、検査は通っても Windows の長いルートで上限に当たる可能性があります。

### 推奨される対応策

- **恒久対応案**: 実行体の成果物の名前に `.exe` を加えた長さと、Windows だけにある成果物の接尾辞 (`.link.mk.output`、`.link-head` など) の長さを、検査の数え方に加えます。

### 移管の経緯

- **転記元**: `../past/261205-makefw-windows-long-path-backlog.md` の BL-002 (状態は未着手)。
- **移管の理由**: 案件 `261205-makefw-windows-long-path` の完了の承認 (2026-12-05) の後、文書を past へ移した時点で、この項目が未着手のまま残っていました。未着手の項目を past に埋もれさせないため、current へ移管しました。
