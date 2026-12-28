# makepart.mk / makechild.mk / makelocal.mk について

## 概要

makefw フレームワークでは、ビルド設定のカスタマイズに 3 種類の設定ファイルを提供しています。  
これらのファイルにより、最終階層の makefile を一切編集することなく、プロジェクト固有の設定を柔軟に管理できます。

Table: makefw 設定ファイルの種類とスコープ

| ファイル | スコープ | 適用対象 |
|---------|---------|---------|
| `makepart.mk` | 階層継承 (親→子に伝播) | 自ディレクトリ + 子階層すべて |
| `makechild.mk` | 子階層限定 (自身は除く) | 子階層以降のみ (自ディレクトリは除く) |
| `makelocal.mk` | 自ディレクトリ限定 | 自ディレクトリのみ |
| `appdeps.mk` | app 直下の省略可能な依存・公開ヘッダー分類 | 自 app と依存 app の `prod/include` / `prod/lib` / `test/include` / `test/include_override` / `test/lib` 自動解決 |

これらのファイルは、記述する内容がある場合にだけ作成すれば十分です。  
設定が不要なときは、空のファイルを作成する必要はありません。

## makepart.mk

### 役割

`makepart.mk` は、makefw フレームワークにおける主要なカスタマイズ手段です。  
最終階層の makefile はすべて統一テンプレート (`__template.mk`) で統一されており、プロジェクト固有の設定はすべて `makepart.mk` に記述します。

```makefile
# app 配下 makefile テンプレート (__template.mk)
# すべての app/<app_name>/.../makefile で使用する標準テンプレート
# 本ファイルの直接編集は禁止する。
```

### 階層継承の仕組み

`makepart.mk` は `prepare.mk` により、ワークスペース ルートからカレント ディレクトリまでの各階層のものが順次インクルードされます。  
親階層で定義した設定が子階層に継承されるため、共通設定を上位に、固有設定を下位に配置できます。

```
prod/
+-- makepart.mk          # LIBS += baselib (子階層すべてに継承)
+-- myapp/
    +-- makepart.mk      # OUTPUT_DIR = ... (子階層すべてに継承)
    +-- libsrc/
        +-- mylib/
            +-- makefile # 上記すべての設定が有効
```

上記の例で `prod/myapp/libsrc/mylib/` でビルドを実行すると、インクルード順は次のようになります。

1. `prod/makepart.mk`
2. `prod/myapp/makepart.mk`

いずれの設定もカレント ディレクトリのビルドに適用されます。

### 検索と読み込みの仕組み

`prepare.mk` は、カレント ディレクトリからワークスペース ルート (`.workspaceRoot` ファイルが存在するディレクトリ) まで遡って `makepart.mk` / `makechild.mk` を検索し、親階層から順にインクルードします。

再帰 make では、親 make が検索結果を環境変数として子 make へ渡します。  
子 make は、親の検索結果に親の `makechild.mk` と自身の `makepart.mk` を追加するため、階層全体を検索し直しません。  
末端ディレクトリで make を直接実行した場合や、継承した情報とカレント ディレクトリが一致しない場合は、従来どおりワークスペース ルートまで検索します。

```makefile
# 子 make での処理 (概要)
MAKE_INCLUDE_MK := $(MAKEFW_CONFIG_CACHE_FILES)
MAKE_INCLUDE_MK += $(wildcard $(親ディレクトリ)/makechild.mk)
MAKE_INCLUDE_MK += $(wildcard $(CURDIR)/makepart.mk)
```

### 主な設定項目

Table: makepart.mk の主な設定項目と記述例

| 変数 | 説明 | 例 |
|------|------|-----|
| `LIBS` | リンクするライブラリ | `LIBS += calcbase` |
| `LIBSDIR` | ライブラリ検索パス | `LIBSDIR += path/to/prebuilt/lib` |
| `INCDIR` | インクルード検索パス | `INCDIR += $(MYAPP_DIR)/prod/include` |
| `SYSTEM_INCDIR` | 警告を分離する外来ヘッダーの検索パス | `SYSTEM_INCDIR += path/to/oss/include` |
| `DEFINES` | `-D` に変換される define 群 | `DEFINES += FEATURE_X` |
| `CFLAGS` | C コンパイラ フラグ | `CFLAGS += -DMYAPP_VERSION=\"1.0.0\"` |
| `CXXFLAGS` | C++ コンパイラ フラグ | `CXXFLAGS += -std=c++17` |
| `OUTPUT_DIR` | 出力先ディレクトリ | `OUTPUT_DIR := $(MYAPP_DIR)/prod/cbin` |
| `LIB_TYPE` | ライブラリ種別 | `LIB_TYPE = shared` (既定値は static、`both` で両方生成) |
| `LDFLAGS += /NOENTRY` | Windows のリソース専用 DLL | `.mc` / `.rc` のリソースだけを含む DLL を生成します。`LIB_TYPE = shared` と併用します。 |
| `LINK_INPUTS` | リンカーへ直接渡す追加入力 (EXE / DLL) | `LINK_INPUTS += path/to/prebuilt.res` |
| `LINK_VERSION_SCRIPT` | Linux の共有ライブラリで公開するシンボルを決めるバージョン スクリプト | `LINK_VERSION_SCRIPT = exports.map` |
| `LINK_DEF_FILE` | Windows の DLL で公開するシンボルを決めるモジュール定義ファイル (`.def`) | `LINK_DEF_FILE = exports.def` |
| `LINK_TEST` | テスト フレームワーク リンク | `LINK_TEST = 1` |
| `TEST_SRCS` | テスト対象ソース ファイル | `TEST_SRCS := $(MYAPP_DIR)/prod/.../add.c` |
| `ADD_SRCS` | テスト対象の依存実装など、カバレッジ対象外の追加ソース ファイル | `ADD_SRCS := $(MYAPP_DIR)/prod/.../result.c` |

`appdeps.mk` により、自 app と依存 app の `prod/lib` は `LIBSDIR` へ自動的に追加されます。  
`LIBSDIR` を明示するのは、依存関係の解決対象に含まれない外部ライブラリの検索パスだけです。

### 実効リンク構成の変更を増分ビルドへ反映します

`LIBS`、`LIBSDIR`、`LDFLAGS`、使用ツールなどの実効リンク構成に変化があれば、実行体・共有ライブラリ・静的ライブラリを対象ごとに再生成します。  
構成と入力が変わらなければ、不要な再リンクを行いません。  
構成の状態は生成成功時だけ保存し、旧形式の状態は一度再生成して移行します。

#### リンカーが読むファイル

次の変数に書いたファイルは、中身の変化でもリンクし直します。リンカーへの指定は makefw が作ります。

