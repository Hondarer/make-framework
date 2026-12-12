<!--
生成元: agree-before-implement スキル
文書種別: 検討用 Markdown (discussion)
最終更新日時: 2026-12-13 08:09:06 JST
最終更新エージェント: claude code (session_01KJc53T1R1GDcwNHSVt5a4a)
稼働 OS: Linux (WSL)
上流文書: `261213-openssl-path-space-build-overview.md` (全体管理文書)。削除されている場合があります。
下流文書: `261213-openssl-path-space-build-lightadr.md` (簡易 ADR)、`261213-openssl-path-space-build-design.md` (最終仕様)、`261213-openssl-path-space-build-backlog.md` (残課題一覧)。いずれも未作成です。未作成の場合や、削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。ユーザーが編集した最新版を読み直し、上流文書の全体管理文書が存在する場合は、その再開手順に従って作業 WBS の `← **CURRENT**` の項目から再開します。この文書には Q&A の本文だけを置き、新しい Q は末尾へ追記します。
-->

# 261213 空白を含む場所での OpenSSL のビルド 検討

この文書は、案件の前提を確認する質問と回答だけを置きます。案件の識別、作業 WBS、経緯は全体管理文書 (`261213-openssl-path-space-build-overview.md`) にあります。新しい質問は末尾に追記します。

## 明確化のための確認項目

### Q-001 対応の方針

**Status**

解決済み

**Question**

空白を含む配置先で OpenSSL をソースからビルドできない問題に、どう対応しますか。

**Context**

ワークスペースの配置先に半角空白を含めることは、makefw の文書 (`framework/makefw/docs/path-restrictions.md`) で保証しています。ただし同じ文書の 23 行目に、OpenSSL のソースからのビルドだけは例外とあり、文書と動作が一致していません。

- **失敗の原因**: `app/openssl/bin_internal/build_openssl.py` の 302〜304 行が、インストール先 (`--prefix`)、設定の格納先 (`--openssldir`)、追加の設定ファイル (`--config`) のパスに空白があると、Configure を起動する前に意図して拒否しています。ほかに失敗の箇所はありません。
- **OpenSSL 側の状況**: OpenSSL 3.5.9 の Configure は、空白を含むパスを受け付けます。Linux 向けの Makefile は、ほとんどの箇所でパスを二重引用符で囲みます。例外は 1 か所で、`--config` のファイルを依存先に引用なしで書き出します (`Configurations/unix-Makefile.tmpl`)。Windows 向けの Makefile は、この箇所も引用します。
- **事前検証**: 作業ツリーの外の、空白を含む場所への複製で試しました。`build_openssl.py` を次のように変えるだけで、両 OS で `make` と `make test` (3 件) が成功しました。Linux の `make` は約 45 秒、Windows は約 13 分です。Windows では、空白を含む `link.exe` のパス (`C:\Program Files\...`) も通りました。

```python
# 変更前 (302〜304 行)
variant_config_text_path = variant_config.as_posix()
if " " in prefix_text or " " in openssldir_text or " " in variant_config_text_path:
    raise BuildError("OpenSSL の prefix に空白を含められません。")

# 変更後 (事前検証の形。実装では Configure の作業ディレクトリから相対パスを求める)
variant_config_text_path = Path(os.path.relpath(variant_config, source_root)).as_posix()
```

`--config` を相対パス (`../../shlib-variant.conf`) で渡すと、Linux の Makefile の引用の漏れに空白が現れません。`--prefix` と `--openssldir` は、Configure が絶対パスを求めるため、空白を含んだまま渡します。

