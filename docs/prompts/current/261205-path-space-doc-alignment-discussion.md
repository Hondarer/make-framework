<!--
生成元: agree-before-implement スキル
文書種別: 検討用 Markdown (discussion)
最終更新日時: 2026-12-05 08:30:55 JST
最終更新エージェント: claude code (Fable 5.2) / セッション ID: session_01KJc53R2XfgT46ezF35ydEq
稼働 OS: Linux (WSL)
上流文書: `261205-path-space-doc-alignment-overview.md` (全体管理文書)。削除されている場合があります。
下流文書: `261205-path-space-doc-alignment-lightadr.md` (簡易 ADR)、`261205-path-space-doc-alignment-design.md` (最終仕様)、`261205-path-space-doc-alignment-backlog.md` (残課題一覧)。未作成の場合や、削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。ユーザーが編集した最新版を読み直し、上流文書の全体管理文書が存在する場合は、その再開手順に従って作業 WBS の `← **CURRENT**` の項目から再開します。存在しない場合は、各 Q の **Status** から未回答と未解決の Q を特定し、扱いをユーザーに確認してください。この文書には Q&A の本文だけを置き、新しい Q は末尾へ追記します。作業 WBS、質問一覧、観点別の確認などの管理情報をこの文書へ追加しないでください。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261205 空白を含むパスの記載の整合 検討

ファイル名: `261205-path-space-doc-alignment-discussion.md`

## 明確化のための確認項目

### Q-001 記載を合わせる向き

**Status**

未回答

**Question**

ワークスペースの配置先に含まれる半角空白の扱いについて、食い違う記載をどちらへ合わせますか。

**Context**

- **経緯と背景**: 対策元の BL-001 は、`framework/makefw/docs/path-restrictions.md` と `framework/makefw/docs/makeparts.md` で、空白を含むワークスペースの扱いが食い違うという課題です。2026-12-05 の作業ツリー (makefw 4102f3c) で確かめた現状は次のとおりです。
- **禁止する側の記載** (`docs/path-restrictions.md`):
    - 5 行目 (概要): 「スペースやマルチバイト文字 (日本語など) を含むパスに配置すると、make ビルドが失敗します。」
    - 7〜19 行目 (「make 共通の制約: スペースを含むパス」): `C:/Users/tetsuo/Desktop/my project/c-modernization-kit/` を NG の例に挙げ、「GNU Make の根本的な設計上の制限であり、Linux/Windows のいずれでも同様に発生します」としています。
