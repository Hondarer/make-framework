<!--
生成元: agree-before-implement スキル
文書種別: 残課題一覧 (backlog)
最終更新日時: 2026-12-13 08:38:13 JST
最終更新エージェント: claude code (session_01KJc53T1R1GDcwNHSVt5a4a)
稼働 OS: Linux (WSL)
上流文書: 転記元の past の残課題一覧 `../past/261205-path-space-doc-alignment-backlog.md`。この文書は、完了した案件 `261205-path-space-doc-alignment` の未着手の残課題を移管したもので、専用の全体管理文書・最終仕様はありません。
下流文書: この残課題一覧を対策する継続作業が開始された場合は、その全体管理文書・検討用 Markdown・最終仕様・残課題一覧のパスを追記します。未作成の場合や、削除されている場合があります。 推進計画 (261211-remaining-backlog-plan): `../../../../../app/general/docs/prompts/current/261211-remaining-backlog-plan-overview.md` (全体管理文書)、`../../../../../app/general/docs/prompts/current/261211-remaining-backlog-plan-design.md` (最終仕様)。 継続案件 (P05): `261213-openssl-path-space-build-overview.md` (全体管理文書)、`261213-openssl-path-space-build-discussion.md` (検討用 Markdown)。、継続案件 261213-openssl-path-space-build の最終仕様: `261213-openssl-path-space-build-design.md`
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書で各課題の背景と見送りの判断を確認します。このファイルの残課題を参照して新たな成果物の作成または更新を始めるときは、元案件の再開とは別の作業として扱い、新しい全体管理文書と検討用 Markdown から開始してください。継続作業によって残課題を対策する場合は、このファイルや各項目の記載を削除せず、各項目の状態と経緯を随時更新してください。
-->

# 261205 半角空白を含むパスの文書の整合 移管した残課題一覧

ファイル名: `261205-path-space-doc-alignment-remaining-backlog.md`

## 案件の識別

案件名: `261205-path-space-doc-alignment`  
作成日: `2026-12-07`  
整理状態: 整理済み

この文書は、完了した案件 `261205-path-space-doc-alignment` の残課題一覧 (`../past/261205-path-space-doc-alignment-backlog.md`) のうち、未着手の項目を current へ移管したものです。

## 残課題一覧

| 課題 ID | 題名 | 区分 | 優先度 / 影響度 | 状態 |
| --- | --- | --- | --- | --- |
| BL-001 | 半角空白を含む場所では、`app/openssl` の OpenSSL をソースからビルドできない | `../past/261205-path-space-doc-alignment-backlog.md` の BL-001 | 低 | 対応済み (継続案件 261213-openssl-path-space-build) |

## BL-001 半角空白を含む場所では、app/openssl の OpenSSL をソースからビルドできない

### 概要と問題点

- **現状の事象**: 半角空白を含む場所へ複製した統合ワークスペースで `app/openssl` の `make` を実行すると、`app/openssl/bin_internal/build_openssl.py` が「OpenSSL の prefix に空白を含められません。」で停止します (終了コード 2)。インストール先 (`prefix`、`openssldir`) と構成のファイルのパスに半角空白があると、意図して拒否する作りです。ビルド済みの OpenSSL を複製先へ置くと、`app/cplat` と `app/calc` の `make` と `make test` は成功しました。
- **本来あるべき姿**: 配置先の半角空白は使えるとする文書の記載と、OpenSSL のソースからのビルドの動作が一致している状態です。OpenSSL の構成の仕組みが半角空白を扱えないのであれば、制限として文書に明記されている状態です。

### 経緯と見送り理由

- **摘出契機**: この案件の動作の確認 (作業 4.2) で見つかりました。
- **今回の見送り理由**: 最終仕様の「動作の確認」の表のとおり、配置先の半角空白が原因の問題は修正せず、残課題一覧へ記録し、`path-restrictions.md` に保証の範囲と既知の制限を 1 文で記載します。
- **継続作業での経緯と対処**: 2026-12-11: 推進計画 (261211-remaining-backlog-plan) の案件 P05 に割り当てました (状態: 未着手)。 2026-12-13 00:33: 推進計画の P05 として継続案件 261213-openssl-path-space-build (全体管理文書 `261213-openssl-path-space-build-overview.md`) で検討を開始しました (状態: 検討中)。空白を含む場所への複製で、拒否を外し `--config` を相対パスにすると、Linux と Windows の双方でビルドとテストが成功することを確かめました。 2026-12-13 08:09: 回答 (Q-001、Q-002 ともに A) により、拒否を外して `--config` を相対パスで渡し、単体テストと文書を合わせる方針が決まり、最終仕様 `261213-openssl-path-space-build-design.md` を作成しました (状態: 対応中)。 2026-12-13 08:18: 最終仕様の承認を受け、`build_openssl.py` の変更、単体テスト、文書を反映し、Linux の空白を含む場所でのビルドを確かめました。2026-12-13 08:38: Windows でも、空白を含む場所への複製での `make` と `make test` が成功し、対応済みにしました。

### 影響範囲とリスク

- **影響対象**: `app/openssl` のソースからのビルド。`app/openssl` に依存する app (`app/cplat` など) を、OpenSSL のビルド済みの成果物がない状態で、半角空白を含む場所でビルドする場合。
- **放置した場合のリスク**: 半角空白を含む場所に置いた利用者が、最初のビルドで OpenSSL のビルドの失敗に遭います。

### 推奨される対応策

- **恒久対応案**: OpenSSL の `Configure` と、生成される makefile が、インストール先の半角空白を扱えるかを、OpenSSL の文書 (`INSTALL.md`、`NOTES-WINDOWS.md`) と実際の構成で確かめます。扱えない場合は、ビルドの作業用のディレクトリを空白のない場所へ置く、などの回避策を検討します。

### 移管の経緯

- **転記元**: `../past/261205-path-space-doc-alignment-backlog.md` の BL-001 (状態は未着手)。
- **移管の理由**: 案件 `261205-path-space-doc-alignment` の完了の承認 (2026-12-07) の後、文書を past へ移す時点で、この項目が未着手のまま残っていました。未着手の項目を past に埋もれさせないため、current へ移管しました。
