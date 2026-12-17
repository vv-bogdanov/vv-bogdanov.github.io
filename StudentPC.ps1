# StudentPC - configure Windows Shared PC for temporary guest sessions.
# Downloads can be launched by a standard user; UAC elevation is requested automatically.

$ErrorActionPreference = "Stop"
$scriptPath = $PSCommandPath
$log = Join-Path $env:ProgramData "StudentPC-setup.log"
$taskName = "StudentPC-Setup"

$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""
    exit
}

if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne "S-1-5-18") {
    Remove-Item $log -Force -ErrorAction SilentlyContinue
    $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""
    $system = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
    Register-ScheduledTask -TaskName $taskName -Action $action -Principal $system -Force | Out-Null
    Start-ScheduledTask -TaskName $taskName
    $finished = $false
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep -Seconds 1
        if (Test-Path $log) {
            $result = Get-Content $log -Raw
            if ($result -match "^(SUCCESS|ERROR):") { $finished = $true; break }
        }
    }
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    if (-not $finished -or $result -notmatch "^SUCCESS:") {
        if ($result) { Write-Host $result -ForegroundColor Red } else { Write-Host "Setup timed out. Check $log" -ForegroundColor Red }
        exit 1
    }
    Write-Host $result -ForegroundColor Green
    exit 0
}

try {
    $namespace = "root\cimv2\mdm\dmmap"
    $filter = "ParentID='./Vendor/MSFT/Policy/Config' and InstanceID='SharedPC'"
    $config = Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -Filter $filter
    if (-not $config) {
        $config = New-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -Property @{ ParentID="./Vendor/MSFT/Policy/Config"; InstanceID="SharedPC" }
    }
    $config.AccountModel = 0
    $config.DeletionPolicy = 0
    $config.EnableAccountManager = $true
    Set-CimInstance -CimInstance $config | Out-Null
    $config = Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -Filter $filter
    $config.EnableSharedPCMode = $true
    Set-CimInstance -CimInstance $config | Out-Null
    "SUCCESS: Shared PC configured. Restart Windows. $(Get-Date -Format s)" | Set-Content -Path $log -Encoding UTF8
}
catch {
    "ERROR: $($_.Exception.Message) $(Get-Date -Format s)" | Set-Content -Path $log -Encoding UTF8
    throw
}