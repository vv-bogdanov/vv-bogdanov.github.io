# StudentPC setup script. Run in PowerShell as administrator.
$ErrorActionPreference = "Stop"
$log = Join-Path $env:ProgramData "StudentPC-setup.log"
$task = "StudentPC-Setup"
$p = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"irm https://raw.githubusercontent.com/vv-bogdanov/vv-bogdanov.github.io/main/StudentPC.ps1 -OutFile `"$env:TEMP\StudentPC.ps1`"; & `"$env:TEMP\StudentPC.ps1`"`"
  exit
}
# The detailed setup is kept in the versioned script in the repository.
$path = Join-Path $env:TEMP "StudentPC.ps1"
Invoke-WebRequest "https://raw.githubusercontent.com/vv-bogdanov/vv-bogdanov.github.io/main/StudentPC.ps1" -OutFile $path
& $path