Table: リンカーが読むファイルの変数

| 変数 | 対象 | リンカーへの指定 |
| --- | --- | --- |
| `LINK_VERSION_SCRIPT` | Linux の共有ライブラリ | `-Wl,--version-script=<パス>` |
| `LINK_DEF_FILE` | Windows の DLL | `/DEF:<パス>` |
| `WIN32_MANIFEST` | Windows の EXE | `/MANIFEST:EMBED /MANIFESTINPUT:"<パス>"` |

- 対象ではない OS と成果物では、指定を無視します。`ifdef PLATFORM_LINUX` などで囲む必要はありません。`LIB_TYPE = both` では、共有ライブラリだけに使います。
- 値は 1 つのファイルです。make を実行するディレクトリからの相対パスか、絶対パスで書きます。半角空白を含むパスは書けません。
- ファイルがない場合は、make が `No rule to make target` のエラーで止まります。ファイルを生成する規則を `makepart.mk` に書くと、リンクの前に生成します。
- 中身の変化は、ファイルの更新時刻で判断します。成果物より古い時刻のファイルに置き換えた場合は、リンクし直しません。

`LDFLAGS` に `-Wl,--version-script=` や `/DEF:` を直接書いた場合は、ファイルの中身を変えてもリンクし直しません。専用の変数と両方に書かないでください。  
`WIN32_MANIFEST` の値は、[マニフェストの指定](windows-utf8-console.md#マニフェストの指定) を参照してください。

### 外部ソースは配置後も元ソースの更新を追跡します

`ADD_SRCS` と `TEST_SRCS` の外部ソースは、Windows ではコピー後も元ソースの更新を追跡します。  
外部ソースと同名のローカル実体は、以前の引き込みが残したものとして扱います。Linux では、次のビルドでシンボリック リンクへ置き換えます。Windows では、配置の記録と一致しない実体を、次のビルドでコピーへ置き換えます。  
inject やフィルターがある場合は、Linux でもコピーで引き込みます。  
指定を同じ名前の別のファイルに変えた場合 (`a/other.c` から `b/other.c` など) も追跡します。Linux ではシンボリック リンクを張り直し、Windows ではコピーを作り直します。変更後のファイルの更新日時が古い場合も、コンパイルし直します。  
`clean` は、引き込んだファイルを削除します。参照先のディレクトリに到達できない指定は、削除の対象から除きます。

### 記述例

**例 1: 動的ライブラリの指定**

```makefile
# app/example/prod/libsrc/example/makepart.mk
LIBS += calcbase

ifeq ($(OS),Windows_NT)
    # Windows: DLL エクスポート定義
    CFLAGS   += /DCALC_EXPORTS
    CXXFLAGS += /DCALC_EXPORTS
endif

# 生成されるライブラリを動的ライブラリ (shared) とする (既定値は static)
LIB_TYPE = shared
```

**例 1b: shared と static の両方を生成する**

```makefile
# app/example/prod/libsrc/example/makepart.mk
LIBS += calcbase

ifeq ($(OS),Windows_NT)
    CFLAGS   += /DCALC_EXPORTS
    CXXFLAGS += /DCALC_EXPORTS
endif

# shared と static の両方を生成する
# - shared: libcalc.so / libcalc.dll (+ libcalc.lib インポート ライブラリ)
# - static: libcalc_static.a / libcalc_static.lib
# 利用者は _static の有無でリンク方式を選択できる
LIB_TYPE = both
```

**例 1c: Windows のリソース専用 DLL**

Windows の EventLog メッセージ テーブルなど、実行コードを持たないリソース専用 DLL は、次の設定で生成します。

```makefile
# app/example/prod/libsrc/example-messages/makepart.mk
LIB_TYPE = shared
ifdef PLATFORM_WINDOWS
    LDFLAGS += /NOENTRY
endif
```

`/NOENTRY` は Windows の DLL リンクにだけ適用されます。makefw はこの指定を検出すると、リソース専用 DLL に不要な識別用コードとインポート ライブラリを追加せず、対象アーキテクチャーを `/MACHINE` でリンカーへ渡します。DLL の入力には、同じディレクトリに配置した `.mc` または `.rc` を使用してください。

この設定はリソース専用 DLL に限定してください。C/C++ の関数や `DllMain` を含む DLL へ指定すると、エントリ ポイントが存在しないためリンクまたは実行時の動作が成立しません。Linux では `/NOENTRY` は使用せず、通常の共有ライブラリ設定を使用します。

**例 2: 実行体の出力先統一**

```makefile
# app/example/prod/src/makepart.mk
OUTPUT_DIR := $(MYAPP_DIR)/prod/cbin
```

**例 3: テスト共通設定**

```makefile
# app/example/test/makepart.mk

ifeq ($(OS),Windows_NT)
    CFLAGS   += /DCALC_STATIC
    CXXFLAGS += /DCALC_STATIC
endif
```

`INCDIR` と `LIBSDIR` の依存 app / test 用のパスは `prepare.mk` が補完するため、個別の `makepart.mk` では Windows 向けの静的定義だけを残せます。

**例 4: テスト対象ソースの指定**

```makefile
# app/example/test/src/libexamplebaseTest/addTest/makepart.mk
TEST_SRCS := \
    $(MYAPP_DIR)/prod/libsrc/calcbase/add.c
```

**例 5: Windows リソース (.mc / .rc) を埋め込む**

ソース ディレクトリに `.mc` (メッセージ テーブル) または `.rc` を置くだけで、makefw が自動的に `mc.exe` / `rc.exe` で `.res` へコンパイルし、実行体 (EXE) または共有ライブラリ (DLL) のリンクに含めます。  
静的ライブラリ (`.lib`) では、`.res` を COFF オブジェクトへ変換してアーカイブに含めます。  
makepart.mk / makelocal.mk への記述は不要です。

```text
src/cmd/myapp/
  myapp.c
  messages.mc   <- 置くだけで自動コンパイル・リンク
```

- Windows 専用です (`mc.exe` / `rc.exe` は Windows SDK のツール)。Linux では無視されます。
- `.mc` は `mc.exe` でヘッダー / `.rc` / `.bin` を生成した後、`rc.exe` で `.res` にします。単体 `.rc` は `rc.exe` で直接 `.res` にします。
- `mc.exe` の生成物 (ヘッダー / `.rc` / `.bin`) はコンパイル対象のソースに近い中間ファイルとして `GENDIR` (`gen/`) に置きます。`rc.exe` によるコンパイル結果 (`.res` / `.res.obj`) は他の `.o`/`.obj` と同様に `OBJDIR` (`obj/`) に置きます。`GENDIR` は `OBJDIR` と異なり CRT (ランタイム ライブラリ) ごとのサブディレクトリを持たず、単一の `gen/` を共有します。
- メッセージ コンパイラのフラグは `MCFLAGS` (既定 `-U -cp utf-8`)、リソース コンパイラのフラグは `RCFLAGS`、`.res` から COFF オブジェクトへの変換コマンドは `CVTRES` (既定 `cvtres.exe`) で上書きできます。`-cp utf-8` は生成される `.h`/`.rc` の文字コードをビルド環境のシステム ロケールに依存させず UTF-8 (BOM 付き) に固定します。
- 静的ライブラリのリソース対応は Windows の `.lib` のみです。Linux では `.rc` / `.mc` を無視するため、`.a` には含めません。
- 同名 stem の `.mc` と `.rc` を同一ディレクトリに置かないでください (どちらも `<name>.res` を生成し衝突します)。
- `rc.exe` は、末端のディレクトリの make のたびに実行します。`.rc` が読むヘッダーやアイコン、`RCFLAGS` の変化を、漏れなく反映するためです。できた内容が前回と違うときだけ `.res` を置き換え、リンクし直します。`rc.exe` が失敗した場合は、前回の `.res` を残し、make も失敗で終わります。
- `make -n` は `rc.exe` を実行しないため、`.res` が変わるかどうかが分かりません。変化がなくても、リンクのコマンドを表示します。
- `mc.exe` は、`.mc` の更新のほか、`mc.exe` のパスか `MCFLAGS` の値が前回と違うときに実行し直します。パスには Windows SDK の版が含まれるため、SDK の版の変化も反映します。同じパスの `mc.exe` を置き換えた場合は、`make clean` を実行してください。

生成済みの `.res` など、makefw のコンパイル対象外のファイルを手動でリンカーへ渡したい場合は、`LINK_INPUTS` に直接追加します。

```makefile
# 任意: 外部で用意した .res を直接リンクする (高度なケース)
LINK_INPUTS += path/to/prebuilt.res
```

`LINK_INPUTS` は EXE / DLL リンク時の依存関係と再リンク判定に使われ、リンカー入力として直接渡されます。

**例 6: flex/bison (.l/.y) を埋め込む**

ソース ディレクトリに `.l` (flex) または `.y` (bison) を置くだけで、makefw が自動的に `flex`/`bison` で C ソースへ変換し、実行体 (EXE) または共有ライブラリ (DLL) のコンパイル対象に含めます。makepart.mk / makelocal.mk への記述は不要です。

```text
src/cmd/mytool/
  mytool_main.c
  mytool.l   <- 置くだけで自動変換・コンパイル
  mytool.y   <- 置くだけで自動変換・コンパイル
```

- `flex`/`bison` は Linux/Windows 共通の外部コマンドとして扱います。`.mc`/`.rc` (Windows SDK 専用ツール) と異なり、変換対象を `PLATFORM_*` で出し分けません。Windows で WinFlexBison を使う場合は、`BISON=win_bison` と `FLEX=win_flex` を指定します。
- `.y` は `bison -d` で `$(GENDIR)/<stem>.tab.c` と `$(GENDIR)/<stem>.tab.h` を、`.l` は `flex` で `$(GENDIR)/<stem>.lex.c` を生成します。生成された C ソースはコンパイル対象に近い中間ファイルとして `GENDIR` (`gen/`) に置きます。コンパイル結果 (`.o`/`.obj`) は他の `.o`/`.obj` と同様に `OBJDIR` (`obj/`) に置きます。`GENDIR` は `OBJDIR` と異なり CRT (ランタイム ライブラリ) ごとのサブディレクトリを持たず、単一の `gen/` を共有します。
- flex/bison のコマンドは `BISON` (既定 `bison`) / `FLEX` (既定 `flex`)、フラグは `BISONFLAGS` / `FLEXFLAGS` で上書きできます。Windows の `FLEXFLAGS` は、WinFlexBison の生成コードが MSVC で利用できるように `--wincompat` を既定値とします。
- コマンド (`FLEX`、`BISON`) とフラグ (`FLEXFLAGS`、`BISONFLAGS`) の値を変えると、変わった出力だけを次のビルドで生成し直します。`gen/parser.tab.c: BISONFLAGS += -v` のように、出力 1 つだけに足したフラグも比べます。
- 生成に失敗した場合と、生成したファイルがなくなった場合も、次のビルドで生成し直します。
- 同じ名前のコマンドを新しい版に更新した場合は、変化を検出できません。`make clean` を実行してください。

**GENDIR_EXTRA_C: flex/bison 以外の手段で `gen/` に C ソースを生成する場合**

ヘッダー解析ツールなど、flex/bison 自体ではなく `.l`/`.y` から生成した独自ツールが `gen/` へ C ソースを生成するケースでは、`GENDIR_EXTRA_C` にそのファイルのパスを追加し、対応する Make ルールをアプリ側の `makepart.mk` で定義します。コンパイル (`gen/*.c` → `obj/*.o`/`.obj`) は上記と同じ機構によって処理されます。

```makefile
# app/example/prod/src/cmd/mytool/makepart.mk
# GENDIR は _flags.mk (このファイルより後に読み込まれる) で定義されるため、
# ここでは変数を参照できない。GENDIR は常にワークスペース共通の "gen" なので、
# リテラルを直接使う。
gen/example_meta.gen.c: example_types.h $(MYAPP_DIR)/prod/cbin/mytool-gen | gen
	$(MYAPP_DIR)/prod/cbin/mytool-gen --header $< --out $@

GENDIR_EXTRA_C += gen/example_meta.gen.c
```

この例のように、規則が同じ app でビルドする実行体 (`prod/cbin/mytool-gen`) を前提にする場合は、`appdeps.mk` で `APP_GEN_REQUIRES_BUILD := 1` を宣言します。  
宣言すると、`make gen` がその app と依存先の `prod/` をビルドし、生成器を用意します ([appdeps.mk](#appdepsmk) を参照)。

**例 7: app 直下で IntelliSense 用の正本を持つ**

```makefile
# app/example/makepart.mk
# インクルードの検索パス
INCDIR += \
    $(MYAPP_DIR)/../cplat/prod/include \
    $(MYAPP_DIR)/prod/include
```

この `INCDIR` / `SYSTEM_INCDIR` / `DEFINES` は make のビルド設定だけでなく、`.vscode/c_cpp_properties.json` を更新する際の正本としても扱います。  
ただし同期対象の範囲は同一ではありません。`INCDIR` と `SYSTEM_INCDIR` は `app/<name>` 配下のすべての `makepart.mk` が対象で、下位 `makepart.mk` の追加 include も `.vscode/c_cpp_properties.json` に反映されます。  
`DEFINES` は `makepart.mk`、`app/makepart.mk`、`app/<name>/makepart.mk` を正本として扱い、`.vscode` の `defines` には `TARGET_ARCH=target_arch` の特殊条件があるため、実ビルド時の値ではなく同期スクリプト側の dummy 値が使われます。

## appdeps.mk

### 役割

`appdeps.mk` は `app/<name>/` 直下に置く app 間依存と公開ヘッダー分類の一次情報です。  
`APP_DEPS`、`APP_PROD_INCLUDE_CLASS`、`APP_GEN_REQUIRES_BUILD` のいずれも不要な場合は、空ファイルを置かず `appdeps.mk` 自体を省略します。  
利用側の定義である `APP_DEPS` には、直接依存する app 名を列挙します。  
`APP_DEPS` は省略可能であり、依存先がない場合は原則として記載しません。  
提供側の定義である `APP_PROD_INCLUDE_CLASS` には、自 app の `prod/include` を通常ヘッダーと外来ヘッダーのどちらとして提供するかを指定します。

```makefile
# app/example/appdeps.mk
# 利用側の定義: この app が直接利用する app を列挙する。
APP_DEPS := cplat
```

依存先が複数ある場合は、行末の `\` で `APP_DEPS` の定義を継続できます。

```makefile
APP_DEPS := \
    cplat \
    calc
```

`APP_PROD_INCLUDE_CLASS` は省略可能であり、未指定時は `normal` として扱います。  
通常ヘッダーを提供する app では原則として記載しません。  
明示する場合は `normal` または `system` を指定し、これら以外の値は定義エラーになります。  
自 app が外来 OSS の公開ヘッダーをそのまま提供する場合は `system` を指定します。

```makefile
# 提供側の定義: この app の prod/include を外来ヘッダーとして提供する。
APP_PROD_INCLUDE_CLASS := system
```

`APP_GEN_REQUIRES_BUILD` は省略可能です。  
app が `prod/` でビルドした生成器を使って `gen/` のソースを作る場合に、`1` を指定します。  
`make gen` は、宣言した app と、その `APP_DEPS` の推移的な依存先について、`prod/` を通常どおりビルドします。  
詳細は [生成ソースだけを作る (make gen)](build-configurations.md#生成ソースだけを作る-make-gen) を参照してください。

```makefile
# 自前でビルドした生成器が gen/ のソースを作るため、make gen では prod をビルドする。
APP_GEN_REQUIRES_BUILD := 1
```

### 挙動

- `prepare.mk` は自 app と `APP_DEPS` の再帰依存を解決します
- `app/makefile` は `APP_DEPS` を使って `SUBDIRS` の build 順序を自動決定します
- 解決済み app ごとに `app/<name>/prod/include` と `app/<name>/prod/lib` を自動追加します
- `APP_PROD_INCLUDE_CLASS := system` の `prod/include` は `SYSTEM_INCDIR` に追加し、それ以外は `INCDIR` に追加します
- `/test/` 配下では同じ依存閉包に対して `app/<name>/test/include` と `app/<name>/test/lib` を自動追加します
- `/test/` 配下では同じ依存閉包の `app/<name>/test/include_override` のうち存在するものを、テスト対象 (`TEST_SRCS`) のコンパイルだけに、通常の include より優先して追加します。順序は自 app が先頭です
- 自 app の `app/<name>/prod/include_internal` を自動追加します
- `app/makepart.mk` が `/test/` 配下のビルドに対して `framework/testfw/lib` と `LINK_TEST = 1` を付与します
- 依存 app の `prod/include_internal` は自動追加しません
- 依存 app ディレクトリが存在しない場合は定義エラーとして make を停止します
- 循環依存があっても訪問済み管理で無限ループしません

### 運用ルール

- `APP_DEPS` は依存先がある場合だけ記載し、直接依存だけを書きます
- build 順だけに必要な依存も `APP_DEPS` に書きます
- `../otherapp/prod/include` や `../otherapp/prod/lib` を `makepart.mk` に手書きしません
- 自 app の `prod/include`、`prod/include_internal`、`prod/lib` は自動追加されるため、app 直下 `makepart.mk` には通常書きません
- `APP_DEPS` を記載する場合は、その前に「利用側の定義」と分かるコメントを書きます
- `APP_PROD_INCLUDE_CLASS` を記載する場合は、その前に「提供側の定義」と分かるコメントを書きます

### 外来ヘッダーのコンパイラ指定

Linux では `SYSTEM_INCDIR` の各パスを `-isystem` で指定します。  
MSVC では各パスを `/external:I` で指定し、対応するコンパイラでは `/external:W0` も指定します。  
通常の `INCDIR` は従来どおり Linux の `-I` または MSVC の `/I` で指定します。  
同じ正規化済みパスが両方に存在する場合は `SYSTEM_INCDIR` を優先し、二重指定を避けます。  
リソース コンパイラと VS Code IntelliSense には警告クラスの区別がないため、双方のパスを通常の include 検索パスとして渡します。

`SYSTEM_INCDIR` は外来ヘッダー内部の診断を分離するための設定です。  
そのヘッダーを利用する第一者コードで発生した警告や、OSS の一次ソースを直接コンパイルしたときの警告は抑制しません。  
OSS の一次ソースに必要な警告抑制は、そのソースをコンパイルする末端の `makepart.mk` に限定します。

## makechild.mk

### 役割

`makechild.mk` は、**自身より 1 つ下の階層以降** にのみ適用される設定ファイルです。  
定義した内容は自ディレクトリには適用されず、子階層以降にのみ有効です。

`makepart.mk` は自ディレクトリを含む子階層すべてに継承されますが、「自ディレクトリには適用したくないが、すべての子ディレクトリには共通して適用したい」設定を記述するのが `makechild.mk` の役割です。

### スコープの詳細

次のディレクトリ構成を例に説明します。

```
prod/
+-- makechild.mk          # ← (A)
+-- myapp/
    +-- makechild.mk      # ← (B)
    +-- libsrc/
        +-- mylib/
            +-- makefile  # ← ここでビルド実行
```

`prod/myapp/libsrc/mylib/` でビルドを実行した場合:

Table: mylib ディレクトリでの makechild.mk 適用判定

| ファイル | 適用されるか |
|---------|------------|
| `prod/makechild.mk` (A) | **適用される** (`mylib/` は `prod/` の子孫) |
| `prod/myapp/makechild.mk` (B) | **適用される** (`mylib/` は `myapp/` の子孫) |

`prod/myapp/` でビルドを実行した場合:

Table: myapp ディレクトリでの makechild.mk 適用判定

| ファイル | 適用されるか |
|---------|------------|
| `prod/makechild.mk` (A) | **適用される** (`myapp/` は `prod/` の子) |
| `prod/myapp/makechild.mk` (B) | **適用されない** (自ディレクトリは除く) |

### 実装

各ディレクトリ レベルごとに、`makepart.mk`、`makechild.mk` の順でインクルードされます。  
ただしカレント ディレクトリの `makechild.mk` は除外されます。

```makefile
# prepare.mk 内の処理
define _include_make_config
$(eval include $(1))
endef

$(foreach make_config, $(MAKE_INCLUDE_MK), $(call _include_make_config,$(make_config)))
```

- `makechild.mk` は検索時点でカレント ディレクトリを除外します
- `makepart.mk` と `makechild.mk` は実在するファイルだけを include します
- 同一階層では `makepart.mk` の直後に `makechild.mk` を include します

### 記述例

**例 1: 子ディレクトリ全体に共通フラグを追加**

```makefile
# prod/myapp/makechild.mk
# myapp/ の子ディレクトリすべてに適用、myapp/ 自身には適用されない
CFLAGS += -DMYAPP_CHILD_BUILD
```

**例 2: 子ディレクトリ全体への出力先設定**

```makefile
# prod/myapp/makechild.mk
# myapp/ 配下のすべてのビルドの出力先を統一 (myapp/ 自身は除く)
OUTPUT_DIR := $(WORKSPACE_DIR)/bin/myapp
```

**例 3: サブフォルダー コンパイル方式の設定**

```makefile
# app/example/prod/libsrc/libexample/makechild.mk
# 各サブフォルダーはコンパイルのみとし、リンクはライブラリルートで行う
NO_LINK = 1
```

`NO_LINK = 1` を `makechild.mk` に設定することで、カレント ディレクトリ (`libexample/`) は全サブフォルダーのオブジェクトを収集してリンクし、子ディレクトリ (`audio/` 等) はコンパイルのみとなります。  
詳細は [サブフォルダー コンパイル](subfolder-compilation.md) を参照してください。

## makelocal.mk

### 役割

`makelocal.mk` は、自ディレクトリに限定される設定ファイルです。  
`makepart.mk` の階層継承とは異なり、定義した内容は子階層に継承されません。

特定のディレクトリのみに適用したい設定 (フック、ローカル フラグなど) を `makepart.mk` に定義すると、そのディレクトリ配下のすべてのサブフォルダーでも有効になってしまいます。  
このような場合に `makelocal.mk` を使用します。

### 実装

`prepare.mk` の最後で、カレント ディレクトリの `makelocal.mk` を読み込みます。

```makefile
# prepare.mk の最後
-include $(CURDIR)/makelocal.mk
```

- `-include` を使用することで、ファイルが存在しない場合もエラーになりません
- `$(CURDIR)` はカレント ディレクトリを指すため、継承は発生しません

### 記述例

**例 1: ディレクトリ固有の変数設定**

```makefile
# prod/myapp/src/myapp/makelocal.mk
# このディレクトリのみに適用
EXTRA_LDFLAGS := -lspeciallib
```

**例 2: フック ターゲットの定義**

```makefile
# prod/myapp/libsrc/generated/makelocal.mk
.PHONY: pre-build
pre-build:
    @echo "Generating code..."
    python $(WORKSPACE_DIR)/tools/codegen.py
```

フックの種類、検出仕様、PLATFORM 条件との注意は [フック機能](hooks.md) を参照してください。

**例 3: 走査 makefile のローカル順序指定**

```makefile
# prod/myapp/makelocal.mk
# このディレクトリの走査順のみを上書き
SUBDIRS := \
    libsrc \
    src
```

`prod/test` 配下の中間階層走査 makefile では、`SUBDIRS` を `makelocal.mk` に置くことで継承なしで順序だけを制御できます。

## MYAPP_DIR / APP_DIR

### 概要

`MYAPP_DIR` は、ビルド対象の app のルート ディレクトリを指す変数です。  
`app/{appname}/` 配下の `makepart.mk` / `makechild.mk` / `makelocal.mk` で使用でき、`$(WORKSPACE_DIR)/app/{appname}/...` の代わりに `$(MYAPP_DIR)/...` と記述できます。

`APP_DIR` は、`app/` のルート ディレクトリを指す変数です。  
同じ有効範囲で使用でき、他 app への参照を `$(APP_DIR)/{otherapp}/...` と記述できます。

これにより、app 内の設定を「app 単位」で記述でき、将来 app 単位でサブモジュール化した場合も app 内の記述を変更せずに済みます。

### 有効範囲

Table: 場所別の MYAPP_DIR および APP_DIR の有効範囲

| 場所 | MYAPP_DIR | APP_DIR | 説明 |
|------|:---:|:---:|------|
| `app/example/makepart.mk` | ✓ | ✓ | `MYAPP_DIR=/path/to/workspace/app/example`, `APP_DIR=/path/to/workspace/app` |
| `app/example/prod/libsrc/examplebase/makepart.mk` | ✓ | ✓ | `MYAPP_DIR=/path/to/workspace/app/example`, `APP_DIR=/path/to/workspace/app` |
| `app/another/test/src/.../makepart.mk` | ✓ | ✓ | `MYAPP_DIR=/path/to/workspace/app/another`, `APP_DIR=/path/to/workspace/app` |
| `app/makepart.mk` | ✗ | ✗ | app/ 直下 — `$(WORKSPACE_DIR)` を使用 |
| `makepart.mk` (ルート) | ✗ | ✗ | ルート — `$(WORKSPACE_DIR)` を使用 |
| `framework/` 配下 | ✗ | ✗ | フレームワーク — 対象外 |

無効範囲で `$(MYAPP_DIR)` または `$(APP_DIR)` を参照すると、Make の `$(error ...)` により明示的なエラーが発生します。

### 記述ルール

#### 自 app 内の参照

```makefile
# app/example/makepart.mk
INCDIR += $(MYAPP_DIR)/prod/include
OUTPUT_DIR := $(MYAPP_DIR)/prod/cbin
```

#### 他 app の参照 (cross-app)

```makefile
# app/example/makepart.mk
INCDIR += $(APP_DIR)/cplat/prod/include
```

既存の `$(MYAPP_DIR)/../cplat/...` もビルド時に `..` を除いた形へ正規化されますが、新規記述では `$(APP_DIR)/cplat/...` を使用します。

#### repo 全体の参照

```makefile
# app/makepart.mk (app/ 直下)
# MYAPP_DIR / APP_DIR は無効なため、WORKSPACE_DIR を使用
INCDIR += $(WORKSPACE_DIR)/framework/testfw/include
```

### 内部動作

1. `prepare.mk` が `CURDIR` から `app/<appname>` を抽出し、`APP_DIR` と `MYAPP_DIR` に絶対パスを設定します
2. `makepart.mk` / `makechild.mk` / `makelocal.mk` の読み込み後、パス系変数 (`INCDIR`, `SYSTEM_INCDIR`, `LIBSDIR`, `OUTPUT_DIR`, `TEST_SRCS`, `ADD_SRCS`) を一括正規化します
3. 正規化は GNU Make の文字列関数だけで `.` と `..` を字句的に畳み、解析のたびに外部プロセスを起動しません。GNU Make の `abspath` は、PATH_MAX (mingw の make では 260 文字) 以上の長さのパスを黙って捨てるため使いません。シンボリック リンクは解決しません。Windows で MSYS 形式 (`/d/...`) のパスを明示した場合だけ、`cygpath` を使う補助スクリプトで変換します
4. ワークスペース内のパスは、実行ディレクトリからの相対パスになります。配置先に含まれる半角空白を make の単語区切りと混同しないためです。ワークスペース外のパスは、同じドライブにあっても絶対パスのまま残します。ただし、Windows でワークスペースのパスが半角空白を含まない場合は、`INCDIR`、`SYSTEM_INCDIR`、`LIBSDIR`、`TEST_SRCS`、`ADD_SRCS` と、テストの include_override のディレクトリのワークスペース内のパスを、`.` と `..` を畳んだ絶対パスで保持します。長いパスの制約を避けるためです (詳細は [path-restrictions.md](path-restrictions.md) を参照)

`APP_DIR`、`MYAPP_DIR`、`WORKSPACE_DIR`、`MAKEFW_HOME`、`TESTFW_HOME` 自体は絶対パスのままです。  
設定ファイルでは、従来どおり `$(MYAPP_DIR)/prod/include` などの記法を使用できます。  
`__MAKEFW_SPACE__` は makefw が設定ファイルの探索とパスの処理に使用する内部表現です。配置先の名前には使用しないでください。

### 半角空白を含むパス

ワークスペースの配置先に含まれる半角空白は、makefw が自動で保護します。  
`$(WORKSPACE_DIR)`、`$(APP_DIR)`、`$(MYAPP_DIR)` などから組み立てたパスは、そのまま記載できます。

ワークスペース外のパスや、ワークスペース内のディレクトリ名に含まれる半角空白は、自動では保護されません。  
make は設定ファイルを読み込んだ時点で半角空白を区切りとして扱うため、保護のない空白は makefw から検出できず、パスが分割されます。  
これらの空白は `\` で保護するか、変数の値を `_makefw_escape_path` で保護してください。

```makefile
INCDIR += C:/Program\ Files/foo/include
INCDIR += $(call _makefw_escape_path,$(FOO_SDK_DIR))/include
```

保護した空白を含むパスは、正規化後も空白が残るため、次のように扱います。

- Windows では、8.3 形式の短い名前 (例: `C:/PROGRA~1/foo/include`) へ変換します。
- 短い名前を得られない場合は、変数名とパスを示してエラーで停止します。短い名前は、ボリュームの設定で生成が無効な場合や、パスが存在しない場合に得られません。
- Linux では、変数名とパスを示してエラーで停止します。

外部 SDK のヘッダーやライブラリは、可能であれば半角空白を含まない場所に配置するか、コンパイラの環境変数 (`INCLUDE`、`LIB` など) から参照してください。

## インクルード順序

3 種類の設定ファイルは、`prepare.mk` 内で次の順序でインクルードされます。

```
1. prepare.mk
   +-- /a/makepart.mk          (親: 自ディレクトリ含む継承)
   +-- /a/makechild.mk         (親: 子階層以降に適用)
   +-- /a/b/makepart.mk        (中間: 継承)
   +-- /a/b/makechild.mk       (中間: 子階層以降に適用)
   +-- /a/b/c/makepart.mk      (カレント: 継承)
   ※ /a/b/c/makechild.mk は除く (カレントディレクトリのため)
   +-- makelocal.mk            (自ディレクトリのみ、継承なし)

2. makemain.mk
   +-- テンプレート (makelibsrc_c_cpp.mk など)  ※ MAKEFW_BUILD=1 の場合のみ
   ※ MAKEFW_BUILD が未設定の場合は直下のソース有無で自動判定し、ソースが存在すればテンプレートを include する
```

各ディレクトリ レベルごとに `makepart.mk` → `makechild.mk` の順でインクルードされ、最後にカレント ディレクトリの `makelocal.mk` が読み込まれます。

## 配置の指針

Table: 設定項目ごとの設定ファイル配置指針

| 設定項目 | 配置先 | 理由 |
|---------|--------|------|
| `LIBS`, `LIBSDIR` | makepart.mk | 自ディレクトリ含む子階層に継承させたい |
| `CFLAGS`, `CXXFLAGS` | makepart.mk | 共通のコンパイル オプション (自身も含む) |
| `OUTPUT_DIR` | makepart.mk | 出力先の統一 |
| `LIB_TYPE` | makepart.mk | ライブラリ種別の指定 |
| `TEST_SRCS` | makepart.mk | テスト対象ソースの指定 |
| 子のみに適用するフラグ | makechild.mk | 自ディレクトリには適用させたくない |
| 子のみへの出力先設定 | makechild.mk | 自ディレクトリのビルドは別設定にしたい |
| フック ターゲット | makelocal.mk | 自ディレクトリのみに限定 |
| ローカル変数 | makelocal.mk | 継承させたくない設定 |
| `SUBDIRS` の順序指定 | makelocal.mk | 走査順を自ディレクトリだけで変えたい |

## 併用例

```makefile
# prod/myapp/makepart.mk
# myapp/ 自身も含む、子階層にも継承される設定
LIBS += mybaselib
```

```makefile
# prod/myapp/makechild.mk
# myapp/ の子ディレクトリのみに適用
CFLAGS += -DCHILD_ONLY_FLAG
```

```makefile
# prod/myapp/makelocal.mk
# myapp/ 自身のみに適用
MY_LOCAL_VAR := 1
```

この構成により、`prod/myapp/` でビルドした場合:

- `LIBS += mybaselib` が適用されます (makepart.mk)
- `CFLAGS += -DCHILD_ONLY_FLAG` は **適用されません** (makechild.mk は自身を除く)
- `MY_LOCAL_VAR := 1` が適用されます (makelocal.mk)

`prod/myapp/libsrc/mylib/` でビルドした場合:

- `LIBS += mybaselib` が適用されます (makepart.mk が継承)
- `CFLAGS += -DCHILD_ONLY_FLAG` が **適用されます** (makechild.mk が子階層に適用)
- `MY_LOCAL_VAR := 1` は **適用されません** (makelocal.mk は自ディレクトリ限定)

## ホスト環境プローブと同期評価 (MAKEFW_SYNC_EVAL)

`bin/sync_c_cpp_properties.sh` は `.vscode/c_cpp_properties.json` の同期のために、ホスト OS に関係なく Linux 構成 (`PLATFORM_LINUX := 1`) と Windows 構成 (`PLATFORM_WINDOWS := 1`) の両方で各 `makepart.mk` を評価します。  
このため、Windows ホスト上でも `ifdef PLATFORM_LINUX` ブロックが評価されます (逆も同様)。

この同期評価では、一時 makefile に `MAKEFW_SYNC_EVAL := 1` が定義されます。  
`makepart.mk` で `$(shell ...)` によるホスト環境のプローブ (`pkg-config` など) と `$(error)` を組み合わせる場合は、必ず `ifndef MAKEFW_SYNC_EVAL` でガードし、実ビルド時のみ前提条件チェックを行ってください。  
ガードがないと、対象プラットフォームのコマンドやライブラリが存在しないホストでの同期評価が `$(error)` で失敗し、ビルド後の同期チェック全体がエラー終了します。

```makefile
# app/example/prod/src/cmd/makepart.mk
ifdef PLATFORM_LINUX
    # libsystemd を直接リンクする
    # ホスト環境のプローブは実ビルド時 (MAKEFW_SYNC_EVAL 未定義時) のみ行う
    ifndef MAKEFW_SYNC_EVAL
        ifneq ($(shell pkg-config --exists libsystemd && echo 1),1)
            $(error libsystemd の開発ファイルが見つかりません)
        endif
    endif
    LIBS += systemd
endif
```

## TEST_SRCS / ADD_SRCS の留意事項

### TEST_SRCS と ADD_SRCS の選択基準

`TEST_SRCS` には、テストで動作を確認し、カバレッジを充足する対象のソース ファイルだけを指定します。`TEST_SRCS` はテスト用コンパイル フラグ (`CFLAGS_TEST` / `CXXFLAGS_TEST`) と `_IN_TEST_SRC` を付けてコンパイルされ、override ヘッダーによる関数置換の対象になります。

`ADD_SRCS` には、テスト対象のリンクを成立させる依存実装やテスト固有の補助実装など、カバレッジ対象にしない追加ソース ファイルを指定します。`ADD_SRCS` は通常のコンパイル フラグでコンパイルされ、override ヘッダーによる関数置換の対象にはなりません。

ソース ファイルが `prod/` 配下にあるかどうかではなく、そのテストでの役割に基づいて変数を選択してください。例えば、`path.c` の動作を試験し、内部依存である `result.c` をリンクする場合は、次のように指定します。

```makefile
TEST_SRCS := \
    $(MYAPP_DIR)/prod/libsrc/sample/crt/path.c

ADD_SRCS := \
    $(MYAPP_DIR)/prod/libsrc/sample/base/result.c
```

### ビルド システムによるソース ファイルの分類

`TEST_SRCS` と `ADD_SRCS` に指定したソース ファイルは、`make test` 時に `_collect_srcs.mk` が次の 3 種類に自動分類し、テストのビルド ディレクトリへ取り込みます。

Table: テスト実行時におけるソース ファイルの分類区分

| 分類 | 説明 | 条件 |
|------|------|------|
| `DIRECT_SRCS` | カレント ディレクトリにあるソースを指す指定 | 指定したソースがカレント ディレクトリにあり、かつシンボリック リンクでない (外部のソースと同名のローカル実体は含まない) |
| `LINK_SRCS` | シンボリック リンクで引き込むファイル | Linux 環境で、inject ファイルおよびフィルター ファイルがない場合 |
| `CP_SRCS` | コピーで引き込むファイル | Windows 環境の場合、または inject / フィルター ファイルが存在する場合 |

inject ファイルやフィルター ファイルを追加または削除すると、次のビルドで引き込み方がリンクとコピーの間で切り替わり、以前のリンクやコピーは自動で置き換わります。  
コピーのまま変わらない場合 (Windows、および Linux で inject ファイルとフィルター ファイルの片方が残る場合) も、次のビルドで、その時点の構成のコピーへ作り直されます。  
同じ名前の別のファイルへ指定を変えた場合も、リンクの張り直しやコピーの作り直しを自動で行います。  
どの場合も、置き換わったソースのオブジェクトは再コンパイルされます。  
手作業での削除は不要です。

`TEST_SRCS` に入っているかどうかは、ファイル名の完全一致で判定します。  
`TEST_SRCS` が `path_group_context.c` のとき、`ADD_SRCS` の `path_group.c` はテスト対象になりません。mock とカバレッジの対象にするソースは、`TEST_SRCS` に書いてください。

通常の関数単体テスト (Linux 環境、inject なし) では `TEST_SRCS` に指定したファイルは `LINK_SRCS` として処理され、テスト ビルド ディレクトリ内の当該ファイル名は `prod/` にある実体ファイルへのシンボリック リンクになります。

### コピーで引き込んだソースの作り直し

コピーで引き込んだソース (`CP_SRCS`) は、生成のたびに、配置の記録を `obj/.placement/<ソース ファイル名>.record` へ書きます。  
記録の内容は、コピー元とフィルター ファイルの更新日時とサイズ、inject ファイルとフィルター ファイルの有無、生成した直後のコピーの更新日時とサイズです。  
ビルドのたびに、make の解析時の 1 回の処理 (`bin_internal/placement_scan.sh`) で記録と現在の状態を比べ、次のいずれかに該当するコピーだけを作り直します。

- 記録がない。
- コピー元またはフィルター ファイルの更新日時かサイズが、記録と異なる。
- inject ファイルまたはフィルター ファイルの有無が、記録と異なる。
- コピーの更新日時かサイズが、記録と異なる。
- コピーの名前に、以前の引き込みのシンボリック リンクが残っている。

コピー元とフィルター ファイルの更新日時とサイズは、コピーを始める前に調べた値を記録します。  
コピーの途中でコピー元が変わった場合に、次のビルドで作り直すためです。

作り直したコピーの更新日時は、生成した時刻になります。コピーを使うオブジェクトは、再コンパイルされます。  
作り直さなかったコピーについては、何も表示しません。

判定は、更新日時 (秒の単位) とサイズの比較です。内容は比べません。  
更新日時とサイズを保ったままコピーを書き換えた場合は検出できないため、`make clean` を実行してください。  
記録は `make clean` で、`obj` ごと削除されます。引き込みから外したコピーの削除は、記録を消す前に行います。  
Windows では、記録をビルド構成 (`obj/<CRT>`) の間で共有します。

### ビルド ディレクトリ内のファイルを直接変更しないこと

ビルド ディレクトリ内の `LINK_SRCS` / `CP_SRCS` は、ビルドが生成するファイルです。  
`LINK_SRCS` は `prod/` にある実体ファイルへのシンボリック リンクです。  
`CP_SRCS` (コピー) を直接変更すると、次のビルドが変更を検出して警告を表示し、コピー元、inject ファイル、フィルター ファイルからコピーを作り直します。直接加えた変更は失われます。

```text
WARNING: add.c was edited after it was generated; regenerating it from ../../../prod/libsrc/examplebase/add.c.
         Edit the source, add.inject.c or add.c.filter.sh instead.
```

**ソース コードを変更する場合は、`prod/` にある実体ファイル、inject ファイル、フィルター ファイルを変更してください。**

例として `app/example/test/src/libexamplebaseTest/addTest/add.c` は `app/example/prod/libsrc/examplebase/add.c` へのシンボリック リンクです。このファイルを変更したい場合は `app/example/prod/libsrc/examplebase/add.c` を変更します。

### 引き込みから外したソースの片付け

`TEST_SRCS` や `ADD_SRCS` からソースを外すと、次のビルドが、引き込んでいたリンクやコピーを削除し、成果物を作り直します。  
`make clean` でも、同じ判定で削除します。手作業での削除は不要です。

```text
INFO: Removing other.c (no longer listed in TEST_SRCS or ADD_SRCS)
```

削除するのは、ビルドが作ったままのものだけです。

Table: 指定から外れたファイルの扱い

| ディレクトリにあるファイル | 見分け方 | 動作 |
| --- | --- | --- |
| 作ったままのコピー | 配置の記録があり、更新日時とサイズが記録と同じ | 削除して `INFO` を表示する |
| 手で変更したコピー | 配置の記録があり、更新日時かサイズが記録と異なる | 残して `WARNING` を 1 回表示する。その後は通常のソースとして扱う |
| 記録のないファイル | 配置の記録がなく、シンボリック リンクでもない | 残す。表示しない |
| 別のディレクトリの同じ名前のファイルを指すシンボリック リンク (Linux) | リンク先のディレクトリと名前 | 削除して `INFO` を表示する。リンク先がなくなっていても同じ |
| それ以外のシンボリック リンク | 同上 | 残す。表示しない |
| Git で管理しているファイル | `git ls-files` に載っている | 残す。表示しない |

手で変更したコピーを残すときは、次の警告を表示します。

```text
WARNING: other.c is no longer listed in TEST_SRCS or ADD_SRCS, but it was edited after it was generated; keeping it as a regular source in this directory.
         Delete it if it is not needed.
```

残したコピーを、もう一度 `ADD_SRCS` などに書くと、コピーを作り直します。手で加えた変更は失われます。

調べるのは、名前が `.c`、`.cc`、`.cpp`、`.filter.sh` で終わるファイルだけです。  
コピーを削除するときは、配置の記録、`<名前>.warn`、`obj` の `.d` と `.ident` も削除します。  
オブジェクトは残りますが、[対応するソースがないため、成果物には入りません](build-configurations.md#ソース削除後の再リンク)。  
削除に失敗した場合は、外したソースを含む成果物を作らないように、ビルドを失敗にします。  
Git を実行できない環境では、Git で管理していないものとして扱います。  
`make -n` では、何も削除しません。

次の 3 つの場合は、ビルドが作ったままのものかどうかを見分けられません。

- **手作りのシンボリック リンク (Linux)**: 別のディレクトリの同じ名前のソースを指す、コミットしていないリンクは、ビルドが作ったものと区別できないため削除します。リンク先のファイルは消えません。外部のソースは `ADD_SRCS` に書いてください。
- **生成から 1 秒以内の変更**: 記録は秒の単位です。同じ秒のうちに、サイズを変えずに書き換えたコピーは、作ったままと判定します。
- **配置の記録がないコピー (Windows)**: `obj` を手で削除した場合など、記録がなくなったコピーは、指定から外しても残ります。`git status` に `??` と表示されるため、手で削除してください。

リポジトリ ルートから次のコマンドで確認できます。

```bash
python3 framework/makefw/bin_test/import_cleanup_selftest.py
```

### 引き込むソースの増減を .gitignore に反映します

ビルド システムは、`TEST_SRCS` と `ADD_SRCS` で引き込むファイルの名前を、引き込み先のディレクトリの `.gitignore` に書きます。  
先頭に `.gitignore` 自身の名前を書くため、引き込んだファイルも `.gitignore` も `git status` に出ません。

```text
/.gitignore
/one.c
/two.c
```

この `.gitignore` は、Git に登録しないでください。引き込みの増減を差分としてコミットする必要はなく、OS によって引き込むファイルが違っても差分は出ません。

Table: .gitignore の扱い

| 状況 | 動作 |
| --- | --- |
| 引き込むファイルの一覧が前回と違う | 作り直す |
| `.gitignore` がない | 作り直す |
| 一覧が前回と同じ | 書き換えない |
| 引き込むファイルが 0 件になった | `/.gitignore` の行があれば削除する |
| `make clean` | `/.gitignore` の行があれば削除する |
| `/.gitignore` の行がなく (手書き)、引き込むファイルが 0 件 | 残す |
| 手書きの `.gitignore` があるディレクトリで、引き込みを始めた | 上書きする |
| `make -n` | 何も変えない |

`$(wildcard ...)` で指定したソースの追加、削除、名前の変更も、makefile を変えずに次のビルドで反映されます。  
前回の一覧は `obj/.gitignore_list.mk` に保存されます。Windows では、ビルド構成 (`obj/<CRT>`) の間で共有されます。

手書きの `.gitignore` には、`/.gitignore` の行を書かないでください。この行があるファイルを、ビルド システムが作ったものと見なして削除するためです。  
引き込むソースがあるディレクトリでほかのファイルも無視したい場合は、上位のディレクトリの `.gitignore` に書いてください。

> [!NOTE]
> `.gitignore` の登録を外すコミットを、ビルド済みの作業ツリーに取り込むと、Git が `.gitignore` を削除し、引き込んだファイルが `git status` に出ます。登録を外す前のコミットへ切り替えて戻った場合も同じです。次の make で `.gitignore` を作り直すまで、`git add -A` を実行しないでください。
