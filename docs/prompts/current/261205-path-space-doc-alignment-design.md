<!--
生成元: agree-before-implement スキル
文書種別: 最終仕様 (design)
最終更新日時: 2026-12-05 23:30:00 JST
最終更新エージェント: claude code (Fable 5.2) / セッション ID: session_01KJc53R2XfgT46ezF35ydEq
稼働 OS: Linux (WSL)
上流文書: `261205-path-space-doc-alignment-overview.md` (全体管理文書)、`261205-path-space-doc-alignment-discussion.md` (検討用 Markdown)、`261205-path-space-doc-alignment-lightadr.md` (簡易 ADR)。いずれも削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書の全体管理文書が存在する場合は、その再開手順に従って進行位置を確認し、決定事項を簡易 ADR で、判断の経緯を検討用 Markdown の Q&A で確認します。存在しない場合は、この文書を単体の最終仕様として扱います。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261205 空白を含むパスの記載の整合 最終仕様

ファイル名: `261205-path-space-doc-alignment-design.md`

## 目的

makefw の利用者が、半角空白を含む場所にワークスペースを置けるかどうかを、どの文書を読んでも同じに理解できるようにします。  
`framework/makefw/docs/path-restrictions.md` の古い記載 (配置先の半角空白を禁止) を、makefw の実装と試験が保証している動作 (配置先の半角空白を自動で保護) に合わせます。

## 対象と範囲

### 対象

- `framework/makefw/docs/path-restrictions.md` の次の 3 か所です (行番号は makefw e0b4197 の時点。案件 261205-makefw-windows-long-path の完了後の内容です)。
    - 「概要」(5 行目)
    - 「make 共通の制約: スペースを含むパス」(7〜19 行目)
    - 「Windows 固有の制約: マルチバイト文字を含むパス」の冒頭の文 (23 行目)
- 書き直しの前に行う、Linux での動作の確認です。

### 対象外

- makefw の実装 (`framework/makefw/makefiles/`)、試験 (`framework/makefw/bin_test/`)、停止のメッセージは変えません。
- `framework/makefw/docs/makeparts.md` は変えません。
- マルチバイト文字を含むパスの制約の内容と、「Windows 固有の制約: 長いパス」の節の内容は変えません。
- Windows での、空白を含む場所へ複製した統合ワークスペースのビルドは行いません。
- 動作の確認で見つかった問題の修正は行いません。残課題一覧へ記録します。

### 現状

