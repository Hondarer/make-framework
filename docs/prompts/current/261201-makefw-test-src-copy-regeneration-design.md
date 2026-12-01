<!--
生成元: agree-before-implement スキル
文書種別: 最終仕様 (design)
最終更新日時: 2026-12-01 20:01:45 JST
最終更新エージェント: claude code (Fable 5.2。主セッション session_01KJc53SJRB158pcoMsVAZVz から起動したサブエージェント)
稼働 OS: Linux (WSL)
上流文書: `261201-makefw-test-src-copy-regeneration-overview.md` (全体管理文書)、`261201-makefw-test-src-copy-regeneration-discussion.md` (検討用 Markdown)、`261201-makefw-test-src-copy-regeneration-lightadr.md` (簡易 ADR)。いずれも削除されている場合があります。
下流文書: `261201-makefw-test-src-copy-regeneration-backlog.md` (残課題一覧)。削除されている場合があります。
関連案件: `../../../../testfw/docs/prompts/current/261201-testfw-test-src-copy-rule-design.md` (testfw 側の案件の最終仕様。U6 と U7 を、この案件の実装と同じ時期に反映します)。削除されている場合があります。
再開手順: このファイルを開いたエージェントは、作業の前に agree-before-implement スキルを読み込んでください。上流文書の全体管理文書が存在する場合は、その再開手順に従って進行位置を確認し、決定事項を簡易 ADR で、判断の経緯を検討用 Markdown の Q&A で確認します。存在しない場合は、この文書を単体の最終仕様として扱います。最終更新エージェントのセッション情報や稼働 OS・最終更新日時が参照可能であれば再開時のコンテキストや環境差分の把握に利用し、別エージェントや別環境・別 OS からの引き継ぎ、担当変更によりセッションが見つからない場合も異常とせず、文書の記載から継続してください。
-->

# 261201 テスト ソース複製の再生成 最終仕様

ファイル名: `261201-makefw-test-src-copy-regeneration-design.md`

## 目的と対象範囲

makefw は、`TEST_SRCS` / `ADD_SRCS` に指定したソースのうち、inject ファイルかフィルター ファイルがあるもの (Windows ではすべて) を、テストやライブラリのディレクトリへ複製します。  
現在の規則は、複製の更新日時がコピー元、フィルター ファイル、inject ファイルより新しければ作り直しません。そのため、複製を手で編集すると、ローカルのテストが製品と異なるコードで成功します。inject ファイルやフィルター ファイルを削除しても、古い複製が使われ続けます。

この仕様は、複製を次のビルドで必ず「その時点のコピー元、inject ファイル、フィルター ファイルから生成した内容」へ戻します。  
あわせて、引き込みの規則の次の 2 つの誤りを直します。

- Linux で、inject ファイルやフィルター ファイルを削除して引き込みが複製からシンボリック リンクへ戻ったときに、以前の複製から作ったオブジェクトが再コンパイルされない。
- inject の結合で、複製の末尾が改行で終わっているかの判定が働かず、空行が常に 1 行余分に入る。

対象のファイルは次の 7 つです。すべて `framework/makefw` (サブモジュール) にあります。

Table: 対象のファイル

| ファイル | 変更の内容 |
| --- | --- |
| `bin_internal/placement_scan.sh` | 新規。配置の記録を現在の状態と照合するスクリプト |
| `makefiles/_place_srcs.mk` | 新規。リンクと複製の配置の規則の共通の断片。リンクへ戻るときのオブジェクトの作り直しと、inject の結合の改行の判定の修正を含む |
| `makefiles/_collect_srcs.mk` | 解析時の検出処理の置き換え |
| `makefiles/makesrc_c_cpp.mk` | 配置の規則の定義を、共通の断片の読み込みへ置き換え |
| `makefiles/makelibsrc_c_cpp.mk` | 同上 |
| `bin_test/source_classification_selftest.py` | 局所テストの段階の追加 |
| `docs/makeparts.md` | 作り直しの仕組みと、直接変更した場合の結果の記載 |

対象外:

- シンボリック リンクで引き込む経路 (`LINK_SRCS`) のうち、以前の複製をリンクへ置き換えるとき以外の動作。`_MAKEFW_FORCED_LINK_TARGETS` の求め方は変更しません。
- 複製の読み取り専用化、複製の末尾への編集禁止コメント。
- testfw の文書と `AGENTS.md` (testfw 側の案件で扱います)。

## 用語

- 複製: `CP_SRCS` に分類され、カレント ディレクトリ (テストやライブラリのディレクトリ) へコピーで配置されたソースです。makefw のコードとコメントでは「コピー」と呼びます。
- コピー元: `makepart.mk` の `TEST_SRCS` / `ADD_SRCS` に指定したパスです。
- inject ファイル: カレント ディレクトリの `<拡張子を除いた名前>.inject<拡張子>` です (`shutdown.c` に対する `shutdown.inject.c`)。
- フィルター ファイル: カレント ディレクトリの `<複製のファイル名>.filter.sh` です (`tcpServer.c` に対する `tcpServer.c.filter.sh`)。
- 配置の記録 (記録): 複製を生成した時点の入力と複製の状態を書いたファイルです。
- 入力: コピー元、フィルター ファイル、および inject ファイルとフィルター ファイルの有無です。

## 仕様

### 配置の記録

複製の規則は、複製の生成に成功するたびに、複製 1 つにつき 1 つの記録を書きます。

- 場所: `obj/.placement/<複製のファイル名>.record` (カレント ディレクトリからの相対パス)。例: `obj/.placement/shutdown.c.record`
- 形式: テキスト (LF)。6 行または 7 行です。

```text
makefw-placement 1
source <コピー元のパス (makepart.mk の指定をそのまま書く)>
inject <present または absent>
filter <present または absent>
<コピー元の更新日時 (秒)> <コピー元のサイズ (バイト)>
<複製の更新日時 (秒)> <複製のサイズ (バイト)>
<フィルター ファイルの更新日時 (秒)> <フィルター ファイルのサイズ (バイト)>
```

- 7 行目は、4 行目が `filter present` の場合だけ書きます。
- 更新日時とサイズは、`stat -c '%Y %s'` の出力です。
- 記録は、生成の最初に削除し、生成が最後まで成功したときだけ書きます。生成に失敗した複製には記録が残らず、次のビルドで作り直されます。

> [!NOTE]
> 記録を `obj/` の直下の専用ディレクトリに置く理由は、次のとおりです。
>
> - 複製はディレクトリに 1 つだけで、Windows のビルド構成 (`obj/md`、`obj/mt` など) の間で共有されます。記録を構成ごとの `$(OBJDIR)` に置くと、別の構成でビルドした後に、元の構成の記録が複製と一致しなくなり、手編集がないのに作り直しと警告が起きます。`obj/` の直下は構成の間で共有されます。
> - `make clean` は `rm -rf obj` で `obj/` を丸ごと削除します。削除対象の追加は要りません。
> - すべての app の `.gitignore` と `framework/testfw/.gitignore` は `obj/` を対象外にしています。テスト ディレクトリの `.gitignore` (Git の管理対象で、引き込んだソースの名前だけを持つ) に差分が出ません。
> - `gen/` (`GENDIR`) は「コード生成ツールの中間出力専用ディレクトリ」と用途が定められており、記録の置き場所にしません。
> - `obj/` の中を走査する既存の処理は、`obj/*.o`、`obj/*/*.obj`、`obj/*/*.res`、`obj/*/*.link.mk` だけを対象にします。名前が `.` で始まるディレクトリと、拡張子が `.record` のファイルには一致しません。
>
> 記録を複製ごとのファイルに分ける理由は、複製の規則が `make -j` で並列に実行され、1 つのファイルへまとめると書き込みが競合するためです。

### 作り直しの判定

make の解析時に、`_collect_srcs.mk` が `bin_internal/placement_scan.sh` を 1 回だけ起動し、すべての記録を現在の状態と照合します。`CP_SRCS` が空のディレクトリでは起動しません。

Table: 複製ごとの判定

| 状態 | 判定 | 動作 |
| --- | --- | --- |
| 記録がない、または記録の形式が異なる | 作り直す | 警告なし |
| 記録のコピー元のパスが、現在の指定と異なる | 作り直す | 警告なし |
| inject ファイルまたはフィルター ファイルの有無が、記録と異なる | 作り直す | 警告なし |
| コピー元の更新日時かサイズが、記録と異なる | 作り直す | 警告なし |
| フィルター ファイルの更新日時かサイズが、記録と異なる | 作り直す | 警告なし |
| 複製の名前がシンボリック リンクである (以前の引き込みの残骸)、または複製がない | 作り直す | 警告なし |
| 上のどれにも該当せず、複製の更新日時かサイズが、記録と異なる | 作り直す (手編集) | 警告あり |
| すべて記録と一致する | 作り直さない | 何も表示しない |

- 判定は、更新日時 (秒の単位) とサイズの比較です。内容とハッシュは比べません。更新日時とサイズを保ったままの書き換えは検出しません。その場合は `make clean` で救済します。
- 複製に `touch` だけを行った場合 (内容は同じ) も、手編集として警告し、作り直します。
- 判定の結果は、2 つの変数に入ります。
    - `_MAKEFW_FORCED_COPY_TARGETS`: 作り直す複製のファイル名です。複製の規則は、該当する複製にだけ、擬似ターゲット `_makefw_force_placement` を前提条件として加えます。
    - `_MAKEFW_EDITED_COPY_TARGETS`: そのうち、手編集と判定した複製のファイル名です。
- 作り直しの検出処理は、この 1 つだけです。現在の Linux 専用の検出処理 (リンク名の走査から `_MAKEFW_FORCED_COPY_TARGETS` を求める処理) は、この照合へ置き換えます。
- make の通常の判定も、そのまま働きます。コピー元、フィルター ファイル、inject ファイルが複製より新しい場合と、複製がない場合は、変数に入っていなくても規則が実行されます。
- 解析時の処理は、読み取りだけを行います。`make -n` でも実行されますが、ファイルを作らず、変えません。
- 照合のシェルには、ソースの一覧を渡しません。比べるファイルは、記録に書いたコピー元のパスから求めます (一覧をコマンド行へ展開しない既存の方針に合わせます)。外部コマンドの起動は、記録の数によらず `stat` の 1 回です。
- 照合が最後まで終わらなかった場合 (完了の印 `__MAKEFW_PLACEMENT_SCAN_OK__` が出力にない場合) は、`$(error Failed to inspect placement records)` で停止します。

### 複製の生成

複製の規則 (`generate_cp_src_rule`) のレシピは、次の順に処理します。1 つのシェルで実行し、途中で失敗した場合は、その時点で規則を失敗させます。

