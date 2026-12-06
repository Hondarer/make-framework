<!--
生成元: agree-before-implement スキル
文書種別: 簡易 ADR (lightadr)
最終更新日時: 2026-12-06 12:40:00 JST
最終更新エージェント: claude code (Opus 5.5) / セッション ID: session_01KJc53R2XfgT46ezF35ydEq
稼働 OS: Linux (WSL)
上流文書: `261205-path-space-doc-alignment-overview.md` (全体管理文書)、`261205-path-space-doc-alignment-discussion.md` (検討用 Markdown)。いずれも削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書の全体管理文書が存在する場合は、その再開手順に従って進行位置を確認します。存在しない場合は、この文書を単体の決定事項の記録として扱います。この文書は正式な ADR ではありません。正式な ADR への転記はユーザーが必要時に行うため、エージェントは依頼なしに転記や正式な ADR の作成・更新を行わないでください。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261205 空白を含むパスの記載の整合 簡易 ADR

ファイル名: `261205-path-space-doc-alignment-lightadr.md`

この文書は、検討で得られた事実、ユーザーの選択とコメント、およびそれらに基づく決定事項を、決定 1 件ごとにまとめた簡易 ADR (Architecture Decision Record: 設計判断の記録) です。正式な ADR ではなく、対案の比較や決定の影響の評価は記載していません。  
各決定の「決定」は、方針が変わるたびに書き換え、常に最新の決定だけを示します。変更の推移は「経緯」に時系列で記録します。

## 決定事項一覧

