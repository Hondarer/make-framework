<!--
生成元: agree-before-implement スキル
文書種別: 最終仕様 (design)
最終更新日時: 2026-12-13 08:09:06 JST
最終更新エージェント: claude code (session_01KJc53T1R1GDcwNHSVt5a4a)
稼働 OS: Linux (WSL)
上流文書: `261213-openssl-path-space-build-overview.md` (全体管理文書)、`261213-openssl-path-space-build-discussion.md` (検討用 Markdown)、`261213-openssl-path-space-build-lightadr.md` (簡易 ADR)。いずれも削除されている場合があります。
下流文書: なし
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書の全体管理文書が存在する場合は、その再開手順に従って進行位置を確認します。存在しない場合は、この文書を単体の記録として扱います。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261213 空白を含む場所での OpenSSL のビルド 最終仕様

検討 ID: `261213-openssl-path-space-build`  
前提合意版: 1

ワークスペースの配置先に半角空白を含めても、`app/openssl` が OpenSSL をソースからビルドできるようにします。makefw の文書が示す配置先の保証と、実際の動作を一致させます。OpenSSL のソース (外部の配布物) は変更しません。

## 変更の内容

### Configure に渡す引数

`app/openssl/bin_internal/build_openssl.py` の `configure_args()` を次のように変えます。

- `--prefix`、`--openssldir`、`--config` のパスに空白があることを理由にした拒否 (`BuildError`) をなくします。
- `--config` に渡す追加の設定ファイルは、Configure を実行する作業ディレクトリからの相対パスで渡します。`configure_args()` に作業ディレクトリを受け取る引数を加え、呼び出し元から渡します。
- `--prefix` と `--openssldir` は、Configure が絶対パスを求めるため、空白を含んだ絶対パスのまま渡します。

> [!NOTE]
> OpenSSL 3.5.9 の Linux 向けの Makefile (`Configurations/unix-Makefile.tmpl` から生成) は、`--config` のファイルを依存先に引用なしで書き出します。相対パスで渡すと、空白を含む配置先の部分がこの依存先に現れません。Windows 向けの Makefile は、この箇所も引用します。この理由をコードのコメントに残します。

### 単体テスト

`app/openssl/bin_test/test_build_openssl.py` の `test_configure_args_reject_space_and_unknown_config` を、空白を受け付ける前提に改めます。

- 空白を含む `--prefix` と `--openssldir` が、そのまま引数に入ること。
- 空白を含む場所の `--config` が、作業ディレクトリからの相対パスで引数に入ること。
- 未対応の `CONFIG` を拒否する検査は残すこと。

### 文書

| 対象 | 反映内容 |
| --- | --- |
| `framework/makefw/docs/path-restrictions.md` | 「makefw のテンプレートを使わないビルド処理は配置先の半角空白を扱えない」とする既知の制限の記載を改め、`app/openssl` のソースからのビルドも空白を含む配置先で動作することと、その確認が自動の試験の対象外であることを記載します。 |
| `app/openssl/README.md` | 配置先の空白についての記載があれば、上と合わせます。 |

## 受入条件と検証

| 条件 | 期待する結果 |
| --- | --- |
| 単体テスト | `app/openssl` の `bin_test` のテストが成功する。 |
| 通常の場所でのビルド | `app/openssl` の `make` と `make test` が成功し、`.warn` に新しい警告がない。 |
| 空白を含む場所でのビルド (Linux) | 作業ツリーの外の、空白を含む場所への複製で、`make` と `make test` が成功する。 |
| 空白を含む場所でのビルド (Windows) | 検証機 (Windows/MSVC) の、空白を含む場所への複製で、`make` と `make test` が成功する。 |
| 文書 | 変更した Markdown が `text_style_jp.py` の確認を通る。 |

空白を含む場所でのビルドの結果は、全体管理文書の「反映と検証の記録」に記録します。自動の試験には加えません。