1. 手編集と判定した複製の場合は、標準エラー出力へ警告を表示します。
2. 複製と記録を削除します。
3. フィルター ファイルがある場合は、`cat <コピー元> | sh -e <フィルター ファイル> > <複製>` で生成し、コピー元と複製の `diff` を `$(ICONV)` に通して表示します。ない場合は、`cp <コピー元> <複製>` で生成します。
4. inject ファイルがある場合は、複製の末尾へ inject の結合の行を加えます (「inject の結合」のとおり)。
5. 記録を書きます。

警告の文面は次のとおりです (2 行。`shutdown.c` の例)。

```text
WARNING: shutdown.c was edited after it was generated; regenerating it from ../../../../prod/libsrc/cplat/runtime/shutdown.c.
         Edit the source, shutdown.inject.c or shutdown.c.filter.sh instead.
```

- 警告の後、複製を作り直してビルドを続けます。エラーでは止めません。
- 作り直さなかった複製については、何も表示しません。作り直したときだけ、生成のコマンド行 (`cp ...` または `cat ... | sh -e ...`)、フィルターの差分、inject の結合の行を表示します。
- 記録の書き込みのコマンドは表示しません。

> [!IMPORTANT]
> 複製は `cp -p` ではなく `cp` で作り、複製の更新日時を生成した時刻にします。  
> `cp -p` で作り直すと、複製の更新日時がコピー元と同じ (過去の日時) になります。Windows の再コンパイルの判定は「ソースがオブジェクトより新しいか」(`bin_internal/find_dirty_srcs.sh`) であり、手で編集した複製から作ったオブジェクトや、inject ファイルやフィルター ファイルを削除する前の複製から作ったオブジェクトが、作り直した複製より新しくなって再コンパイルされずに残ります。  
> 記録と比べる方式では、複製の更新日時がコピー元と同じである必要はありません。

> [!NOTE]
> 2 つのテンプレートの現在の定義には、フィルターの実行に差があります。`makesrc_c_cpp.mk` は `sh -e` で実行して `diff` の出力を `$(ICONV)` に通し、`makelibsrc_c_cpp.mk` は `sh` で実行して `diff` の出力をそのまま表示します。共通の断片は、`sh -e` と `$(ICONV)` にそろえます。理由は次のとおりです。
>
> - 記録は、生成が成功したときだけ書く必要があります。`sh` (`-e` なし) では、フィルターが途中で失敗しても成功として扱われ、壊れた複製に「一致する」記録が付いて、作り直されなくなります。
> - 2 つのテンプレートは、コンパイルの出力をどちらも `$(ICONV)` に通しています。`$(ICONV)` は、ソースの文字コードが UTF-8 の場合は `cat` であり、表示は変わりません。
> - ワークスペースにあるフィルター ファイルは `app/porter/test/src/integration/tcpServerPreforkTest/tcpServer.c.filter.sh` の 1 つだけで、すでに `sh -e` の定義で実行されています。ライブラリ用のテンプレートを使うディレクトリには、フィルター ファイルがありません。既存の利用への影響はありません。
>
> フィルターの表示のコマンド行は、実際に実行するコマンドに合わせて `cat <コピー元> | sh -e <フィルター ファイル> > <複製>` にします (現在は `-e` を表示していません)。

### inject の結合

inject ファイルがある場合は、生成した複製の末尾へ、次の順に行を加えます。

1. 複製の末尾が改行で終わっていない場合だけ、改行を 1 つ補います。
2. 空行を 1 行加えます。
3. 結合の 4 行を加えます。

結合した後の複製は、コピー元 (フィルターがある場合はフィルターの出力) が改行で終わっているかどうかによらず、次の形になります。

```c
<コピー元の最後の行>

/* Inject from test framework */
#ifdef _IN_TEST_SRC
#include "<拡張子を除いた名前>.inject<拡張子>"
#endif // _IN_TEST_SRC
```

> [!NOTE]
> 現在の 2 つのテンプレートは、末尾の判定を `$$(tail -c 1 ...)` と書いています。規則は `$(eval $(call ...))` で定義するため、`$(call)` の展開で `$(tail ...)` になり、レシピの実行時に make の変数の参照として展開されて空になります。判定は常に「改行で終わっていない」になり、改行で終わるコピー元でも空行が 2 行入ります。共通の断片では `$$$$(tail -c 1 ...)` と書き、判定をシェルに実行させます。判定の方法 (`tail -c 1` と `od`) は変えません。Linux と Windows (Git Bash) で同じコマンドです。

> [!NOTE]
> この修正で、inject ファイルがある既存の複製 (2026-12-01 の時点で、ワークスペースの 7 つの app に 39 個) は、結合の直前の空行が 2 行から 1 行になります。影響は次のとおりです。
>
> - コピー元に由来する行の行番号は変わりません。結合の行は末尾へ加えるだけであり、変わるのは末尾の結合の 4 行の行番号 (1 つ小さくなる) だけです。
> - 結合の 4 行は、コメントとプリプロセッサの行であり、実行される行を含みません。カバレッジの対象行と、コンパイラの診断やデバッグ情報が示すコピー元の行番号は変わりません。inject ファイルの中の行番号は、inject ファイル自身のものであり、変わりません。
> - ワークスペースには、空行の数や複製の行番号を前提にした設定、文書、テストはありません (結合の行の文面を持つのは 2 つのテンプレートだけです。既存の局所テストは、結合の行を末尾からの位置で確かめています)。
> - 複製のサイズが 1 バイト変わりますが、移行時にすべての複製が作り直されるため、追加の作り直しは起きません。

### リンクへ戻るときのオブジェクトの作り直し

Linux で、以前の引き込みの複製をリンクへ置き換えるとき (`_MAKEFW_FORCED_LINK_TARGETS` に該当するとき) は、その複製から作ったオブジェクト (`$(OBJDIR)/<拡張子を除いた名前>.o`) を、同じビルドで再コンパイルさせます。

- リンクの規則と同じ擬似ターゲット `_makefw_force_placement` を、該当するオブジェクトにも前提条件として加えます。
- リンクの規則のレシピは、リンクを作る前に、該当するオブジェクトを削除します。リンクを作った後にビルドが止まった場合も、次のビルドでオブジェクトがないため再コンパイルされます。
- 該当しないリンク (通常のリンクの引き込み) の規則とオブジェクトは、変わりません。Windows はリンクで引き込まないため、該当しません。Windows で inject ファイルやフィルター ファイルを削除した場合は、作り直した複製がオブジェクトより新しくなり、再コンパイルされます。

> [!NOTE]
> make は、リンクの参照先 (コピー元) の更新日時でオブジェクトの新旧を判定します。コピー元は、以前の複製 (フィルターや inject を反映した内容) から作ったオブジェクトより古いため、何もしないとオブジェクトは再コンパイルされず、フィルターを通した内容のままリンクされ続けます。  
> レシピでの削除だけでは足りません。make は、レシピを実行する前に調べたオブジェクトの状態を使い続けるため、同じビルドでは再コンパイルされず、オブジェクトがないままになります (試作で確認)。前提条件の追加と削除の両方を行います。

### 移行時の動作

この変更を取り込んだ最初のビルドでは、記録がないため、すべての複製が 1 回作り直され、複製を使うオブジェクトが 1 回再コンパイルされます。警告は出ません。2 回目以降のビルドでは、変化のない複製は作り直されません。  
inject ファイルがある複製は、このとき、結合の直前の空行が 1 行の内容になります。

## 共通の規則

- 作業者は、割り当てられた単位の対象ファイルだけを編集します。ステージ、コミット、スタッシュ、push は行いません。`git rm`、`git mv`、`git add -N` も使いません。新規ファイルの差分は `git diff --no-index /dev/null <ファイル>` で確かめます。
- コミットは、主エージェントがユーザーの許可を得て行います。コミットの単位は「反映の順序とコミットの単位」に従います。
- 作業ツリーでの make は、U8 だけが実行します。U6 と U7 の局所テストは、一時ディレクトリへ makefw を複製して make を実行するため、作業ツリーの成果物を変えません。ただし、make とコンパイラを起動するため、ほかの make やテストと同時に実行しません。実行の前に、主エージェントへ実行してよいかを確かめます。
- `make clean` は実行しません。
- U1 から U5 は、1 人の作業者が番号の順に実施します。U2 と U3 は互いに依存するため、片方だけを反映した状態でテストを実行しません。
- 各単位は、着手の直前に、対象ファイルに未コミットの変更がないことを確かめます。出力が空でない場合は、編集せずに主エージェントへ報告します (前の単位が加えた変更は除きます)。

```bash
# 親リポジトリのルートで実行する。U1 の着手の前は、案件の文書 (docs/prompts/) のほかに出力がないこと
git -C framework/makefw status --short
```

- この文書の行番号は、makefw 432f29a の時点 (どの単位も未反映の状態) のものです。同じファイルの前の手順を反映した後は、行番号がずれます。編集の位置は、行番号ではなく、各単位に記載した「変更前」の文面で特定します。「変更前」の文面が対象ファイルに見つからない場合は、編集せずに主エージェントへ報告します。
- 手順の中のコード ブロックは、箇条書きの字下げ (行頭の半角空白 4 個) を除いた内容が、ファイルへ書く内容です。
- makefile の断片 (`*.mk`) のレシピの行頭は、タブ 1 文字です。この文書のコード ブロックのタブを、空白へ置き換えないでください。新規ファイルと変更したファイルは、UTF-8、LF で保存し、末尾を改行で終えます。
- Markdown の整形は、対象ファイルごとに `--dry-run` を先に実行し、指摘の内容を確かめてから `--in-place` を実行します。`text_style_jp.py` は、1 回の実行で 1 つのファイルだけを受け取ります。行末の半角空白 2 個は Markdown の強制改行であり、削除しません。
- 手順のとおりに進めて検証コマンドの結果が期待と異なる場合は、独自に修正を重ねず、変更済みの範囲と結果を主エージェントへ報告します。

## 作業単位の一覧

Table: 作業単位

| 単位 | 内容 | 対象ファイル | 依存 | 実施者 |
| --- | --- | --- | --- | --- |
| U1 | 記録の照合スクリプトの追加 | `bin_internal/placement_scan.sh` | なし | 作業者 (Linux) |
| U2 | 解析時の検出処理の置き換え | `makefiles/_collect_srcs.mk` | U1 | 作業者 (Linux) |
| U3 | 配置の規則の共通の断片への集約と、複製の規則の変更 | `makefiles/_place_srcs.mk`、`makefiles/makesrc_c_cpp.mk`、`makefiles/makelibsrc_c_cpp.mk` | U2 | 作業者 (Linux) |
| U4 | 局所テストの拡張 | `bin_test/source_classification_selftest.py` | U3 | 作業者 (Linux) |
| U5 | 正本文書への反映 | `docs/makeparts.md` | U3 | 作業者 (Linux) |
| U6 | Linux での局所テストと機械的検証 | U1 から U5 の対象ファイル | U1 から U5 | 作業者 (Linux) |
| U7 | Windows での局所テスト | U1 から U4 の対象ファイル | U6、Windows 側の作業ツリーへの反映 | Windows 側のセッション |
| U8 | Linux での app のテスト ディレクトリ 1 つの確認 | なし (確認だけ) | U6、app/cplat で動いている別の作業の make の完了 | 主エージェントまたは作業者 (Linux) |

