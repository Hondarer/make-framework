<!--
生成元: agree-before-implement スキル
文書種別: 残課題一覧 (backlog)
最終更新日時: 2026-12-05 07:56:00 JST
最終更新エージェント: claude code (Opus 5.5) / セッション ID: session_01KJc53R2XfgT46ezF35ydEq
稼働 OS: Linux (WSL)
上流文書: `261205-makefw-windows-long-path-overview.md` (全体管理文書)、`261205-makefw-windows-long-path-discussion.md` (検討用 Markdown)、`261205-makefw-windows-long-path-lightadr.md` (簡易 ADR)、`261205-makefw-windows-long-path-design.md` (最終仕様)。いずれも削除されている場合があります。
下流文書: この残課題一覧を対策する継続作業が開始された場合は、その全体管理文書・検討用 Markdown・最終仕様・残課題一覧のパスを追記します。未作成の場合や、削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。「整理状態」が「随時追記中」であれば、案件の作業中です。気付いた事項を追記し、第 3 ゲートの前に文書を再構築して整理します。
-->

# 261205 makefw の Windows の長いパス 残課題一覧

ファイル名: `261205-makefw-windows-long-path-backlog.md`

## 案件の識別

案件名: `261205-makefw-windows-long-path`  
作成日: `2026-12-05`  
整理状態: 随時追記中

この文書は、作業中に気付いた範囲外の事項を随時記録しています。第 3 ゲートの前に再構築して整理します。

## 残課題一覧

| 課題 ID | 題名 | 区分 | 優先度 / 影響度 | 状態 |
| --- | --- | --- | --- | --- |
| BL-001 | 空白を含むワークスペースの扱いが、path-restrictions.md と makeparts.md で食い違う | 作業中摘出 | 低 | 未着手 |

## BL-001 空白を含むワークスペースの扱いが、path-restrictions.md と makeparts.md で食い違う

### 概要と問題点

- **現状の事象**: `framework/makefw/docs/path-restrictions.md` の既存の節「make 共通の制約: スペースを含むパス」は、ワークスペースの配置先の空白を禁止する記載です。一方、`framework/makefw/docs/makeparts.md` と makefw の実装 (`_makefw_path_space_error` のメッセージ「Spaces are supported only in the workspace location」) は、ワークスペースの配置先の空白を許し、自動で保護するとしています (2026-12-05、実装の担当 A1 の報告)。
- **本来あるべき姿**: 2 つの文書と実装が、ワークスペースの配置先の空白の扱いで一致している状態です。

### 経緯と見送り理由

- **摘出契機**: この案件で `path-restrictions.md` に長いパスの節を追記した際に気付きました。
- **今回の見送り理由**: 長いパスの対策とは別の記載の整合で、この案件の範囲外です。

### 影響範囲とリスク

- **影響対象**: `framework/makefw/docs/path-restrictions.md`、`framework/makefw/docs/makeparts.md`。
- **放置した場合のリスク**: 利用者が、空白を含む場所に置けるかを誤解します。

### 推奨される対応策

- **恒久対応案**: 実装の動作を確かめ、`path-restrictions.md` の既存の節を実装に合わせて書き直します。