- **A の場合**: 上の変更を入れ、拒否を固定している単体テスト (`app/openssl/bin_test/test_build_openssl.py` の `test_configure_args_reject_space_and_unknown_config`) を、空白を受け付ける前提に改めます。`path-restrictions.md` の例外の記載を削り、`app/openssl/README.md` も合わせます。
- **B の場合**: コードは変えず、例外を文書とエラー メッセージで明確にします (空白のない場所へ複製してビルドする回避策を示す)。
- **C の場合**: 展開、Configure、ビルドを、空白を含まない別の作業場所で行い、成果物だけを `prod/` へ写します。作業場所の既定値、後片付け、複数のワークスペースでの衝突の扱いを、別に決める必要があります。

**Answer**

選択方式: 単一選択

- [x] A: (推奨) 拒否を外し、`--config` を相対パスで渡す。単体テストと文書を合わせる。
- [ ] B: 拒否を残し、制限を文書とエラー メッセージで明確にする。
- [ ] C: 空白を含まない別の作業場所でビルドし、成果物だけを写す。
- [ ] D: その他
- [ ] X: 意図不明 (詳細な質問内容に再生成すること)

その他の回答 / 補足:

回答者: Tetsuo Honda  
回答日時: 2026-12-13 08:04:42 JST (ファイルの最終保存日時)

**Assessment**

拒否を外し、`--config` を Configure の作業ディレクトリからの相対パスで渡します。単体テストと文書 (`app/openssl/README.md`、`framework/makefw/docs/path-restrictions.md`) を合わせます。

**Recommendation**

推奨: A  
優先した基準: 文書の保証と動作の一致、外部の配布物を変えないこと、変更の小ささ  
理由: A は両 OS の事前検証で通ることを確かめており、変更は `build_openssl.py` の 1 か所と、テストと文書だけです。B は保証の例外を残します。C は変更が大きく、作業場所の方針という別の判断が増えます。

### Q-002 空白を含む場所でのビルドの自動テスト

**Status**

解決済み

**Question**

空白を含む場所での OpenSSL のビルドを、自動テストで継続的に確かめますか。

**Context**

[Q-001](#q-001-対応の方針) で A を選ぶ場合の確認方法です。

- `build_openssl.py` の単体テスト (`app/openssl/bin_test/test_build_openssl.py`) は、Configure に渡す引数の組み立てを確かめます。空白を含むパスで、拒否せずに `--config` が相対パスになることは、ここで確かめられます。この更新は A なら必須です。
- 実際のビルドまで確かめるには、空白を含む場所へワークスペースを複製してビルドする必要があります。makefw には、テンプレートのビルドを空白を含む場所で確かめるテスト (`framework/makefw/bin_test/test_path_spaces.py`) がありますが、OpenSSL は対象外です。OpenSSL のビルドには、Linux で約 1 分、Windows で約 13 分かかります。

- **A の場合**: 自動テストは単体テストの更新にとどめます。実際のビルドは、この案件の検証として両 OS で手動で確かめ、結果を記録します。
- **B の場合**: 空白を含む場所への複製で OpenSSL をビルドする自動テストを加えます。`make test` の時間が、Windows で 13 分ほど延びます。

**Answer**

選択方式: 単一選択

- [x] A: (推奨) 単体テストの更新にとどめ、実際のビルドはこの案件の検証として両 OS で確かめて記録する。
- [ ] B: 空白を含む場所への複製でビルドする自動テストを加える。
- [ ] C: その他
- [ ] X: 意図不明 (詳細な質問内容に再生成すること)

その他の回答 / 補足:

回答者: Tetsuo Honda  
回答日時: 2026-12-13 08:04:42 JST (ファイルの最終保存日時)

**Assessment**

自動テストは `build_openssl.py` の単体テストの更新にとどめます。空白を含む場所での実際のビルドは、この案件の検証として両 OS で確かめて記録します。

**Recommendation**

推奨: A  
優先した基準: CI とテストの時間 (推進計画の P02 で短縮に取り組んでいる)、失敗の原因の局所性  
理由: 失敗の原因は引数の組み立ての 1 か所で、単体テストで固定できます。B は効果に対して、Windows のテストの時間の増え方が大きすぎます。

**Related**

[Q-001](#q-001-対応の方針)