## U1 記録の照合スクリプトの追加

- 対象ファイル: `framework/makefw/bin_internal/placement_scan.sh` (新規)
- 依存: なし

手順:

1. `framework/makefw/bin_internal/placement_scan.sh` を、次の内容で新規に作成します。

    ```bash
    #!/bin/bash
    # コピーで引き込んだソース (CP_SRCS) の配置の記録を、現在の状態と照合するスクリプト
    # 引数: $1=記録のディレクトリ (obj/.placement)
    # 出力: 記録 1 件につき 0 個または 1 個の語と、末尾の完了の印
    #   fresh|<コピーの名前>|<コピー元>   入力もコピーも記録と一致する (作り直さない)
    #   edited|<コピーの名前>|<コピー元>  入力は記録と一致し、コピーだけが記録と異なる (手で編集された)
    #   (語なし)                          それ以外 (作り直す)
    #   __MAKEFW_PLACEMENT_SCAN_OK__      走査が最後まで終わった印
    #
    # make の解析時に呼ばれるため、ファイルを作らず、変更しない (make -n でも実行される)。
    # Windows (MSYS) では外部コマンドの起動が 1 回数十 [ms] かかる。
    # 記録の数によらず、外部コマンドの起動を stat の 1 回だけにする。
    # 判定は更新日時 (秒) とサイズの比較であり、内容は比べない。

    record_dir="$1"

    names=()
    sources=()
    source_stats=()
    copy_stats=()
    filter_stats=()
    paths=()

    for record in "$record_dir"/*.record; do
        [[ -f "$record" ]] || continue
        name="${record##*/}"
        name="${name%.record}"
        if [[ "$name" == *.* ]]; then
            inject_file="${name%.*}.inject.${name##*.}"
        else
            inject_file="$name.inject"
        fi
        filter_file="$name.filter.sh"
        if [[ -f "$inject_file" ]]; then inject_now=present; else inject_now=absent; fi
        if [[ -f "$filter_file" ]]; then filter_now=present; else filter_now=absent; fi

        header=""; source_line=""; inject_line=""; filter_line=""
        source_stat=""; copy_stat=""; filter_stat=""
        {
            IFS= read -r header
            IFS= read -r source_line
            IFS= read -r inject_line
            IFS= read -r filter_line
            IFS= read -r source_stat
            IFS= read -r copy_stat
            IFS= read -r filter_stat
        } < "$record"

        # 記録の形式、inject ファイルとフィルター ファイルの有無が現在と異なる記録は、作り直しの対象にする。
        [[ "$header" == "makefw-placement 1" ]] || continue
        [[ "$source_line" == "source "?* ]] || continue
        [[ "$inject_line" == "inject $inject_now" ]] || continue
        [[ "$filter_line" == "filter $filter_now" ]] || continue
        [[ -n "$source_stat" && -n "$copy_stat" ]] || continue
        if [[ "$filter_now" == present ]]; then
            [[ -n "$filter_stat" ]] || continue
            paths+=("$filter_file")
        else
            filter_stat=""
        fi

        names+=("$name")
        sources+=("${source_line#source }")
        source_stats+=("$source_stat")
        copy_stats+=("$copy_stat")
        filter_stats+=("$filter_stat")
        paths+=("${source_line#source }" "$name")
    done

    # 更新日時とサイズを、1 回の stat でまとめて取得する。
    # 既定でリンクをたどらないため、コピーの名前がリンクの場合はリンク自体の値になる。
    # 存在しないパスは出力されず、下の照合で不一致になる。
    declare -A current
    if [[ ${#paths[@]} -gt 0 ]]; then
        while read -r mtime size path; do
            current["$path"]="$mtime $size"
        done < <(stat -c '%Y %s %n' -- "${paths[@]}" 2>/dev/null)
    fi

    for index in "${!names[@]}"; do
        name="${names[$index]}"
        source="${sources[$index]}"
        [[ "${current[$source]}" == "${source_stats[$index]}" ]] || continue
        if [[ -n "${filter_stats[$index]}" ]]; then
            [[ "${current[$name.filter.sh]}" == "${filter_stats[$index]}" ]] || continue
        fi
        # 以前の引き込みのリンクが残る場合は、作り直しの対象にする (手編集としては扱わない)。
        [[ -L "$name" ]] && continue
        [[ -f "$name" ]] || continue
        if [[ "${current[$name]}" == "${copy_stats[$index]}" ]]; then
            printf 'fresh|%s|%s\n' "$name" "$source"
        else
            printf 'edited|%s|%s\n' "$name" "$source"
        fi
    done

    printf '__MAKEFW_PLACEMENT_SCAN_OK__\n'
    ```

2. 実行権限を付けます (`bin_internal/` のほかの `.sh` と同じにします)。

    ```bash
    chmod +x framework/makefw/bin_internal/placement_scan.sh
    ```

受入条件:

- 構文の誤りがないこと。実行権限があること。
- 記録のディレクトリがない場合に、完了の印だけを出力して終了コード 0 で終わること。
- ファイルを作らず、変えないこと (スクリプトに、リダイレクトによる書き込みやファイルを変えるコマンドがないこと)。

検証コマンド (親リポジトリのルートで実行):

```bash
# 何も出力されないこと
bash -n framework/makefw/bin_internal/placement_scan.sh

# executable が出力されること
test -x framework/makefw/bin_internal/placement_scan.sh && echo executable

# __MAKEFW_PLACEMENT_SCAN_OK__ の 1 行だけが出力されること
bash framework/makefw/bin_internal/placement_scan.sh /nonexistent/.placement
```

## U2 解析時の検出処理の置き換え

- 対象ファイル: `framework/makefw/makefiles/_collect_srcs.mk`
- 依存: U1

手順:

1. 先頭のコメントの `_MAKEFW_FORCED_COPY_TARGETS` の説明 (30 行目から 32 行目) を置き換えます。

    変更前:

    ```makefile
    # - _MAKEFW_FORCED_COPY_TARGETS (Linux のみ)
    #   - CP_SRCS のうち、カレント ディレクトリに以前の引き込み (リンク) が残っているファイル名
    #   - 配置の規則 (コピー) を必ず実行させて、リンクをコピーへ置き換える
    ```

    変更後:

    ```makefile
    # - _MAKEFW_FORCED_COPY_TARGETS
    #   - CP_SRCS のうち、配置の記録 (obj/.placement/<名前>.record) が現在の状態と一致しないファイル名
    #   - 記録がない、コピー元やフィルター ファイルの更新日時かサイズが記録と異なる、
    #     inject ファイルやフィルター ファイルの有無が記録と異なる、コピーの更新日時かサイズが記録と異なる、
    #     コピーの名前に以前の引き込み (リンク) が残っている、のいずれかに該当する
    #   - 配置の規則 (コピー) を必ず実行させて、コピーを作り直す
    # - _MAKEFW_EDITED_COPY_TARGETS
    #   - _MAKEFW_FORCED_COPY_TARGETS のうち、入力は記録と一致し、コピーだけが記録と異なるファイル名
    #   - コピーが手で編集されたものとして、配置の規則 (コピー) が警告を表示する
    ```

2. 以前の引き込みの残骸の検出 (110 行目から 124 行目) から、`_MAKEFW_FORCED_COPY_TARGETS` の処理を取り除きます。`_MAKEFW_FORCED_LINK_TARGETS` の処理は残します。

    変更前:

    ```makefile
    # 以前の引き込みの残骸を、配置の規則で必ず置き換えさせる (Linux)
    # 解析時はファイルを変更せず、置き換えはレシピの中だけで行う (make -n でファイルを変えない)。
    # Make the placement rules replace leftovers of an earlier placement (Linux).
    # Parsing never modifies files; replacement happens only in recipes (so make -n is side-effect free).
    _MAKEFW_FORCED_COPY_TARGETS :=
    _MAKEFW_FORCED_LINK_TARGETS :=
    ifdef PLATFORM_LINUX
        ifneq ($(strip $(CP_SRCS)),)
            ifeq ($(origin _SOURCE_LINK_NAMES),undefined)
                _SOURCE_LINK_NAMES := $(call _makefw_source_link_names,$(_makefw_source_link_scan))
            endif
            _MAKEFW_FORCED_COPY_TARGETS := $(patsubst ./%,%,$(filter $(addprefix ./,$(notdir $(CP_SRCS))),$(_SOURCE_LINK_NAMES)))
        endif
        _MAKEFW_FORCED_LINK_TARGETS := $(notdir $(filter $(EXTERNAL_SRCS),$(LINK_SRCS)))
    endif
    ```

    変更後:

    ```makefile
    # 以前の引き込み (コピー) の残骸を、配置の規則 (リンク) で必ず置き換えさせる (Linux)
    # 解析時はファイルを変更せず、置き換えはレシピの中だけで行う (make -n でファイルを変えない)。
    # Make the link rule replace leftovers of an earlier placement (copy) (Linux).
    # Parsing never modifies files; replacement happens only in recipes (so make -n is side-effect free).
    _MAKEFW_FORCED_LINK_TARGETS :=
    ifdef PLATFORM_LINUX
        _MAKEFW_FORCED_LINK_TARGETS := $(notdir $(filter $(EXTERNAL_SRCS),$(LINK_SRCS)))
    endif
    ```

