$p="$env:TEMP\StudentPC.ps1"
$u="https://raw.githubusercontent.com/vv-bogdanov/vv-bogdanov.github.io/main/StudentPC.ps1"
Invoke-WebRequest $u -OutFile $p
& $p