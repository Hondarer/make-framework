# Windows における UTF-8 対応: マニフェストとコンソール設定

## はじめに

Windows の C プログラムで UTF-8 文字列を安定して扱うには、次の 2 つを区別して考える必要があります。

- プロセスの ANSI コード ページ (ACP)
- 接続先コンソールの入力コード ページ / 出力コード ページ

Windows 10 1903 以降では、アプリケーション マニフェストの `activeCodePage=UTF-8` により、プロセスのコード ページを UTF-8 にできます。これは `argv`、CRT の narrow API、Win32 の `-A` API を UTF-8 前提で扱うための基本設定です。

一方、コンソールにはプロセス ACP とは別に入力コード ページと出力コード ページがあります。Microsoft の Console Code Pages 文書では、UTF-8 を A 系コンソール API で扱う場合、`SetConsoleCP` と `SetConsoleOutputCP` でコンソール側のコード ページを `65001` (`CP_UTF8`) に設定する、と説明されています。

このため、本リポジトリでは次の方針を採用します。

- Windows 10 1903 以降をサポート対象とし、`activeCodePage=UTF-8` マニフェストを必ず埋め込みます。
- `argv`、CRT narrow API、Win32 `-A` API は UTF-8 前提で扱います。
- コンソール入出力については、`cplat_console_init()` で `SetConsoleCP(CP_UTF8)` / `SetConsoleOutputCP(CP_UTF8)` と VT 処理の有効化を行います。

## プロセス ACP と activeCodePage

Windows 10 1903 以降では、アプリケーション マニフェストに `activeCodePage=UTF-8` を指定することで、プロセスのコード ページを UTF-8 にできます。

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
    </windowsSettings>
  </application>