3. Windows の引き込み (変更前のファイルの 126 行目から 130 行目) の直後に、検出処理を加えます。次の「変更前」の 5 行は変更しません。この 5 行の後に、空行を 1 行はさんで「追加する行」を加えます。追加する行の後は、空行を 1 行はさんで、既存の `# gcovr のフィルターを作成` の行が続きます。

    変更前 (変更しません):

    ```makefile
    # Windows ではシンボリック リンク機能に制限があるため、すべて CP_SRCS 扱いとする
    ifdef PLATFORM_WINDOWS
        CP_SRCS += $(LINK_SRCS)
        LINK_SRCS :=
    endif
    ```

    追加する行:

    ```makefile
    # コピーで引き込むソースのうち、作り直しが必要なものを検出する (Linux / Windows)
    # 配置の規則 (_place_srcs.mk の generate_cp_src_rule) は、コピーを生成するたびに、入力とコピーの
    # 更新日時とサイズ、inject ファイルとフィルター ファイルの有無を記録する。ここでは記録を現在の
    # 状態と照合し、一致しないコピーだけ、配置の規則を必ず実行させる。以前の引き込み (リンク) の
    # 残骸も、同じ照合で検出する。照合は 1 回のシェルの起動でまとめて行い、読み取りだけを行う
    # (make -n でファイルを変えない)。
    # 記録は obj の直下の .placement に置く。コピーは Windows のビルド構成 (obj/<CRT>) の間で
    # 共有されるため、構成ごとの OBJDIR には置かない。obj は clean が丸ごと削除する。
    # Detect copied sources that need regeneration (Linux / Windows).
    # The copy rule records the date and size of its inputs and of the copy. The records are compared
    # with the current state here, in a single shell invocation and read-only (make -n is side-effect free).
    # Records live in obj/.placement, shared by all Windows build configurations, and are removed by clean.
    _MAKEFW_PLACEMENT_RECORD_DIR := obj/.placement
    _MAKEFW_FORCED_COPY_TARGETS :=
    _MAKEFW_EDITED_COPY_TARGETS :=
    ifneq ($(strip $(CP_SRCS)),)
        _MAKEFW_PLACEMENT_SCAN := $(shell "$(SHELL)" "$(MAKEFW_HOME)/bin_internal/placement_scan.sh" "$(_MAKEFW_PLACEMENT_RECORD_DIR)")
        ifeq ($(filter __MAKEFW_PLACEMENT_SCAN_OK__,$(_MAKEFW_PLACEMENT_SCAN)),)
            $(error Failed to inspect placement records)
        endif
        _MAKEFW_EDITED_COPY_TARGETS := $(sort $(foreach src,$(CP_SRCS),$(if $(filter edited|$(notdir $(src))|$(src),$(_MAKEFW_PLACEMENT_SCAN)),$(notdir $(src)))))
        _MAKEFW_FORCED_COPY_TARGETS := $(sort $(foreach src,$(CP_SRCS),$(if $(filter fresh|$(notdir $(src))|$(src),$(_MAKEFW_PLACEMENT_SCAN)),,$(notdir $(src)))))
    endif
    ```

4. この単位では、上記の 3 か所のほかを変更しません。`DIRECT_SRCS` の判定のためのリンク名の走査 (59 行目から 65 行目) は、そのまま残します。

> [!NOTE]
> 検出処理を Windows の引き込みの後に置くのは、Windows で `LINK_SRCS` が `CP_SRCS` へ加わった後の一覧を対象にするためです。記録のディレクトリは `$(OBJDIR)` ではなく `obj/.placement` と直接書きます。`_collect_srcs.mk` は `_flags.mk` (`OBJDIR` の定義) より前に読み込まれるためと、記録をビルド構成の間で共有するためです。

受入条件:

- `_MAKEFW_FORCED_COPY_TARGETS` を求める処理が、記録との照合の 1 か所だけであること。
- `_MAKEFW_FORCED_LINK_TARGETS` の定義が変わっていないこと。

検証コマンド (親リポジトリのルートで実行):

```bash
# 1 が出力されること (照合の起動が 1 か所)
grep -c 'bin_internal/placement_scan.sh' framework/makefw/makefiles/_collect_srcs.mk

# 1 が出力されること (リンク名の走査は、DIRECT_SRCS の判定の 1 か所だけが残る)
grep -c '_makefw_source_link_scan' framework/makefw/makefiles/_collect_srcs.mk

# 1 が出力されること
grep -c '_MAKEFW_FORCED_LINK_TARGETS := $(notdir $(filter $(EXTERNAL_SRCS),$(LINK_SRCS)))' framework/makefw/makefiles/_collect_srcs.mk

# 変更の行数を確かめる (追加 35 行、削除 12 行)
git -C framework/makefw diff --numstat -- makefiles/_collect_srcs.mk
```

## U3 配置の規則の共通の断片への集約と、複製の規則の変更

- 対象ファイル: `framework/makefw/makefiles/_place_srcs.mk` (新規)、`framework/makefw/makefiles/makesrc_c_cpp.mk`、`framework/makefw/makefiles/makelibsrc_c_cpp.mk`
- 依存: U2 (`_MAKEFW_PLACEMENT_RECORD_DIR`、`_MAKEFW_FORCED_COPY_TARGETS`、`_MAKEFW_EDITED_COPY_TARGETS` を使います)

手順:

1. `framework/makefw/makefiles/_place_srcs.mk` を、次の内容で新規に作成します。レシピの行頭はタブ 1 文字です。

    ```makefile
    # TEST_SRCS / ADD_SRCS で引き込むソースを、カレント ディレクトリへ配置する規則
    # Rules that place the sources imported by TEST_SRCS / ADD_SRCS into the current directory
    #
    # 前提: _collect_srcs.mk (LINK_SRCS / CP_SRCS / _MAKEFW_FORCED_LINK_TARGETS /
    # _MAKEFW_FORCED_COPY_TARGETS / _MAKEFW_EDITED_COPY_TARGETS / _MAKEFW_PLACEMENT_RECORD_DIR) と
    # prepare.mk (ICONV)、_flags.mk (OBJDIR) の後に include する。
    # makesrc_c_cpp.mk と makelibsrc_c_cpp.mk が、この定義を共有する。

    # シンボリック リンク対象のソース ファイルをシンボリック リンク
    # 以前の引き込み (コピー) をリンクへ置き換えるときは、対応するオブジェクトを作り直させる。
    # make はリンクの参照先の更新日時でオブジェクトの新旧を判定するため、何もしないと、
    # 以前のコピー (フィルターや inject を反映した内容) から作ったオブジェクトが、参照先より
    # 新しいものとして残り、再コンパイルされない。
    # - オブジェクトにも _makefw_force_placement を前提条件として加え、同じビルドで必ず再コンパイルさせる
    #   (下の foreach)。レシピでの削除だけでは、make が実行の前に調べたオブジェクトの状態を
    #   使い続けるため、同じビルドでは再コンパイルされない。
    # - リンクを作る前にオブジェクトを削除する。リンクを作った後にビルドが止まっても、
    #   次のビルドでオブジェクトがないため再コンパイルされる。
    # Create symbolic links for LINK_SRCS
    # When a leftover copy is replaced by a link, the object built from the copy must be rebuilt:
    # make compares the object with the link target, which is older than the object.
    # The object gets the forced prerequisite (rebuilt in the same run) and is removed before the
    # link is created (rebuilt in the next run even if this run stops after the link was created).
    define generate_link_src_rule
    $(1): $(if $(filter $(1),$(_MAKEFW_FORCED_LINK_TARGETS)),_makefw_force_placement)
    	$(if $(filter $(1),$(_MAKEFW_FORCED_LINK_TARGETS)),rm -f "$(OBJDIR)/$(basename $(1)).o" && )ln -sf $(2) $(1)
    endef

    # ファイルごとの依存関係を動的に定義
    # ただし、from, to が同じになる場合 (一般的には makefile の定義ミス) はスキップ
    # Dynamically define file-by-file dependencies
    $(foreach link_src,$(LINK_SRCS), \
        $(if \
            $(filter-out $(notdir $(link_src)),$(link_src)), \
            $(eval $(call generate_link_src_rule,$(notdir $(link_src)),$(link_src))) \
        ) \
    )
    $(foreach link_name,$(_MAKEFW_FORCED_LINK_TARGETS),$(eval $(OBJDIR)/$(basename $(link_name)).o: _makefw_force_placement))

    # 作り直しが必要な引き込みを置き換えるため、配置の規則を必ず実行させる
    # 対象は解析時に _collect_srcs.mk が検出する。解析時はファイルを変更せず、
    # 置き換えはレシピの中だけで行うため、make -n でファイルは変わらない。
    # Force placement rules to run so that imports that need regeneration are replaced.
    # They are detected at parse time by _collect_srcs.mk; files are changed only in recipes,
    # so make -n never modifies files.
    .PHONY: _makefw_force_placement
    _makefw_force_placement:

    # 警告の文面で、関数の引数の区切りと区別するためのコンマ
    _makefw_comma := ,

    # コピー対象のソース ファイルをコピーして
    # 1. フィルター処理をする
    # 2. inject 処理をする
    # 3. 配置の記録を書く
    # 先頭でコピー先と記録を削除する。コピー先が以前の引き込みのリンクの場合に、
    # cp が同じファイルと判定して失敗することと、フィルターのリダイレクトがリンクを辿って
    # コピー元を書き換えることを防ぐ。記録は、生成が最後まで成功したときだけ残す。
    # コピーの更新日時は生成した時刻にする (cp -p を使わない)。作り直したコピーを、
    # 以前のコピーから作ったオブジェクトより新しくして、必ず再コンパイルさせるため。
    # 記録は 1 コピーにつき 1 ファイルとし、並列実行で書き込みが競合しないようにする。
    # 記録の形式は bin_internal/placement_scan.sh と対で保つ。
    # inject の結合では、コピーが改行で終わっていない場合だけ改行を補い、空行 1 行をはさんで結合の行を加える。
    # レシピの中でシェルが展開する $ は 4 個書く ($(call) と、$(eval) が読み込んだレシピの実行時の
    # 2 回の展開を経て、シェルへ $ が 1 個渡る)。
    # Copy target source files, then apply filter processing and inject, then write the placement record
    # The destination and its record are removed first: if the destination is a leftover link, cp would
    # fail as "same file" and the filter redirect would follow the link and overwrite the source.
    # The copy gets the generation time (no cp -p) so that it is newer than objects built from the old copy.
    define generate_cp_src_rule
    $(1): $(2) $(wildcard $(1).filter.sh) $(wildcard $(basename $(1)).inject$(suffix $(1))) $(filter $(1).filter.sh,$(notdir $(LINK_SRCS))) $(filter $(basename $(1)).inject$(suffix $(1)),$(notdir $(LINK_SRCS))) $(if $(filter $(1),$(_MAKEFW_FORCED_COPY_TARGETS)),_makefw_force_placement)
    	@$(if $(filter $(1),$(_MAKEFW_EDITED_COPY_TARGETS)),printf '%s\n' "WARNING: $(1) was edited after it was generated; regenerating it from $(2)." "         Edit the source$(_makefw_comma) $(basename $(1)).inject$(suffix $(1)) or $(1).filter.sh instead." >&2;) \
    	rm -f $(1) "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$(1).record" || exit 1; \
    	makefw_filter=absent; \
    	makefw_inject=absent; \
    	if [ -f "$(1).filter.sh" ]; then \
    		makefw_filter=present; \
    		echo "cat $(2) | sh -e $(1).filter.sh > $(1)"; \
    		cat $(2) | sh -e $(1).filter.sh > $(1) || exit 1; \
    		diff $(2) $(1) | $(ICONV) || true; \
    	else \
    		echo "cp $(2) $(1)"; \
    		cp $(2) $(1) || exit 1; \
    	fi; \
    	if [ -f "$(basename $(1)).inject$(suffix $(1))" ]; then \
    		makefw_inject=present; \
    		if [ "$$$$(tail -c 1 $(1) | od -An -tx1)" != " 0a" ]; then \
    			echo "echo \"\" >> $(1)"; \
    			echo "" >> $(1); \
    		fi; \
    		echo "echo \"\" >> $(1)"; \
    		echo "" >> $(1); \
    		echo "echo \"/* Inject from test framework */\" >> $(1)"; \
    		echo "/* Inject from test framework */" >> $(1); \
    		echo "echo \"#ifdef _IN_TEST_SRC\" >> $(1)"; \
    		echo "#ifdef _IN_TEST_SRC" >> $(1); \
    		echo "echo \"#include \"$(basename $(1)).inject$(suffix $(1))\"\" >> $(1)"; \
    		echo "#include \"$(basename $(1)).inject$(suffix $(1))\"" >> $(1); \
    		echo "echo \"#endif // _IN_TEST_SRC\" >> $(1)"; \
    		echo "#endif // _IN_TEST_SRC" >> $(1); \
    	fi; \
    	[ -d "$(_MAKEFW_PLACEMENT_RECORD_DIR)" ] || mkdir -p "$(_MAKEFW_PLACEMENT_RECORD_DIR)" || exit 1; \
    	makefw_stat_filter=; \
    	if [ "$$$$makefw_filter" = present ]; then makefw_stat_filter="$(1).filter.sh"; fi; \
    	{ printf '%s\n' "makefw-placement 1" "source $(2)" "inject $$$$makefw_inject" "filter $$$$makefw_filter" && \
    	  stat -c '%Y %s' -- $(2) $(1) $$$$makefw_stat_filter; } > "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$(1).record" \
    	  || { rm -f "$(_MAKEFW_PLACEMENT_RECORD_DIR)/$(1).record"; exit 1; }
    endef

    # ファイルごとの依存関係を動的に定義
    # Dynamically define file-by-file dependencies
    $(foreach cp_src,$(CP_SRCS),$(eval $(call generate_cp_src_rule,$(notdir $(cp_src)),$(cp_src))))
    ```

