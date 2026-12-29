# 自動 PCH を実際の MSVC で検証する。一時ワークスペースだけを使用する。
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/../bin_internal/_msvc_pch.ps1"
$root = Join-Path ([IO.Path]::GetTempPath()) ('makefw pch ' + [guid]::NewGuid().ToString('N'))
$utf8 = [Text.UTF8Encoding]::new($false)
New-Item -ItemType Directory -Path $root | Out-Null
$script = (Resolve-Path "$PSScriptRoot/../bin_internal/msvc_compile.ps1").Path
Push-Location $root
$originalDirectory = [Environment]::CurrentDirectory
[Environment]::CurrentDirectory = $root
$children = @()
try {
    [IO.File]::WriteAllText("$root/detail.h", "#pragma once`nstruct Detail { int value; };`n", $utf8)
    [IO.File]::WriteAllText("$root/common.h", "#pragma once`n#include <detail.h>`nstruct Common { int value; };`n", $utf8)
    [IO.File]::WriteAllText("$root/first.cc", "#include <common.h>`nint first() { return sizeof(Common); }`n", $utf8)
    [IO.File]::WriteAllText("$root/second.cc", "#include <common.h>`nint second() { return sizeof(Common); }`n", $utf8)
    [IO.File]::WriteAllText("$root/macro.cc", "#define LOCAL 1`n#include <common.h>`n", $utf8)
    $groups = @(Get-MsvcPchGroups @('first.cc', 'second.cc', 'macro.cc'))
    if ($groups.Count -ne 2 -or $groups[0].Sources.Count -ne 2 -or $groups[1].Prefix.Count -ne 0) {
        throw 'include prefix grouping failed'
    }
    $flags = '/nologo /EHsc /MD /Zi /FS /MP1 /I"' + $root + '" /Fd"' + $root + '/shared.pdb"'
    $initialOutput = @(& $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root)
    $initialOutput | Write-Output
    if (($initialOutput -join "`n") -match '"first\.cc"') { throw 'creator compiled again with /Yu' }
    if ($LASTEXITCODE) { throw 'automatic PCH compilation failed' }
    if (@(Get-ChildItem obj/md -Filter '*.pch').Count -ne 1) { throw 'PCH not generated' }
    foreach ($name in 'first', 'second') {
        if (-not (Test-Path "obj/md/$name.obj")) { throw "$name object missing" }
        if ((Get-Content "obj/md/$name.d" -Raw -Encoding UTF8) -notmatch 'common\.h') { throw "$name header dependency missing" }
    }
    $pch = Get-ChildItem obj/md -Filter '*.pch' | Select-Object -First 1
    $unchangedTime = $pch.LastWriteTimeUtc
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE -or (Get-Item $pch.FullName).LastWriteTimeUtc -ne $unchangedTime) { throw 'unchanged PCH regenerated' }
    [IO.File]::AppendAllText("$root/first.cc", "`n", $utf8)
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc' -WorkspaceDir $root
    if ($LASTEXITCODE -or (Get-Item $pch.FullName).LastWriteTimeUtc -ne $unchangedTime) { throw 'source-only edit regenerated PCH' }
    Start-Sleep -Milliseconds 1100
    [IO.File]::AppendAllText("$root/detail.h", "`n", $utf8)
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE -or (Get-Item $pch.FullName).LastWriteTimeUtc -le $unchangedTime) { throw 'indirect header failed to regenerate PCH' }
    $metadataTime = (Get-Item $pch.FullName).LastWriteTimeUtc
    Remove-Item -LiteralPath ($pch.FullName + '.deps.json')
    Start-Sleep -Milliseconds 1100
    [IO.File]::AppendAllText("$root/detail.h", "`n", $utf8)
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE -or (Get-Item $pch.FullName).LastWriteTimeUtc -le $metadataTime) { throw 'missing dependency metadata allowed stale PCH reuse' }
    $metadataTime = (Get-Item $pch.FullName).LastWriteTimeUtc
    [IO.File]::WriteAllText(($pch.FullName + '.deps.json'), '{', $utf8)
    Start-Sleep -Milliseconds 1100
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE -or (Get-Item $pch.FullName).LastWriteTimeUtc -le $metadataTime) { throw 'invalid dependency metadata allowed stale PCH reuse' }
    Remove-Item -LiteralPath $pch.FullName
    $dirtyScript = Join-Path (Split-Path $script) 'find_dirty_srcs.sh'
    [IO.File]::WriteAllText("$root/dirty.list", "first.cc second.cc`r`n", $utf8)
    $dirty = @(& (Get-Command bash).Source $dirtyScript 'obj/md' $root '--list' 'dirty.list')
    if ($LASTEXITCODE -or $dirty.Count -ne 2) { throw 'missing PCH not detected by incremental build' }
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE -or -not (Test-Path $pch.FullName)) { throw 'missing PCH not regenerated' }
    & $script -Flags $flags -ExtraFlags '/D_IN_TEST_SRC' -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE) { throw 'test variant compilation failed' }
    if (@(Get-ChildItem obj/md -Filter '*.pch').Count -ne 2) { throw 'configuration PCH collision' }
    # PCH の生成と同じ 1 秒以内に書き換えると、更新時刻の比較でヘッダーの変更を検出できないことがあるため待つ。
    Start-Sleep -Milliseconds 1100
    [IO.File]::WriteAllText("$root/common.h", "#pragma once`nstruct Common { int value[2]; };`n", $utf8)
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE) { throw 'changed header compilation failed' }
    [IO.File]::WriteAllText("$root/main.cc", "int first(); int second(); int main() { return first() == 8 && second() == 8 ? 0 : 1; }`n", $utf8)
    & cl /nologo /EHsc /MD main.cc obj/md/first.obj obj/md/second.obj /Fe:sample.exe /link /DEBUG /PDB:sample.pdb
    if ($LASTEXITCODE) { throw 'PCH objects failed to link' }
    & ./sample.exe
    if ($LASTEXITCODE) { throw 'changed header did not affect executable behavior' }
    & $script -Flags $flags -ObjDir 'obj/md' -Sources 'first.cc' -WorkspaceDir $root -DisablePch
    if ($LASTEXITCODE) { throw 'single creator source compilation failed' }
    & cl /nologo /EHsc /MD main.cc obj/md/first.obj obj/md/second.obj /Fe:sample.exe /link /DEBUG /PDB:sample.pdb
    if ($LASTEXITCODE) { throw 'incremental creator object failed to link with PCH users' }
    & ./sample.exe
    if ($LASTEXITCODE) { throw 'incremental executable behavior changed' }
    foreach ($name in 'cfirst', 'csecond') {
        [IO.File]::WriteAllText("$root/$name.c", "#include <common.h>`nint $name(void) { return sizeof(struct Common); }`n", $utf8)
    }
    & $script -Flags ($flags.Replace('/EHsc', '')) -ObjDir 'obj/c' -Sources 'cfirst.c csecond.c' -WorkspaceDir $root
    if ($LASTEXITCODE -or @(Get-ChildItem obj/c -Filter '*.pch').Count -ne 1) { throw 'C PCH compilation failed' }
    foreach ($sources in @('first.cc second.cc', 'cfirst.c csecond.c')) {
        & $script -Flags ($flags.Replace('/EHsc', '')) -ObjDir 'obj/languages' -Sources $sources -WorkspaceDir $root
        if ($LASTEXITCODE) { throw 'identical flags mixed C and C++ PCH' }
    }
    if (@(Get-ChildItem obj/languages -Filter '*.pch').Count -ne 2) { throw 'C and C++ PCH were not separated' }
    [IO.File]::WriteAllText("$root/distinct.h", "#define CREATOR_ONLY 1`n", $utf8)
    [IO.File]::WriteAllText("$root/comment_first.cc", "// /* literal in a line comment`n#include <distinct.h>`n/* real comment */`n#include <common.h>`nint comment_first() { return CREATOR_ONLY; }`n", $utf8)
    [IO.File]::WriteAllText("$root/comment_second.cc", "#include <common.h>`n#ifdef CREATOR_ONLY`n#error unrelated include prefix leaked`n#endif`nint comment_second() { return 0; }`n", $utf8)
    & $script -Flags $flags -ObjDir 'obj/comments' -Sources 'comment_first.cc comment_second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE) { throw 'comment parsing shared unrelated include prefixes' }
    $relativeFlags = $flags.Replace(('/I"' + $root + '"'), '/I".."')
    $sharedRoot = "$root/shared"
    $sharedTime = $null
    foreach ($part in 'one', 'deeper/two') {
        $directory = "$root/$part"
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
        Copy-Item first.cc, second.cc -Destination $directory
        Push-Location $directory
        [Environment]::CurrentDirectory = $directory
        try {
            $partFlags = if ($part.Contains('/')) { $relativeFlags.Replace('/I".."', '/I"../.."') } else { $relativeFlags }
            & $script -Flags $partFlags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root -PchRoot $sharedRoot
            if ($LASTEXITCODE) { throw 'shared directory compilation failed' }
        }
        finally { Pop-Location; [Environment]::CurrentDirectory = $root }
        $sharedPch = @(Get-ChildItem "$sharedRoot/obj/md" -Filter '*.pch')
        if ($sharedPch.Count -ne 1) { throw 'identical directory configurations duplicated PCH' }
        if ($null -ne $sharedTime -and $sharedTime -ne $sharedPch[0].LastWriteTimeUtc) { throw 'second directory regenerated shared PCH' }
        $sharedTime = $sharedPch[0].LastWriteTimeUtc
    }
    foreach ($part in 'three', 'four') {
        $directory = "$root/$part"
        New-Item -ItemType Directory -Path $directory | Out-Null
        Copy-Item first.cc, second.cc -Destination $directory
        $command = "& '$script' -Flags '$relativeFlags' -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir '$root' -PchRoot '$root/concurrent'`nexit `$LASTEXITCODE`n"
        [IO.File]::WriteAllText("$directory/run.ps1", $command, [Text.UTF8Encoding]::new($true))
        $child = Start-Process powershell -WindowStyle Hidden -PassThru -WorkingDirectory $directory `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $directory + '/run.ps1"')) `
            -RedirectStandardOutput "$directory/build.log" -RedirectStandardError "$directory/error.log"
        # 終了後も終了コードを参照できるよう、起動直後にプロセス ハンドルを保持する。
        # see: https://learn.microsoft.com/en-us/dotnet/api/system.diagnostics.process.handle
        $null = $child.Handle
        $children += $child
    }
    foreach ($child in $children) {
        if (-not $child.WaitForExit(120000)) { throw 'concurrent PCH compilation timed out' }
        if ($child.ExitCode -ne 0) {
            Get-Content "$root/three/error.log", "$root/four/error.log", "$root/three/build.log", "$root/four/build.log" -ErrorAction SilentlyContinue | Write-Output
            throw "concurrent PCH compilation failed: $($child.Id) code=$($child.ExitCode)"
        }
    }
    if (@(Get-ChildItem "$root/concurrent/obj/md" -Filter '*.pch').Count -ne 1) { throw 'concurrent creation duplicated PCH' }
    $creations = @(Select-String -Path "$root/three/build.log", "$root/four/build.log" -SimpleMatch '/Yc"common.h"')
    if ($creations.Count -ne 1) { throw 'concurrent callers regenerated shared PCH' }
    # 更新時刻と、作ったときの条件 (-ConditionFile)
    # 作成元のディレクトリ (creator) と、同じ PCH を使うディレクトリ (user) で確かめる。
    $timesRoot = "$root/times"
    [IO.Directory]::CreateDirectory($timesRoot) | Out-Null
    [IO.File]::WriteAllText("$timesRoot/times.h", "#pragma once`nstruct Times { int value; };`n", $utf8)
    $timesFlags = '/nologo /EHsc /MD /Zi /FS /MP1 /I".." /Fd"' + $timesRoot + '/shared.pdb"'
    $compileTimes = {
        param([string]$Part, [string]$Sources, [string]$ConditionText)
        $directory = "$timesRoot/$Part"
        [IO.File]::WriteAllText("$directory/$Part.condition", "$ConditionText`r`n", $utf8)
        Push-Location $directory
        [Environment]::CurrentDirectory = $directory
        try {
            & $script -Flags $timesFlags -ObjDir 'obj/md' -Sources $Sources -WorkspaceDir $root -PchRoot $timesRoot `
                -ConditionFile "$directory/$Part.condition" | Out-Host
            $LASTEXITCODE
        }
        finally { Pop-Location; [Environment]::CurrentDirectory = $root }
    }
    $timeOf = { param([string]$Path) [IO.File]::GetLastWriteTimeUtc($Path) }
    $conditionOf = {
        param([string]$Path)
        @(Get-Content -LiteralPath $Path -Encoding UTF8 | Where-Object { $_.StartsWith('_MAKEFW_COMPILED_CONFIG_') })
    }
    foreach ($part in 'creator', 'user') {
        [IO.Directory]::CreateDirectory("$timesRoot/$part") | Out-Null
        foreach ($name in 'first', 'second') {
            [IO.File]::WriteAllText("$timesRoot/$part/$name.cc", "#include <times.h>`nint ${part}_$name() { return sizeof(Times); }`n", $utf8)
        }
    }
    if ((& $compileTimes 'creator' 'first.cc second.cc' 'v1|flags=creator') -ne 0) { throw 'timed compilation failed' }
    $timesPch = (Get-ChildItem "$timesRoot/obj/md" -Filter '*.pch').FullName
    foreach ($name in 'first', 'second') {
        $object = "$timesRoot/creator/obj/md/$name"
        if ((& $timeOf "$object.obj") -ne (& $timeOf "$object.d")) { throw "$name dependency time differs from the object" }
        # cl.exe は、コンパイルの途中で依存関係の JSON を書く。始めた時刻は、それより前になる。
        if ((& $timeOf "$object.obj") -ge (& $timeOf "$object.cc.json")) { throw "$name object time is not the start of the compilation" }
        if ((& $timeOf "$object.obj") -lt (& $timeOf $timesPch)) { throw "$name object is older than its PCH" }
        $recorded = @(& $conditionOf "$object.d")
        if ($recorded.Count -ne 1 -or $recorded[0] -cne "_MAKEFW_COMPILED_CONFIG_$name.obj := v1|flags=creator") { throw "$name condition was not recorded: $recorded" }
    }
    if ((& $timeOf $timesPch) -ge (& $timeOf "$timesRoot/creator/obj/md/first.cc.json")) { throw 'PCH time is not the start of the compilation' }

    # 別のディレクトリが PCH を作り直すと、作成元のオブジェクトには前回の条件が残る。
    Start-Sleep -Milliseconds 1100
    [IO.File]::AppendAllText("$timesRoot/times.h", "`n", $utf8)
    $previousTime = & $timeOf $timesPch
    if ((& $compileTimes 'user' 'first.cc second.cc' 'v1|flags=user') -ne 0) { throw 'shared PCH regeneration failed' }
    if ((& $timeOf $timesPch) -le $previousTime) { throw 'shared PCH was not regenerated' }
    foreach ($part in 'creator', 'user') {
        $recorded = @(& $conditionOf "$timesRoot/$part/obj/md/first.d")
        if ($recorded.Count -ne 1 -or $recorded[0] -cne "_MAKEFW_COMPILED_CONFIG_first.obj := v1|flags=$part") { throw "$part condition changed: $recorded" }
    }

    # PCH が最新なら、作成元のソースだけの変更で PCH を作り直さない。
    # 作成元のオブジェクトは、PCH ごとの排他を得るまで削除しない。
    $previousTime = & $timeOf $timesPch
    $creatorObject = "$timesRoot/creator/obj/md/first.obj"
    $creatorTime = & $timeOf $creatorObject
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($timesPch.Replace('\', '/').ToLowerInvariant()))).Replace('-', '') }
    finally { $sha.Dispose() }
    $mutex = [Threading.Mutex]::new($false, "Local\makefw.pch.$key")
    if (-not $mutex.WaitOne(60000)) { throw 'PCH mutex is held by another process' }
    try {
        $command = "& '$script' -Flags '$timesFlags' -ObjDir 'obj/md' -Sources 'first.cc' -WorkspaceDir '$root' -PchRoot '$timesRoot' -ConditionFile '$timesRoot/creator/creator.condition'`nexit `$LASTEXITCODE`n"
        [IO.File]::WriteAllText("$timesRoot/creator/run.ps1", $command, [Text.UTF8Encoding]::new($true))
        $child = Start-Process powershell -WindowStyle Hidden -PassThru -WorkingDirectory "$timesRoot/creator" `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $timesRoot + '/creator/run.ps1"')) `
            -RedirectStandardOutput "$timesRoot/creator/build.log" -RedirectStandardError "$timesRoot/creator/error.log"
        $null = $child.Handle
        $children += $child
        if ($child.WaitForExit(5000)) { throw 'creator compilation did not wait for the PCH mutex' }
        if (-not (Test-Path -LiteralPath $creatorObject) -or (& $timeOf $creatorObject) -ne $creatorTime) { throw 'creator object was changed outside the PCH mutex' }
    }
    finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
    if (-not $child.WaitForExit(120000) -or $child.ExitCode -ne 0) {
        Get-Content "$timesRoot/creator/build.log", "$timesRoot/creator/error.log" -ErrorAction SilentlyContinue | Write-Output
        throw 'creator-only compilation failed'
    }
    if ((& $timeOf $creatorObject) -le $creatorTime) { throw 'creator object was not compiled again' }
    if ((& $timeOf $timesPch) -ne $previousTime) { throw 'creator-only compilation regenerated PCH' }
    # 作成元のコンパイルは、排他を持つ関数 (Invoke-MsvcPchMake) の中で終わる。
    . "$(Split-Path $script)/_msvc_utils.ps1"
    . "$(Split-Path $script)/_msvc_pch.ps1"
    $receipt = Get-Content -LiteralPath "$timesPch.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $compileParameters = @{}
    foreach ($property in $receipt.Parameters.PSObject.Properties) {
        if ($property.Name -ne 'Sources') { $compileParameters[$property.Name] = $property.Value }
    }
    $useParameters = $compileParameters.Clone()
    $useParameters.ExtraFlags = $compileParameters.ExtraFlags -replace '/Yc"[^"]+"', '/Yu"{0}"'
    $dependency = ''
    Push-Location "$timesRoot/creator"
    [Environment]::CurrentDirectory = "$timesRoot/creator"
    try {
        $created = Invoke-MsvcPchMake -Pch $timesPch.Replace('\', '/') -Source 'first.cc' -CompileParameters $compileParameters `
            -CompileScript $receipt.Script -Prefix @($receipt.Prefix) -DependencyPath ([ref]$dependency) `
            -SourceList @('first.cc', 'second.cc') -UseParameters $useParameters
    }
    finally { Pop-Location; [Environment]::CurrentDirectory = $root }
    if (-not $created -or $created.ExitCode -ne 0 -or [IO.Path]::GetFileName($created.Source) -ne 'first.cc') { throw 'creator was not compiled inside the PCH mutex' }
    if ((& $timeOf $timesPch) -ne $previousTime) { throw 'creator-only compilation regenerated PCH' }

    # 失敗したソースには .obj と .d を残さず、成功したソースには条件を書く。
    [IO.File]::WriteAllText("$timesRoot/user/good.cc", "int good() { return 0; }`n", $utf8)
    [IO.File]::WriteAllText("$timesRoot/user/bad.cc", "int bad() { return 0; }`n", $utf8)
    if ((& $compileTimes 'user' 'good.cc bad.cc' 'v1|flags=before') -ne 0) { throw 'plain compilation failed' }
    [IO.File]::WriteAllText("$timesRoot/user/bad.cc", "#error broken`n", $utf8)
    if ((& $compileTimes 'user' 'good.cc bad.cc' 'v1|flags=after') -eq 0) { throw 'broken source was accepted' }
    if ((Test-Path "$timesRoot/user/obj/md/bad.obj") -or (Test-Path "$timesRoot/user/obj/md/bad.d")) { throw 'failed source kept its previous outputs' }
    if (@(& $conditionOf "$timesRoot/user/obj/md/good.d")[0] -cne '_MAKEFW_COMPILED_CONFIG_good.obj := v1|flags=after') { throw 'succeeded source lost its condition' }
    # 更新時刻と、作ったときの条件の確認はここまで

    # ソースを組に分けた場合
    # 事前の処理 (-PreparePch) が PCH と計画を作り、同時に進む組は、計画のとおりにコンパイルするだけにする。
    $batchRoot = "$root/batches"
    [IO.Directory]::CreateDirectory($batchRoot) | Out-Null
    [IO.File]::WriteAllText("$batchRoot/batch.h", "#pragma once`nstruct Batch { int value; };`n", $utf8)
    foreach ($name in 'b1', 'b2', 'b3', 'b4') {
        [IO.File]::WriteAllText("$batchRoot/$name.cc", "#include <batch.h>`nint $name() { return sizeof(Batch); }`n", $utf8)
    }
    [IO.File]::WriteAllText("$batchRoot/plain.cc", "int plain() { return 0; }`n", $utf8)
    [IO.File]::WriteAllText("$batchRoot/batch.condition", "v1|flags=batch`r`n", $utf8)
    $batchFlags = '/nologo /EHsc /MD /Zi /FS /MP1 /I"." /Fd"' + $batchRoot + '/shared.pdb"'
    $batchArguments = "-Flags '$batchFlags' -ObjDir 'obj/md' -WorkspaceDir '$root' -PchRoot '$batchRoot' -ConditionFile 'batch.condition' -PchPlanFile 'obj/md/batch.plan'"
    # 1 回の呼び出しごとに、別のプロセスとログを使う。
    $startBatch = {
        param([string]$Name, [string]$Arguments)
        [IO.File]::WriteAllText("$batchRoot/$Name.ps1", "& '$script' $batchArguments $Arguments`nexit `$LASTEXITCODE`n", [Text.UTF8Encoding]::new($true))
        $started = Start-Process powershell -WindowStyle Hidden -PassThru -WorkingDirectory $batchRoot `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $batchRoot + "/$Name.ps1" + '"')) `
            -RedirectStandardOutput "$batchRoot/$Name.log" -RedirectStandardError "$batchRoot/$Name.error.log"
        $null = $started.Handle
        $started
    }
    $waitBatch = {
        param($Started, [string]$Name)
        if (-not $Started.WaitForExit(120000)) { throw "$Name timed out" }
        if ($Started.ExitCode -ne 0) {
            Get-Content "$batchRoot/$Name.log", "$batchRoot/$Name.error.log" -ErrorAction SilentlyContinue | Out-Host
        }
        $Started.ExitCode
    }
    $prepareBatch = {
        param([string]$Name, [string]$Sources)
        [IO.File]::WriteAllText("$batchRoot/batch.srcs", "$Sources`r`n", $utf8)
        $started = & $startBatch $Name "-SourcesFile 'batch.srcs' -PreparePch"
        $script:children += $started
        if ((& $waitBatch $started $Name) -ne 0) { throw "$Name failed" }
    }
    $dirtyBatch = {
        [IO.File]::WriteAllText("$batchRoot/dirty.list", "b1.cc b2.cc b3.cc b4.cc plain.cc`r`n", $utf8)
        Push-Location $batchRoot
        try { @(& (Get-Command bash).Source $dirtyScript 'obj/md' $root '--list' 'dirty.list') -join ' ' }
        finally { Pop-Location }
    }

    # 計画がなければ、組は失敗する。
    $child = & $startBatch 'missing' "-Sources 'b1.cc'"
    $children += $child
    if (-not $child.WaitForExit(120000) -or $child.ExitCode -eq 0) { throw 'batch without a plan was accepted' }
    if ((Get-Content "$batchRoot/missing.error.log" -Raw -Encoding UTF8) -notmatch 'PCH plan is missing') { throw 'missing plan was not reported' }

    # 作成元は事前の処理だけがコンパイルし、2 つの組は、同じ PCH を同時に使う。
    & $prepareBatch 'prepare1' 'b1.cc b2.cc b3.cc b4.cc plain.cc'
    $batchPch = @(Get-ChildItem "$batchRoot/obj/md" -Filter '*.pch')
    if ($batchPch.Count -ne 1) { throw 'batch preparation did not create one PCH' }
    $batchPch = $batchPch[0].FullName
    $batchPchTime = & $timeOf $batchPch
    if (-not (Test-Path "$batchRoot/obj/md/b1.obj") -or (Test-Path "$batchRoot/obj/md/b2.obj")) { throw 'batch preparation compiled unexpected sources' }
    $batchCreatorTime = & $timeOf "$batchRoot/obj/md/b1.obj"
    $first = & $startBatch 'first1' "-Sources 'b1.cc b2.cc'"
    $second = & $startBatch 'second1' "-Sources 'b3.cc b4.cc plain.cc'"
    $children += $first, $second
    if ((& $waitBatch $first 'first1') -ne 0 -or (& $waitBatch $second 'second1') -ne 0) { throw 'batches failed' }
    if ((& $timeOf $batchPch) -ne $batchPchTime -or (& $timeOf "$batchRoot/obj/md/b1.obj") -ne $batchCreatorTime) { throw 'batch rebuilt the PCH or its creator' }
    if (@(Select-String -Path "$batchRoot/first1.log", "$batchRoot/second1.log" -SimpleMatch '/Yc"').Count) { throw 'batch created a PCH' }
    if (@(Select-String -Path "$batchRoot/first1.log", "$batchRoot/second1.log" -SimpleMatch '/Yu"batch.h"').Count -lt 2) { throw 'batches did not share the PCH' }
    foreach ($name in 'b1', 'b2', 'b3', 'b4', 'plain') {
        if (@(& $conditionOf "$batchRoot/obj/md/$name.d")[0] -cne "_MAKEFW_COMPILED_CONFIG_$name.obj := v1|flags=batch") { throw "$name condition was not recorded in a batch" }
    }
    if (& $dirtyBatch) { throw 'batched objects are already out of date' }
    [IO.File]::WriteAllText("$batchRoot/main.cc", "int b1(); int b2(); int b3(); int b4(); int plain(); int main() { return b1() + b2() + b3() + b4() + plain() == 16 ? 0 : 1; }`n", $utf8)
    $objects = @('b1', 'b2', 'b3', 'b4', 'plain' | ForEach-Object { "$batchRoot/obj/md/$_.obj" })
    & cl /nologo /EHsc /MD "$batchRoot/main.cc" @objects /Fo:"$batchRoot/main.obj" /Fe:"$batchRoot/batch.exe" /link /DEBUG /PDB:"$batchRoot/batch.pdb"
    if ($LASTEXITCODE) { throw 'batched objects failed to link' }
    & "$batchRoot/batch.exe"
    if ($LASTEXITCODE) { throw 'batched executable behavior is wrong' }

    # 計画にないソースは、受け付けない。
    & $prepareBatch 'prepare2' 'b2.cc b3.cc'
    $child = & $startBatch 'unknown' "-Sources 'b2.cc b4.cc'"
    $children += $child
    if (-not $child.WaitForExit(120000) -or $child.ExitCode -eq 0) { throw 'source outside the plan was accepted' }
    if ((Get-Content "$batchRoot/unknown.error.log" -Raw -Encoding UTF8) -notmatch 'not in the PCH plan') { throw 'source outside the plan was not reported' }

    # 作成元のソースだけを変えた場合は、事前の処理が、PCH を作り直さずにコンパイルする。
    Start-Sleep -Milliseconds 1100
    [IO.File]::AppendAllText("$batchRoot/b1.cc", "`n", $utf8)
    & $prepareBatch 'prepare3' 'b1.cc b2.cc'
    if ((& $timeOf $batchPch) -ne $batchPchTime) { throw 'creator-only edit regenerated the PCH of the batches' }
    if ((& $timeOf "$batchRoot/obj/md/b1.obj") -le $batchCreatorTime) { throw 'creator was not compiled by the preparation' }
    $child = & $startBatch 'first3' "-Sources 'b1.cc b2.cc'"
    $children += $child
    if ((& $waitBatch $child 'first3') -ne 0) { throw 'batch after a creator-only edit failed' }
    if (& $dirtyBatch) { throw 'creator-only edit left objects out of date' }

    # 事前の処理と組の間でヘッダーが変わった場合は、次の make がコンパイルし直す。
    # 更新時刻を事前の処理の開始にそろえるため、組が古い PCH でコンパイルした .obj は、ヘッダーより古くなる。
    & $prepareBatch 'prepare4' 'b1.cc b2.cc b3.cc b4.cc plain.cc'
    Start-Sleep -Milliseconds 1100
    [IO.File]::WriteAllText("$batchRoot/batch.h", "#pragma once`nstruct Batch { int value[2]; };`n", $utf8)
    Start-Sleep -Milliseconds 1100
    $first = & $startBatch 'first4' "-Sources 'b1.cc b2.cc'"
    $second = & $startBatch 'second4' "-Sources 'b3.cc b4.cc plain.cc'"
    $children += $first, $second
    $null = (& $waitBatch $first 'first4'), (& $waitBatch $second 'second4')
    if ((& $dirtyBatch) -ne 'b1.cc b2.cc b3.cc b4.cc') { throw "header change between the preparation and the batches was missed: $(& $dirtyBatch)" }
    & $prepareBatch 'prepare5' 'b1.cc b2.cc b3.cc b4.cc'
    $child = & $startBatch 'first5' "-Sources 'b1.cc b2.cc b3.cc b4.cc'"
    $children += $child
    if ((& $waitBatch $child 'first5') -ne 0) { throw 'compilation after the header change failed' }
    if ((& $timeOf $batchPch) -le $batchPchTime) { throw 'changed header did not regenerate the PCH of the batches' }
    if (& $dirtyBatch) { throw 'objects are out of date after the header change' }

    # 1 つのソースが 2 つの PCH の作成元になっても、もう一方の PCH の排他の中でだけ書き換える。
    [IO.File]::WriteAllText("$batchRoot/other.h", "#pragma once`nstruct Other { int value; };`n", $utf8)
    foreach ($name in 'b1', 'b2') {
        [IO.File]::WriteAllText("$batchRoot/$name.cc", "#include <batch.h>`n#include <other.h>`nint $name() { return sizeof(Batch) + sizeof(Other); }`n", $utf8)
    }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($batchPch.Replace('\', '/').ToLowerInvariant()))).Replace('-', '') }
    finally { $sha.Dispose() }
    $mutex = [Threading.Mutex]::new($false, "Local\makefw.pch.$key")
    if (-not $mutex.WaitOne(60000)) { throw 'PCH mutex is held by another process' }
    try {
        $batchCreatorTime = & $timeOf "$batchRoot/obj/md/b1.obj"
        [IO.File]::WriteAllText("$batchRoot/batch.srcs", "b1.cc b2.cc`r`n", $utf8)
        $child = & $startBatch 'prepare6' "-SourcesFile 'batch.srcs' -PreparePch"
        $children += $child
        if ($child.WaitForExit(5000)) { throw 'preparation did not wait for the mutex of the other PCH' }
        if ((& $timeOf "$batchRoot/obj/md/b1.obj") -ne $batchCreatorTime) { throw 'creator of the other PCH was changed outside its mutex' }
    }
    finally { $mutex.ReleaseMutex(); $mutex.Dispose() }
    if ((& $waitBatch $child 'prepare6') -ne 0) { throw 'preparation with two PCHs failed' }
    # ソースを組に分けた場合の確認はここまで
    $value = 0
    foreach ($part in 'quote_one', 'quote_two') {
        $value++
        $directory = "$root/$part"
        New-Item -ItemType Directory -Path $directory | Out-Null
        [IO.File]::WriteAllText("$directory/local.h", "#define LOCAL_VALUE $value`n", $utf8)
        foreach ($name in 'first', 'second') {
            $source = '#include "local.h"' + "`nstatic_assert(LOCAL_VALUE == $value, `"wrong local header`");`nint $name() { return LOCAL_VALUE; }`n"
            [IO.File]::WriteAllText("$directory/$name.cc", $source, $utf8)
        }
        Push-Location $directory
        [Environment]::CurrentDirectory = $directory
        try {
            & $script -Flags $relativeFlags -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root -PchRoot "$root/quoted"
            if ($LASTEXITCODE) { throw 'quoted local header was shared across directories' }
            foreach ($name in 'first', 'second') {
                [IO.File]::WriteAllText("$directory/$name.cc", "#include <common.h>`nstatic_assert(LOCAL_VALUE == $value, `"wrong forced header`");`nint $name() { return LOCAL_VALUE; }`n", $utf8)
            }
            & $script -Flags ($relativeFlags + ' /FI"local.h"') -ObjDir 'obj/md' -Sources 'first.cc second.cc' -WorkspaceDir $root -PchRoot "$root/forcedcontexts"
            if ($LASTEXITCODE) { throw 'forced local header was shared across directories' }
        }
        finally { Pop-Location; [Environment]::CurrentDirectory = $root }
    }
    if (@(Get-ChildItem "$root/quoted/obj/md" -Filter '*.pch').Count -ne 2) { throw 'quoted header contexts were not separated' }
    if (@(Get-ChildItem "$root/forcedcontexts/obj/md" -Filter '*.pch').Count -ne 2) { throw 'forced header contexts were not separated' }
    [IO.File]::WriteAllText("$root/wrapper.h", "#pragma once`n#include <common.h>`n", $utf8)
    foreach ($name in 'guard_first', 'guard_second') {
        [IO.File]::WriteAllText("$root/$name.c", "#include <wrapper.h>`n#include <common.h>`nint $name(void) { return sizeof(struct Common); }`n", $utf8)
    }
    & $script -Flags ($flags.Replace('/EHsc', '')) -ObjDir 'obj/guards' -Sources 'guard_first.c guard_second.c' -WorkspaceDir $root
    if ($LASTEXITCODE) { throw 'transitively included boundary broke C compilation' }
    $guardMetadata = Get-ChildItem obj/guards -Filter '*.pch.deps.json' | Get-Content -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($guardMetadata.MakefwPchHeader -ne 'wrapper.h') { throw 'redundant boundary did not fall back to the direct header' }
    foreach ($name in 'conditional_first', 'conditional_second') {
        [IO.File]::WriteAllText("$root/$name.cc", "#include <wrapper.h>`n#include <common.h>`n#if defined(_WIN32)`n#include <common.h>`n#endif`nint $name() { return sizeof(Common); }`n", $utf8)
    }
    & $script -Flags $flags -ObjDir 'obj/conditional' -Sources 'conditional_first.cc conditional_second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE) { throw 'transitive conditional include broke PCH boundary selection' }
    $conditionalMetadata = Get-ChildItem obj/conditional -Filter '*.pch.deps.json' | Get-Content -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($conditionalMetadata.MakefwPchHeader -ne 'wrapper.h') { throw 'conditional boundary did not fall back to the direct header' }
    & $script -Flags ($flags + ' /FI"common.h"') -ObjDir 'obj/forced' -Sources 'first.cc second.cc' -WorkspaceDir $root
    if ($LASTEXITCODE) { throw 'forced include prevented compilation' }
    if (-not (Test-Path obj/forced/first.obj) -or -not (Test-Path obj/forced/second.obj)) { throw 'fallback objects missing' }
    Write-Output 'PASS: automatic PCH, dependencies, incremental linking, comments, shared directories, concurrent creation, guarded includes, object times, conditions and batches'
}
finally {
    foreach ($child in $children) {
        if (-not $child.HasExited) { & taskkill.exe /PID $child.Id /T /F | Out-Null; $child.WaitForExit() }
    }
    [Environment]::CurrentDirectory = $originalDirectory
    Pop-Location
    $resolved = [IO.Path]::GetFullPath($root)
    if (-not $resolved.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()), [StringComparison]::OrdinalIgnoreCase)) {
        throw 'temporary path escaped'
    }
    Remove-Item -LiteralPath $resolved -Recurse -Force
}