</assembly>
```

CodeBlock: activeCodePage だけを宣言するマニフェスト

`activeCodePage=UTF-8` の主な効果は次のとおりです。

Table: activeCodePage=UTF-8 指定による影響一覧

| 対象 | 効果 |
|:-----|:-----|
| `GetACP()` | `65001` (`CP_UTF8`) を返す |
| `main(int argc, char *argv[])` | UTF-8 として扱える |
| CRT narrow API | ACP を参照する API では UTF-8 前提で扱える |
| Win32 `-A` API | ANSI コード ページが UTF-8 の場合、通常 UTF-8 として動作します。 |

Microsoft Learn は、Windows 10 1903 以降で `activeCodePage` によりプロセスのコード ページを UTF-8 にできること、また ANSI コード ページが UTF-8 の場合は `-A` API が通常 UTF-8 として動作することを説明しています。

ただし、Windows は内部的に UTF-16 (`WCHAR`) を使います。Windows API 境界でより明示的に扱いたい場合や、`WCHAR` のみを受け付ける API を使う場合は、`MultiByteToWideChar(CP_UTF8, ...)` / `WideCharToMultiByte(CP_UTF8, ...)` で変換し、`-W` API を使います。

## コンソール コード ページ

コンソールには、入力コード ページと出力コード ページがあります。これはプロセス ACP とは別の状態です。

Table: コンソール コード ページの種類と役割

| 対象 | 役割 |
|:-----|:-----|
| 入力コード ページ | キーボード入力を文字値へ変換します。 |
| 出力コード ページ | A 系コンソール出力の文字値を表示文字へ変換します。 |

Microsoft Learn の Console Code Pages 文書では、UTF-8 文字列を A 系コンソール API へ送る場合、事前に `SetConsoleCP` と `SetConsoleOutputCP` でコード ページを `65001` (`CP_UTF8`) に設定する、と説明されています。

`activeCodePage=UTF-8` はプロセス ACP を UTF-8 にする設定です。公式文書では、これにより接続先コンソールの入力コード ページ / 出力コード ページも必ず UTF-8 になる、とは説明されていません。そのため、本リポジトリでは Windows 10 1903 以降に限定した場合でも、コンソール側のコード ページ設定を `cplat_console_init()` に残します。

## cplat_console_init の役割

`cplat_console_init()` は Windows で次の処理を行います。

- stdout または stderr がコンソールである場合に限り、初期化処理を行います。
- コンソール入力コード ページが UTF-8 でなければ `SetConsoleCP(CP_UTF8)` を呼び出します。
- コンソール出力コード ページが UTF-8 でなければ `SetConsoleOutputCP(CP_UTF8)` を呼び出します。
- stdout / stderr のうちコンソールであるものの `ENABLE_VIRTUAL_TERMINAL_PROCESSING` を有効化します。
- 通常終了時に、変更前のコンソール コード ページとコンソール モードを復元します。

コード ページは接続先コンソール全体で共有する設定です。stdout だけをリダイレクトして実行した場合 (`cmd > out.txt` など) も、stderr がコンソールであればコード ページを UTF-8 へ変更します。このため、同じコンソールを共有する子プロセスの出力も UTF-8 のコード ページに従います。これは、本フレームワークで作成したモジュールの制約です。

Linux では `cplat_console_init()` / `cplat_console_dispose()` は no-op です。

この関数は、UTF-8 マニフェストを置き換えるものではありません。UTF-8 マニフェストはプロセス ACP を UTF-8 にするために必要であり、`cplat_console_init()` は接続先コンソールの状態をアプリケーションの前提に合わせるための補助処理です。

## makefw での使い方

### ビルド メッセージの文字コード

makefw は、Windows ネイティブ ツールの出力を PowerShell 内で Unicode へ変換し、表示先に応じて出力方法を切り替えます。  
`cl.exe`、`link.exe`、`lib.exe` の出力は、`GetConsoleOutputCP()` が返す現在のコンソール出力コード ページでデコードします。  
コンソールに接続されていない場合は、`GetACP()` が返すシステム ANSI コード ページを代替値として使用します。  
`mc.exe`、`rc.exe`、`cvtres.exe` の出力は、`GetACP()` が返すシステム ANSI コード ページでデコードします。

変換後のメッセージを実際のコンソールへ表示するときは、PowerShell の Unicode 出力を使用します。  
ファイル、パイプ、`tee` へリダイレクトするときは、BOM なし UTF-8 を出力します。  
ルートの並列 make が収集した UTF-8 出力も、実際の Windows コンソールへは `WriteConsoleW` で表示し、リダイレクト先へは UTF-8 バイト列として出力します。  
ビルド中に `SetConsoleOutputCP()` を呼び出さないため、並列実行中に別プロセスのコード ページ解釈を変更しません。

この処理は、呼び出し元が `cmd.exe`、Windows PowerShell、PowerShell 7 のいずれであるかには依存しません。  
コンソール出力コード ページが 932 と 65001 のどちらであっても、MSVC が選択した文字コードで診断を読み取り、Unicode として表示します。  
PowerShell 7 をフィルター処理に使用する場合は、次のように指定します。

```bat
make MAKEFW_POWERSHELL=pwsh
```

CodeBlock: PowerShell 7 を使用する場合

この対応はビルド ツールの出力経路に限定されます。  
生成したコンソール アプリケーション自身の入出力には、後述する UTF-8 マニフェストと `cplat_console_init()` の方針を適用します。

### マニフェストの指定

makefw は `WIN32_MANIFEST` 変数を使ったマニフェスト埋め込み機能を提供します。MSVC の `link.exe` に `/MANIFEST:EMBED /MANIFESTINPUT:` オプションを指定してリンク時に直接 EXE へ埋め込みます。

マニフェストを埋め込む対象は EXE だけです。DLL のリンク (`LIB_TYPE` が `shared` または `both`) にはマニフェストを埋め込みません。  
マニフェストを埋め込んだ DLL を 251 文字以上のパスに置くと、依存する実行ファイルが起動できないためです。  
詳細は [マニフェストを埋め込んだ DLL の起動の制約](path-restrictions.md#マニフェストを埋め込んだ-dll-の起動の制約) を参照してください。

`makepart.mk` に次を追加します。

```makefile
# Windows EXE に既定のマニフェストを埋め込む
WIN32_MANIFEST = standard
```

CodeBlock: makepart.mk への追加例

`standard` キーワードを指定すると、makefw 付属の `makefiles/standard.manifest` が自動的に使用されます。従来の値 `utf8` は受け付けず、指定するとビルドがエラーで止まります。独自のマニフェスト ファイルを使う場合はパスを直接指定します。

```makefile
WIN32_MANIFEST = path/to/custom.manifest
```

CodeBlock: カスタム マニフェストを指定する場合

`makepart.mk` を配置するディレクトリ配下のすべての EXE に継承されます。Linux 環境では、Windows 専用のリンク オプションは追加されません。

マニフェスト ファイルの中身か `WIN32_MANIFEST` の値を変えると、次のビルドで EXE をリンクし直します。指定したファイルがない場合は、make がエラーで止まります。

Windows の EXE のリンクでは、`LDFLAGS` とは別に、マニフェストの指定をリンカーに渡します。

```text
link.exe /NOLOGO /SUBSYSTEM:CONSOLE /MANIFEST:EMBED /MANIFESTINPUT:C:\...\standard.manifest ...
```

`/MANIFEST:EMBED` を使うと、`link.exe` は自動生成する互換性マニフェストと `/MANIFESTINPUT:` のファイルをマージして EXE に埋め込みます。

### 既定のマニフェストの内容

`standard.manifest` は、UTF-8 と長いパスの 2 つを宣言します。

```xml
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <activeCodePage xmlns="http://schemas.microsoft.com/SMI/2019/WindowsSettings">UTF-8</activeCodePage>
      <longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    </windowsSettings>
  </application>