2. `framework/makefw/makefiles/makesrc_c_cpp.mk` の 508 行目から 574 行目 (67 行) を、3 行へ置き換えます。置き換える範囲は、次の行で始まり、次の行で終わります。範囲の直前は 507 行目の空行、直後は 575 行目の空行です。

    範囲の最初の行 (508 行目):

    ```makefile
    # シンボリック リンク対象のソース ファイルをシンボリック リンク
    ```

    範囲の最後の行 (574 行目):

    ```makefile
    $(foreach cp_src,$(CP_SRCS),$(eval $(call generate_cp_src_rule,$(notdir $(cp_src)),$(cp_src))))
    ```

    置き換えた後の 3 行:

    ```makefile
    # TEST_SRCS / ADD_SRCS で引き込むソースの配置の規則 (リンクとコピー)
    # Placement rules (link and copy) for the sources imported by TEST_SRCS / ADD_SRCS
    include $(call _makefw_escape_path,$(MAKEFW_HOME)/makefiles/_place_srcs.mk)
    ```

3. `framework/makefw/makefiles/makelibsrc_c_cpp.mk` の 612 行目から 678 行目 (67 行) を、手順 2 と同じ 3 行へ置き換えます。範囲の最初の行と最後の行の文面は、手順 2 と同じです。範囲の直前は 611 行目の空行、直後は 679 行目の空行です。
4. この単位では、上記のほかを変更しません。

> [!NOTE]
> レシピの中でシェルの変数を参照する箇所は `$$$$makefw_filter` のように `$` を 4 個書きます。この規則は `$(eval $(call ...))` で定義するため、`$(call)` の展開で `$$` が `$` になり、`$(eval)` が読み込んだレシピの実行時にもう一度展開されるためです。  
> inject の結合の末尾の判定も、同じ理由で `$$$$(tail -c 1 ...)` と書きます (現在の 2 つのテンプレートの `$$(tail -c 1 ...)` から変えます)。  
> リンクの規則のレシピの `$(OBJDIR)` は、`$(call)` の時点で展開されます。`_place_srcs.mk` は、2 つのテンプレートで `_flags.mk` (`OBJDIR` の定義) より後に読み込まれます。

受入条件:

- `generate_link_src_rule`、`_makefw_force_placement`、`generate_cp_src_rule` の定義が、`_place_srcs.mk` の 1 か所だけにあること。
- 2 つのテンプレートが、同じ位置で `_place_srcs.mk` を読み込んでいること。
- リンクの規則は、`_MAKEFW_FORCED_LINK_TARGETS` に該当しないリンクについて、移す前と同じ規則 (前提条件なし、レシピは `ln -sf` だけ) になること。該当するリンクについてだけ、オブジェクトの削除と、オブジェクトへの前提条件が加わること。

検証コマンド (親リポジトリのルートで実行):

```bash
# _place_srcs.mk だけが 1、ほかは 0 であること
grep -c 'define generate_cp_src_rule' framework/makefw/makefiles/_place_srcs.mk framework/makefw/makefiles/makesrc_c_cpp.mk framework/makefw/makefiles/makelibsrc_c_cpp.mk || true
grep -c 'define generate_link_src_rule' framework/makefw/makefiles/_place_srcs.mk framework/makefw/makefiles/makesrc_c_cpp.mk framework/makefw/makefiles/makelibsrc_c_cpp.mk || true
grep -c '^_makefw_force_placement:' framework/makefw/makefiles/_place_srcs.mk framework/makefw/makefiles/makesrc_c_cpp.mk framework/makefw/makefiles/makelibsrc_c_cpp.mk || true

# それぞれ 1 が出力されること
grep -c 'makefiles/_place_srcs.mk)' framework/makefw/makefiles/makesrc_c_cpp.mk
grep -c 'makefiles/_place_srcs.mk)' framework/makefw/makefiles/makelibsrc_c_cpp.mk

# 0 が出力されること (レシピの行で cp -p を使わない。コメントの行は数えない)
grep -cP '^\t.*cp -p' framework/makefw/makefiles/_place_srcs.mk || true

# 1 が出力されること (末尾の判定は $ を 4 個書く)
grep -cF '"$$$$(tail -c 1 $(1) | od -An -tx1)"' framework/makefw/makefiles/_place_srcs.mk

# 1 が出力されること (リンクへ置き換えるときのオブジェクトの前提条件)
grep -c '^$(foreach link_name,$(_MAKEFW_FORCED_LINK_TARGETS),' framework/makefw/makefiles/_place_srcs.mk

# 2 つのテンプレートが、それぞれ追加 3 行、削除 67 行であること
git -C framework/makefw diff --numstat -- makefiles/makesrc_c_cpp.mk makefiles/makelibsrc_c_cpp.mk
```

## U4 局所テストの拡張

- 対象ファイル: `framework/makefw/bin_test/source_classification_selftest.py`
- 依存: U3

手順:

1. `run` 関数 (19 行目から 24 行目) を、標準エラー出力も返す `run_both` と、それを使う `run` へ置き換えます。

    変更前:

    ```python
    def run(directory, args, env):
        result = subprocess.run(["make", "--no-print-directory", "-j2", "IDENT=0", *args],
                                cwd=directory, env=env, capture_output=True, encoding="utf-8", timeout=240)
        assert result.returncode == 0, result.stdout + result.stderr
        assert "unexpected EOF" not in result.stderr, result.stderr
        return result.stdout
    ```

    変更後 (`run_both` と `run` の間の空行は、ファイルでは 2 行にします。下のコード ブロックでは 1 行で示しています):

    ```python
    def run_both(directory, args, env):
        """make を実行し、標準出力と標準エラー出力を返す。"""
        result = subprocess.run(["make", "--no-print-directory", "-j2", "IDENT=0", *args],
                                cwd=directory, env=env, capture_output=True, encoding="utf-8", timeout=240)
        assert result.returncode == 0, result.stdout + result.stderr
        assert "unexpected EOF" not in result.stderr, result.stderr
        return result.stdout, result.stderr

    def run(directory, args, env):
        return run_both(directory, args, env)[0]
    ```

