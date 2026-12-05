# makefw のパス制約

## 概要

makefw を使用するプロジェクトは、**プロジェクトの配置パスを ASCII 文字のみで構成** する必要があります。スペースやマルチバイト文字 (日本語など) を含むパスに配置すると、make ビルドが失敗します。

## make 共通の制約: スペースを含むパス

GNU Make はスペースを単語区切りとして扱います。パスにスペースが含まれると、`include` ディレクティブや変数展開、依存関係の解析でパスが分割され、正常に動作しません。

```text
# NG: スペースが含まれるパス
C:/Users/tetsuo/Desktop/my project/c-modernization-kit/

# OK: スペースを含まないパス
C:/Users/tetsuo/repos/c-modernization-kit/
```

この制約は GNU Make の根本的な設計上の制限であり、Linux/Windows のいずれでも同様に発生します。

## Windows 固有の制約: マルチバイト文字を含むパス

Windows では、スペースに加えてマルチバイト文字 (日本語など) を含むパスも使用できません。

```text
# NG: 日本語を含むパス
C:/Users/tetsuo/Desktop/新しいフォルダー/c-modernization-kit/

# OK: ASCII のみのパス
C:/Users/tetsuo/repos/c-modernization-kit/
```

### 技術的な原因

`prepare.mk` では `$(shell)` を使用してパスを取得しています。

- `$(shell)` が呼び出す bash (Git for Windows) は UTF-8 でパスを返します。
- GNU Make (Windows ネイティブ版) は `$(shell)` の出力をシステム コード ページ (CP932) として解釈します。
- UTF-8 の日本語バイト列が CP932 として誤解釈され、文字化けが生じます。
- 文字化けした結果にスペースが混入することがあり、`include` がパスを誤って分割します。

### 実際のエラー例

日本語フォルダー名「新しいフォルダー」が次のように文字化けし、ファイルが見つからないエラーが発生します。

```text
prepare.mk:292: C:/Users/tetsuo/Desktop/譁ｰ縺励＞ 繝輔か繝ｫ繝繝ｼ/c-modernization-kit/makepart.mk: No such file or directory
make: *** No rule to make target '...'.  Stop.
```

`譁ｰ縺励＞ 繝輔か繝ｫ繝繝ｼ` は「新しいフォルダー」の UTF-8 バイト列を CP932 として解釈した結果です。

## Windows 固有の制約: 長いパス

Windows では、ビルドが開くファイルのパスが 260 文字以上になると、ビルドが失敗します。

### 判定される長さ

Windows の Win32 API は、長いパスへの対応をマニフェストで宣言していないプロセスでは、260 文字以上のパスのファイルを開きません。make.exe、cl.exe、link.exe は、この宣言を持ちません。  
相対パスの長さは、作業ディレクトリと `\` で連結した文字列の長さで判定されます。`..` を畳む前の長さで判定されるため、`../` を含む相対パスは、指す先が同じでも絶対パスより長く数えられます。  
see: https://learn.microsoft.com/en-us/windows/win32/fileio/maximum-file-path-limitation

次の例は、どちらも同じファイルを指します。作業ディレクトリからの相対パスで渡すと、`../` の分だけ長く数えられます。

```text
# 作業ディレクトリ: D:/ws/app/sample/test/src/sampleTest
# 相対パス (連結した長さで判定)
D:/ws/app/sample/test/src/sampleTest/../../../prod/libsrc/sample.c
# 畳んだ絶対パス
D:/ws/app/sample/prod/libsrc/sample.c
```

### makefw のパスの渡し方

Windows でワークスペースのパスが半角空白を含まない場合、makefw は次の変数とディレクトリのワークスペース内のパスを、`.` と `..` を畳んだ絶対パス (`D:/...` の形) で make と MSVC へ渡します。

- `INCDIR`
- `SYSTEM_INCDIR`
- `LIBSDIR`
- `TEST_SRCS`
- `ADD_SRCS`
- テストのコンパイルで最優先に探す include_override のディレクトリ (testfw と app の `test/include_override`)

畳んだ絶対パスの長さは、作業ディレクトリと連結した相対パスの長さを上回りません。  
絶対パスで渡すと、`/LIBPATH` やライブラリのパスの分だけ、リンクのコマンド行が長くなります。Windows のネイティブの make はレシピを MSYS の sh へ渡し、sh は約 8,191 文字を超えるレシピを切り詰めます。このため、Windows の実行体と DLL のリンクでは、引数の全体と更新の判定に使う依存の一覧を、make が `obj/<ランタイム>/` の下のファイル (`<成果物>.link-head` など) へ書き出し、link.exe へは応答ファイル (`@<ファイル>`) で渡します。レシピの長さは、ルートの長さやライブラリの数によりません。  
`OUTPUT_DIR` や `obj/` の配下などのほかのパスは、作業ディレクトリからの相対パスで渡します。

ワークスペースのパスが半角空白を含む場合は、半角空白を make の単語の区切りと区別するため、これらのパスも作業ディレクトリからの相対パスで渡します。この場合は `../` の分だけ長く数えられるため、ルートの長さが 100 文字以下でも、次の節の上限に収まらないことがあります。  
Linux では、これらのパスも相対パスで渡します。Linux のビルドは、この長さの制約を受けません。

### 保証するルートの長さ

makefw は、Windows でワークスペースのルートの長さが 100 文字 (末尾の `\` を除く) までのビルドを保証します。  
ビルドが開くファイルのワークスペースからの相対パスは、次の条件を満たす必要があります。相対パスの上限は 158 文字です。

```text
100 (ルートの長さ) + 1 (区切りの \) + 相対パスの長さ <= 259
```

対象は、C/C++ のソースとヘッダー (`.c`、`.cc`、`.cpp`、`.h`、`.hpp`) と、`obj/` の配下の成果物です。テスト ディレクトリやソースの名前は、この上限に収まるように付けます。

### 上限を確かめる検査

上限に近づいたことと、上限を超えたことを、次の 2 つの検査で検出します。

- **ルートの長さの上限の検査**: `bin/check_windows_path_budget.py` は、ビルドの後の作業ツリーで、対象のファイルのワークスペースからの相対パスの最大長を求めます。`obj/` の配下の成果物は、Windows のランタイム別の階層 (`obj/md`、`obj/mdd` など) の 4 文字を加えて数えます。さらに、Linux の `.o` は、Windows の `.obj` として 2 文字を加えて数えます。Git の管理外の展開ソースと、テストへ引き込んだソースの複製も数えます。`.git` と `node_modules` などのディレクトリは走査しません。条件を満たさない場合は、該当するパスと長さ、通るルートの長さの上限を示して失敗します。CI は、Linux のジョブでビルドの後にこの検査を実行します。

  ```bash
  python3 framework/makefw/bin/check_windows_path_budget.py --workspace . --root-length 100
  ```

- **ソースの長さの停止**: Windows で、`TEST_SRCS` と `ADD_SRCS` の各ソースを開くパスの長さが 260 文字以上になる場合、makefw はパスと長さを示してビルドを止めます。絶対パスはその長さ、相対パスは作業ディレクトリと連結した長さで判定します。長さは make の関数だけで数え、外部プロセスを起動しません。インクルードするヘッダーは、ビルドの解析時に長さが分からないため対象外です。ヘッダーの長さは、ルートの長さの上限の検査で検出します。

## 推奨する配置パスの例

```text
C:/repos/<project-name>/
C:/dev/<project-name>/
C:/Users/<username>/repos/<project-name>/
```
