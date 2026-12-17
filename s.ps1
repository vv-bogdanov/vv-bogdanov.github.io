# StudentPC - configure Windows Shared PC for temporary guest sessions.
$scriptVersion = "1.0.7"
Write-Host "Student PC Setup v$scriptVersion" -ForegroundColor Cyan
# Requests elevation, then performs configuration as SYSTEM and records detailed diagnostics.

$ErrorActionPreference = "Stop"
$scriptPath = $PSCommandPath
if (-not $scriptPath) {
    $scriptPath = Join-Path $env:TEMP "StudentPC-setup.ps1"
    Set-Content -LiteralPath $scriptPath -Value $MyInvocation.MyCommand.Definition -Encoding UTF8
}
$log = Join-Path $env:ProgramData "StudentPC-setup.log"
$taskName = "StudentPC-Setup"

function Write-Log {
    param([string]$Message)
    $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff')  $Message"
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
}

function Write-Failure {
    param($ErrorRecord)
    Write-Log "ERROR: $($ErrorRecord.Exception.Message)"
    Write-Log "Exception type: $($ErrorRecord.Exception.GetType().FullName)"
    Write-Log "HRESULT: $($ErrorRecord.Exception.HResult) (0x$('{0:X8}' -f $ErrorRecord.Exception.HResult))"
    Write-Log "Category: $($ErrorRecord.CategoryInfo)"
    Write-Log "At: $($ErrorRecord.InvocationInfo.PositionMessage)"
    if ($ErrorRecord.Exception.InnerException) {
        Write-Log "Inner exception: $($ErrorRecord.Exception.InnerException.ToString())"
    }
    Write-Log "Full exception:"
    foreach ($line in ($ErrorRecord.ToString() -split "`r?`n")) {
        Write-Log "  $line"
    }
    Add-Content -LiteralPath $log -Value "ERROR: Setup failed. See details above." -Encoding UTF8
}

$principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Start-Process powershell.exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""
    return
}

if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne "S-1-5-18") {
    Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue
    try {
        Write-Log "Starting setup. Script version: $scriptVersion. Windows: $([Environment]::OSVersion.VersionString)"
        Write-Log "Creating temporary scheduled task to run configuration as SYSTEM."
        $action = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""
        $system = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
        Register-ScheduledTask -TaskName $taskName -Action $action -Principal $system -Force | Out-Null
        Start-ScheduledTask -TaskName $taskName
        $finished = $false
        for ($i = 0; $i -lt 90; $i++) {
            Start-Sleep -Seconds 1
            if (Test-Path -LiteralPath $log) {
                $result = Get-Content -LiteralPath $log -Raw
                if ($result -match "(?m)^(SUCCESS|ERROR):") { $finished = $true; break }
            }
        }
        if (-not $finished) {
            Write-Log "ERROR: Timed out waiting for SYSTEM task after 90 seconds."
            $result = Get-Content -LiteralPath $log -Raw -ErrorAction SilentlyContinue
        }
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        Write-Host ""
        if ($result) { Write-Host $result }
        Write-Host "Log file: $log"
        if (-not $finished -or $result -notmatch "(?m)^SUCCESS:") {
            Read-Host "Настройка не прошла. Нажми Enter для закрытия"
            return
        }
        Read-Host "Проверка завершена. Нажми Enter для возврата в PowerShell"
        return
    }
    catch {
        Write-Failure $_
        Write-Host (Get-Content -LiteralPath $log -Raw -ErrorAction SilentlyContinue) -ForegroundColor Red
        Write-Host "Log file: $log"
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        Read-Host "Ошибка настройки. Нажми Enter для возврата в PowerShell"
        return
    }
}