- **許す側の記載と実装**:
    - `docs/makeparts.md` の 552〜572 行目 (「半角空白を含むパス」): 「ワークスペースの配置先に含まれる半角空白は、makefw が自動で保護します。」ワークスペース外のパスと、ワークスペース内のディレクトリ名の空白は自動では保護されず、`\` または `_makefw_escape_path` で保護すると定めています。
    - `docs/path-restrictions.md` 自身の 87 行目 (案件 261205-makefw-windows-long-path が追記した「makefw のパスの渡し方」): 「ワークスペースのパスが半角空白を含む場合は (中略) 相対パスで渡します」と、空白を含む配置先を前提にした記載があります。同じ文書の中でも食い違っています。
    - `makefiles/_path_functions.mk` の 111 行目: 保護しても空白が残るパスで停止するときのメッセージが、「Spaces are supported only in the workspace location. See framework/makefw/docs/makeparts.md」です。
    - `bin_test/test_path_spaces.py`: 一時ディレクトリ `makefw space .../workspace space` に makefw を複製し、設定ファイルの読み込み順、ヘッダーの変更による再コンパイル、MSVC のコンパイル、共有ライブラリのバージョン スクリプト、app の依存、長いソースのパス、ワークスペース外のパス、環境の同期など 9 件を確かめています。`bin_test/test_windows_long_path.py` と `bin_test/test_build_signature.py` にも、空白を含むワークスペースの試験があります。`framework/makefw/AGENTS.md` も、`bin_test/` を「空白を含む配置先の検証を含む」と説明しています。
- 以上から、実装と試験は「ワークスペースの配置先の半角空白は使える」で一貫しており、`docs/path-restrictions.md` の概要と最初の節だけが古い記載です。
- **各案の違い**:
    - 案 A: `docs/path-restrictions.md` の概要と最初の節を、実装に合わせて書き直します。書き直した後の要旨は次のとおりです。

      ```text
      - ワークスペースの配置先に含まれる半角空白は使えます (makefw が自動で保護します)。
      - ワークスペース内のディレクトリ名と、ワークスペース外のパスに含まれる半角空白は、
        自動では保護されません (保護の方法は makeparts.md を参照)。
      - Windows で配置先が半角空白を含むと、パスを相対パスで渡すため、長いパスの上限に
        収まりにくくなります (同じ文書の「Windows の長いパスの制約」を参照)。
      - マルチバイト文字の制約 (Windows) は変わりません。
      ```

    - 案 B: 配置先の空白を「動作するが、推奨しない」という位置づけにします。`docs/path-restrictions.md` は「空白を含まない場所への配置を推奨する」と書き直し、`docs/makeparts.md` の記載は残します。実装と試験は変えません。
    - 案 C: 配置先の空白を保証の対象外とします。`docs/makeparts.md` と停止のメッセージを、禁止の記載へ合わせます。実装と試験が保証している動作を文書で否定することになり、makefw のコードの変更 (メッセージ) も伴います。

**Answer**

選択方式: 単一選択

- [ ] A: (推奨) `docs/path-restrictions.md` を実装に合わせ、配置先の半角空白は使えると書き直す。
- [ ] B: 配置先の半角空白は「動作するが推奨しない」と書き直す。
- [ ] C: 配置先の半角空白を保証の対象外とし、`docs/makeparts.md` とメッセージを禁止の記載へ合わせる。
- [ ] D: その他
- [ ] X: 意図不明 (詳細な質問内容に再生成すること)

その他の回答 / 補足:

**Recommendation**

推奨: A  
優先した基準: 文書と、実装および試験が保証している動作との一致を優先しました。  
理由: 配置先の空白の保護は、実装され、Linux と Windows の `make bin-test` で継続して確かめられています。案 B は、長いパスの上限との関係 (Windows で不利になる) を理由に推奨の度合いを下げる案で、利用者に配置先の選び方を示したい場合に適します。案 C は、動作している機能の保証を取り下げるため、推奨しません。

### Q-002 記載の前の動作確認の範囲

**Status**

未回答

**Question**

`docs/path-restrictions.md` を書き直す前に、空白を含む配置先での動作を、どの範囲まで確かめますか。

**Context**

- **経緯と背景**: 対策元の BL-001 の恒久対応案は、「実装の動作を確かめ、`path-restrictions.md` の既存の節を実装に合わせて書き直します」です。確かめる範囲によって、文書に書ける保証の範囲と、作業の時間が変わります。
- 既存の試験 (`bin_test/test_path_spaces.py` など) が確かめているのは、試験用の小さな構成 (fixture) に対する makefw のテンプレートの動作です。統合ワークスペースの全体 (全 app のビルドとテスト、testfw、doxyfw、docsfw のスクリプト) を、空白を含む場所に置いて動かした記録は、今回の調査では見つかっていません。
- [Q-001](#q-001-記載を合わせる向き) で案 C を選んだ場合は、この Q の回答は使いません。
- **各案の違い**:
    - 案 A: 既存の `bin_test` の試験 (Linux と Windows の CI で実行済み) を根拠にします。文書には、保証の範囲を「makefw のテンプレートによるビルド」と書き、試験の場所を示します。追加の実行は、Linux での `bin_test/test_path_spaces.py` の再実行だけです。
    - 案 B: 案 A に加え、Linux (WSL) で、統合ワークスペースを空白を含む一時ディレクトリへ複製し、代表の app (例: `calc` と `cplat`) の `make` と `make test` を実行します。見つかった問題は、この案件では直さず、残課題一覧へ記録します。複製とビルドの時間 (数十分の見込み) と、ディスクの容量が要ります。
    - 案 C: 案 B を Windows でも行います。Windows 側のセッションへの依頼が必要で、Windows のビルドとテストは 2 時間程度かかります。

**Answer**

選択方式: 単一選択

- [ ] A: 既存の `bin_test` の試験を根拠にし、保証の範囲を makefw のビルドと明記する。
- [ ] B: (推奨) 案 A に加え、Linux で、空白を含む一時ディレクトリに複製した統合ワークスペースの代表の app をビルドして確かめる。
- [ ] C: 案 B を Windows でも行う。
- [ ] D: その他
- [ ] X: 意図不明 (詳細な質問内容に再生成すること)

その他の回答 / 補足:

**Recommendation**

推奨: B  
優先した基準: 利用者が読む文書の記載の正しさと、エージェントが自走できる範囲に収めることを優先しました。  
理由: 「配置先に空白があっても使える」と正本に書く以上、試験用の構成だけでなく、実際のワークスペースでの動作を 1 回は確かめておくほうが安全です。Linux の確認は、権限や特別な環境なしで実行できます。案 C は確認の範囲が最も広い一方で、Windows 側のセッションの空きに依存します。作業の時間を抑えることを優先する場合は案 A です。

**Related**

[Q-001](#q-001-記載を合わせる向き)

### Q-003 詳細の記載の置き場所

**Status**

未回答

**Question**

半角空白の保護の規則の詳細 (どの空白が自動で保護され、どの空白に `\` や `_makefw_escape_path` が要るか) を、2 つの文書のどちらに置きますか。

**Context**

- **経緯と背景**: 現在、詳細は `docs/makeparts.md` の「半角空白を含むパス」(552〜572 行目) にあり、停止のメッセージ (`makefiles/_path_functions.mk` の 111 行目) も `docs/makeparts.md` を案内しています。`docs/path-restrictions.md` は、パスの制約の入口となる文書です。両方に同じ詳細を書くと、今回と同じ食い違いが再び起きます。
- [Q-001](#q-001-記載を合わせる向き) で案 C を選んだ場合は、この Q の回答は使いません。
- **各案の違い**:
    - 案 A: 詳細は `docs/makeparts.md` に置いたままにします。`docs/path-restrictions.md` の節は、結論 (配置先の半角空白の扱いと、保護されない空白があること) と、Windows の長いパスへの影響だけを短く書き、詳細は `docs/makeparts.md` へのリンクで案内します。`docs/makeparts.md` と停止のメッセージは変えません。
    - 案 B: 詳細を `docs/path-restrictions.md` へ移し、`docs/makeparts.md` の節はリンクだけにします。パスの制約が 1 つの文書にまとまりますが、停止のメッセージの案内先 (makefw のコード) も変える必要があります。

**Answer**

選択方式: 単一選択

- [ ] A: (推奨) 詳細は `docs/makeparts.md` に置き、`docs/path-restrictions.md` は結論とリンクにする。
- [ ] B: 詳細を `docs/path-restrictions.md` へ移し、`docs/makeparts.md` はリンクにする。
- [ ] C: その他
- [ ] X: 意図不明 (詳細な質問内容に再生成すること)

その他の回答 / 補足:

**Recommendation**

推奨: A  
優先した基準: 変更量の抑制と、記載の重複の回避を優先しました。  
理由: 案 A は、変更が `docs/path-restrictions.md` の 1 ファイルで済み、makefw のコードを変えません。保護の規則は、`makepart.mk` に書く変数の扱いと結び付いているため、`docs/makeparts.md` に置くほうが、設定を書く利用者の動線に合います。

**Related**

[Q-001](#q-001-記載を合わせる向き)
