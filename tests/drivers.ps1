# CI only: builds stand-ins for NVIDIA's and AMD's driver libraries and puts them where the real ones live.
if (-not $env:CI) { throw 'Only for throwaway CI machines.' }
$ErrorActionPreference = 'Continue'
$work = "$env:RUNNER_TEMP\drivers"
# Sparse: only the folders with the headers.
git clone --quiet --depth 1 --filter=blob:none --sparse https://github.com/NVIDIA/nvapi "$work\nvapi"
git clone --quiet --depth 1 --filter=blob:none --sparse https://github.com/GPUOpen-LibrariesAndSDKs/ADLX "$work\adlx"
git -C "$work\adlx" sparse-checkout set SDK/Include
$studio = & "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -property installationPath
Set-Content "$work\build.cmd" @"
call "$studio\VC\Auxiliary\Build\vcvars64.bat" >nul
cd /d "$work"
cl /nologo /LD /EHsc /D_CRT_SECURE_NO_WARNINGS /Invapi "$PSScriptRoot\nvapi.cpp" /Fe:"$env:SystemRoot\System32\nvapi64.dll" || exit 1
cl /nologo /LD /D_CRT_SECURE_NO_WARNINGS /Iadlx\SDK\Include "$PSScriptRoot\adlx.c" /Fe:"$env:SystemRoot\System32\amdadlx64.dll" || exit 1
"@
cmd /c "$work\build.cmd"
if ($LASTEXITCODE -ne 0) { throw 'driver stand-ins could not be built' }
