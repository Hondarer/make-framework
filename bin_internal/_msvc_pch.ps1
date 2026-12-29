# ソース先頭の無条件 include だけを共有する。define や条件分岐を越えない。
function Get-MsvcIncludePrefix {
    param([string]$Source)
    $inComment = $false
    foreach ($line in [IO.File]::ReadAllLines((Resolve-Path -LiteralPath $Source).Path)) {
        $line = $line.Trim()
        while ($true) {
            if ($inComment) {
                $end = $line.IndexOf('*/')
                if ($end -lt 0) { $line = ''; break }
                $line = $line.Substring($end + 2).TrimStart()
                $inComment = $false
            }
            elseif ($line.StartsWith('/*')) {
                $inComment = $true
                $line = $line.Substring(2)
            }
            else { break }
        }
        if ($line -eq '') { continue }
        # 行継続はコメントや directive の解釈を変えるため、自動共有を打ち切る。
        if ($line.EndsWith('\')) { break }
        if ($line.StartsWith('//')) { continue }
        if ($line -match '^#\s*include\s*([<"][^>"]+[>"])\s*(?://.*)?$') {
            $Matches[1]
        }
        else { break }
    }
}

function Get-MsvcPchGroups {
    param([string[]]$SourceList)
    $groups = [ordered]@{}
    foreach ($source in $SourceList) {
        $prefix = @(Get-MsvcIncludePrefix $source)
        $path = (Resolve-Path -LiteralPath $source).Path
        $language = if ([IO.Path]::GetExtension($path) -ceq '.c') { 'c' } else { 'cpp' }
        $key = [IO.Path]::GetDirectoryName($path) + '|' + $language
        if ($prefix.Count) { $key += '|' + $prefix[0] } else { $key += '|' + $path }
        if (-not $groups.Contains($key)) {
            $groups[$key] = [pscustomobject]@{ Sources = @(); Prefix = $prefix; Language = $language }
        }
        $group = $groups[$key]
        $group.Sources += $source
        $length = 0
        while ($length -lt $group.Prefix.Count -and $length -lt $prefix.Count -and
               $group.Prefix[$length] -ceq $prefix[$length]) { $length++ }
        $group.Prefix = @($group.Prefix | Select-Object -First $length)
    }
    $groups.Values
}

function ConvertTo-MsvcPchFlags {
    param([string]$Flags)
    $tokens = @(Split-MsvcCommandLineTokens $Flags)
    $result = @()
    for ($i = 0; $i -lt $tokens.Count; $i++) {
        $token = $tokens[$i]
        foreach ($prefix in @('/external:I', '/Fd:', '/Fd', '/I', '-I')) {
            if (-not $token.StartsWith($prefix, [StringComparison]::Ordinal)) { continue }
            $path = $token.Substring($prefix.Length).Trim('"')
            if ($path -eq '' -and $i + 1 -lt $tokens.Count) { $i++; $path = $tokens[$i].Trim('"') }
            $absolute = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).Path, $path)).Replace('\', '/')
            if ($absolute.Length -gt [IO.Path]::GetPathRoot($absolute).Length) { $absolute = $absolute.TrimEnd('/') }
            $token = $prefix + '"' + $absolute + '"'
            break
        }
        $result += $token
    }
    $result -join ' '
}

# 印のファイルを書き、その更新時刻を、処理を始めた時刻 (UTC の Ticks) として返す。
# 成果物と同じファイル システムの時計で測る。別の時計の時刻と比べると、ずれが出る。
function Get-MsvcStartedTicks {
    param([string]$ObjDir)
    $directory = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).Path, $ObjDir))
    $marker = [IO.Path]::Combine($directory, 'msvc_compile_' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.started')
    [IO.File]::WriteAllText($marker, '')
    try { [IO.File]::GetLastWriteTimeUtc($marker).Ticks }
    finally { [IO.File]::Delete($marker) }
}

