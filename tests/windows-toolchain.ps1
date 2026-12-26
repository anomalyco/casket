# Pass a directory with clang.exe, lld-link.exe and the DLLs they require.
# For llvm-mingw its versioned clang and ld.lld.exe work too (see WINDOWS.md).
param([Parameter(Mandatory)][string]$Casket, [Parameter(Mandatory)][string]$Toolchain,
      [string]$Compiler = 'clang.exe', [string]$Linker = 'lld-link.exe')
$ErrorActionPreference = 'Stop'
$Casket = (Resolve-Path $Casket).Path
$Toolchain = (Resolve-Path $Toolchain).Path
$base = Join-Path $env:TEMP ("casket cc " + [guid]::NewGuid().ToString("N").Substring(0,8))
$utf8 = New-Object System.Text.UTF8Encoding $false
function Invoke-Action($roots, $argv, $name, $want) {
    $action = @{
        roots=$roots + @(@{kind='empty';name='tmp'},@{kind='output';name='out'})
        argv=$argv
        cwd=@{root='work'}
        env=@(@{name='TEMP';value=@{root='tmp'}},@{name='TMP';value=@{root='tmp'}},
              @{name='SystemRoot';value=@{text=$env:SystemRoot}})
        network='off'
    }
    $file = "$base\request.json"
    [IO.File]::WriteAllText($file,(ConvertTo-Json -InputObject $action -Compress -Depth 8),$utf8)
    $global:LASTEXITCODE = 0
    & $Casket run $file "$base\$name"
    if ($LASTEXITCODE -ne $want) { throw "$name expected $want, got $LASTEXITCODE" }
}
try {
    $src = New-Item -ItemType Directory -Path "$base\source" -Force
    [IO.File]::WriteAllText("$src\simple.c", "int main(void){return 42;}`n",$utf8)
    $tool = @{kind='read';name='tools';source=$Toolchain}
    $work = @{kind='empty';name='work'}
    $roots = @($tool, @{kind='read';name='src';source=$src.FullName}, @{kind='copy';name='work';source='src'})
    $argv = @(@{root='tools';suffix=$Compiler}, @{text='--target=x86_64-pc-windows-msvc'},
              @{text='-ffreestanding'}, @{text='-c'}, @{text='simple.c'},
              @{text='-o'}, @{root='out';suffix='simple.obj'})
    Invoke-Action $roots $argv 'compiled' 0
    Remove-Item -Recurse -Force $src.FullName
    $roots = @($tool,$work,@{kind='read';name='obj';source="$base\compiled\out"})
    $argv = @(@{root='tools';suffix=$Linker})
    if ($Linker -eq 'ld.lld.exe') { $argv += @(@{text='-flavor'},@{text='link'}) }
    $argv += @(@{text='/entry:main'},@{text='/subsystem:console'},@{text='/nodefaultlib'},
               @{root='obj';suffix='simple.obj'},@{text='/out:';root='out';suffix='result.exe'})
    Invoke-Action $roots $argv 'linked' 0
    Remove-Item -Recurse -Force "$base\compiled"
    Move-Item "$base\linked\out" "$base\moved"
    Invoke-Action @($work,@{kind='read';name='app';source="$base\moved"}) @(@{root='app';suffix='result.exe'}) 'ran' 42
    $global:LASTEXITCODE = 0
    Write-Output 'PASS: compiled C, linked PE, ran relocated executable without toolchain (exit 42)'
} finally {
    Remove-Item -Recurse -Force $base -ErrorAction SilentlyContinue
}