</assembly>
```

CodeBlock: standard.manifest

- 指定の値は `WIN32_MANIFEST = standard` です。
- `longPathAware` は、レジストリの `LongPathsEnabled` が 1 の場合だけ効きます。0 の環境では、動作は変わりません。
- マニフェストを埋め込む対象は、`WIN32_MANIFEST` を指定した EXE です。DLL には埋め込みません。

## 埋め込み確認方法

ビルド後に次のコマンドでマニフェストが正しく埋め込まれているか確認できます。

```bat
mt.exe -inputresource:send.exe;#1
```

CodeBlock: mt.exe でマニフェストを抽出して確認

または:

```bat
dumpbin /MANIFESTRESOURCE send.exe
```

CodeBlock: dumpbin でマニフェスト リソースを確認

出力に `activeCodePage` と `UTF-8`、`longPathAware` と `true` が含まれていれば成功です。両方の要素が残っていることを確かめてください。

## 独自のマニフェストと mt.exe の注意

### 独自のマニフェストを使う場合

独自のマニフェストには、`activeCodePage` と `longPathAware` の両方を書いてください。片方だけを書くと、書かなかった宣言は有効になりません。

### mt.exe を使う場合

- `mt.exe -outputresource` を単独で使うと、実行ファイルに埋め込まれている既存のマニフェストが、指定したマニフェストで置き換わります。既存の宣言を残して結合する場合は、`-manifest` に元のマニフェストと追加するマニフェストを合わせて指定してください。

  ```bat
  mt.exe -manifest original.manifest added.manifest -outputresource:send.exe;#1
  ```

  CodeBlock: 元のマニフェストと合わせて埋め込む例

- `mt.exe -outputresource` は、長いパス (`MAX_PATH` 以上) にある実行ファイルに対して使わないでください。`\\?\` を付けても、マニフェストの書き込みがエラー `c101008d` で失敗します。マニフェストの取り出し (`-inputresource`) と、長いパスにあるマニフェストの読み込み (`-manifest`) は行えます。
- 組み込んだ後は、`mt.exe -inputresource` や `dumpbin` でマニフェストを取り出し、`activeCodePage` と `longPathAware` の両方が残っていることを確かめてください。

## まとめ

Table: Windows コンソールの UTF-8 対応策とその役割

| 対処 | 役割 |
|:-----|:-----|
| `activeCodePage=UTF-8` マニフェスト | プロセス ACP を UTF-8 にし、`argv`、CRT narrow API、Win32 `-A` API を UTF-8 前提で扱えるようにします。 |
| `SetConsoleCP(CP_UTF8)` | 接続先コンソールの入力コード ページを UTF-8 にします。 |
| `SetConsoleOutputCP(CP_UTF8)` | 接続先コンソールの出力コード ページを UTF-8 にします。 |
| `ENABLE_VIRTUAL_TERMINAL_PROCESSING` | ANSI エスケープ シーケンスによる色やカーソル制御を有効化します。 |

推奨構成は、`WIN32_MANIFEST = standard` で既定のマニフェストを埋め込み、コンソール アプリケーションの開始時に `cplat_console_init()` を呼び出すことです。

## 参考リンク

- Microsoft Learn: Use UTF-8 code pages in Windows apps  
  https://learn.microsoft.com/en-us/windows/apps/design/globalizing/use-utf8-code-page  
  確認日: 2026-06-01。Windows 10 1903 以降の `activeCodePage=UTF-8`、`-A` / `-W` API、UTF-8 と UTF-16 の変換について確認。
- Microsoft Learn: Console Code Pages  
  https://learn.microsoft.com/en-us/windows/console/console-code-pages  
  確認日: 2026-06-01。コンソールの入力コード ページ / 出力コード ページと、`SetConsoleCP` / `SetConsoleOutputCP` による `CP_UTF8` 設定について確認。
- Microsoft Learn: SetConsoleOutputCP function  
  https://learn.microsoft.com/en-us/windows/console/setconsoleoutputcp  
  確認日: 2026-06-01。呼び出しプロセスに関連付けられたコンソールの出力コード ページを設定する API であることを確認。
- Microsoft Learn: Application manifests  
  https://learn.microsoft.com/en-us/windows/win32/sbscs/application-manifests  
  確認日: 2026-06-01。アプリケーション マニフェストの `activeCodePage` 要素と、マニフェスト埋め込みの前提を確認。
- Microsoft Learn: Unicode support in the compiler and linker  
  https://learn.microsoft.com/en-us/cpp/build/reference/unicode-support-in-the-compiler-and-linker  
  確認日: 2026-08-11。コンパイラとリンカーのリダイレクト出力がコンソールの現在のコード ページに従うことを確認。
