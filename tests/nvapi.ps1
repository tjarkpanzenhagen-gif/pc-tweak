# CI only: builds the stand-in for NVIDIA's driver library and puts it where the real one lives.
if (-not $env:CI) { throw 'Only for throwaway CI machines.' }
$ErrorActionPreference = 'Continue'
$work = "$env:RUNNER_TEMP\nvapi"
# Sparse: only the headers in the top folder.
git clone --quiet --depth 1 --filter=blob:none --sparse https://github.com/NVIDIA/nvapi $work
$studio = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
Set-Content "$work\build.cmd" @"
call "$studio\VC\Auxiliary\Build\vcvars64.bat" >nul
cd /d "$work"
cl /nologo /LD /EHsc /D_CRT_SECURE_NO_WARNINGS /I. "$PSScriptRoot\nvapi.cpp" /Fe:"$env:SystemRoot\System32\nvapi64.dll"
"@
cmd /c "$work\build.cmd"
if ($LASTEXITCODE -ne 0) { throw 'nvapi64.dll could not be built' }