| 決定 ID | 題名 | 最終更新日 | 源泉 |
| --- | --- | --- | --- |
| [LADR-001](#ladr-001-記載を実装に合わせる) | 記載を実装に合わせる | 2026-12-05 | [Q-001](261205-path-space-doc-alignment-discussion.md#q-001-記載を合わせる向き) |
| [LADR-002](#ladr-002-書き直しの前の動作確認の範囲) | 書き直しの前の動作確認の範囲 | 2026-12-06 | [Q-002](261205-path-space-doc-alignment-discussion.md#q-002-記載の前の動作確認の範囲)、[Q-004](261205-path-space-doc-alignment-discussion.md#q-004-動作の確認でビルドする代表の-app)、[Q-005](261205-path-space-doc-alignment-discussion.md#q-005-統合ワークスペースの複製の方法) |
| [LADR-003](#ladr-003-保護の規則の詳細の置き場所) | 保護の規則の詳細の置き場所 | 2026-12-05 | [Q-003](261205-path-space-doc-alignment-discussion.md#q-003-詳細の記載の置き場所) |
| [LADR-004](#ladr-004-書き直す節の見出し) | 書き直す節の見出し | 2026-12-06 | [Q-006](261205-path-space-doc-alignment-discussion.md#q-006-書き直す節の見出し) |
| [LADR-005](#ladr-005-配置先の半角空白が原因の失敗があった場合の書き直し) | 配置先の半角空白が原因の失敗があった場合の書き直し | 2026-12-06 | [Q-007](261205-path-space-doc-alignment-discussion.md#q-007-代表の-app-のビルドが成功しなかった場合の書き直しの扱い) |

## LADR-001 記載を実装に合わせる

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

ワークスペースの配置先に含まれる半角空白の扱いが、`framework/makefw/docs/path-restrictions.md` (禁止) と、`framework/makefw/docs/makeparts.md` および makefw の実装 (自動で保護) で食い違っていました。食い違う記載を、文書と実装のどちらへ合わせるかを決める必要がありました。

### 得られた事実

- `docs/path-restrictions.md` の 5 行目 (概要) は、「スペースやマルチバイト文字 (日本語など) を含むパスに配置すると、make ビルドが失敗します。」と記載しています。7〜19 行目 (「make 共通の制約: スペースを含むパス」) は、空白を含む配置先を NG の例に挙げています。23 行目 (「Windows 固有の制約: マルチバイト文字を含むパス」の冒頭) は、「スペースに加えて」と、空白を使えない前提で記載しています (2026-12-05、makefw c7c82ae の作業ツリー)。
- 同じ文書の 88 行目 (「makefw のパスの渡し方」) は、「ワークスペースのパスが半角空白を含む場合は (中略) 相対パスで渡します」と、空白を含む配置先を前提に記載しています (同上)。
- `docs/makeparts.md` の 552〜572 行目 (「半角空白を含むパス」) は、「ワークスペースの配置先に含まれる半角空白は、makefw が自動で保護します。」と記載し、ワークスペース外のパスとワークスペース内のディレクトリ名の空白は `\` または `_makefw_escape_path` で保護すると定めています (同上)。
- `makefiles/_path_functions.mk` の 111 行目の停止のメッセージは、「Spaces are supported only in the workspace location. See framework/makefw/docs/makeparts.md」です (同上)。
- `bin_test/test_path_spaces.py` は、一時ディレクトリ `makefw space .../workspace space` に置いた試験用の構成で、9 件の試験を行います。`bin_test/test_windows_long_path.py` (`test_windows_workspace_with_spaces_keeps_relative_paths`) と `bin_test/test_build_signature.py` にも、空白を含むワークスペースの試験があります (同上)。

### 決定

`docs/path-restrictions.md` を実装に合わせ、ワークスペースの配置先に含まれる半角空白は使えると書き直します。makefw の実装、試験、停止のメッセージは変えません。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 11:55 | [Q-001](261205-path-space-doc-alignment-discussion.md#q-001-記載を合わせる向き) | A: `docs/path-restrictions.md` を実装に合わせ、配置先の半角空白は使えると書き直す | なし | 新規に決定 |

## LADR-002 書き直しの前の動作確認の範囲

決定者: Tetsuo Honda  
最終更新日: 2026-12-06

### 背景と課題

対策元の残課題の恒久対応案は、「実装の動作を確かめ、`path-restrictions.md` の既存の節を実装に合わせて書き直します」でした。確かめる範囲によって、文書に書ける保証の範囲と作業の時間が変わるため、範囲を決める必要がありました。

### 得られた事実

- 既存の試験 (`bin_test/test_path_spaces.py` など) が確かめているのは、試験用の小さな構成に対する makefw のテンプレートの動作です (2026-12-05、makefw c7c82ae の作業ツリー)。
- 統合ワークスペースの全体を、空白を含む場所に置いて動かした記録は、検討時の調査では見つかっていません (検討用 Markdown の Q-002 の Context)。
- 統合ワークスペースの作業ツリーは、ビルドの成果物を含めて約 118 GB、Git 管理下のファイルはサブモジュールを含めて 5,299 件です (2026-12-05、`du` と `git ls-files --recurse-submodules` で確認)。
- `app/calc/appdeps.mk` は `APP_DEPS := cplat`、`app/cplat/appdeps.mk` は `APP_DEPS := cjson zlib openssl` です。`app/zlib` と `app/openssl` は、`packages/` の配布物を展開してビルドする app です (2026-12-05、ルートの作業ツリー。検討用 Markdown の Q-004 の Context)。

### 決定

既存の `bin_test` の試験を根拠にしたうえで、Linux で、空白を含む一時ディレクトリに複製した統合ワークスペースの代表の app をビルドして確かめます。見つかった問題は、この案件では直さず、残課題一覧へ記録します。Windows では、この確認を行いません。

代表の app は `app/calc` と `app/cplat` で、それぞれ `make` と `make test` を実行します。依存先 (`cjson`、`zlib`、`openssl`) は、ビルドに必要な分だけビルドし、`make test` は実行しません。

複製は、作業ツリーから Git 管理下のファイル (サブモジュールを含む。`git ls-files --recurse-submodules` で列挙) だけを、ディレクトリ構成を保って行います。`.git`、`obj/`、成果物、`node_modules` は複製しません。複製は、対象の app に未コミットの変更がない時点で行います。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 11:55 | [Q-002](261205-path-space-doc-alignment-discussion.md#q-002-記載の前の動作確認の範囲) | B: 既存の `bin_test` の試験を根拠にするのに加え、Linux で、空白を含む一時ディレクトリに複製した統合ワークスペースの代表の app (選択肢の例示は `calc` と `cplat`) の `make` と `make test` を実行して確かめる。見つかった問題はこの案件では直さず、残課題一覧へ記録する | なし | 新規に決定 |
| 2026-12-06 11:25 | [Q-004](261205-path-space-doc-alignment-discussion.md#q-004-動作の確認でビルドする代表の-app) | A: `app/calc` と `app/cplat` で `make` と `make test` を実行する。依存先はビルドに必要な分だけビルドする | なし | 決定を補足 (代表の app を確定) |
| 2026-12-06 11:25 | [Q-005](261205-path-space-doc-alignment-discussion.md#q-005-統合ワークスペースの複製の方法) | A: 作業ツリーから、Git 管理下のファイルだけを複製する。対象の app に未コミットの変更がない時点で行う | なし | 決定を補足 (複製の方法を確定) |

## LADR-003 保護の規則の詳細の置き場所

決定者: Tetsuo Honda  
最終更新日: 2026-12-05

### 背景と課題

半角空白の保護の規則の詳細 (どの空白が自動で保護され、どの空白に `\` や `_makefw_escape_path` が要るか) を 2 つの文書の両方に書くと、同じ食い違いが再び起きます。詳細をどちらの文書に置くかを決める必要がありました。

### 得られた事実

- 詳細は、`docs/makeparts.md` の「半角空白を含むパス」(552〜572 行目) にあります (2026-12-05、makefw c7c82ae の作業ツリー)。
- 停止のメッセージ (`makefiles/_path_functions.mk` の 111 行目) は、`framework/makefw/docs/makeparts.md` を案内しています (同上)。

### 決定

詳細は `docs/makeparts.md` に置いたままにします。`docs/path-restrictions.md` は、結論 (配置先の半角空白の扱いと、保護されない空白があること) と、Windows の長いパスへの影響だけを短く書き、詳細は `docs/makeparts.md` へのリンクで案内します。`docs/makeparts.md` と停止のメッセージは変えません。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-05 11:55 | [Q-003](261205-path-space-doc-alignment-discussion.md#q-003-詳細の記載の置き場所) | A: 詳細は `docs/makeparts.md` に置き、`docs/path-restrictions.md` は結論とリンクにする | なし | 新規に決定 |

## LADR-004 書き直す節の見出し

決定者: Tetsuo Honda  
最終更新日: 2026-12-06

### 背景と課題

`docs/path-restrictions.md` の「make 共通の制約: スペースを含むパス」の節は、配置先の半角空白は使えるという内容に書き直します。書き直しの際の見出しの扱いを決める必要がありました。

### 得られた事実

- `docs/path-restrictions.md` の制約の節の見出しは、「<範囲> の制約: <対象>」の形でそろっています。`docs/makeparts.md` の詳細の節 (552 行目) と、`docs/path-restrictions.md` の長いパスの節は、「スペース」ではなく「半角空白」と表記しています (2026-12-05、makefw e0b4197)。
- `path-restrictions.md` を参照する箇所 (`docs/makeparts.md` の 546 行目、`makefiles/_path_functions.mk` の 34 行目、`makefiles/_collect_srcs.mk` の 123 行目、`.github/workflows/ci.yml` の 124 行目) は、いずれもファイルだけを指し、節のアンカーを指していません (同上)。

### 決定

見出しを「make 共通の制約: 半角空白を含むパス」に変えます。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-06 11:25 | [Q-006](261205-path-space-doc-alignment-discussion.md#q-006-書き直す節の見出し) | B: 「make 共通の制約: 半角空白を含むパス」に変える | なし | 新規に決定 |

## LADR-005 配置先の半角空白が原因の失敗があった場合の書き直し

決定者: Tetsuo Honda  
最終更新日: 2026-12-06

### 背景と課題

複製した統合ワークスペースで、代表の app の `make` または `make test` が、配置先の半角空白が原因で成功しなかった場合に、「配置先の半角空白は使える」という書き直しをどう扱うかを決める必要がありました。

### 得られた事実

- 既存の試験 (`bin_test/test_path_spaces.py` など) が確かめているのは、試験用の小さな構成に対する makefw のテンプレートの動作です (2026-12-05、makefw c7c82ae の作業ツリー)。

### 決定

配置先の半角空白が原因の失敗があった場合も、書き直しは行います。保証の範囲を、既存の試験が確かめている範囲 (makefw のテンプレートによるビルド) と明記し、見つかった問題は、既知の制限として節に 1 文で記載します。問題は残課題一覧へ記録します。作業は止めません。

### 経緯

| 日時 (JST) | 源泉 | ユーザーの選択 | ユーザーのコメント | 決定への反映 |
| --- | --- | --- | --- | --- |
| 2026-12-06 11:25 | [Q-007](261205-path-space-doc-alignment-discussion.md#q-007-代表の-app-のビルドが成功しなかった場合の書き直しの扱い) | B: 書き直しは行い、保証の範囲を明記して、見つかった問題を既知の制限として記載する | なし | 新規に決定 |
