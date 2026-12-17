# StudentPC - configure Windows Shared PC for temporary guest sessions.
# Run by the LocalSystem account. Tested settings follow Microsoft's SharedPC CSP.

$ErrorActionPreference = "Stop"
$log = Join-Path $env:ProgramData "StudentPC-setup.log"

try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ($identity.User.Value -ne "S-1-5-18") {
        throw "This script must run as LocalSystem (SYSTEM)."
    }

    $namespace = "root\cimv2\mdm\dmmap"
    $filter = "ParentID='./Vendor/MSFT/Policy/Config' and InstanceID='SharedPC'"

    $config = Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -Filter $filter

    if (-not $config) {
        $config = New-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -Property @{
            ParentID   = "./Vendor/MSFT/Policy/Config"
            InstanceID = "SharedPC"
        }
    }

    # Only guest accounts; delete them immediately; enable automatic account management.
    $config.AccountModel = 0
    $config.DeletionPolicy = 0
    $config.EnableAccountManager = $true
    Set-CimInstance -CimInstance $config | Out-Null

    # Enable Shared PC mode after its prerequisite settings have been applied.
    $config = Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -Filter $filter
    $config.EnableSharedPCMode = $true
    Set-CimInstance -CimInstance $config | Out-Null

    "SUCCESS: Shared PC configured. Restart Windows. $(Get-Date -Format s)" |
        Set-Content -Path $log -Encoding UTF8
    Write-Output "SUCCESS: Shared PC configured. Restart Windows."
}
catch {
    "ERROR: $($_.Exception.Message) $(Get-Date -Format s)" |
        Set-Content -Path $log -Encoding UTF8
    throw
}