# PCH に含めた最後のヘッダーの名前を、作成のときの記録から読む。
function Get-MsvcPchHeader {
    param([string]$DependencyPath)
    (Get-Content -LiteralPath $DependencyPath -Raw -Encoding UTF8 | ConvertFrom-Json).MakefwPchHeader
}

# 作成元のソースが、いまコンパイルする一覧 (同じディレクトリ) にあれば返す。
function Get-MsvcPchCreatorSource {
    param([string]$Pch, [string[]]$SourceList, [string]$ObjDir)
    $creator = (Get-Content -LiteralPath "$Pch.json" -Raw -Encoding UTF8 | ConvertFrom-Json).Parameters
    $directory = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).Path, $ObjDir))
    if ($creator.ObjDir -ne $directory) { return }
    $SourceList | Where-Object { (Resolve-Path -LiteralPath $_).Path -eq $creator.Sources } | Select-Object -First 1
}

function Get-MsvcObjectPath {
    param([string]$ObjDir, [string]$Source)
    [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).Path, $ObjDir, [IO.Path]::GetFileNameWithoutExtension($Source) + '.obj'))
}

# 作成元のソースのオブジェクトから、その PCH の一覧を引く表を、PCH の作成の記録から作る。
# 1 つのソースが、複数の PCH の作成元になっている場合がある (共通の include が変わる前と後の PCH など)。
function Get-MsvcPchCreators {
    param([string]$SharedObjDir)
    $creators = @{}
    if (-not (Test-Path -LiteralPath $SharedObjDir)) { return $creators }
    foreach ($record in [IO.Directory]::GetFiles($SharedObjDir, 'auto_*.pch.json')) {
        # 別の処理が書いている途中の記録は読めない。その PCH の作成元は、いま排他を持つ処理が決めている。
        try { $parameters = (Get-Content -LiteralPath $record -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop).Parameters }
        catch { continue }
        if (-not $parameters.Sources) { continue }
        $object = Get-MsvcObjectPath $parameters.ObjDir $parameters.Sources
        $creators[$object] = @($creators[$object] | Where-Object { $_ }) + $record.Substring(0, $record.Length - '.json'.Length).Replace('\', '/')
    }
    $creators
}

# PCH ごとの排他を得る。同じライブラリの複数ディレクトリから、同時に PCH を作成しない。
# 複数の PCH の排他は、処理どうしが互いを待ち続けないように、いつも同じ順で得る。
# see: https://learn.microsoft.com/en-us/dotnet/api/system.threading.mutex
function Lock-MsvcPch {
    param([string[]]$Pchs)
    $lock = [pscustomobject]@{ Mutexes = @(); Abandoned = $false }
    try {
        foreach ($pch in ($Pchs | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique)) {
            $sha = [Security.Cryptography.SHA256]::Create()
            try { $key = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($pch))).Replace('-', '') }
            finally { $sha.Dispose() }
            $mutex = [Threading.Mutex]::new($false, "Local\makefw.pch.$key")
            $locked = $false
            try { $locked = $mutex.WaitOne(600000) }
            catch [Threading.AbandonedMutexException] { $locked = $true; $lock.Abandoned = $true }
            finally { if (-not $locked) { $mutex.Dispose() } }
            if (-not $locked) { throw "PCH creation lock timed out: $pch" }
            $lock.Mutexes += $mutex
        }
        $lock
    }
    catch { Unlock-MsvcPch $lock; throw }
}

function Unlock-MsvcPch {
    param($Lock)
    foreach ($mutex in $Lock.Mutexes) { $mutex.ReleaseMutex(); $mutex.Dispose() }
}