| 記載または実装 | 場所 | 内容 |
| --- | --- | --- |
| 禁止する記載 | `docs/path-restrictions.md` の 5 行目 | 「スペースやマルチバイト文字 (日本語など) を含むパスに配置すると、make ビルドが失敗します。」 |
| 禁止する記載 | 同 7〜19 行目 | 空白を含む配置先を NG の例に挙げ、「GNU Make の根本的な設計上の制限」と説明しています |
| 禁止を前提にした記載 | 同 23 行目 | 「Windows では、スペースに加えてマルチバイト文字 (日本語など) を含むパスも使用できません。」 |
| 許す記載 | 同 88 行目 (「makefw のパスの渡し方」) | ワークスペースのパスが半角空白を含む場合の、パスの渡し方を説明しています |
| 許す記載 | `docs/makeparts.md` の 552〜572 行目 (「半角空白を含むパス」) | 配置先の半角空白は makefw が自動で保護します。ワークスペース外のパスと、ワークスペース内のディレクトリ名の半角空白は、`\` または `_makefw_escape_path` で保護します |
| 実装 | `makefiles/_path_functions.mk` の 111 行目 | 停止のメッセージが「Spaces are supported only in the workspace location. See framework/makefw/docs/makeparts.md」です |
| 試験 | `bin_test/test_path_spaces.py` | 一時ディレクトリ `makefw space .../workspace space` に置いた試験用の構成で、9 件を確かめます |
| 試験 | `bin_test/test_windows_long_path.py`、`bin_test/test_build_signature.py` | 空白を含むワークスペースの試験を含みます |

## 仕様

### 動作の確認

`docs/path-restrictions.md` を書き直す前に、Linux (WSL) で次の 2 つを行います。

1. 既存の試験の実行: `python3 framework/makefw/bin_test/test_path_spaces.py` を実行し、全件の成功を確かめます。
2. 統合ワークスペースの複製でのビルド:
    1. セッション用の一時ディレクトリの下に、半角空白を含む名前のディレクトリ (例: `path space check/work space`) を作ります。
    2. 統合ワークスペースの Git 管理下のファイル (サブモジュールを含む。`git ls-files --recurse-submodules` で列挙) を、ディレクトリ構成を保って複製します。`.git`、`obj/`、成果物、`node_modules` は複製しません。元のワークスペースは変更しません。
    3. 複製先で、`app/calc` と `app/cplat` のそれぞれについて `make` と `make test` を実行します。同じ対象と依存先の make は直列に実行します。
    4. 結果 (成功と失敗、失敗の内容、内容のある `.warn` ファイル) を、全体管理文書の「反映と検証の記録」に記録します。

> [!IMPORTANT]
> 統合ワークスペースの作業ツリーは、ビルドの成果物を含めて約 118 GB あります。作業ツリーの全体は複製しません。Git 管理下のファイルは 5,299 件で、数百 MB 程度です。

> [!WARNING]
> 未決定。対象の app (`app/calc` と `app/cplat`) は、検討用 Markdown の確認項目 Q-004 の回答で確定します。`app/calc` は `cplat` に、`app/cplat` は `cjson`、`zlib`、`openssl` に依存します。

> [!WARNING]
> 未決定。複製の方法 (Git 管理下のファイルだけを作業ツリーから複製する) は、検討用 Markdown の確認項目 Q-005 の回答で確定します。

確認の結果の扱いは、次のとおりです。

> [!WARNING]
> 未決定。配置先の半角空白が原因で失敗した場合の扱い (表の 2 行目) は、検討用 Markdown の確認項目 Q-007 の回答で確定します。

| 結果 | 扱い |
| --- | --- |
| 2 つの app の `make` と `make test` が成功する | 「文書の書き直し」のとおりに書き直します |
| 配置先の半角空白が原因で失敗する | 問題を修正せず、残課題一覧へ記録します。`docs/path-restrictions.md` の書き直しへ進まず、失敗の内容を示して、記載の扱いをユーザーに確認します |
| 半角空白と関係のない原因で失敗する (Git 管理外の展開ソースや外部の依存物が複製先にない、など) | 原因を記録し、不足するファイルを複製先へ追加して再実行します。追加しても確認できない場合は、確認できた範囲を示して、扱いをユーザーに確認します |

### 文書の書き直し

`framework/makefw/docs/path-restrictions.md` を、次のとおりに書き直します。

#### 概要

配置パスを ASCII 文字だけで構成するという要件は残します。「スペースを含むパスに配置すると make ビルドが失敗する」という記載を取り除き、次の内容にします。

- マルチバイト文字 (日本語など) を含むパスに配置すると、make ビルドが失敗します。
- ワークスペースの配置先に含まれる半角空白は使えます。

#### 半角空白を含むパスの節

> [!WARNING]
> 未決定。節の見出し (「半角空白を含むパス」へ変える) は、検討用 Markdown の確認項目 Q-006 の回答で確定します。

節の見出しを「make 共通の制約: スペースを含むパス」から「半角空白を含むパス」へ変え、本文を次の内容に置き換えます。NG と OK の例のコード ブロックと、「GNU Make の根本的な設計上の制限」という説明は削除します。

- ワークスペースの配置先に含まれる半角空白は使えます。makefw が自動で保護します。Linux と Windows の双方で同じです。
- ワークスペース内のディレクトリ名と、ワークスペース外のパスに含まれる半角空白は、自動では保護されません。保護の方法は、`makeparts.md` の「半角空白を含むパス」へのリンクで案内します。保護の方法そのもの (`\`、`_makefw_escape_path`、8.3 形式の短い名前への変換) は、この節には書きません。
- Windows で配置先が半角空白を含むと、makefw はワークスペース内のパスを相対パスで渡すため、長いパスの上限に収まりにくくなります。同じ文書の「Windows 固有の制約: 長いパス」へのファイル内リンクで案内します。
- 保証の根拠として、`bin_test/test_path_spaces.py` が、空白を含む配置先での makefw のテンプレートの動作を Linux と Windows で確かめていることを 1 文で示します。

> [!NOTE]
> 保護の規則の詳細を `makeparts.md` の 1 か所だけに置くのは、2 つの文書に同じ詳細を書くと、記載が再び食い違うためです。停止のメッセージも `makeparts.md` を案内しています。

見出しの変更で、節のアンカーが変わります。`path-restrictions.md` を参照する箇所 (`docs/makeparts.md` の 546 行目、`makefiles/_path_functions.mk` の 34 行目、`makefiles/_collect_srcs.mk` の 123 行目、`.github/workflows/ci.yml` の 124 行目) は、いずれもファイルだけを指し、節のアンカーを指していません。参照の側の変更は要りません。

#### マルチバイト文字を含むパスの節の冒頭

23 行目の「スペースに加えて」を取り除き、「Windows では、マルチバイト文字 (日本語など) を含むパスを使用できません。」の趣旨の文にします。「スペースに加えて」は、Windows で半角空白を含むパスを使えないことを前提にした語句です。残すと、配置先の半角空白は使えるという書き直し後の記載と、同じ文書の中で食い違います。この節のほかの記載 (技術的な原因、実際のエラー例) は変えません。

#### 変えない箇所

- 「Windows 固有の制約: 長いパス」の節 (「makefw のパスの渡し方」の、半角空白を含む場合の説明を含む)
- 「推奨する配置パスの例」の節

## 書き込み先のファイル

| リポジトリ | ファイル | 変更の内容 |
| --- | --- | --- |
| framework/makefw (サブモジュール) | `docs/path-restrictions.md` | 「概要」、半角空白の節、マルチバイト文字の節の冒頭の書き直し |
| framework/makefw (サブモジュール) | `docs/prompts/current/261205-path-space-doc-alignment-overview.md` | 作業 WBS、反映と検証の記録 |
| framework/makefw (サブモジュール) | `docs/prompts/current/261205-path-space-doc-alignment-lightadr.md` | 最終確認 |
| framework/makefw (サブモジュール) | `docs/prompts/current/261205-path-space-doc-alignment-backlog.md` | 動作の確認で問題が見つかった場合だけ作成 |
| framework/makefw (サブモジュール) | `docs/prompts/past/261205-makefw-windows-long-path-backlog.md` | 対策元の BL-001 の「継続作業での経緯と対処」の更新 |

ルートのリポジトリでは、makefw の参照 (サブモジュールのコミット) の更新だけが生じます。

## 並行する案件との関係とコミットの順序

- `docs/path-restrictions.md` と `docs/makeparts.md` を変更していた案件 261205-makefw-windows-long-path は、完了してコミット済みです (makefw e0b4197)。この案件の着手を妨げる makefw の案件はありません。案件 261205-blank-line-migration の完了は、着手の前提です。
- 次のイテレーションのほかの案件 (cplat、testfw、ルートと各 app のテスト、`app/general` に書き込む案件) とは、書き込み先のファイルが重なりません。コミットの順序の制約はありません。
- 動作の確認は、`app/cplat` の Git 管理下のファイルを複製して行います。cplat へ書き込む案件 (261204-managed-system など) の作業の途中の状態を複製すると、その案件の未完成の変更で失敗することがあります。複製は、cplat の作業ツリーに未コミットの変更がない時点で行います。
- 複製先でのビルドは、元のワークスペースの成果物を使いません。元のワークスペースで並行する make とは、対象のディレクトリが別です。

## 知見の反映計画

| 反映先 | 反映する内容 |
| --- | --- |
| `framework/makefw/docs/path-restrictions.md` | 配置先の半角空白は使えること、自動で保護されない空白があること、Windows の長いパスへの影響。「文書の書き直し」のとおりです |

コードのコメントと、ほかの正本文書への反映はありません。統合ワークスペースを複製して確かめた手順は、1 回の確認のための手順であり、正本文書へは反映しません。

## 受入条件

| ID | 受入条件 | 検証の手段 |
| --- | --- | --- |
| AC-01 | `bin_test/test_path_spaces.py` の全件が成功する | Linux の局所テスト (`python3 framework/makefw/bin_test/test_path_spaces.py`) |
| AC-02 | 半角空白を含む一時ディレクトリへ複製した統合ワークスペースで、`app/calc` と `app/cplat` の `make` と `make test` が成功する。失敗した場合は、「動作の確認」の表のとおりに扱い、結果が記録されている | Linux の局所テスト (複製先での実行。内容のある `.warn` ファイルの確認を含む) |
| AC-03 | `docs/path-restrictions.md` に、配置先の半角空白を禁止する記載が残っていない (「概要」、半角空白の節、マルチバイト文字の節の冒頭) | Linux での確認 (文書の通読と、`スペース` と `空白` の検索) |
| AC-04 | `docs/path-restrictions.md` の半角空白の節が、結論、`makeparts.md` の「半角空白を含むパス」へのリンク、長いパスの節へのリンクを持ち、保護の方法の詳細を重複して持たない | Linux での確認 (文書の通読と、リンク先の見出しの存在の確認) |
| AC-05 | `docs/path-restrictions.md` と `docs/makeparts.md` と停止のメッセージの間で、配置先の半角空白の扱いが一致している | Linux での確認 (3 か所の記載の照合) |
| AC-06 | `docs/makeparts.md`、`makefiles/`、`bin_test/` に差分がない | Linux での確認 (`git status` と `git diff` の読み取り) |
| AC-07 | 変更した Markdown が、`text_style_jp.py --dry-run` で指摘なしになる | Linux の局所テスト (`python3 framework/docsfw/bin/text_style_jp.py --dry-run`) |
| AC-08 | CI の Linux と Windows のジョブの `make bin-test` が成功する (既存の試験が、空白を含む配置先の動作を Windows でも確かめる) | CI |

Windows 側のセッションへの依頼は要りません。

## 未確認の事項

| 事項 | 着手時の確認の手順 |
| --- | --- |
| 着手の時点の `docs/path-restrictions.md` と `docs/makeparts.md` の内容。この文書の行番号と見出しは、makefw e0b4197 の時点のものです | 着手時に makefw のコミットが進んでいた場合は、2 つの文書を読み直し、「現状」の表の行番号、見出し、記載を照合します |
| Git 管理下のファイルだけの複製で、`app/calc` と `app/cplat` の `make` と `make test` に必要なファイルがそろうか (Git 管理外の展開ソース、外部の依存物、Google Test のライブラリ。`framework/testfw/gtest` の配下で Git 管理下にあるのは `include/gtest/gtest.h` の 1 件です) | 複製先で実行して確かめます。不足した場合の扱いは、「動作の確認」の表のとおりです |
| 複製とビルドとテストにかかる時間とディスクの容量 | 見込みは数十分です。実行して記録します |
| 統合ワークスペースの全体 (全 app、testfw、doxyfw、docsfw のスクリプト) の、空白を含む配置先での動作 | この案件では確かめません。確かめるのは代表の 2 つの app です |