2. `check_source_switch` 関数の後 (129 行目の `print(f"PASS: switching between link and copy ({kind})")` の後) で、`def main():` の前に、次の関数を加えます。関数の前後は、空行を 2 行ずつにします。

    ```python
    def check_copy_regeneration(root, home, env):
        """コピーで引き込んだソースが、配置の記録との不一致で作り直されることを確認する (Linux / Windows)。"""
        edited = "was edited after it was generated"
        external = root / "external_regeneration"
        names = ("plain", "inj", "both", "open")
        inject_lines = '/* Inject from test framework */\n#ifdef _IN_TEST_SRC\n#include "{}.inject.c"\n#endif // _IN_TEST_SRC\n'
        for kind, relative in (("library", "app/probe/prod/libsrc/regeneration"), ("executable", "app/probe/prod/src/regeneration")):
            directory = root / relative
            write(directory / "makefile", (home / "makefiles/__template.mk").read_text(encoding="utf-8"))
            if kind == "executable":
                write(directory / "main.c", "int main(void) { return 0; }\n")
            sources = {name: external / f"{name}.c" for name in names}
            for index, name in enumerate(names):
                write(sources[name], f"int {name}_function(void) {{ return {index + 1}; }}\n")
            # open.c は、改行で終わらないコピー元
            write(sources["open"], "int open_function(void) { return 4; }")
            relative_sources = [Path(os.path.relpath(sources[name], directory)).as_posix() for name in names]
            write(directory / "makepart.mk", "ADD_SRCS := " + " ".join(relative_sources) + "\n")
            local = {name: directory / f"{name}.c" for name in names}
            records = directory / "obj/.placement"
            inj_inject, both_inject = directory / "inj.inject.c", directory / "both.inject.c"
            write(directory / "open.inject.c", "int open_injected(void) { return 30; }\n")
            both_filter = directory / "both.c.filter.sh"
            write(inj_inject, "int inj_injected(void) { return 10; }\n")
            write(both_inject, "int both_injected(void) { return 20; }\n")
            # サイズを変えないフィルター (return 3 を return 7 に置き換える)
            write(both_filter, "sed 's/return 3/return 7/'\n")
            copies = names if os.name == "nt" else ("inj", "both", "open")

            def object_of(name):
                found = [p for p in (directory / "obj").rglob(f"{name}.obj" if os.name == "nt" else f"{name}.o")]
                assert len(found) == 1, (name, found)
                return found[0]

            def placed():
                return "".join(f"{name}:{local[name].stat().st_mtime_ns}:{local[name].read_text(encoding='utf-8')}" for name in copies)

            def record_texts():
                return {p.name: p.read_text(encoding="utf-8") for p in sorted(records.glob("*.record"))}

            # 段階 1: ドライ ランは記録もコピーも作らない
            run(directory, ["-n", "build"], env)
            assert not records.exists() and not any(local[name].exists() for name in names), f"{kind}: stage 1 (make -n changed files)"

            # 段階 2: 初回のビルドで、コピーと同じ数の記録ができる
            run(directory, ["build"], env)
            assert sorted(record_texts()) == sorted(f"{name}.c.record" for name in copies), f"{kind}: stage 2 {sorted(record_texts())}"
            # inject の結合は、コピー元の内容、空行 1 行、結合の 4 行の順になる。
            # コピー元が改行で終わらない場合は、改行を補ってから同じ形にする。
            text = local["inj"].read_bytes().decode("utf-8")
            assert text == "int inj_function(void) { return 2; }\n\n" + inject_lines.format("inj"), f"{kind}: stage 2 (inject)\n{text!r}"
            text = local["open"].read_bytes().decode("utf-8")
            assert text == "int open_function(void) { return 4; }\n\n" + inject_lines.format("open"), f"{kind}: stage 2 (no trailing newline)\n{text!r}"
            text = local["both"].read_text(encoding="utf-8")
            assert "return 7" in text and '#include "both.inject.c"' in text, f"{kind}: stage 2 (filter)\n{text}"

            # 段階 3: 変化のないビルドは、コピーを作り直さず、何も表示せず、再コンパイルしない
            before, stamps = placed(), {name: object_of(name).stat().st_mtime_ns for name in names}
            saved_records = record_texts()
            out, err = run_both(directory, ["build"], env)
            assert placed() == before and record_texts() == saved_records, f"{kind}: stage 3 (copy regenerated)"
            assert stamps == {name: object_of(name).stat().st_mtime_ns for name in names}, f"{kind}: stage 3 (recompiled)"
            assert not any(line.startswith(("cp ", "cat ", "echo ")) for line in out.splitlines()) and edited not in err, f"{kind}: stage 3 (output)\n{out}{err}"

            # 段階 4: コピーを手で編集しても、ドライ ランはコピーも記録も変えない
            time.sleep(1.1)
            for name in copies:
                with local[name].open("a", encoding="utf-8", newline="\n") as output:
                    output.write("int hand_edit;\n")
            before = placed()
            run(directory, ["-n", "build"], env)
            assert placed() == before and record_texts() == saved_records, f"{kind}: stage 4 (make -n changed files)"

            # 段階 5: 手で編集したコピーは、警告を表示して作り直され、再コンパイルされる
            out, err = run_both(directory, ["build"], env)
            for name in copies:
                assert "hand_edit" not in local[name].read_text(encoding="utf-8"), f"{kind}: stage 5 ({name} was not regenerated)"
                assert f"WARNING: {name}.c {edited}" in err, f"{kind}: stage 5 ({name}: no warning)\n{err}"
                assert object_of(name).stat().st_mtime_ns != stamps[name], f"{kind}: stage 5 ({name} was not recompiled)"
            assert "return 7" in local["both"].read_text(encoding="utf-8"), f"{kind}: stage 5 (filter)"
            out, err = run_both(directory, ["build"], env)
            assert edited not in err, f"{kind}: stage 5 (warning repeated)\n{err}"

            # 段階 6: 更新日時を保ったままサイズが変わる編集も、作り直される
            stat_before = local["inj"].stat()
            with local["inj"].open("a", encoding="utf-8", newline="\n") as output:
                output.write("int hand_edit;\n")
            os.utime(local["inj"], ns=(stat_before.st_atime_ns, stat_before.st_mtime_ns))
            out, err = run_both(directory, ["build"], env)
            assert "hand_edit" not in local["inj"].read_text(encoding="utf-8") and f"WARNING: inj.c {edited}" in err, f"{kind}: stage 6\n{err}"

            # 段階 7: コピー元の変更は、警告なしでコピーへ反映される (コピー元がコピーより古い日時でも反映される)
            write(sources["inj"], "int inj_function(void) { return 12; }\n")
            past = time.time() - 3600
            os.utime(sources["inj"], (past, past))
            out, err = run_both(directory, ["build"], env)
            text = local["inj"].read_text(encoding="utf-8")
            assert "return 12" in text and '#include "inj.inject.c"' in text and edited not in err, f"{kind}: stage 7\n{text}{err}"

            # 段階 8: 記録を削除すると、警告なしで作り直される
            (records / "inj.c.record").unlink()
            stamp = local["inj"].stat().st_mtime_ns
            time.sleep(1.1)
            out, err = run_both(directory, ["build"], env)
            assert local["inj"].stat().st_mtime_ns != stamp and (records / "inj.c.record").exists() and edited not in err, f"{kind}: stage 8\n{err}"

            # 段階 9: フィルター ファイルだけを削除すると、inject を残したまま、フィルターなしで作り直される
            #         (フィルターはコピーのサイズを変えないため、有無の記録で検出する)
            stamp = object_of("both").stat().st_mtime_ns
            time.sleep(1.1)
            both_filter.unlink()
            out, err = run_both(directory, ["build"], env)
            text = local["both"].read_text(encoding="utf-8")
            assert "return 3" in text and '#include "both.inject.c"' in text and not local["both"].is_symlink(), f"{kind}: stage 9\n{text}"
            assert edited not in err and object_of("both").stat().st_mtime_ns != stamp, f"{kind}: stage 9 (warning or not recompiled)\n{err}"

            # 段階 10: inject ファイルを削除すると、次のビルドが成功し、inject なしの内容へ置き換わる
            #          (Linux はリンクへ戻る。Windows は inject の結合がないコピーになる)
            stamp = object_of("inj").stat().st_mtime_ns
            time.sleep(1.1)
            inj_inject.unlink()
            out, err = run_both(directory, ["build"], env)
            text = local["inj"].read_text(encoding="utf-8")
            assert "inj.inject.c" not in text and "return 12" in text and edited not in err, f"{kind}: stage 10\n{text}{err}"
            assert local["inj"].is_symlink() == (os.name != "nt"), f"{kind}: stage 10 (placement kind)"
            assert object_of("inj").stat().st_mtime_ns != stamp, f"{kind}: stage 10 (not recompiled)"

            # 段階 11: inject ファイルを戻すと、次のビルドで inject を結合したコピーへ置き換わる
            time.sleep(1.1)
            write(inj_inject, "int inj_injected(void) { return 11; }\n")
            out, err = run_both(directory, ["build"], env)
            text = local["inj"].read_text(encoding="utf-8")
            assert not local["inj"].is_symlink() and '#include "inj.inject.c"' in text and edited not in err, f"{kind}: stage 11\n{text}{err}"

            # 段階 12: clean は、コピーと記録を削除する
            run(directory, ["clean"], env)
            assert not records.exists() and not any(local[name].exists() for name in names), f"{kind}: stage 12"
            print(f"PASS: regeneration of copied sources ({kind})")
    ```

3. `main` 関数の、外部のソースと同名のローカル実体の確認 (179 行目から 188 行目) を置き換えます。Windows だけで行っていた、コピー元の更新日時の更新を取り除きます。

    変更前:

    ```python
            # 外部のソースと同名のローカル実体は、以前の引き込みの残骸として扱い、両 OS で引き込み直す。
            # Linux では次のビルドでリンクへ置き換わる。Windows ではコピーした実体と区別できないため、
            # 外部のソースが更新された次のビルドでコピーへ置き換わる。
            write(directory / sources[0].name, "int local_override(void) { return 1; }\n")
            result = run(directory, ["classify"], env)
            assert expected in result, result
            if os.name == "nt":
                time.sleep(1.1)
                os.utime(sources[0])
            run(directory, ["build"], env)
    ```

    変更後:

    ```python
            # 外部のソースと同名のローカル実体は、以前の引き込みの残骸として扱い、両 OS で次のビルドで引き込み直す。
            # Linux ではリンクへ置き換わる。Windows では配置の記録と一致しないため、コピーへ置き換わる。
            write(directory / sources[0].name, "int local_override(void) { return 1; }\n")
            result = run(directory, ["classify"], env)
            assert expected in result, result
            run(directory, ["build"], env)
    ```

4. `main` 関数の `check_source_switch(root, home, env)` の呼び出しの次の行に、同じ字下げで呼び出しを加えます。

    変更前:

    ```python
            check_source_switch(root, home, env)
    ```

    変更後:

    ```python
            check_source_switch(root, home, env)
            check_copy_regeneration(root, home, env)
    ```

5. `check_source_switch` 関数の段階 7 (116 行目から 120 行目) を置き換え、リンクへ戻った後の再コンパイルの確認を加えます。

    変更前:

    ```python
            # 段階 7: inject とフィルターを削除すると、リンクへ戻る
            inject.unlink()
            filter_file.unlink()
            run(directory, ["build"], env)
            assert local_a.is_symlink() and local_b.is_symlink(), f"{kind}: stage 7"
    ```

    変更後:

    ```python
            # 段階 7: inject とフィルターを削除すると、リンクへ戻り、コピーから作ったオブジェクトは再コンパイルされる
            stamps = (obj_a.stat().st_mtime_ns, obj_b.stat().st_mtime_ns)
            time.sleep(1.1)
            inject.unlink()
            filter_file.unlink()
            run(directory, ["build"], env)
            assert local_a.is_symlink() and local_b.is_symlink(), f"{kind}: stage 7"
            assert "return 2;" in local_b.read_text(encoding="utf-8"), f"{kind}: stage 7 (filtered content remains)"
            assert obj_a.stat().st_mtime_ns != stamps[0] and obj_b.stat().st_mtime_ns != stamps[1], f"{kind}: stage 7 (not recompiled)"
    ```

6. この単位では、上記のほかを変更しません。`check_source_switch` の Windows での省略は変更しません。

Table: 追加する関数の段階と、確認する受入条件

| 段階 | 操作 | 確認する内容 | OS |
| --- | --- | --- | --- |
| 1 | 初回のビルドの前の `make -n build` | 記録と複製が作られない | 両方 |
| 2 | 初回のビルド | 複製と同じ数の記録が `obj/.placement/` にできる。フィルターが反映される。inject を結合した複製の内容が、改行で終わるコピー元 (`inj.c`) と終わらないコピー元 (`open.c`) の両方で、コピー元、空行 1 行、結合の 4 行の順になる | 両方 |
| 3 | 変化のないビルド | 複製と記録が変わらない。再コンパイルされない。生成のコマンド行と警告が表示されない | 両方 |
| 4 | 複製を手で編集した後の `make -n build` | 複製と記録が変わらない | 両方 |
| 5 | 複製を手で編集した後のビルド | 警告が表示され、生成した内容へ戻り、再コンパイルされる。次のビルドで警告が繰り返されない | 両方 (Windows は inject もフィルターもない複製を含む) |
| 6 | 更新日時を保ったまま、サイズが変わる編集 | 警告が表示され、生成した内容へ戻る | 両方 |
| 7 | コピー元の変更 (更新日時は複製より古い) | 警告なしで複製へ反映される | 両方 |
| 8 | 記録の削除 | 警告なしで作り直され、記録ができる | 両方 |
| 9 | フィルター ファイルだけの削除 (inject ファイルは残る。フィルターは複製のサイズを変えない) | フィルターなしの内容へ作り直され、再コンパイルされる | 両方 |
| 10 | inject ファイルの削除 | ビルドが成功し、inject の結合がない内容へ置き換わり、再コンパイルされる。Linux はリンクへ戻る。Windows は複製のまま作り直される | 両方 |
| 11 | inject ファイルの追加 | inject を結合した複製へ置き換わる | 両方 |
| 12 | `make clean` | 複製と記録が削除される | 両方 |

