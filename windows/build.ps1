$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$Output = Join-Path $Root 'dist'
$Version = ((Get-Content -Raw (Join-Path $Root '../Version.xcconfig')) -split '=', 2)[1].Trim()

if (-not $env:SING_BOX_EXE) {
  throw 'Set SING_BOX_EXE to the official sing-box.exe path before building the full artifact.'
}
if (-not (Test-Path $env:SING_BOX_EXE)) { throw "sing-box executable not found: $env:SING_BOX_EXE" }

New-Item -ItemType Directory -Force $Output | Out-Null
Push-Location (Join-Path $Root 'core-cli')
try { cargo build --release --locked } finally { Pop-Location }

dotnet publish (Join-Path $Root 'Wisp.Windows/Wisp.Windows.csproj') `
  -c Release -r win-x64 --self-contained true `
  "-p:Version=$Version" -p:PublishSingleFile=true -o $Output
Copy-Item (Join-Path $Root 'core-cli/target/release/wisp-windows-core.exe') $Output -Force
Copy-Item $env:SING_BOX_EXE (Join-Path $Output 'sing-box.exe') -Force
Write-Host "Windows bundle ready: $Output"
