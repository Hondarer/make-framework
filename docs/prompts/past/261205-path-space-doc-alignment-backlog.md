<!--
生成元: agree-before-implement スキル
文書種別: 残課題一覧 (backlog)
最終更新日時: 2026-12-07 06:31:13 JST
最終更新エージェント: claude code (Opus 5.5) / セッション ID: session_01KJc53R2XfgT46ezF35ydEq
稼働 OS: Linux (WSL)
上流文書: `261205-path-space-doc-alignment-overview.md` (全体管理文書)、`261205-path-space-doc-alignment-discussion.md` (検討用 Markdown)、`261205-path-space-doc-alignment-lightadr.md` (簡易 ADR)、`261205-path-space-doc-alignment-design.md` (最終仕様)。いずれも削除されている場合があります。
下流文書: この残課題一覧を対策する継続作業が開始された場合は、その全体管理文書・検討用 Markdown・最終仕様・残課題一覧のパスを追記します。未作成の場合や、削除されている場合があります。 未着手の BL-001 は `../current/261205-path-space-doc-alignment-remaining-backlog.md` へ移管しました。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。「整理状態」が「随時追記中」であれば、案件の作業中です。気付いた事項を追記し、第 3 ゲートの前に文書を再構築して整理します。
-->

# 261205 半角空白を含むパスの文書の整合 残課題一覧

ファイル名: `261205-path-space-doc-alignment-backlog.md`

## 案件の識別

案件名: `261205-path-space-doc-alignment`  
作成日: `2026-12-06`  
整理状態: 第 3 ゲートの前に整理済み

この文書は、作業中に気付いた範囲外の事項を随時記録しています。第 3 ゲートの前に再構築して整理します。

## 残課題一覧

| 課題 ID | 題名 | 区分 | 優先度 / 影響度 | 状態 |
| --- | --- | --- | --- | --- |
| BL-001 | 半角空白を含む場所では、`app/openssl` の OpenSSL をソースからビルドできない | 作業中摘出 | 低 | 移管済 (`../current/261205-path-space-doc-alignment-remaining-backlog.md` の BL-001) |

## BL-001 半角空白を含む場所では、app/openssl の OpenSSL をソースからビルドできない

### 概要と問題点

- **現状の事象**: 半角空白を含む場所へ複製した統合ワークスペースで `app/openssl` の `make` を実行すると、`app/openssl/bin_internal/build_openssl.py` が「OpenSSL の prefix に空白を含められません。」で停止します (終了コード 2)。インストール先 (`prefix`、`openssldir`) と構成のファイルのパスに半角空白があると、意図して拒否する作りです。ビルド済みの OpenSSL を複製先へ置くと、`app/cplat` と `app/calc` の `make` と `make test` は成功しました。
- **本来あるべき姿**: 配置先の半角空白は使えるとする文書の記載と、OpenSSL のソースからのビルドの動作が一致している状態です。OpenSSL の構成の仕組みが半角空白を扱えないのであれば、制限として文書に明記されている状態です。

### 経緯と見送り理由

- **摘出契機**: この案件の動作の確認 (作業 4.2) で見つかりました。
- **今回の見送り理由**: 最終仕様の「動作の確認」の表のとおり、配置先の半角空白が原因の問題は修正せず、残課題一覧へ記録し、`path-restrictions.md` に保証の範囲と既知の制限を 1 文で記載します。

### 影響範囲とリスク

- **影響対象**: `app/openssl` のソースからのビルド。`app/openssl` に依存する app (`app/cplat` など) を、OpenSSL のビルド済みの成果物がない状態で、半角空白を含む場所でビルドする場合。
- **放置した場合のリスク**: 半角空白を含む場所に置いた利用者が、最初のビルドで OpenSSL のビルドの失敗に遭います。

### 推奨される対応策

- **恒久対応案**: OpenSSL の `Configure` と、生成される makefile が、インストール先の半角空白を扱えるかを、OpenSSL の文書 (`INSTALL.md`、`NOTES-WINDOWS.md`) と実際の構成で確かめます。扱えない場合は、ビルドの作業用のディレクトリを空白のない場所へ置く、などの回避策を検討します。