既存の `check_source_switch` (Linux だけで実行) の段階 7 は、inject ファイルとフィルター ファイルを削除した後に、2 つのソースがリンクへ戻ること、フィルターを通していない内容になること、2 つのオブジェクトが再コンパイルされることを確かめます。

受入条件:

- 構文の誤りがないこと。
- 追加した関数が、ライブラリ用と実行体用の 2 つのテンプレートで、上の表の段階を実行すること。
- `check_source_switch` の段階 7 が、オブジェクトの再コンパイルを確かめること。

検証コマンド (親リポジトリのルートで実行):

```bash
# 何も出力されないこと
python3 -m py_compile framework/makefw/bin_test/source_classification_selftest.py

# 2 が出力されること (定義と呼び出し)
grep -c 'check_copy_regeneration(root, home, env)' framework/makefw/bin_test/source_classification_selftest.py

# 0 が出力されること
grep -c 'os.utime(sources\[0\])' framework/makefw/bin_test/source_classification_selftest.py || true
```

テストの実行は U6 で行います。

## U5 正本文書への反映

- 対象ファイル: `framework/makefw/docs/makeparts.md`
- 依存: U3

手順:

1. 「外部ソースは配置後も元ソースの更新を追跡します」の節の 103 行目を置き換えます。

    変更前:

    ```markdown
    外部ソースと同名のローカル実体は、以前の引き込みが残したものとして扱います。Linux では、次のビルドでシンボリック リンクへ置き換えます。Windows では、コピーした実体と区別できないため、外部ソースが更新された次のビルドでコピーへ置き換えます。  
    ```

    変更後 (行末には、半角空白 2 個を置きます):

    ```markdown
    外部ソースと同名のローカル実体は、以前の引き込みが残したものとして扱います。Linux では、次のビルドでシンボリック リンクへ置き換えます。Windows では、配置の記録と一致しない実体を、次のビルドでコピーへ置き換えます。  
    ```

2. 「ビルド システムによるソース ファイルの分類」の節の 697 行目から 698 行目を置き換えます。

    変更前:

    ```markdown
    inject ファイルやフィルター ファイルを追加または削除すると、次のビルドで引き込み方がリンクとコピーの間で切り替わり、以前のリンクやコピーは自動で置き換わります。  
    手作業での削除は不要です。
    ```

    変更後 (1 行目から 3 行目の行末には、半角空白 2 個を置きます):

    ```markdown
    inject ファイルやフィルター ファイルを追加または削除すると、次のビルドで引き込み方がリンクとコピーの間で切り替わり、以前のリンクやコピーは自動で置き換わります。  
    コピーのまま変わらない場合 (Windows、および Linux で inject ファイルとフィルター ファイルの片方が残る場合) も、次のビルドで、その時点の構成のコピーへ作り直されます。  
    どの場合も、置き換わったソースのオブジェクトは再コンパイルされます。  
    手作業での削除は不要です。
    ```

3. 「ビルド ディレクトリ内のファイルを直接変更しないこと」の見出し (702 行目) の前に、新しい節を加えます。次の「変更前」の 3 行は変更しません。1 行目と 3 行目の間 (空行の位置) に、「追加する節」を、前後に空行を 1 行ずつはさんで加えます。

    変更前 (変更しません):

    ```markdown
    通常の関数単体テスト (Linux 環境、inject なし) では `TEST_SRCS` に指定したファイルは `LINK_SRCS` として処理され、テスト ビルド ディレクトリ内の当該ファイル名は `prod/` にある実体ファイルへのシンボリック リンクになります。

    ### ビルド ディレクトリ内のファイルを直接変更しないこと
    ```

    追加する節 (段落の中で次の行が続く行の行末には、半角空白 2 個を置きます):

    ```markdown
    ### コピーで引き込んだソースの作り直し

    コピーで引き込んだソース (`CP_SRCS`) は、生成のたびに、配置の記録を `obj/.placement/<ソース ファイル名>.record` へ書きます。  
    記録の内容は、コピー元とフィルター ファイルの更新日時とサイズ、inject ファイルとフィルター ファイルの有無、生成した直後のコピーの更新日時とサイズです。  
    ビルドのたびに、make の解析時の 1 回の処理 (`bin_internal/placement_scan.sh`) で記録と現在の状態を比べ、次のいずれかに該当するコピーだけを作り直します。

    - 記録がない。
    - コピー元またはフィルター ファイルの更新日時かサイズが、記録と異なる。
    - inject ファイルまたはフィルター ファイルの有無が、記録と異なる。
    - コピーの更新日時かサイズが、記録と異なる。
    - コピーの名前に、以前の引き込みのシンボリック リンクが残っている。

    作り直したコピーの更新日時は、生成した時刻になります。コピーを使うオブジェクトは、再コンパイルされます。  
    作り直さなかったコピーについては、何も表示しません。

    判定は、更新日時 (秒の単位) とサイズの比較です。内容は比べません。  
    更新日時とサイズを保ったままコピーを書き換えた場合は検出できないため、`make clean` を実行してください。  
    記録は `make clean` で削除されます。Windows では、ビルド構成 (`obj/<CRT>`) の間で共有されます。
    ```

4. 「ビルド ディレクトリ内のファイルを直接変更しないこと」の節の本文 (704 行目から 706 行目) を置き換えます。見出しは変更しません (testfw の文書が、この見出しへリンクしています)。708 行目の「例として」の段落も変更しません。

    変更前:

    ```markdown
    `make test` のたびにビルド ディレクトリ内の `LINK_SRCS` / `CP_SRCS` は再生成されます。そのため、ビルド ディレクトリ内のファイルを直接変更しても、次回の `make test` で上書きされ変更が失われます。

    **ソース コードを変更する場合は、`prod/` にある実体ファイルを変更してください。**
    ```

    変更後 (1 行目と 2 行目の行末には、半角空白 2 個を置きます):

    ````markdown
    ビルド ディレクトリ内の `LINK_SRCS` / `CP_SRCS` は、ビルドが生成するファイルです。  
    `LINK_SRCS` は `prod/` にある実体ファイルへのシンボリック リンクです。  
    `CP_SRCS` (コピー) を直接変更すると、次のビルドが変更を検出して警告を表示し、コピー元、inject ファイル、フィルター ファイルからコピーを作り直します。直接加えた変更は失われます。

    ```text
    WARNING: add.c was edited after it was generated; regenerating it from ../../../prod/libsrc/examplebase/add.c.
             Edit the source, add.inject.c or add.c.filter.sh instead.
    ```

    **ソース コードを変更する場合は、`prod/` にある実体ファイル、inject ファイル、フィルター ファイルを変更してください。**
    ````

5. この単位では、上記の 4 か所のほかを変更しません。

受入条件:

- 文書の記載が、U1 から U3 の実装の動作と一致していること。
- 見出し「ビルド ディレクトリ内のファイルを直接変更しないこと」が残っていること。
- 経緯 (以前の動作や、変更の理由) を記載していないこと。

検証コマンド (親リポジトリのルートで実行):

```bash
# それぞれ 1 が出力されること
grep -c '^### コピーで引き込んだソースの作り直し$' framework/makefw/docs/makeparts.md
grep -c '^### ビルド ディレクトリ内のファイルを直接変更しないこと$' framework/makefw/docs/makeparts.md
grep -c 'obj/.placement/<ソース ファイル名>.record' framework/makefw/docs/makeparts.md
grep -c 'was edited after it was generated' framework/makefw/docs/makeparts.md

# 0 が出力されること
grep -c 'コピーした実体と区別できないため' framework/makefw/docs/makeparts.md || true
grep -c '`make test` のたびにビルド ディレクトリ内の' framework/makefw/docs/makeparts.md || true
```

整形は U6 で行います。

## U6 Linux での局所テストと機械的検証

- 対象ファイル: U1 から U5 の対象ファイル
- 依存: U1 から U5

手順:

1. 主エージェントへ、局所テストを実行してよいかを確かめます (ほかの make やテストと同時に実行しないため)。
2. 局所テストを実行します。所要時間は、Linux (WSL) で 2 分前後です。

    ```bash
    python3 framework/makefw/bin_test/source_classification_selftest.py
    ```

    次の 7 行が、この順に出力されること。

    ```text
    PASS: 80 external sources, repeat build, last-source update and clean
    PASS: local file with an external source name is replaced
    PASS: missing directories and directory aliases
    PASS: switching between link and copy (library)
    PASS: switching between link and copy (executable)
    PASS: regeneration of copied sources (library)
    PASS: regeneration of copied sources (executable)
    ```

3. 空白を含む配置先のテストを実行します (テンプレートの読み込みの確認)。

    ```bash
    python3 framework/makefw/bin_test/test_path_spaces.py
    ```

    `OK` で終わること (Linux では 2 件が省略されます)。

4. `docs/makeparts.md` を整形します。1 回目の `--dry-run` の指摘を確かめてから `--in-place` を実行し、2 回目の `--dry-run` の出力が空であることを確かめます。

    ```bash
    python3 framework/docsfw/bin/text_style_jp.py --dry-run framework/makefw/docs/makeparts.md
    python3 framework/docsfw/bin/text_style_jp.py --in-place framework/makefw/docs/makeparts.md
    python3 framework/docsfw/bin/text_style_jp.py --dry-run framework/makefw/docs/makeparts.md
    ```

5. U5 の検証コマンドをもう一度実行し、結果が変わらないことを確かめます。
6. 変更したファイルの一覧を確かめます。

    ```bash
    # 次の 7 つと、案件の文書 (docs/prompts/) だけが出力されること
    #  M bin_test/source_classification_selftest.py
    #  M docs/makeparts.md
    #  M makefiles/_collect_srcs.mk
    #  M makefiles/makelibsrc_c_cpp.mk
    #  M makefiles/makesrc_c_cpp.mk
    # ?? bin_internal/placement_scan.sh
    # ?? makefiles/_place_srcs.mk
    git -C framework/makefw status --short
    ```

受入条件:

- 手順 2 と手順 3 のテストが成功すること。
- 手順 4 の 2 回目の `--dry-run` の出力が空であること。
- テストが失敗した場合は、失敗した段階の名前 (`stage N`) と出力を、主エージェントへ報告すること。作業者は、仕様と異なる修正を独自に加えないこと。

## U7 Windows での局所テスト

- 対象ファイル: U1 から U4 の対象ファイル (確認だけ。問題がなければ変更しません)
- 依存: U6、および U1 から U5 の変更の Windows 側の作業ツリーへの反映
- 実施者: Windows 側のセッション (主エージェントがユーザーへ依頼します)

手順:

1. Windows 側の作業ツリーに、U1 から U5 の変更が入っていることを確かめます。
2. 局所テストを実行します。ほかの make やテストと同時に実行しません。

    ```bash
    python framework/makefw/bin_test/source_classification_selftest.py
    ```

    次の 6 行が、この順に出力されること (Windows では、リンクとコピーの切り替わりの確認が省略されます)。

    ```text
    PASS: 80 external sources, repeat build, last-source update and clean
    PASS: local file with an external source name is replaced
    PASS: missing directories and directory aliases
    SKIP: 引き込み方の切り替わり (Windows は常にコピーで引き込みます)
    PASS: regeneration of copied sources (library)
    PASS: regeneration of copied sources (executable)
    ```

3. 空白を含む配置先のテストを実行します。

    ```bash
    python framework/makefw/bin_test/test_path_spaces.py
    ```

受入条件:

- 手順 2 と手順 3 のテストが成功すること。これにより、Windows で次のことを確かめます。
    - 変化のないビルドで、複製が作り直されず、MSVC の再コンパイルが起きないこと (1 行目の確認と、追加した関数の段階 3)。
    - inject もフィルターもない複製を手で編集した後のビルドで、複製が戻り、再コンパイルされること (段階 5)。
    - inject ファイルを追加してビルドし、削除して再びビルドした後のビルドが成功し、複製の内容がその時点の構成と一致すること。フィルター ファイルでも同じであること (段階 2、段階 9、段階 10、段階 11)。
    - `stat -c '%Y %s'` が返す秒の単位の更新日時で、判定が安定して働くこと (すべての段階)。
- 失敗した場合は、失敗した段階の名前 (`stage N`) と出力を主エージェントへ報告し、Windows 側では修正しないこと。

## U8 Linux での app のテスト ディレクトリ 1 つの確認

- 対象ファイル: なし (確認だけ。確認のために加えた変更は、手順の中で元へ戻ります)
- 依存: U6、および app/cplat で動いている別の作業の make の完了
- 対象のディレクトリ: `app/cplat/test/src/libcplatTest/runtime/shutdownTest` (`shutdown.inject.c` があり、`shutdown.c` が複製になります)

手順:

1. 主エージェントが、app/cplat と、app/cplat が依存する app で、ほかの make が動いていないことを確かめます。動いている場合は、完了を待ちます。
2. テストを実行します。この変更を取り込んだ最初のビルドのため、`shutdown.c` が 1 回作り直されます。

    ```bash
    make -C app/cplat/test/src/libcplatTest/runtime/shutdownTest test
    ```

3. 記録ができていることと、変化のないビルドで複製が作り直されないことを確かめます。

    ```bash
    # 記録の 6 行が表示されること (1 行目は makefw-placement 1、3 行目は inject present、4 行目は filter absent)
    cat app/cplat/test/src/libcplatTest/runtime/shutdownTest/obj/.placement/shutdown.c.record

    # 出力に "cp " で始まる行と WARNING がないこと
    make -C app/cplat/test/src/libcplatTest/runtime/shutdownTest test
    ```

4. 複製を手で編集し、次のビルドで戻ることを確かめます。

    ```bash
    # 複製の末尾に 1 行を加える (1 秒以上おいてから実行する)
    printf '%s\n' 'int makefw_hand_edit_probe;' >> app/cplat/test/src/libcplatTest/runtime/shutdownTest/shutdown.c

    # 出力に "WARNING: shutdown.c was edited after it was generated" があり、テストが成功すること
    make -C app/cplat/test/src/libcplatTest/runtime/shutdownTest test

    # 0 が出力されること (手で加えた行が残っていない)
    grep -c 'makefw_hand_edit_probe' app/cplat/test/src/libcplatTest/runtime/shutdownTest/shutdown.c || true
    ```

5. ビルドの後に、内容がある `.warn` ファイルがないことを確かめます。

    ```bash
    # 何も出力されないこと
    find app/cplat/test/src/libcplatTest/runtime/shutdownTest -name '*.warn' -size +0
    ```

6. 作業ツリーに、この確認による差分がないことを確かめます。

    ```bash
    # shutdownTest の配下のパスが出力されないこと
    git -C app/cplat status --short -- test/src/libcplatTest/runtime/shutdownTest
    ```

受入条件:

- 手順 2 から手順 4 のテストが成功し、手順 4 で警告が表示されて複製が戻ること。
- 手順 5 と手順 6 の出力が空であること。

## 反映の順序とコミットの単位

1. U1 から U6 を実施します (Linux)。
2. U8 を、別の作業の make の完了後に実施します。
3. 主エージェントが、U1 から U5 の変更を Windows 側の作業ツリーへ反映する方法 (コミットと push、または別の手段) をユーザーに確かめ、U7 を Windows 側のセッションへ依頼します。
4. U6 が成功した時点で、主エージェントは、testfw 側の案件 (`261201-testfw-test-src-copy-rule`) の U6 (「複製を直接変更しても、次のビルドで生成し直されて変更は失われます。」の追記) と U7 の着手の条件が満たされたことを、testfw 側の作業へ伝えます。testfw 側の U6 は、この案件の複製の規則の変更と局所テストの完了を、着手の条件にしています。
5. コミットは、主エージェントがユーザーの許可を得て行います。
    - `framework/makefw` に 1 つ (U1 から U5 の 7 ファイル)。案件の文書 (`docs/prompts/`) は、別のコミットにします。
    - testfw 側の U6 のコミットを、makefw の実装のコミットと同じ時期に作ります。
    - 親リポジトリのサブモジュールの参照は、makefw と testfw の 2 つを合わせて更新します。

> [!NOTE]
> testfw 側の U6 が追記する文と、U5 が `docs/makeparts.md` に記載する内容 (直接加えた変更は、次のビルドで作り直されて失われる) は、同じ動作を述べています。実装と 2 つの文書を同じ時期に反映することで、どの時点でも文書と動作が食い違いません。

## 受入条件

- 複製を手で編集した後のビルドで、警告が表示され、複製がコピー元、inject ファイル、フィルター ファイルから生成した内容へ戻り、複製を使うオブジェクトが再コンパイルされること (U4 の段階 5 と段階 6、U8)。
- inject ファイルやフィルター ファイルを追加・削除した次のビルドで、引き込んだソースがその時点の構成で置き換わること (Linux と Windows)。
    - Linux で、inject ファイルとフィルター ファイルの両方がなくなった場合に、リンクへ戻ること (既存の `check_source_switch` の段階 7、U4 の段階 10)。
    - Linux と Windows で、フィルター ファイルだけを削除して inject ファイルが残る場合に、複製がフィルターなしの内容へ作り直されること。フィルターが複製のサイズを変えない場合を含むこと (U4 の段階 9)。
    - Windows で、inject ファイルを追加してビルドし、削除して再びビルドした後のビルドが成功し、複製の内容がその時点の構成と一致すること。フィルター ファイルでも同じであること (U7)。
- Linux で、inject ファイルやフィルター ファイルを削除して引き込みがリンクへ戻った次のビルドで、以前の複製から作ったオブジェクトが再コンパイルされること (`check_source_switch` の段階 7、U4 の段階 10)。
- inject を結合した複製が、コピー元が改行で終わる場合も終わらない場合も、コピー元、空行 1 行、結合の 4 行の順になること (U4 の段階 2。Linux と Windows)。
- コピー元を変更した次のビルドで、警告なしで複製へ反映されること (U4 の段階 7)。
- 作り直さなかった複製について、make の出力に何も表示されないこと。変化のないビルドで、複製の更新日時が変わらず、再コンパイルが起きないこと (U4 の段階 3。Windows は U7)。
- `make -n` でファイル (複製と記録) が作られず、変わらないこと (U4 の段階 1 と段階 4)。
- 記録が `obj/.placement/<複製のファイル名>.record` にあり、`make clean` で消えること (U4 の段階 2 と段階 12)。
- 配置の規則の定義が 1 か所 (`makefiles/_place_srcs.mk`) にあり、作り直しの検出処理が 1 つ (`_collect_srcs.mk` の記録との照合) であること (U2 と U3 の検証コマンド)。
- 拡張した局所テストが、Linux と Windows の両方で成功すること (U6、U7)。Linux で inject を使う app のテスト ディレクトリ 1 つのビルドとテストが成功すること (U8)。
- `docs/makeparts.md` の記載が実装の動作と一致し、`text_style_jp.py --dry-run` の出力が空であること (U5、U6)。

## 知見の反映計画

Table: 知見の反映先

| 知見 | 反映先 | 単位 |
| --- | --- | --- |
| 配置の記録の場所と内容、作り直す条件、判定の限界と `make clean` での救済 | `docs/makeparts.md` の「コピーで引き込んだソースの作り直し」 | U5 |
| 複製を直接変更した場合の結果 (警告と作り直し) と、変更すべきファイル | `docs/makeparts.md` の「ビルド ディレクトリ内のファイルを直接変更しないこと」 | U5 |
| 記録を `obj/.placement` (ビルド構成の間で共有される場所) に置く理由 | `makefiles/_collect_srcs.mk` の検出処理のコメント | U2 |
| 複製の更新日時を生成した時刻にする理由 (`cp -p` を使わない)、記録を複製ごとに分ける理由、先頭で複製と記録を削除する理由 | `makefiles/_place_srcs.mk` の `generate_cp_src_rule` のコメント | U3 |
| 記録の形式と、外部コマンドの起動を `stat` の 1 回にする理由 | `bin_internal/placement_scan.sh` の先頭のコメント | U1 |
| 複製をリンクへ置き換えるときに、オブジェクトへの前提条件の追加と削除の両方が要る理由 | `makefiles/_place_srcs.mk` の `generate_link_src_rule` のコメント | U3 |
| レシピの中でシェルが展開する `$` を 4 個書く理由と、inject の結合の形 | `makefiles/_place_srcs.mk` の `generate_cp_src_rule` のコメント | U3 |
| 引き込み方が切り替わったソースのオブジェクトが再コンパイルされること | `docs/makeparts.md` の「ビルド システムによるソース ファイルの分類」 | U5 |

## 既知の制約

- 更新日時 (秒の単位) とサイズを保ったままの複製の書き換えは、検出しません。`make clean` で救済します。
