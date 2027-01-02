# ビルド構成の指定方法

## 対応環境

makefw は 64 ビット環境専用です。  
32 ビット環境向けのビルド設定、互換処理、回避策は一切提供しません。

## 概要

makefw の C/C++ ビルドでは、`CONFIG` 変数でビルド構成を指定します。  
未指定の場合は `RelWithDebInfo` が使用されます。

```bash
# 既定構成 (RelWithDebInfo)
make

# デバッグ構成
make CONFIG=Debug

# リリース構成
make CONFIG=Release

# 最適化あり + デバッグ情報あり
make CONFIG=RelWithDebInfo
```

`CONFIG` は再帰 make に引き継がれるため、app 直下や prod/test 直下で指定すれば、その配下のビルドに同じ構成が適用されます。

```bash
make -C app/example/prod CONFIG=Release
make -C app/example/test CONFIG=Debug test
```

## Python の版の確認

ビルド、テスト、文書の発行には、Python 3.12 以降が必要です。スクリプトが `python3` と `python` の両方の名前を使うため、どちらの名前でも起動できる必要があります。

`make` は、makefile を読み込むときに 2 つの名前の版を確かめます。条件を満たさない名前があれば、名前ごとに `ERROR:` の行を表示し、何も実行せずに終了コード 2 で止まります。`make clean` や `make -n` でも同じです。

```text
ERROR: Python 3.12 以降が必要です (python3 は 3.9.23 です)。
ERROR: Python 3.12 以降が必要です (python を起動できません)。
Oracle Linux 9 では、python3.12 か python3.14 を導入し、python3 と python で起動するようにしてください。
```

最後の行は、Windows では「Windows では、devbin-win の Python を導入してください。」になります。

確認は、最初に起動した `make` で 1 回だけ行います。条件を満たすと環境変数 `MAKEFW_PYTHON_CHECKED` を `1` にして子の `make` に渡し、子の `make` は確認を省きます。

次の場合は確かめません。

