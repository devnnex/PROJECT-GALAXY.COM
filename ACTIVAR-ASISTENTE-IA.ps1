$ErrorActionPreference = 'Stop'
$nodeCommand = Get-Command node.exe -ErrorAction SilentlyContinue
$nodePath = if ($nodeCommand) { $nodeCommand.Source } else { Join-Path $env:LOCALAPPDATA 'GALAXY-Tools/node/node.exe' }
if (-not (Test-Path -LiteralPath $nodePath)) { throw 'Necesitas Node.js 22 o superior para ejecutar la activacion.' }
Write-Host 'Activa Galaxy IA en Supabase. Las claves se introducen ocultas y no se guardan en archivos.'
Write-Host 'Access Token: https://supabase.com/dashboard/account/tokens'
Write-Host 'API key gratuita: https://openrouter.ai/settings/keys'
$secureToken = Read-Host 'Access Token de Supabase' -AsSecureString
$secureKey = Read-Host 'API key de OpenRouter' -AsSecureString
$tokenPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
$keyPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureKey)
$process = $null
try {
  $startInfo = New-Object System.Diagnostics.ProcessStartInfo
  $startInfo.FileName = $nodePath
  $startInfo.Arguments = '"' + (Join-Path $PSScriptRoot 'scripts/activate-galaxy-assistant.mjs') + '"'
  $startInfo.WorkingDirectory = $PSScriptRoot
  $startInfo.UseShellExecute = $false
  $startInfo.CreateNoWindow = $true
  $startInfo.RedirectStandardInput = $true
  $process = New-Object System.Diagnostics.Process
  $process.StartInfo = $startInfo
  [void]$process.Start()
  $credentials = @{ token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tokenPointer); openrouterKey = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($keyPointer) }
  $process.StandardInput.WriteLine(($credentials | ConvertTo-Json -Compress))
  $credentials = $null
  $process.StandardInput.Close()
  $process.WaitForExit()
  if ($process.ExitCode -ne 0) { throw 'La activacion no termino. Revisa el mensaje anterior y vuelve a ejecutar.' }
} finally {
  $credentials = $null
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenPointer)
  [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($keyPointer)
  $secureToken.Dispose()
  $secureKey.Dispose()
  if ($process) { $process.Dispose() }
}
