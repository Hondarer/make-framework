<!--
生成元: agree-before-implement スキル
文書種別: 簡易 ADR (lightadr)
最終更新日時: 2026-12-13 08:09:06 JST
最終更新エージェント: claude code (session_01KJc53T1R1GDcwNHSVt5a4a)
稼働 OS: Linux (WSL)
上流文書: `261213-openssl-path-space-build-overview.md` (全体管理文書)、`261213-openssl-path-space-build-discussion.md` (検討用 Markdown)。いずれも削除されている場合があります。
下流文書: `261213-openssl-path-space-build-design.md` (最終仕様)。削除されている場合があります。この文書は正式な ADR ではありません。正式な ADR への転記はユーザーが必要時に行います。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書の全体管理文書が存在する場合は、その再開手順に従って進行位置を確認します。存在しない場合は、この文書を単体の記録として扱います。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261213 空白を含む場所での OpenSSL のビルド 簡易 ADR

## 決定事項一覧

Table: 空白を含む場所での OpenSSL のビルドの決定

| 決定 ID | 題名 | 最終更新日 | 源泉 |
| --- | --- | --- | --- |
| [LADR-001](#ladr-001-対応の方針) | 対応の方針 | 2026-12-13 | [Q-001](261213-openssl-path-space-build-discussion.md#q-001-対応の方針) |
| [LADR-002](#ladr-002-確認の方法) | 確認の方法 | 2026-12-13 | [Q-002](261213-openssl-path-space-build-discussion.md#q-002-空白を含む場所でのビルドの自動テスト) |

## LADR-001 対応の方針

決定者: Tetsuo Honda  
最終更新日: 2026-12-13

### 背景と課題

makefw の文書は配置先の半角空白を保証していますが、`app/openssl` の OpenSSL のソースからのビルドだけは、空白を含む配置先で失敗します (対策元の残課題 F17 BL-001)。

### 得られた事実

- `app/openssl/bin_internal/build_openssl.py` の `configure_args()` は、`--prefix`、`--openssldir`、`--config` のパスに空白があると、Configure を起動する前に `BuildError` で拒否します。
- OpenSSL 3.5.9 の Linux 向けの Makefile は、`--config` のファイルを依存先に引用なしで書き出します (`Configurations/unix-Makefile.tmpl`)。ほかのパスは二重引用符で囲みます。
- 作業ツリーの外の、空白を含む場所への複製で、拒否を外し `--config` を相対パスで渡すと、Linux と Windows の双方で `make` と `make test` (3 件) が成功しました (2026-12-13)。

### 決定

`configure_args()` の空白の拒否を外し、`--config` を Configure の作業ディレクトリからの相対パスで渡します。`--prefix` と `--openssldir` は空白を含んだまま絶対パスで渡します。拒否を固定している単体テストと、`app/openssl/README.md`、`framework/makefw/docs/path-restrictions.md` の記載を合わせます。

### 経緯

- [Q-001](261213-openssl-path-space-build-discussion.md#q-001-対応の方針) で A を選択。拒否を外し、`--config` を相対パスで渡し、単体テストと文書を合わせます。

## LADR-002 確認の方法

決定者: Tetsuo Honda  
最終更新日: 2026-12-13

### 背景と課題

OpenSSL のビルドには、Linux で約 1 分、Windows で約 13 分かかります。

### 得られた事実

- makefw の `bin_test/test_path_spaces.py` は、テンプレートによるビルドを空白を含む場所で確かめますが、OpenSSL は対象外です。

### 決定

自動テストは `build_openssl.py` の単体テストの更新にとどめます。空白を含む場所での実際のビルドは、この案件の検証として両 OS で確かめて記録します。

### 経緯

- [Q-002](261213-openssl-path-space-build-discussion.md#q-002-空白を含む場所でのビルドの自動テスト) で A を選択。単体テストの更新にとどめ、実際のビルドはこの案件の検証として両 OS で確かめて記録します。