- `MAKEFW_SYNC_EVAL` を定義して、設定だけを読み込む場合 ([ホスト環境プローブと同期評価](makeparts.md#ホスト環境プローブと同期評価-makefw_sync_eval))
- Windows で、`make` のシェルが bash になっていない場合
- `framework/testfw` と `framework/doxyfw` の直下で `make` を始め、makefw のディレクトリが見つからない場合

確認の処理と必要な版の数値は、`makefiles/_python_check.mk` にあります。

## 構成ごとの用途

Table: ビルド構成別の用途およびコンパイラ フラグ一覧

| 構成 | 用途 | Linux の主なフラグ | MSVC の主なフラグ |
|---|---|---|---|
| `Debug` | ステップ実行とデバッグを優先 | `-O0 -g -D_DEBUG` | `/Od /RTC1 /Zi /D_DEBUG` |
| `RelWithDebInfo` | 性能と調査しやすさのバランス | `-O2 -g -fno-omit-frame-pointer -DNDEBUG` | `/O2 /Ob2 /Zi /DNDEBUG` |
| `Release` | 配布・性能測定向け | `-O2 -g -flto -DNDEBUG` | `/O2 /Ob2 /Oy /Zi /GL /DNDEBUG` |

`RelWithDebInfo` は、通常開発・テスト・性能調査の既定構成です。  
最適化を有効にしつつデバッグ情報を生成し、Linux ではフレーム ポインターを保持してスタック トレースやプロファイリングを安定させます。

`Release` は、LTO (Link Time Optimization) を有効にするため、ビルド時間やリンク時間が増える場合があります。  
Linux では `-flto` を使うため、既定の `ar` が使われている場合は `gcc-ar` に切り替えます。  
MSVC では `/GL` と `/LTCG` を組み合わせます。

Linux の成果物がディスク容量を圧迫する場合は、`MAKEFW_GCC_DEBUG_COMPRESSION=zlib` を指定します。  
C、C++ のコンパイルとリンクに `-gz=zlib` を追加し、DWARF デバッグ情報を圧縮します。  
警告、最適化、カバレッジの設定は維持します。Windows のフラグには影響しません。

`CONFIG` や上の設定を切り替えると、次の `make` が、指定の変わったソースをコンパイルし直します。`make clean` は不要です。  
Linux では、`CONFIG` ごとにオブジェクトの置き場所を分けていないため、`CONFIG` を切り替えるたびにすべてのソースをコンパイルし直します。Windows の `Release` と `RelWithDebInfo` の間も同じです。  
頻繁に切り替える場合は、作業ツリーを分けてください。  
仕組みは [コンパイルの条件の変更を増分ビルドへ反映します](#コンパイルの条件の変更を増分ビルドへ反映します) を参照してください。

## コンパイルの条件の変更を増分ビルドへ反映します

オブジェクトを作ったときの条件を記録し、次の `make` で、いまの条件と異なるソースだけをコンパイルし直します。  
`make clean` は不要です。コンパイルし直した理由は表示しません。

Table: オブジェクトごとに比べる条件

| 条件 | Linux | Windows |
| --- | --- | --- |
| コンパイラ | `CC`、`CXX` の値 | `CC`、`CXX` の値と、`cl.exe` のパス |
| コンパイラの版 | `gcc`、`g++` の完全な版 (例: `8.5.0`) | `cl.exe` のパスに含まれるツールセットの版 |
| 指定 | `CFLAGS`、`CXXFLAGS` などから決まる、そのソースへの指定のすべて。テスト対象に付ける `-D_IN_TEST_SRC` とカバレッジの指定も含む | 同左 |
| 指定と同じ働きをする環境変数 | `CPATH`、`C_INCLUDE_PATH`、`CPLUS_INCLUDE_PATH` | `CL`、`_CL_`、`INCLUDE` |
| ヘッダー | ワークスペースの中のヘッダーの一覧と更新時刻 | 同左 |

`-isystem` や `/external:I` で指定した外部ライブラリのヘッダーも、ワークスペースの中にあれば比べます。  
使っていたヘッダーがなくなった場合も、コンパイルし直します。

次のものは、成果物の内容を変えないため比べません。

- 並列数 (`/MP`)
- makefw が自動で足すプリコンパイル済みヘッダーの指定 (`-include`、`/Yu`、`/Yc`、`/Fp`)
- 依存関係を出力する指定 (`-MD` など) と、メッセージの言語

ワークスペースの外にあるヘッダー (`/usr/include`、Windows SDK など) の変化は調べません。  
コンパイラの版番号が同じままの更新 (Linux のパッケージの枝番だけの更新など) にも気付きません。これらの場合は `make clean` を実行してください。

### 条件の記録

条件は、オブジェクトごとの依存関係のファイル (`obj/*.d`) の末尾に、変数の定義として書きます。  
空白や `$` などは `%XX` に置き換えます。

```makefile
_MAKEFW_COMPILED_CONFIG_target.o := v1|compiler=gcc|version=8.5.0|env=...|flags=-std=c17%20-Wall%20...
```

比較は make の関数だけで行い、プロセスを起動しません。  
記録のないオブジェクトや、記録の壊れたオブジェクトは、条件が異なるものとしてコンパイルし直します。  
コンパイルに失敗したソースには記録を残さないため、次の `make` で必ずコンパイルし直します。  
`make -n` では、記録を書きません。

flex と bison の出力、`GENDIR_EXTRA_C` に書いたソース、`IDENT=1` のときの `_ident_manifest` も、同じ仕組みの対象です。

### オブジェクトの更新時刻

オブジェクトと `.d` の更新時刻は、コンパイルを始めた時刻にします。  
コンパイルの途中でヘッダーを保存した場合に、次の `make` でコンパイルし直すためです。

プリコンパイル済みヘッダー (`.gch`、`.pch`) の更新時刻も、それを作るコンパイルを始めた時刻にします。  
プリコンパイル済みヘッダーを使うオブジェクトの更新時刻は、コンパイルを始めた時刻と、プリコンパイル済みヘッダーの更新時刻の、新しいほうです。

Windows では 1 回の `cl.exe` に複数のソースを渡すため、同じ回のソースはすべて同じ更新時刻になります。  
途中でヘッダーが変わると、そのヘッダーを読むソースは、変化の後に読んだものも含めて、次の `make` でコンパイルし直します。  
[ソースを組に分けて PCH を先に作る場合](#msvc-は共通の-include-接頭辞を-pch-として再利用する) は、すべての組の「始めた時刻」を、PCH を作る処理の始まりにします。PCH を作った後、組のコンパイルの前にヘッダーが変わった場合にも、次の `make` でコンパイルし直すためです。

リポジトリ ルートから次のコマンドで確認できます。

```bash
python3 framework/makefw/bin_test/incremental_build_selftest.py
```

## テスト ビルドでの扱い

`LINK_TEST=1` のテスト対象では、ステップ実行とカバレッジ計測を優先します。  
そのため、通常の `CONFIG` が `RelWithDebInfo` や `Release` であっても、テスト対象ソースには最適化抑制とカバレッジ用の設定が適用されます。

- Linux: `-O0 -g -coverage -fprofile-update=atomic` を使用し、`-flto` はリンク オプションから除外します。`-fprofile-update=atomic` は、多スレッド テストでカバレッジ カウンターの更新が競合して gcov が負の実行回数を出力し、gcovr が読み取りに失敗することを防ぎます。
- MSVC: `/Od /Ob0 /Zi` を使用し、`/LTCG` はリンク オプションから除外します。

`test/libsrc` 配下のモックなどのテスト用ライブラリは、通常の `CONFIG` の最適化でビルドします。  
モックは多数の `ON_CALL` を並べたコンストラクターのような巨大な関数を持つため、コンパイラの上限を超えないように次のフラグを追加します。

- Linux: `-fno-var-tracking-assignments` を使用します。GCC は変数追跡の上限を超えた関数を追跡なしでコンパイルし直し、そのことを備考として出力するためです。gdb でモック内部の変数を表示できない場合がありますが、コンパイル時間と成果物のサイズは小さくなります。
- MSVC: `/bigobj` を使用します。gmock のテンプレート展開でオブジェクトのセクション数が COFF の上限 (65535) を超えると、C1128 でコンパイルが停止するためです。生成されるコードとデバッグ情報は変わりません。

本番性能の確認には、`test` 配下ではなく `prod` 配下を `CONFIG=Release` でビルドした成果物を使用します。

`make test` は、app 単位 (`make_test.stamp`) と leaf ディレクトリ単位 (`test.stamp`) の 2 段階で、依存関係が変化していない場合にテスト実行を省略します。  
app 単位は途中で 1 つでも失敗すると次回は全体を再実行しますが、leaf 単位のスタンプはテスト対象フォルダーごとに個別に維持されるため、失敗箇所を修正した後の再実行では、変更されていない leaf だけが引き続きスキップされます。  
詳細は `framework/testfw/docs/how-to-test.md` の「再テストのスキップ」を参照してください。

`test.stamp` の署名には、次のハッシュを含めます。

- テストのビルドとエビデンスの入力 (`compute_test_signature.sh` が計算するテスト ソース、`makepart.mk`/`makelocal.mk`、リンクするライブラリ、サブ手順の抜粋元、testfw と makefw のスクリプト)
- テストの実行ファイルの内容
- テストが実行時に使う入力 (`resolve_app_deps.sh --test-inputs` が出力するテスト用のデータ、`.md` を除く公開ヘッダー、製品のプログラムと共有ライブラリ、testfw の共有ライブラリ)

ビルドの入力が同じでも、実行ファイルを作り直して内容が変わった場合や、テスト用のデータや製品の成果物が変わった場合は、省略せずにテストを実行します。  
実行時に使う入力の一覧は、`_test_run` が `make test` 1 回につき 1 回だけ一時ファイルに作成して配下のディレクトリへ渡し、終了時に削除します (テスト ディレクトリで直接実行した場合は `exec_test_c_cpp.sh` が作成します)。  
対象と除外ファイルの詳細は [再テストのスキップ](../../testfw/docs/how-to-test.md#再テストのスキップ) を参照してください。

テスト ディレクトリ (`CURDIR` に `/test/` を含むディレクトリ) の実行ファイルは、リンクに成功すると、コンパイルの前に計算したビルド入力の署名を `obj/build_input.signature` (CRT ごとに `obj` を分ける Windows は `obj/md` などの直下) に書きます。  
署名の計算は、`test.stamp` のビルド入力部分と共通の `framework/testfw/bin_internal/compute_test_signature.sh` が行います。  
テスト用のデータや製品の成果物 (`resolve_app_deps.sh --test-inputs` の一覧) は、この署名には含めません。  
テスト用のデータだけを変更した場合は、`obj/build_input.signature` が変わらないためテストのコンパイルとリンクをやり直さず、既存の実行ファイルでテストだけを再実行します。  
リンクするライブラリは、大きさや更新時刻などが前回と同じなら、読まずに記録した MD5 を使います。比べる情報、記録の場所、Windows で見つけられない変更は、[再テストのスキップ](../../testfw/docs/how-to-test.md#再テストのスキップ) を参照してください。  
リンクに失敗した場合は記録を削除し、`make -n` では作成も削除もしません。`prod/` のビルドでは作成しません。  
`make test` は、テストの実行の前に現在のビルド入力の署名とこの記録を比べます。異なる場合、または記録がない場合は、そのテスト ディレクトリのオブジェクトと実行ファイルを削除して作り直し、作り直したことを `INFO: Rebuilding test ...` で出力してから実行します。  
ソースの内容を変えて更新時刻が実行ファイルより古くなった場合も、古い実行ファイルでは実行しません。

`make quicktest` は `make test` と同じ経路でビルドとテストを行い、C/C++ テストの実行とエビデンス生成をバイナリ単位で一括化します。  
スタンプと署名は `make test` と共通で、どちらかが正常終了すると、依存関係が変わるまで他方も省略されます。  
詳細は `framework/testfw/docs/how-to-test.md` の「テスト対象ディレクトリでの make test と make quicktest」を参照してください。

## ソース削除後の再リンク

対応ソースのない残存オブジェクトはリンク入力から除外します。  
前回リンク成功時の入力一覧を `obj/<成果物名>.link.mk` に保存し、一覧の増減で再リンクします。  
Windows は CRT ごとの `obj/md`、`obj/mdd`、`obj/mt`、`obj/mtd` に保存します。  
保存一覧がない場合は一度再リンクするため、導入前の成果物も更新されます。

一覧の読み込みと比較には、新しい外部プロセスを起動しません。  
リンク失敗時は保存一覧を更新せず、次回のビルドで再試行します。  
Linux の静的ライブラリは一時ファイルへ新規作成し、成功後に置換して古いアーカイブ メンバーを除去します。

全入力がなくなった成果物と保存一覧は削除します。  
古いオブジェクト自体は削除しません。  
`TEST_SRCS` や `ADD_SRCS` から外したソースは、リンクやコピーを自動で削除するため、同じくリンク入力から外れます。  
削除の条件は、[引き込みから外したソースの片付け](makeparts.md#引き込みから外したソースの片付け) を参照してください。

リポジトリ ルートから次のコマンドで確認できます。

```bash
python3 framework/makefw/bin_test/link_objects_selftest.py
```

検証では Linux の実テンプレートと GCC / ar を使います。  
Windows 分岐は MSVC / PowerShell の呼び出しを代行して確認するため、Windows 実機の検証は別途必要です。

## ビルド署名に含まれる入力

app 直下の `make` / `make test` は、実行のたびに `framework/makefw/bin_internal/resolve_app_deps.sh --signature` でビルド署名 (`BUILD_SIGNATURE`) を計算し、直前の実行時の値と比較します。  
`make` は `make_build.stamp` と、`make test` は `make_test.stamp` と突き合わせます。  
署名が前回と一致し、かつ直近のビルドが成功していれば、サブディレクトリへの再帰そのものを省略します。  
`make with-cov` は署名を計算せず、`make_build.stamp` も更新しません (`test` をビルドしないため)。

app 直下の make は、子 make を起動する必要がある場合にだけ依存パスを解決します。  
署名が一致してビルドやテストを省略する場合は、依存パスを解決しません。  
製品とテストのパスをまとめて解決し、同じ app の子 make へ環境変数で渡して再利用します。  
Windows では全パスを 1 回の `cygpath` 呼び出しで変換し、Linux では変換せずに出力します。

解決のタイミング、子 make への継承、一括出力は、`python framework/makefw/bin_test/app_paths_selftest.py` で局所確認します。

```text
INFO: Skipping build (dependencies are unchanged and clean)
```

署名には次が含まれます。

- 依存閉包に含まれる各 app の、直下の `makefile` / `makepart.mk` / `makelocal.mk` / `appdeps.mk`
- 依存閉包に含まれる各 app の、`prod/` 配下と `test/` 配下のファイル (後述。`app/<name>.assured.stamp` の省略が有効な対象 app では、`test/` のうち `test/libsrc` のモックだけ)
- ワークスペース直下の `Directory.Build.props` / `Directory.Build.targets`
- makefw の入力 (後述)
- `test/` を持つ app では、testfw の入力 (後述)
- `CONFIG` / `MSVC_CRT` / `TARGET_ARCH` / `CFLAGS` / `CXXFLAGS` / `LDFLAGS` / `DEFINES` / `LIBS` / `MAKEFW_GCC_DEBUG_COMPRESSION` の値

`prod/` 配下と `test/` 配下では、次の 2 種類のファイルの内容を含めます。

- Git が無視しない、すべてのファイル。未追跡のファイルも含みます。拡張子では絞り込まないため、`.l`、`.y`、`exports.map`、アイコンなどの変更も反映されます。ただし、`make test` (および `make quicktest`) の署名では `.md` を除きます。
- Git が無視するファイルのうち、ソース、ヘッダー、make ファイルなど、ビルドの入力の種類のもの。取り込んだ外来 OSS のヘッダーなど、Git が無視する生成物もビルドの入力になるためです。

ファイルが 2 種類のどちらに当たるかも、署名に含めます。ビルドが作る `.gitignore` だけを消した場合も、サブディレクトリへ進んで作り直すためです。

`make test` (および `make quicktest`) の署名には、これらに加えて、依存閉包に含まれる各 app の `prod/cbin/` と `prod/lib/` にあるプログラムと共有ライブラリも含めます (`.a`、`.lib`、`.exp`、`.pdb`、`.ilk`、`.warn`、名前に `.ident` を含むファイルは除きます)。  
`make` の署名には、これらの成果物を含めません。  
テストの署名に成果物を加えるのは、テストがソースではなくビルド済みの成果物を実行時に使うためであり、たとえば次の手順でテストが省略されるのを防ぎます。

1. 依存先の app のソースを変更し、依存先をビルドし直さずに、利用側の app 直下で `make test` を実行する。テストは依存先の古い共有ライブラリを使って成功し、`make_test.stamp` が記録される。
2. 依存先の app をビルドし直して共有ライブラリを更新する。
3. 利用側の app 直下で `make test` を実行する。ソースは 1 の時点と同じだが、共有ライブラリの内容が変わっているため、省略せずにテストを実行する。

`README.md` などの `.md` 文書だけを変更した場合、`make` はサブディレクトリへ進みますが、C/C++ のファイルは作り直しません。.NET のプロジェクトでは、[dotnet build の起動の時間](#net-のビルド) がかかります。  
`make test` の署名では `.md` を除くため、文書だけの変更では C/C++ と .NET のどちらもテストの実行を省略します。

Git がファイルの一覧を返さない場合は、署名を計算せず、毎回サブディレクトリへ進みます。C/C++ と .NET のテストも省略せずに毎回実行するため、ビルドとテストの結果は変わりません。該当するのは、次の場合です。

- Git のコマンドがない。
- ワークスペースが Git の作業ツリーではない。
- 作業ツリーの所有者が異なるため、Git が実行を拒む。Git の `safe.directory` に作業ツリーを登録すると、署名を計算できます。サブモジュールの app は、サブモジュールのディレクトリも登録します。
- 別の Git の作業ツリーの、無視される場所にワークスペースがある。

この場合は、次の警告を表示します。`make test` では、2 行目が `Warning: failed to calculate test signature. Running test without skip.` になります。

```text
Warning: Git cannot list the files of app/sample.
Warning: failed to calculate build signature. Running build without skip.
```

makefw のテンプレートとスクリプトは、テストの有無にかかわらず、すべての app のビルドの入力です。  
すべての app の `make` と `make test` の署名に、`framework/makefw` の次の入力を含めます。  
コンパイル オプションやリンクの規則を変えると、ソースに変更のない app もビルドとテストを再実行します。

- `makefiles/` 直下のすべてのファイル (テンプレート、テンプレートが読み込む make ファイル、`standard.manifest`)
- `bin_internal/` 直下の `*.sh`、`*.py`、`*.ps1` (署名を計算する `resolve_app_deps.sh` 自体を含む)

範囲は `bin_internal/list_signature_inputs.sh` だけで定義し、テスト対象ディレクトリ単位の再テストの判定 ([再テストのスキップ](../../testfw/docs/how-to-test.md#再テストのスキップ)) と共有します。  
ディレクトリと拡張子で範囲を決めるのは、スクリプトの追加で一覧の更新が漏れ、古い成果物を残さないためです。  
`bin/` の開発環境の補助スクリプトと、`bin_internal/` のサブディレクトリは含めません。

testfw のライブラリとスクリプトは、テストのビルドと結果の生成の入力です。  
`make` を実行した app が `test/` を持つ場合は、`make` と `make test` の両方の署名に、`framework/testfw` の次の入力を含めます。  
`make` もテストをビルドするため、`make test` の署名だけに含めると、ライブラリを変えた後の `make` が古いライブラリとリンクしたテストを残します。

- `makefile` / `makepart.mk`
- `libsrc/`、`include/`、`include_internal/`、`include_override/` 配下のソース、ヘッダー、make ファイル (`obj/` などの生成物は含めない)
- `gtest/TARGET_GTEST_VERSION` (Google Test の版。ビルド済みのライブラリは含めない)
- `bin_internal/list_signature_scripts.sh` が出力するスクリプト (範囲は [再テストのスキップ](../../testfw/docs/how-to-test.md#再テストのスキップ) を参照)

testfw がワークスペースの外にある場合や、存在しない場合は、testfw の入力を含めません。

サブディレクトリへの再帰が省略されると、`makepart.mk` の `$(shell)` でサブディレクトリの make 読み込み時に実行される処理も実行されません。  
`app/cjson` / `app/sqlite` / `app/lua` のように、`packages/` の配布アーカイブを `bin_internal/extract_package.py` で展開し、`patches/` のパッチを適用してから prod/ を構成する app では、展開処理自体がこの `$(shell)` の中で実行されます。  
これら 3 つの入力は `prod/` のソースではないため、署名に含めないと、入力を変えても再帰が省略され、展開とパッチの適用が再実行されません。

そのため、ビルド署名には次も明示的に含めます (対象 app にのみ存在する分だけが加わります)。

- `patches/*.patch`
- `packages/` 配下の配布アーカイブ (`*.zip`, `*.tar.gz`, `*.tgz`, `*.tar.xz`, `*.tar.bz2`, `*.tbz2`)
- `bin_internal/*.py`, `bin_internal/*.sh`

`packages/README.md` や `patches/README.md` のような運用手順の文書は対象に含めません。  
`bin_internal/extract_package.py` と `framework/makefw/bin_internal/apply_patches.py` はいずれも README.md を参照せず、実際の展開・パッチ適用に使うのはファイル名を正規表現やファイル名昇順で選んだアーカイブ本体・パッチ本体だけだからです。  
これらの文書だけを変更しても、サブディレクトリへは進みません。

## .NET のビルド

`.csproj` があるディレクトリの make は、毎回 `dotnet build` を実行します。作り直すかどうかは MSBuild が判断し、変化がなければ DLL を書き換えません。  
`CONFIG` の切り替え、参照する DLL の更新、`.cs` の削除も、次の make で DLL に反映されます。

```text
dotnet build -m:4 -c RelWithDebInfo -o ../../lib
```

変化がない場合も、この 1 行を表示し、1 プロジェクトにつき 2 秒ほどかかります。app 直下の make は、ビルド署名が前回と一致すればプロジェクトのディレクトリへ進まないため、この時間はかかりません。

.NET SDK やパッケージだけを更新した場合は、app 直下の make は変化を検出しません。プロジェクトのディレクトリで make するか、`make clean` を実行してください。

ビルドの警告は、成果物と同じディレクトリの `.warn` ファイルに記録します。MSBuild はコンパイルをしないビルドでは警告を出さないため、コンパイルをせずに成功した場合は、前回の記録を残します。警告を直してビルドすると、記録を削除します。  
`CONFIG` を元に戻し、前回の DLL が `obj/` に残っている場合もコンパイルをしないため、直前の構成の警告の記録が残ります。

## 生成ソースだけを作る (make gen)

`make gen` は、各 app の `prod/` 配下の生成ソースだけを作ります。通常のソースはコンパイルせず、`test/` もビルドしません。  
フル ビルドをせずに Doxygen の入力をそろえる用途で使います。Doxygen の入力には、`gen/` 配下の生成ソースが含まれるためです。

```bash
# ワークスペース直下、app/ 直下、app/<name>/ 直下のいずれでも実行できる
make gen
```

生成ソースの種類ごとの扱いは、次のとおりです。

Table: 生成ソースの種類と make gen での扱い

| 種類 | 例 | `make gen` での扱い |
| --- | --- | --- |
| `makepart.mk` がパース時にスクリプトで生成する | 配布アーカイブの展開、定義ファイルからの生成 | `prod/` 配下の makefile をパースした時点で生成される |
| ツールだけで生成する規則 | flex / bison、Windows の mc.exe | 生成物を作る。コンパイルは行わない |
| app が自前でビルドした生成器で生成する | `GENDIR_EXTRA_C` の規則が `prod/cbin/` の実行体を前提にする | app の宣言に従い、`prod/` を通常どおりビルドする |

生成ソースは、生成物の置き場所 `$(GENDIR)` (`gen/`) に置きます。  
makefw の生成規則 (flex / bison、mc.exe) は、この場所へ出力します。app が独自の規則で生成する場合も、同じ場所へ出力してください。  
`make gen` の対象と Doxygen の入力を、`gen/` ディレクトリで判別するためです。

自前でビルドした生成器が必要な app は、`appdeps.mk` で `APP_GEN_REQUIRES_BUILD := 1` を宣言します ([appdeps.mk](makeparts.md#appdepsmk) を参照)。  
`app/makefile` の `make gen` は、宣言した app と、その `APP_DEPS` の推移的な依存先について、`prod/` を通常どおり make します。生成器と、生成器がリンクするライブラリを用意するためです。  
それ以外の app では、`prod/` に対してゴール `_gen` を実行し、生成だけを行います。  
対象の app は、`bin_internal/resolve_app_deps.sh --gen-build-apps` で確認できます。

`prod/` 配下のゴール名は `gen` ではなく `_gen` です。末端のディレクトリでは、ターゲット名 `gen` が生成物の置き場所 (`$(GENDIR)`) を作る規則と重なるためです。  
`_gen` は中間ディレクトリから下位のディレクトリへ伝わり、`SUBDIRS` の宣言順も維持します。

`make gen` は署名を計算せず、`make_build.stamp` と `make_test.stamp` も更新しません (`test` をビルドしないため)。  
app 直下で `make gen` を直接実行した場合は、依存先の app を make しません。app 直下の `make` が依存先をビルドしないことと同じです。

宣言のない app で、`GENDIR_EXTRA_C` の規則がビルドした実行体を前提にしていると、`make gen` は実行体を作る規則が見つからずエラーで止まります。この場合は、`appdeps.mk` に宣言を追加します。

動作は `python framework/makefw/bin_test/test_gen_goal.py` で局所確認します。

## assured.stamp による保証済み app の扱い

`app/<name>.assured.stamp` は、サブモジュールの app が記録したコミットのままであることを示すスタンプです。  
ルートからのビルド確認にその app を含めたまま、`test/src` のコンパイルとテスト実行、および成功済みビルドの `clean` を省きます。  
同じスタンプを `framework/<name>.assured.stamp` に置くと、サブモジュールのフレームワークのテストも省略できます (後述の [framework の省略](#framework-の省略))。

ファイルはサブモジュールの親ディレクトリ (`app/` または `framework/`) の直下に置きます。サブモジュールのディレクトリの中には置きません。  
名前は `<name>.assured.stamp` です。`app/cplat` なら `app/cplat.assured.stamp`、`framework/testfw` なら `framework/testfw.assured.stamp` です。

中身は、そのサブモジュールのコミット ハッシュ 1 個です。make はこのファイルを作りません。  
次のコマンドで、現在の HEAD を書き込めます。

```bash
git -C app/cplat rev-parse HEAD > app/cplat.assured.stamp
```

フレームワークを利用するプロジェクトでは、上流で検証済みのコミットを書いたスタンプをコミットし、サブモジュールの参照と一緒に管理します。  
CI は clone したスタンプをそのまま使います。CI の中で HEAD を書き込むと、どのコミットでも一致し、保証の意味がなくなります。  
サブモジュールの参照を更新したときは、検証済みであることを確かめてからスタンプも更新します。参照だけを進めると、ハッシュが一致せず、テストを通常どおり実行します。

c-modernization-kit 自身はフレームワークと app を開発する場であり、常にテストを実行するため、`.gitignore` で `*.assured.stamp` を無視しています。  
このワークスペースでは、スタンプは手元での確認を速める目的に限って使います。

省略が有効になるのは、次をすべて満たすときだけです。

- 対象がワークスペースのサブモジュールである
- スタンプのハッシュが、そのサブモジュールの HEAD と一致する
- 作業ツリーに追加、削除、変更がない (未追跡の追加、インデックスへ載せた追加、追跡ファイルの変更と削除を含む。`.gitignore` されたビルド成果物は含めない)

1 つでも欠けるときは省略せず、通常の `make` / `make test` / `make clean` を行います。  
ハッシュ不一致や差分があるだけのときは警告しません。  
対象がサブモジュールではないときにスタンプがあると、警告を出して省略しません。

```text
Warning: app/calc is not a submodule. Ignoring calc.assured.stamp.
```

効果は `app/<name>` 直下の `make` / `make test` / `make clean` に限ります。  
`prod/` や `test/`、`test/src` 配下での直接 make は妨げません。

### test/src の省略

省略が有効なとき、app 直下の `make` と `make test` は製品とモックだけをコンパイルし、`test/src` のコンパイルとテスト実行を行いません。

```text
INFO: Skipping test/src (assured.stamp matches the commit and the tree is clean)
```

`MAKEFW_TEST_FORCE=1` では解除しません。  
app 直下でテストを再開するときは、スタンプを外すか、別のコミットへ進めるか、作業ツリーに差分を作ります。

省略が有効なあいだは、ビルド署名から `test/src` を外します。  
テスト ソースだけの変更は差分になるため省略は解け、署名に `test/src` が戻り、製品とモックの再ビルド判定にも載ります。  
app 直下の `make test` は、省略中は `make_test.stamp` を更新しません。

### 成功時の clean 省略

app 直下の `make clean` を省略するのは、省略が有効であり、かつ直近の app 直下 `make` が正常終了しているときだけです。  
正常終了は `make_build.stamp` があることです。どちらかが欠けると、成果物と `make_build.stamp` を削除します。

```text
INFO: Skipping clean (assured.stamp matches the commit and make succeeded)
```

`make` はサブディレクトリのビルドへ入る前に `make_build.stamp` を削除し、app 直下の `make` が終了コード 0 で終わったあとにだけ書き戻します。  
I/O エラーやコマンド失敗で終了コードが 0 以外になったとき、およびサブディレクトリのビルドが始まったあとにプロセスが止まったときは、スタンプが残らないため `make clean` は実行されます。  
署名の計算中に止まり、サブディレクトリのビルドがまだ始まっていないときは、前回の正常終了で書いた `make_build.stamp` と成果物がそのまま残るため、clean は省略されます。

`make_build.stamp` を残すため、ソースを更新したあとの app 直下 `make` は、署名比較により必要な再ビルドだけを行います。

`make with-cov` は、この省略を使いません。  
`prod/coverity.mk` がある app では、収集の直前に `prod` の成果物と `make_build.stamp` を削除し、`prod` をリンクまで再ビルドします。  
通常の `make clean` は、上の省略条件を維持します。  
手順は [clean の扱い](coverity-with-cov.md#clean-の扱い) を参照してください。

`make clean` が必要な操作 (コンパイラの版番号が同じままの更新など) で app 直下の `clean` が省略されるときは、スタンプを削除してから `make clean` するか、`prod/` や `test/` 直下で `make clean` します。

### framework の省略

`framework/<name>.assured.stamp` の判定は、app と同じ `bin_internal/resolve_app_deps.sh --assured` で行います。  
省略が有効なときの動作は、フレームワークごとに次のとおりです。

- `framework/testfw`: testfw 直下の `make test` は、`libsrc/` のライブラリを通常どおりビルドし、`test/` と `bin_test/` のテストを実行しません。ルートの `make test` もこの経路を通ります。
- すべてのフレームワーク: c-modernization-kit の `make bin-test` は、そのフレームワークの `bin_test/` を実行せず、保証済みとして結果に表示します。

```text
INFO: Skipping test and bin_test (testfw.assured.stamp matches the commit and the tree is clean)
```

app 用ライブラリのビルドは省略しないため、利用者の app は、保証済みのフレームワークのライブラリとリンクしてテストできます。

## Windows のランタイム指定

Windows/MSVC では、`MSVC_CRT` で C ランタイムのリンク方式を指定できます。  
未指定の場合は `shared` です。

```bash
# 動的 CRT: /MD または /MDd
make CONFIG=RelWithDebInfo MSVC_CRT=shared

# 静的 CRT: /MT または /MTd
make CONFIG=RelWithDebInfo MSVC_CRT=static
```

`CONFIG=Debug` では `shared` が `/MDd`、`static` が `/MTd` になります。  
`CONFIG=Release` と `CONFIG=RelWithDebInfo` では `shared` が `/MD`、`static` が `/MT` になります。

ランタイム リンク モデルの詳細は `msvc-runtime-linkage.md` を参照してください。

## 並列ビルド

Windows ビルドには Visual Studio 2022 以降が必要です。  
MSVC のコンパイルでは複数のソース ファイルを `cl.exe` に渡し、`/MP` で並列処理します。  
ヘッダー依存関係は `/sourceDependencies` で取得します。

makefw は Linux と Windows のどちらでも、利用可能な論理 CPU 数を CPU 予算として並列度を算出します。  
Linux では `nproc`、Windows では `NUMBER_OF_PROCESSORS` から CPU 予算を取得し、取得できない場合は 6 を使います。  
`MAKEFW_CPU_BUDGET` に正の整数を指定すると、自動検出した CPU 予算を上書きできます。

CPU 使用量の目安を半分程度へ抑えるため、両 OS とも `ceil(CPU 数 / 2)` をコンパイル予算とします。  
make の並列度と、MSVC の `/MP` や MSBuild の `-m` との積が、コンパイル予算に収まるように配分します。

Linux の make にはコンパイル予算を割り当て、上限を 8 とします。  
Windows の make には `ceil(sqrt(2 * CPU 数))` を割り当て、コンパイル予算と 12 を上限とします。  
MSVC の `/MP` と MSBuild の `-m` には `floor(コンパイル予算 / make の並列度)` を割り当て、1 から 16 の範囲に制限します。  
Windows では make の外側の並列度を増やしつつ、1 つの `cl.exe` が生成する子プロセス数を抑えることで、CPU の利用効率とコンパイル時のスタック・メモリ使用量を調整します。

代表的な論理 CPU 数での自動設定は次のとおりです。

Table: OS および論理 CPU 数別の並列ビルド設定一覧

| OS | CPU 数 | make | GCC | MSVC | MSBuild |
|---|---:|---:|---:|---:|---:|
| Linux | 8 | `-j4` | make の並列度を使用 | - | `-m:1` |
| Linux | 72 | `-j8` | make の並列度を使用 | - | `-m:4` |
| Windows | 8 | `-j4` | - | `/MP1` | `-m:1` |
| Windows | 72 | `-j12` | - | `/MP3` | `-m:3` |

引数なし、`default`、`build`、`clean`、`rebuild`、`test` では自動設定を使用します。  
`make test` は内部で 2 フェーズに分かれます。Phase 1 (ビルド フェーズ、ターゲット `_test_build`) はテスト バイナリのコンパイルとリンクのみを自動設定の並列度で実行し、Phase 2 (実行フェーズ、ターゲット `_test_run`) はテストの実行順を維持するため `-j1` で実行します。  
これにより、出力順序を保ったまま、支配的なコンパイルとリンクを並列化します。  
2 フェーズのエントリは `makemain.mk` の `test:` に一元化しており、「任意のディレクトリ単位 (`app/{name}` 単位、その test 配下のサブディレクトリ単位) の `make test` でもビルド並列・実行直列が成立すること」を制約とします。`test:` ターゲットを追加・変更するときはこの制約を維持してください。

C/C++ のディレクトリでは、`build` が、計算した並列度の `-j` を付けて、同じディレクトリの make を起動し直します。  
サブディレクトリのないディレクトリでも、`make` だけで、サブディレクトリのあるディレクトリと同じ計算の並列度になります。

Table: サブディレクトリのないディレクトリでの `build` の動作

| make の始め方 | 動作 |
|---|---|
| `make` だけ、または `make JOBS=4` | 並列度を決め、`-j` を付けて起動し直す |
| `make -j2` | 起動し直さず、指定のとおりに進む |
| 並列度を持つ親の make (`app` やルートの make など) からの呼び出し | 起動し直さず、親の make の並列度の中で進む |
| `make clean build` のように 2 つ以上のターゲットを指定した make | 起動し直さず、並列度 1 で進む |

- `_build_main` などの個別のターゲットを指定した make も、起動し直さずに、並列度 1 で進みます。並列度の指定がない場合、Windows の `/MP` は `ceil(CPU 数 / 2)` を 1 から 16 の範囲に制限した値です。
- サブディレクトリのないディレクトリで、GNU Make 4.4 以降の `make -j<N>` を直接実行した場合は、`/MP` も `N` になり、積をコンパイル予算に収めません。収める場合は `make JOBS=<N>` を使います。
- `framework/testfw/libsrc` は、ソースの少ないディレクトリを先に同時に進め、それぞれの中は、ソース (MSVC ではソースの組) を 1 つずつ進めます。それがすべて成功した後に、ソースの多いディレクトリ (`mock_libc`) を進め、中のソース (MSVC ではソースの組) を同時に進めます。どちらの段階でも、同時に動くコンパイラの数は、make の並列度と `/MP` の積を超えません。ソースの多いディレクトリを加えるときは、`framework/testfw/libsrc/makefile` の `LARGE_SUBDIRS` に名前を加えます。

コマンド ラインで指定した値は自動算出より優先されます。

```bash
# make の並列度を指定する
make JOBS=4

# make と MSVC の並列度を個別に指定する
make JOBS=4 MAKEFW_CL_MP_JOBS=8

# CPU 予算を指定する
make MAKEFW_CPU_BUDGET=12

# make と MSBuild の並列度を個別に指定する
make JOBS=4 MAKEFW_MSBUILD_JOBS=3

# GNU Make の -j も利用できる
make -j4
```

GNU Make の `-j` をジョブ数なしで指定した場合、make の並列度に上限がないため、MSVC と MSBuild の並列度は 1 とします。  
`MAKEFW_CL_MP_JOBS` または `MAKEFW_MSBUILD_JOBS` を明示した場合は、その値を優先します。

app 直下の makefile (`app/makefile`) は、既定の設定においてコンパイルの予算 `B` (`ceil(CPU 数 / 2)`、`MAKEFW_CPU_BUDGET` 指定時はその値) を同時実行中の全 app で共有します。  
保証の単位は同時に動く make のジョブ (コンパイル、リンク、アーカイブ) の数であり、MSVC は make のジョブ数と `/MP` の積、MSBuild は make のジョブ数と `-m` の積です。  
GNU make のジョブ サーバーは MSVC の `/MP` と MSBuild の `-m` を枠に数えられず Windows で上限を保証できないため、runner (`bin_internal/run_ordered_subdir_target.sh`) が app の起動時に予算を割り振り、環境変数 `MAKEFW_APP_COMPILE_BUDGET` と予算のファイルで各 app の make へ渡します。  
see: [GNU make Manual: Job Slots](https://www.gnu.org/software/make/manual/html_node/Job-Slots.html)

`MAKEFW_APP_BUILD_JOBS` (`test` と `quicktest` は `MAKEFW_APP_TEST_JOBS`、未指定時は make の並列度の既定値) は、同時にビルドする app の数の上限です。  
`MAKEFW_APP_BUILD_JOBS` が `B` を超えていても、1 つの app へ渡す予算は最小 1 のため、同時に動く app の数は `B` までになります。

runner は使われていない予算 `budget_free` を `B` で初期化し、app の起動のたびに次を計算して各 app の予算を決めます。  
app の予算は、その app が成功、失敗、または中断で終了した時点で `budget_free` へ戻します。  
起動を待つ app がなくなった後は、後述の「空いた予算を走っている app へ渡す」のとおり、走っている app の予算を増やします。予算を減らすことはありません。

1. 状態が pending で依存先がすべて完了した「起動できる app」の数 `ready` を数えます (依存の失敗で blocked になった app は含めません)。
2. 空きの並列度 `slots_left = jobs - running` を求めます。
3. `budget_free >= 1` かつ `slots_left >= 1` かつ `ready >= 1` の間、宣言順に `startable = min(ready, slots_left, budget_free)` として `share = ceil(budget_free / startable)` (`(budget_free + startable - 1) / startable`) を渡し、`budget_free -= share`、`running += 1`、`ready -= 1`、`slots_left -= 1` とします。

端数は先に起動する app へ 1 ずつ多く配分し、単独で動く app は `budget_free` のすべてを使えます。  
渡された予算 `b` を受け取った各 app の make は、それをコンパイルの予算として並列度 (Linux は `min(b, 8)`、Windows は `min(ceil(sqrt(2 * CPU 数)), 12, b)`、`/MP` と MSBuild `-m` は `floor(b / 並列度)` を 1 から 16 に制限) を解決します。

Table: コンパイルの予算 B と起動できる app の数に対する渡す予算の例

| B | jobs | 起動できる app の数 | 渡す予算 |
|---|---:|---:|---|
| 4 | 4 | 1 (`cplat` の前の単独の区間) | 4 |
| 4 | 4 | 3 | 2、1、1 |
| 4 | 4 | 5 | 1、1、1、1 (5 つ目は予算が戻るまで待つ) |
| 7 | 3 | 3 | 3、2、2 |
| 2 | 4 | 4 | 1、1 (残りの 2 つは待つ) |

この予算の割り振りは、`-j`、`--jobs`、ジョブ サーバー、`JOBS`、`JOBS_EFFECTIVE`、`MAKEFW_CL_MP_JOBS`、`MAKEFW_MSBUILD_JOBS` のいずれも利用者が指定していない既定の設定に限ります。  
いずれかを指定した場合は割り振りを行わず、指定をそのまま使った従来の動作になります。  
`MAKEFW_CPU_BUDGET` と `MAKEFW_APP_BUILD_JOBS` (`MAKEFW_APP_TEST_JOBS`) は割り振りの入力であるため、指定しても割り振りの対象です。  
また、テスト バイナリの実行は共有スロット (`MAKEFW_TEST_RUN_JOBS`、`MAKEFW_TEST_SLOT_DIR`) で全体上限を守るためコンパイルの予算に数えず、`framework` 段階および `gen`、`clean`、`doxy` では割り振りを行いません。

```bash
# 同時にビルドする app の上限を 1 にし、各 app は予算の全量を使う
make MAKEFW_APP_BUILD_JOBS=1
```

### 空いた予算を走っている app へ渡す

起動時の割り振りだけでは、最後に長い app が小さい予算のまま単独で走り、ほかの app が返した予算が使われない区間が残ります。  
そのため runner は、起動を待つ app がなくなった後に、空いた予算を走っている app へ渡します。  
対象は、予算を割り振るすべてのターゲット (`default`、`test`、`quicktest`、`with-cov`) です。

#### 予算のファイル

- runner は、app を起動するときに app ごとの予算のファイルを作り、その場所を環境変数 `MAKEFW_APP_COMPILE_BUDGET_FILE` で app の make へ渡します。ファイルの最初の行は、起動時の予算です。
- ファイルは、app の出力を書くファイルと同じ runner の一時ディレクトリ (`${TMPDIR:-/tmp}/makefw-test-run.XXXXXX/`) に置き、runner の終了時に一時ディレクトリごと削除します。
- 予算を変えるときは、runner がファイルの末尾に新しい予算の値を 1 行追記します。1 行をまとめて組み立て、1 回の書き込みで追記します。置き換え (`mv`) はしないため、Windows で読んでいる側との共有違反が起きません。
- 1 つのファイルに書き込むのは、その app を起動した runner だけです。複数の runner や app が同じファイルに書き込むことはありません。
- 読む側は、改行で終わる行のうち、形式が正しい (先頭が 0 でない数字だけの) 最後の行の値を使います。改行で終わらない最後の行は書き込みの途中とみなして読み飛ばします。正しい行がない場合とファイルがない場合は、`MAKEFW_APP_COMPILE_BUDGET` の値を使います。

#### 予算を増やす条件と渡し先

- 起動を待つ app (依存の完了を待つものを含む) が 1 つもなくなった後だけ、空いた予算 `budget_free` を走っている app に渡します。以後に起動する app がないため、予算を取り戻す処理は持ちません。
- 空いた予算は、走っている app に均等に分け、端数は先に起動した app に 1 ずつ多く渡します。
- app ごとの上限に達した app には渡さず、残りをほかの app に回します。上限は、それ以上予算を増やしてもコンパイルの並列度が上がらない値で、Linux は make の並列度の上限の 8、Windows は make の並列度の上限 `min(ceil(sqrt(2 * CPU 数)), 12)` と `/MP` の上限 16 の積です。`_parallel.mk` が求め、`--app-compile-budget-cap` で runner へ渡します。
- 走っている app がすべて上限に達している場合、残りの予算は使われずに残ります。
- 予算を増やしたときは、runner が次の行を出します。

```text
INFO: grow app/porter compile_budget=1->4
```

渡した予算の合計は、これまでと同じく `B` を超えません。

Table: 空いた予算を渡す例

| 走っている app の予算 (起動した順) | 空いた予算 | 上限 | 渡した後の予算 |
|---|---:|---:|---|
| 2 | 2 | 8 | 4 |
| 2、2、2 | 2 | 8 | 3、3、2 |
| 4、3 | 3 | 5 | 5、5 (4 に 2、3 に 1 を分け、上限を超える 1 を 3 の側へ回す) |

#### 予算を読み直す位置

- ジョブ サーバーを持たず、並列度を決める make (サブディレクトリへ進む make と、`build` で起動し直す make) が、共通の処理 (`makefiles/_parallel.mk`) で、そのつど予算のファイルを読み直します。読み直しは組み込みの `read` で行い、プロセスを起動しません。
- 読み直した make は、上位の make から引き継いだ `-j1`、`JOBS_EFFECTIVE`、`MAKEFW_CL_MP_JOBS`、`MAKEFW_MSBUILD_JOBS` を使わず、読み直した予算から並列度を解決し直して、子の make へ渡します。割り振りの下では、これらは利用者の指定ではなく、上位の make が起動時の予算から解決した値だからです。
- ジョブ サーバーを持つ make は、上位の make の並列度の中で動くため読み直しません。予算 2 以上で起動した app では、prod と test の直下の make が読み直し、予算 1 で起動した app では、`-j1` が連鎖するため、サブディレクトリを持つすべてのディレクトリで読み直します。サブディレクトリのないディレクトリの make は、親の make から受け取った並列度で進みます。
- Windows の `/MP` と MSBuild の `-m` は make の起動ごとに決まるため、増えた予算は、次に起動するディレクトリの make から効きます。動いている make の並列度は変わりません。
- PCH を新しく作るかどうかのしきい値 (`/MP` の並列数の 2 倍) が、予算の変化で app の途中から変わることがあります。生成物の内容は変わらないため、特別な処理は加えません。

### MSVC はディレクトリのソースを組に分けて同時にコンパイルする

Windows では、1 つのディレクトリのソースを既定で 32 本ずつの組に分け、make が組ごとに `cl.exe` を起動します。  
make の空いた枠で、複数の組を同時に進めます。  
同時に動くコンパイラの数は、make の並列度と `/MP` の積を超えません。組も make のジョブとして数えるためです。

組の数は、makefile を読むときに、ディレクトリのすべてのソースの数から決めます。  
コンパイルが必要なソースは、最初に動く処理が C と C++ のそれぞれで 1 回だけ調べ、各組が先頭から順に受け持ちます。必要なソースが少なければ、余った組は何も起動しません。  
通常のソース、テスト対象のソース、flex と bison の出力、`GENDIR_EXTRA_C` のソースは、コンパイルの指定が違うため、別々に組に分けます。

コンパイルするソースが 1 組に収まらないときは、組の前に、必要なプリコンパイル済みヘッダー (PCH) をまとめて作ります。  
詳細は [MSVC は共通の include 接頭辞を PCH として再利用する](#msvc-は共通の-include-接頭辞を-pch-として再利用する) を参照してください。

1 つの組が失敗すると、make は新しい組を始めず、動いている組の終わりを待って失敗します。  
コンパイルに成功したソースは、次の `make` でコンパイルし直しません。

`MAKEFW_MSVC_SOURCES_PER_BATCH` で 1 組の本数を変更できます。正の整数でない値はエラーにします。  
`MAKEFW_MSVC_BATCH_MAX_CHARS` では、1 回の `cl.exe` に渡すソースの文字数の上限 (既定 8000) を変更できます。上限を超える組は、その組の中で分けて順にコンパイルします。  
ソースを組に分けても各ソースの `.obj` は同じ場所へ生成されるため、リンク入力と依存関係の扱いは変わりません。

## MSVC のヒープ不足時の再試行

Windows の `cl.exe` が `fatal error C1060:` (ヒープの領域を使い果たしました) を出力して失敗した場合、`msvc_compile.ps1` は make を直ちに失敗させず、内部で再試行します。  
並列 make で複数の `cl.exe` が同時にメモリを使うと、一時的にヒープ不足になることがあります。  
同じ待ち時間で一斉に再開すると再び同時に失敗しやすいため、待ち時間は回数とともに延ばし、その範囲内の乱数にします。

再試行するのは、終了コードが 0 以外で、かつ出力に `fatal error C1060:` がある場合だけです。  
通常のコンパイル エラーは 1 回で終了します。

既定では失敗後に最大 3 回再試行します (初回を含めて最大 4 回)。  
待ち時間の基準は 2000[ms]、上限は 16000[ms]、下限は 500[ms] です。  
n 回目の再試行の上限は `min(16000, 2000 * 2^(n-1))` [ms] で、実際の待ちはその下限から上限までの乱数です。

再試行中は元の `fatal error C1060` 行を赤字で出力しません。  
待機直前に情報ログを 1 行だけ出力します。  
本文に `error` や `fatal error` を含めないため、再試行で成功した場合はコンパイラ失敗として誤検出されません。

```text
foo.cc: MSVC C1060 compiler heap exhausted; waiting 3.4s then retrying (2/4)
```

再試行上限に達した場合に限り、最後の試行の診断と `Compilation failed with exit code ...` を従来どおり赤字で出力します。

次の環境変数で上書きできます。

- `MAKEFW_MSVC_HEAP_RETRY_MAX`: 失敗後の再試行回数。既定 3。`0` で無効
- `MAKEFW_MSVC_HEAP_RETRY_BASE_MS`: 基準待ち時間 [ms]。既定 2000
- `MAKEFW_MSVC_HEAP_RETRY_CAP_MS`: 待ち時間の上限 [ms]。既定 16000

C1076 や C3859、リンカーのメモリ不足は再試行しません。

## MSVC は共通の include 接頭辞を PCH として再利用する

MSVC の一括コンパイルでは、ソース先頭の共通する `#include` を自動で検出します。  
app の設定追加は不要で、framework の `libsrc`、app の `prod/libsrc` とテストにも同じ処理を適用します。  
Linux の GCC でも、次の節の手順で `.gch` を自動で作ります。

同じディレクトリ、言語、コンパイル設定のソースをまとめます。  
先頭のコメントと空行は読み飛ばしますが、マクロ定義や条件分岐を越えてヘッダーを共有しません。  
指定した境界が先行ヘッダー経由で読み込み済みの場合は、手前の直接 include を境界に選び直します。  
使用できる境界がない場合は、通常のコンパイルへ戻します。  
PCH の作成コストを抑えるため、新規作成は共通ヘッダーを使うソースが `/MP` の並列数の 2 倍以上ある場合に限ります。  
同じ構成の PCH が存在する場合は、少数のソースにも再利用します。  
対象外のソースは従来どおり一括コンパイルします。

PCH と再生成用の依存規則は、ライブラリ ルートの構成別 `obj` 配下に生成します。  
相対パスを正規化し、ヘッダーの探索先とコンパイル設定が一致する場合は、ディレクトリやバッチをまたいで PCH を共有します。  
引用符形式の include がある場合は、ソース ディレクトリも区別します。  
同じ PCH の生成は排他制御し、生成後のコンパイルは並列に実行します。排他の範囲は、PCH の作成と、作成元のソースのコンパイルです。  
コンパイル オプション、通常ソースと `_IN_TEST_SRC` 用の違い、include 接頭辞を識別子に含めます。  
make が直接・間接ヘッダーの日時を比較し、必要な場合だけ PCH を再生成します。  
PCH、依存情報、作成元オブジェクト、共有 PDB が失われた場合も再生成します。  
ソース本体だけの変更では、PCH を作り直さずに利用します。  
各オブジェクトの `.d` には PCH 内のヘッダーと PCH 自体への依存を残します。  
作成元のソースをコンパイルし直すときは、PCH が最新の場合も、同じ排他の中でオブジェクトを削除して作ります。同じ PCH を使う別のディレクトリの処理が、作成元オブジェクトが失われたと判断して、使用中の PCH を作り直すことを防ぐためです。  
作成元のソースが別のディレクトリにある場合、PCH を作り直しても、作成元オブジェクトの条件の記録は前回のまま残します。  
更新時刻は [オブジェクトの更新時刻](#オブジェクトの更新時刻) を参照してください。

コンパイルするソースが 1 組 (`MAKEFW_MSVC_SOURCES_PER_BATCH`、既定 32 本) に収まらないときは、組に分ける前の処理 (`_msvc_compile_cpp_normal_pch` など) が、すべてのソースから共通の `#include` を調べ、必要な PCH をすべて作ります。  
どのソースがどの PCH を使うかと、PCH の作成と同時にコンパイルを終えたソースは、`obj` の下の `<ターゲット名>.plan` に書きます。  
各組はこのファイルのとおりにコンパイルし、PCH の作成も、作り直しの判断もしません。ファイルがない場合と、ファイルにないソースがある場合は失敗します。  
1 組に収まるときは、1 つの組が PCH の作成とコンパイルの両方を行います。

比較計測や問題の切り分けで無効化する場合は、環境変数 `MAKEFW_MSVC_PCH=0` を指定します。  
`make with-cov` では、収集ラッパーがこの変数へ `0` を渡すため、収集中は PCH を使いません。  
生成物は `make clean` で構成別の `obj` とともに削除されます。

## GCC は共通の include 接頭辞を .gch として再利用する

Linux では、ソース先頭の無条件な `#include` が一致する翻訳単位に、GCC の `.gch` を自動で付けます。  
app の設定追加は不要です。  
framework の `libsrc`、app の `prod/libsrc`、テストのファイルごとのコンパイルが対象です。

同じディレクトリ、言語、コンパイル設定のソースをまとめます。  
先頭のコメントと空行は読み飛ばします。  
マクロ定義、条件分岐、行継続が現れた位置で接頭辞を止めます。  
インクルード ガードまたは `#pragma once` が無いヘッダーは境界から外し、それ以降も共有しません。  
引用符形式の include は、ソース ディレクトリで解決した絶対パスに直して `.gch` へ入れます。  
解決できないソースは、通常のコンパイルへ戻します。  
`-include` または `-imacros` がすでにあるコンパイルでは、自動の `.gch` を使いません。

新規の `.gch` は、そのグループのソース数が並列数の 2 倍以上のときだけ作ります。  
並列数は `MAKEFW_CL_MP_JOBS` です。  
下限は `MAKEFW_GCC_PCH_MIN_SOURCES` で置き換えられます。  
同じ構成の `.gch` がすでにある場合は、ソース数が下限未満でも再利用します。

生成物はライブラリ ルートの `obj` に置きます。  
名前は `auto_<識別子>.h` と、その `.h.gch` です。  
識別子には、コンパイラの実体パスと更新時刻、言語、正規化したオプション、接頭辞を含めます。  
引用符形式の include があるときは、ソース ディレクトリと include 用の環境変数も識別子に含めます。  
同じ `.gch` の作成は `flock` で直列化し、待ち時間の上限は 600 秒です。  
GCC はヘッダーを更新しても既存の `.gch` を無効にしないため、依存ヘッダーが新しいときは利用前に作り直します。  
ソース本体だけの変更では、作り直さずに利用します。  
コンパイルの後、各オブジェクトの `.d` を書き直します。  
GCC が出力したヘッダーの一覧に、`.gch` とそこに含まれるヘッダーを加え、ワークスペースの中のものだけを残します。  
`.gch` 自体を作り直すかどうかの判定では、ワークスペースの外のヘッダーも調べます。  
`.d` とオブジェクトの更新日時は、同じ時刻にそろえます。  
コンパイルの規則は `.d` をオブジェクトの前提にしているため、`.d` がオブジェクトより新しくなると、`make` のたびにオブジェクトが再コンパイルされるからです。  
時刻の決め方は [オブジェクトの更新時刻](#オブジェクトの更新時刻) を参照してください。  
作成時の警告は、同じ `obj` の `auto_<識別子>.warn` に残します。  
`make clean` は `obj` ごと削除します。

比較や切り分けで止めるときは、環境変数 `MAKEFW_GCC_PCH=0` を指定します。  
`make with-cov` は収集ラッパーが `MAKEFW_MSVC_PCH=0` と `MAKEFW_GCC_PCH=0` を渡します。  
Coverity の収集では、Windows と Linux のどちらも自動 PCH を使いません。

flex と bison が `gen/` に出したソースは、Linux では別の規則でコンパイルし、この自動 `.gch` には入りません。  
Windows では、MSVC の一括コンパイルに含まれます。  
どちらの OS でも `.d` を出力し、変化のあったソースだけをコンパイルし直します。

対応コンパイラの下限は、これまでどおり GCC 8 です。

## テスト実行の並列数は階層全体で共有する

`_test_run` では、独立した下位グループも並列に実行します。  
グループ自体は実行スロットを取得せず、末端のテストだけが共通スロットを取得します。  
このため、ディレクトリの階層が増えても同時実行する末端テスト数の上限を維持します。

グループの出力順と失敗の伝播には、既存のスケジューラーを使用します。  
app 間の依存管理と、ビルドや clean のグループ実行方式は変更しません。

## 経過時間の表示

ビルドとテストのどこに時間がかかっているかをログから読み取れるように、2 種類の経過時間を表示します。

app やディレクトリを依存の順に実行するスクリプト (`bin_internal/run_ordered_subdir_target.sh`) は、進捗の表示 (`--progress`) が有効な場合に、終了の行へ開始からの経過時間を付けます。

```text
INFO: done [3/17] app/cplat rc=0 elapsed=49:12
```

Linux では、app の make が終わった後に子プロセスが残っているかを確かめ、残っている場合だけ終了の行に付けます。  
runner は各 app を `setsid` で新しいセッションとして起動するため、make を回収した後もそのセッションに残るプロセスを、残った子プロセスとします。  
確認は組み込みの `kill -0` で行い、残っている場合だけ `ps` を起動します。  
残っていない場合は、終了の行に何も付けません。  
Windows では確かめません。

```text
INFO: done [5/17] app/cjson rc=0 elapsed=12:30 children=remaining[12345:sleep]
```

runner は、app の開始か終了から約 2 秒の間は 0.05 秒間隔で、それより後は 1 秒間隔で、app が終わったかを確かめます。  
短く終わる app が続くときの待ち時間を減らし、長く動く app を待つ間の負荷を抑えるためです。

runner が app ごとに起動した担当の処理が、終了コードを残さずに消えた場合は、約 1 秒以内にその app を失敗にします。  
メモリの不足で OS が処理を強制終了した場合や、処理の起動に失敗した場合に起こります。  
終了の行の `rc` には OS から受け取った終了の状態を表示し、app の出力の最後に理由を加えます。

```text
INFO: done [6/17] app/porter rc=137 elapsed=12:30
ERROR: app/porter ended without reporting its exit code (process status 137).
```

- `process status` の 137 は、強制終了 (`SIGKILL`) を表します。状態が 0 だった場合は、1 として扱います。
- 依存する app は、依存先の失敗として起動しません。依存しない app は最後まで進み、`make` は 0 以外で終わります。
- Linux では、消えた処理が起動した make やコンパイラが残っていれば、終了を求め (`TERM`)、5 秒を過ぎても残っていれば強制終了します。ほかの app がすべて終わっていても、残った処理が終わるまで待ちます。
- Windows では、残った処理を止めません。残った処理は、自分の仕事を終えると消えます。
- 消えた処理が使っていたテストの実行枠は、runner が返します。Linux では、残った処理が終わった後に返します。

app の終了などの変化がないまま 60 秒が過ぎるたびに、runner は待ちの行 (`INFO: waiting`) を出し、続けて走っている app ごとに 1 行を出します。

```text
INFO: waiting elapsed=02:15:00 running=1[app/cjson] pending=12[...] completed=8/21[...] budget_free=3
INFO: running app/cjson elapsed=02:13:05 compile_budget=1 last=make -C test _test_run
```

- `elapsed` は、その app を起動してからの経過時間です。
- `compile_budget` は、その時点の app の予算です。予算を割り振らない場合は付けません。
- `last` は、app の make の出力を書いているファイル (runner の一時ディレクトリの `node-<番号>.out`。標準出力と標準エラーをまとめたもの) の、空白だけの行を除いた最後の行です。出力がない場合は `(no output)` です。制御文字は空白に置き換え、300 文字を超える部分は切り詰めます。
- app の中で別の runner (`_test_run` など) が動いている場合、その runner は下位の出力を自分の一時ディレクトリに集め、完了した順に出力します。そのため `last` は、その runner が最後に出した行であり、実行中の下位のディレクトリの出力とは限りません。
- 末尾の行は `tail` で読みます。待ちの行を出すときだけ、走っている app ごとに 1 回起動します。

app 直下の `makefile` (`makefiles/__each_app_template.mk`) は、子の `make` を実行するたびに、その段階の経過時間を 1 行表示します。

```text
INFO: cplat prod elapsed=00:18
INFO: cplat test elapsed=48:40
INFO: cplat test _test_run elapsed=31:05
```

- `prod` と `test` は、既定のゴールでのビルドです。`test _test_run` は、`make test` でのテストの実行です。
- 子の `make` が失敗した場合も、その段階の時間を表示します。
- 署名の一致でビルドやテストを省いた場合と、`gen`、`clean`、`doxy`、`with-cov` のゴールでは表示しません。
- 書式は、1 時間未満が `MM:SS`、1 時間以上が `HH:MM:SS` です。

Windows では、プロセスを 1 つ起動するたびに時間がかかります。  
このため、経過時間は `date` などの外部コマンドやコマンド置換を使わずに求めます。  
テンプレートはシェルの変数 `SECONDS` と組み込みの `printf` を使い、スクリプトは実行の管理のためにすでに取得している時刻を使います。  
`SECONDS` を持たないシェルや、時刻を取得できなかった場合は、表示を省きます。ビルドの結果には影響しません。

## 運用上の注意

- 全体 `make clean` は高コストなため、通常は変更対象の app や prod/test 直下に限定します。
- 既定構成を一時的に変えたい場合は、コマンド ラインで `CONFIG=...` を指定します。恒久的な変更が必要な場合のみ、上位の `makepart.mk` などで定義します。