try {
    Write-Log "Running as SYSTEM."
    $namespace = "root\cimv2\mdm\dmmap"
    $filter = "ParentID='./Vendor/MSFT/Policy/Config' and InstanceID='SharedPC'"

    Write-Log "Connecting to WMI namespace: $namespace"
    # Enumerate instances and match keys locally to avoid missing an existing instance due to WMI filter quirks.
    $config = Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC |
        Where-Object { $_.ParentID -eq "./Vendor/MSFT/Policy/Config" -and $_.InstanceID -eq "SharedPC" } |
        Select-Object -First 1

    if (-not $config) {
        Write-Log "SharedPC instance not found; creating it."
        try {
            $config = New-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -Property @{
                ParentID = "./Vendor/MSFT/Policy/Config"
                InstanceID = "SharedPC"
            } -ErrorAction Stop
            Write-Log "SharedPC instance created."
        }
        catch {
            # Another run or Windows provisioning may have created it between lookup and creation.
            $createError = $_
            Write-Log "Create returned: $($createError.Exception.Message). Checking whether the instance now exists."
            $instances = @(Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -ErrorAction Stop)
            $config = $instances |
                Where-Object { $_.ParentID -eq "./Vendor/MSFT/Policy/Config" -and $_.InstanceID -eq "SharedPC" } |
                Select-Object -First 1
            if (-not $config -and $instances.Count -eq 1) {
                # Some Windows builds expose the singleton with normalized key values.
                $config = $instances[0]
                Write-Log "Using the only existing MDM_SharedPC instance; reported keys: ParentID='$($config.ParentID)', InstanceID='$($config.InstanceID)'."
            }
            if (-not $config -and $createError.Exception.Message -match "already exists|resource.*exist") {
                throw "Windows reports that SharedPC already exists, but WMI cannot read the existing instance. Check MDM_SharedPC provider access. Original error: $($createError.Exception.Message)"
            }
            if (-not $config) { throw }
            Write-Log "Existing SharedPC instance found after create returned already-exists; continuing."
        }
    } else {
        Write-Log "Existing SharedPC instance found; reusing it."
    }

    Write-Log "Applying all SharedPC settings in one update."
    Write-Log "OS details: $((Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version, BuildNumber, OSArchitecture | Format-List | Out-String).Trim())"
    Write-Log "Current identity: $([Security.Principal.WindowsIdentity]::GetCurrent().Name)"
    Write-Log "Target instance keys: ParentID='$($config.ParentID)', InstanceID='$($config.InstanceID)'"
    foreach ($propertyName in @("AccountModel", "DeletionPolicy", "EnableAccountManager", "EnableSharedPCMode")) {
        $property = $config.CimInstanceProperties[$propertyName]
        if ($property) { Write-Log "Before update $propertyName = '$($property.Value)' (type: $($property.CimType))" }
        else { Write-Log "Before update: property '$propertyName' is missing from the instance." }
    }
    # Set the desired SharedPC policy values before committing the instance.
    $config.AccountModel = 0
    $config.DeletionPolicy = 0
    $config.EnableAccountManager = $true
    $config.EnableSharedPCMode = $true

    $updateSucceeded = $false
    for ($attempt = 1; $attempt -le 5; $attempt++) {
        try {
            if ($attempt -gt 1) {
                Write-Log "Retrying SharedPC update, attempt $attempt of 5."
                Start-Sleep -Seconds (2 * ($attempt - 1))
                $instances = @(Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -ErrorAction Stop)
                $freshConfig = $instances |
                    Where-Object { $_.ParentID -eq "./Vendor/MSFT/Policy/Config" -and $_.InstanceID -eq "SharedPC" } |
                    Select-Object -First 1
                if (-not $freshConfig -and $instances.Count -eq 1) { $freshConfig = $instances[0] }
                if (-not $freshConfig) { throw "SharedPC instance is not available for retry." }
                $config = $freshConfig
            }

            $config.AccountModel = 0
            $config.DeletionPolicy = 0
            $config.EnableAccountManager = $true
            $config.EnableSharedPCMode = $true
            $updated = Set-CimInstance -CimInstance $config -ErrorAction Stop
            Write-Log "Set-CimInstance completed on attempt $attempt. Waiting for provider read-back."
            $updateSucceeded = $true
            break
        }
        catch {
            Write-Log "Set-CimInstance attempt $attempt failed: $($_.Exception.Message)"
            if ($attempt -eq 5) {
                $setError = $_
                Write-Log "All update attempts failed. Collecting extended diagnostics."
                Write-Log "ErrorRecord details: $($setError | Format-List * -Force | Out-String)"
                $exception = $setError.Exception
                $depth = 0
                while ($exception -and $depth -lt 6) {
                    Write-Log "Exception[$depth]: $($exception.GetType().FullName)"
                    Write-Log "Exception[$depth] message: $($exception.Message)"
                    Write-Log "Exception[$depth] HRESULT: $($exception.HResult) (0x$('{0:X8}' -f $exception.HResult))"
                    Write-Log "Exception[$depth] full: $($exception.ToString())"
                    if ($exception.ErrorData) {
                        Write-Log "Exception[$depth] ErrorData: $($exception.ErrorData | Format-List * -Force | Out-String)"
                    }
                    if ($exception.StatusCode) { Write-Log "Exception[$depth] StatusCode: $($exception.StatusCode)" }
                    if ($exception.NativeErrorCode) { Write-Log "Exception[$depth] NativeErrorCode: $($exception.NativeErrorCode)" }
                    $exception = $exception.InnerException
                    $depth++
                }
                try {
                    $fresh = Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -ErrorAction Stop
                    Write-Log "Provider state after failed update: $($fresh | Format-List * -Force | Out-String)"
                }
                catch {
                    Write-Log "Provider read after failed update also failed: $($_.Exception.ToString())"
                }
                throw
            }
        }
    }
    if (-not $updateSucceeded) { throw "SharedPC update did not complete." }

    $verified = $null
    for ($attempt = 1; $attempt -le 30; $attempt++) {
        $instances = @(Get-CimInstance -Namespace $namespace -ClassName MDM_SharedPC -ErrorAction Stop)
        $verified = $instances |
            Where-Object { $_.ParentID -eq "./Vendor/MSFT/Policy/Config" -and $_.InstanceID -eq "SharedPC" } |
            Select-Object -First 1
        if (-not $verified -and $instances.Count -eq 1) {
            $verified = $instances[0]
            Write-Log "Read-back: using sole provider instance; ParentID='$($verified.ParentID)', InstanceID='$($verified.InstanceID)'."
        }
        if ($verified) {
            if ($verified.AccountModel -eq 0 -and $verified.DeletionPolicy -eq 0 -and
                [bool]$verified.EnableAccountManager -and [bool]$verified.EnableSharedPCMode) { break }
        }
        Start-Sleep -Seconds 1
    }

    if (-not $verified) {
        $keys = ($instances | ForEach-Object { "ParentID='$($_.ParentID)', InstanceID='$($_.InstanceID)'" }) -join "; "
        throw "Verification failed: MDM_SharedPC was not returned after update. Provider instances: $($instances.Count). Keys: $keys"
    }

    $checks = @(
        @{ Name = "AccountModel"; Expected = 0; Actual = $verified.AccountModel },
        @{ Name = "DeletionPolicy"; Expected = 0; Actual = $verified.DeletionPolicy },
        @{ Name = "EnableAccountManager"; Expected = $true; Actual = [bool]$verified.EnableAccountManager },
        @{ Name = "EnableSharedPCMode"; Expected = $true; Actual = [bool]$verified.EnableSharedPCMode }
    )
    foreach ($check in $checks) {
        Write-Log "VERIFY $($check.Name): actual=$($check.Actual), expected=$($check.Expected)"
        if ($check.Actual -ne $check.Expected) { throw "Verification failed for $($check.Name): expected $($check.Expected), got $($check.Actual)." }
    }
    "SUCCESS: All SharedPC settings verified. Restart Windows." | Add-Content -LiteralPath $log -Encoding UTF8
}
catch {
    Write-Failure $_
    exit 1
}