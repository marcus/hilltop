# Puts Hilltop on Windows: irm https://hilltop.opentangle.com/windows.ps1 | iex
#
# It downloads the installer, checks it and runs it. Hilltop goes into your own
# folder, so nobody asks for an administrator, and it updates itself from then on.
# To undo it, uninstall Hilltop in Settings, under Apps. Your chats stay.
& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue' # the bar makes a download many times slower
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 # TLS 1.2
  $newest = 'https://github.com/marcus/hilltop/releases/download/windows/newest.json'
  $folder = Join-Path ([IO.Path]::GetTempPath()) ('hilltop-' + [guid]::NewGuid())
  New-Item -ItemType Directory $folder | Out-Null
  try {
    Invoke-WebRequest -UseBasicParsing $newest -OutFile "$folder\newest.json"
    $hilltop = (Get-Content -Raw "$folder\newest.json" | ConvertFrom-Json).signed | ConvertFrom-Json
    Write-Host "Downloading Hilltop $($hilltop.version)"
    $installer = "$folder\Hilltop-Setup-$($hilltop.version).exe"
    Invoke-WebRequest -UseBasicParsing $hilltop.url -OutFile $installer
    if ((Get-FileHash $installer -Algorithm SHA256).Hash -ne $hilltop.sha256) { throw 'The download is damaged. Run this again.' }
    Write-Host 'Installing it. If Windows doesn''t have Microsoft Edge WebView2 yet, that comes along and takes a few minutes.'
    $setup = Start-Process $installer '/S /OPEN' -PassThru
    $null = $setup.Handle # or its exit code is lost
    $setup.WaitForExit() # and not -Wait, which also waits for Hilltop
    if ($setup.ExitCode) { throw 'Hilltop couldn''t be installed. It needs Windows 10 or 11, in the 64-bit edition, and the internet. Restart your computer and run this again.' }
    Write-Host 'Hilltop is installed and open. It updates itself. In a new terminal, the command is hilltop.'
  } catch {
    Write-Host "$_" -ForegroundColor Red
  } finally {
    Remove-Item -Recurse -Force $folder -ErrorAction SilentlyContinue
  }
}
