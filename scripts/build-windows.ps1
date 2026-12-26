# Run in an x64 VS Developer PowerShell with LLVM and the Windows SDK.
# -IrDirectory accepts the output of `make windows-ir` from a different host.
param([string]$IrDirectory, [switch]$Test, [string]$Blood = 'blood')
$ErrorActionPreference = 'Stop'
function Checked([string]$command, [string[]]$arguments) {
    $global:LASTEXITCODE = 0
    & $command @arguments
    if ($LASTEXITCODE -ne 0) { throw "$command exited $LASTEXITCODE" }
}

if ($IrDirectory) {
    $IrDirectory = (Resolve-Path -LiteralPath $IrDirectory).Path
}
Push-Location (Join-Path $PSScriptRoot '..')
try {
    New-Item -ItemType Directory -Force build | Out-Null
    if (!$IrDirectory) {
        $IrDirectory = Join-Path $PWD "build\ir-$([guid]::NewGuid())"
        Checked $Blood @('load','.')
        Checked $Blood @('build','cli.main','--target','x86_64-pc-windows-msvc','--emit-ir','-o',$IrDirectory)
    }
    $objects = @()
    foreach ($file in Get-ChildItem -LiteralPath $IrDirectory -Filter '*.ll') {
        $obj = "build\$($file.BaseName).obj"
        Checked 'clang' @('--target=x86_64-pc-windows-msvc','-Wno-override-module','-O2','-c',$file.FullName,'-o',$obj)
        $objects += $obj
    }
    if (!$objects.Count) { throw "No Windows LLVM shards found in $IrDirectory" }
    $libs = @('kernel32.lib','synchronization.lib','bcrypt.lib','ws2_32.lib','legacy_stdio_definitions.lib',
              'libcmt.lib','libucrt.lib','libvcruntime.lib','advapi32.lib','userenv.lib')
    Checked 'lld-link' (@('/out:build\casket.exe','/machine:x64','/subsystem:console','/opt:ref') + $objects + $libs)
    Checked '.\build\casket.exe' @('--version')
    if ($Test) {
        Checked 'clang-cl' @('/nologo','/MT','/W4','/O2','/Fobuild\fixture.obj','/Febuild\fixture.exe',
                             'tests\windows.c','/link','ws2_32.lib','advapi32.lib')
        & .\tests\windows.ps1 -Casket .\build\casket.exe -Fixture .\build\fixture.exe
    }
} finally { Pop-Location }