# PCH を必要なときだけ作り、作成元のソースのコンパイルを終えたら、そのソースとオブジェクトを返す。
# PCH が最新でも、作成元のソースが SourceList にあれば、UseParameters の指定でコンパイルする。
# 作成元の .obj を削除して書く処理を、PCH ごとの排他の中だけで行うためである。
# 排他の外で削除すると、同じ PCH を使う別のディレクトリの処理が「作成元の .obj がない」と判断し、
# 使用中の PCH を作り直す。
# 作成元のソースが、ほかの PCH の作成元でもある場合は、その PCH の排他も得る。
function Invoke-MsvcPchMake {
    param([string]$Pch, [string]$Source, [hashtable]$CompileParameters, [string]$CompileScript,
          [string[]]$Prefix, [ref]$DependencyPath, [string[]]$SourceList, [hashtable]$UseParameters)
    $needed = {
        $creators = Get-MsvcPchCreators ([IO.Path]::GetDirectoryName($Pch))
        $objects = @(Get-MsvcObjectPath $CompileParameters.ObjDir $Source) + @($creators.Keys | Where-Object { $creators[$_] -contains $Pch })
        @($Pch) + @($objects | ForEach-Object { $creators[$_] } | Where-Object { $_ })
    }
    $lock = $null
    $abandoned = $false
    try {
        # 排他を待つ間に、別の処理が作成元を変えることがある。得た後に、必要な排他がそろっているかを確かめる。
        while ($true) {
            $pchs = @(& $needed)
            $lock = Lock-MsvcPch $pchs
            $abandoned = $abandoned -or $lock.Abandoned
            if (-not @(& $needed | Where-Object { $pchs -notcontains $_ }).Count) { break }
            Unlock-MsvcPch $lock
            $lock = $null
        }
        $created = Invoke-MsvcPchMakeCore -Pch $Pch -Source $Source -CompileParameters $CompileParameters `
            -CompileScript $CompileScript -Prefix $Prefix -DependencyPath $DependencyPath -ForceRebuild:$abandoned
        if ($created) { return $created }
        if (Test-Path -LiteralPath "$Pch.disabled") { return }
        $creator = Get-MsvcPchCreatorSource -Pch $Pch -SourceList $SourceList -ObjDir $UseParameters.ObjDir
        if (-not $creator) { return }
        $parameters = $UseParameters.Clone()
        $parameters.ExtraFlags = $parameters.ExtraFlags.Replace('{0}', (Get-MsvcPchHeader $DependencyPath.Value))
        # 関数の戻り値へコンパイラの標準出力を混入させない。
        & $CompileScript @parameters -Sources ('"{0}"' -f $creator) -PchDependencyFile $DependencyPath.Value | Out-Host
        [pscustomobject]@{
            Source = (Resolve-Path -LiteralPath $creator).Path
            Object = Get-MsvcObjectPath $UseParameters.ObjDir $creator
            ExitCode = $LASTEXITCODE
        }
    }
    finally {
        if ($lock) { Unlock-MsvcPch $lock }
    }
}

# 計画の 1 項目 (同じ指定でコンパイルするソース) をコンパイルする。終了コードは $LASTEXITCODE に残る。
# ほかの PCH の作成元のソースは、その PCH の排他の中で 1 つずつコンパイルする (Invoke-MsvcPchMake の説明を参照)。
function Invoke-MsvcCompilePart {
    param([string]$CompileScript, [hashtable]$Parameters, [string[]]$SourceList, [string]$DependencyPath, [hashtable]$Creators)
    $isCreator = { $Creators.ContainsKey((Get-MsvcObjectPath $Parameters.ObjDir $_)) }
    foreach ($source in @($SourceList | Where-Object $isCreator)) {
        $lock = Lock-MsvcPch $Creators[(Get-MsvcObjectPath $Parameters.ObjDir $source)]
        try { & $CompileScript @Parameters -Sources ('"{0}"' -f $source) -PchDependencyFile $DependencyPath }
        finally { Unlock-MsvcPch $lock }
        if ($LASTEXITCODE -ne 0) { return }
    }
    $others = @($SourceList | Where-Object { -not (& $isCreator) } | ForEach-Object { '"{0}"' -f $_ })
    if ($others.Count) { & $CompileScript @Parameters -Sources ($others -join ' ') -PchDependencyFile $DependencyPath }
}

function Invoke-MsvcPchMakeCore {
    param([string]$Pch, [string]$Source, [hashtable]$CompileParameters, [string]$CompileScript,
          [string[]]$Prefix, [ref]$DependencyPath, [switch]$ForceRebuild)
    if (Test-Path -LiteralPath "$Pch.disabled") { $DependencyPath.Value = "$Pch.deps.json"; return }
    $utf8 = [Text.UTF8Encoding]::new($false)
    $configPath = "$Pch.json"
    $regeneratePath = "$Pch.ps1"
    $makePath = "$Pch.mk"
    $parameters = [ordered]@{}
    foreach ($key in ($CompileParameters.Keys | Sort-Object)) { $parameters[$key] = $CompileParameters[$key] }
    $parameters.DisablePch = $true
    $parameters.Sources = (Resolve-Path -LiteralPath $Source).Path
    $parameters.ObjDir = [IO.Path]::GetFullPath([IO.Path]::Combine((Get-Location).Path, $parameters.ObjDir))
    if (Test-Path -LiteralPath $configPath) {
        try {
            $previous = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            $creator = $previous.Parameters.Sources
            if (Test-Path -LiteralPath $creator) {
                $creatorPrefix = @(Get-MsvcIncludePrefix $creator)
                $matchesPrefix = $creatorPrefix.Count -ge $Prefix.Count
                for ($i = 0; $i -lt $Prefix.Count -and $matchesPrefix; $i++) {
                    $matchesPrefix = $creatorPrefix[$i] -ceq $Prefix[$i]
                }
                if ($matchesPrefix) {
                    # 作成元が別のディレクトリにある場合、その条件はここからは分からないため、前回の条件を使う。
                    if ($parameters.ObjDir -ne $previous.Parameters.ObjDir) {
                        $parameters.Condition = [string]$previous.Parameters.Condition
                    }
                    $parameters.Sources = $creator
                    $parameters.ObjDir = $previous.Parameters.ObjDir
                }
            }
        }
        catch { }
    }
    $config = [ordered]@{ Script = $CompileScript; Prefix = $Prefix; Parameters = $parameters } | ConvertTo-Json -Depth 5
    if (-not (Test-Path $configPath) -or [IO.File]::ReadAllText($configPath) -cne $config) {
        [IO.File]::WriteAllText($configPath, $config, $utf8)
    }
    $quotedConfig = $configPath.Replace("'", "''")
    $quotedPch = $Pch.Replace("'", "''")
    $regenerate = @"
`$ErrorActionPreference = 'Stop'
`$config = Get-Content -LiteralPath '$quotedConfig' -Raw -Encoding UTF8 | ConvertFrom-Json
`$parameters = @{}
foreach (`$property in `$config.Parameters.PSObject.Properties) { `$parameters[`$property.Name] = `$property.Value }
`$successful = `$false
try {
    `$originalExtra = `$parameters.ExtraFlags
    `$parameters.PchCreation = `$true
    `$code = 87
    for (`$index = `$config.Prefix.Count - 1; `$index -ge 0; `$index--) {
        `$boundary = `$config.Prefix[`$index].Substring(1, `$config.Prefix[`$index].Length - 2)
        `$parameters.ExtraFlags = [regex]::Replace(`$originalExtra, '/Yc"[^"]+"', ('/Yc"' + `$boundary + '"'))
        & `$config.Script @parameters
        `$code = `$LASTEXITCODE
        if (`$code -ne 87) { break }
    }
    if (`$code -eq 0) {
        `$dependency = Join-Path `$parameters.ObjDir ([IO.Path]::GetFileName(`$parameters.Sources) + '.json')
        `$metadata = Get-Content -LiteralPath `$dependency -Raw -Encoding UTF8 | ConvertFrom-Json
        `$metadata | Add-Member -NotePropertyName MakefwPchHeader -NotePropertyValue `$boundary -Force
        [IO.File]::WriteAllText('$quotedPch.deps.json', (`$metadata | ConvertTo-Json -Depth 20), [Text.UTF8Encoding]::new(`$false))
        `$successful = `$true
        if (`$env:MAKEFW_PCH_RESULT) {
            `$receipt = @{ Source = `$parameters.Sources; Object = (Join-Path `$parameters.ObjDir ([IO.Path]::GetFileNameWithoutExtension(`$parameters.Sources) + '.obj')) }
            [IO.File]::WriteAllText(`$env:MAKEFW_PCH_RESULT, (`$receipt | ConvertTo-Json), [Text.UTF8Encoding]::new(`$false))
        }
    }
    elseif (`$code -eq 87) {
        [IO.File]::WriteAllText('$quotedPch.disabled', 'No usable direct include boundary', [Text.UTF8Encoding]::new(`$false))
        `$code = 0
    }
}
finally {
    if (-not `$successful) { Remove-Item -LiteralPath '$quotedPch' -Force -ErrorAction SilentlyContinue }
}
exit `$code
"@
    [IO.File]::WriteAllText($regeneratePath, $regenerate, [Text.UTF8Encoding]::new($true))
    $dependency = "$Pch.deps.json"
    $headers = @()
    $metadataMissing = $true
    if (Test-Path -LiteralPath $dependency) {
        try {
            $metadata = Get-Content -LiteralPath $dependency -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if ($null -ne $metadata.Data.Includes) {
                $headers = @($metadata.Data.Includes)
                $metadataMissing = $false
            }
        }
        catch { $headers = @() }
    }
    # make のターゲットと前提条件では空白、#、$ を保護する。
    $escapeMake = { param($value) $value.Replace('\', '/').Replace('$', '$$').Replace('#', '\#').Replace(' ', '\ ') }
    $target = & $escapeMake $Pch
    $dependencies = @($configPath, $CompileScript, $PSCommandPath) + $headers
    $prerequisites = ($dependencies | ForEach-Object { & $escapeMake $_ }) -join ' '
    # recipe は Bash の単一引用符でパスを渡す。
    $shellPath = $regeneratePath.Replace("'", "'\''")
    $makeText = "SHELL := /bin/bash`n.DEFAULT_GOAL := pch`n.PHONY: pch`npch: $target`n${target}: $prerequisites`n`t@powershell -NoProfile -ExecutionPolicy Bypass -File '$shellPath'`n"
    foreach ($header in $headers) { $makeText += "`n$(& $escapeMake $header):`n" }
    [IO.File]::WriteAllText($makePath, $makeText, $utf8)
    $creatorObject = Join-Path $parameters.ObjDir ([IO.Path]::GetFileNameWithoutExtension($parameters.Sources) + '.obj')
    $makeArguments = @('--no-print-directory', '-f', $makePath, 'pch')
    $pdbMissing = $false
    if ($CompileParameters.Flags -match '/Fd:?(?:"([^"]+)"|(\S+))') {
        $pdb = if ($Matches[1]) { $Matches[1] } else { $Matches[2] }
        $pdbMissing = -not (Test-Path -LiteralPath $pdb)
    }
    if (-not (Test-Path $creatorObject) -or $pdbMissing -or $metadataMissing -or $ForceRebuild) { $makeArguments = @('-B') + $makeArguments }
    # 今回 make が実行した生成 recipe だけを通知する。日時や既存 .obj からは推測しない。
    $receiptPath = Join-Path ([IO.Path]::GetTempPath()) ('makefw-pch-' + [guid]::NewGuid().ToString('N') + '.json')
    $previousResult = $env:MAKEFW_PCH_RESULT
    try {
        $env:MAKEFW_PCH_RESULT = $receiptPath
        # 関数の戻り値へコンパイラの標準出力を混入させない。
        & make @makeArguments | Out-Host
        if ($LASTEXITCODE) { throw "PCH make failed: $Pch" }
        if (Test-Path -LiteralPath $receiptPath) {
            Get-Content -LiteralPath $receiptPath -Raw -Encoding UTF8 | ConvertFrom-Json
        }
    }
    finally {
        $env:MAKEFW_PCH_RESULT = $previousResult
        Remove-Item -LiteralPath $receiptPath -Force -ErrorAction SilentlyContinue
    }
    $DependencyPath.Value = $dependency
}
