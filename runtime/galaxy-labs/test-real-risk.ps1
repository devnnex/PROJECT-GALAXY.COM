# Compile the actual portable policy body into a test-only CLR class; no MT5 account or orders.
$ErrorActionPreference='Stop'
$policySource=[System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'RealRiskPolicy.mqh'))
$policyBody=($policySource -split "`n" | Where-Object { $_ -notmatch '^#' }) -join "`n"
$policyBody=$policyBody.Replace('bool LabsRealUsdRiskAllowed(', 'public static bool LabsRealUsdRiskAllowed(')
$policyBody=$policyBody.Replace('bool LabsRealUsdPolicyApplies(', 'public static bool LabsRealUsdPolicyApplies(')
Add-Type -TypeDefinition (@'
using System;
public static class GalaxyRealRiskPolicy {
  static bool MathIsValidNumber(double value) { return !Double.IsNaN(value) && !Double.IsInfinity(value); }
  static double NormalizeDouble(double value,int digits) { return Math.Round(value,digits,MidpointRounding.AwayFromZero); }
'@ + $policyBody + '}')
$cases=@(
  @(40,40,6,10,2,50,$true),
  @(49,49,6,10,2,50,$true),
  @(1000,1000,6,10,2,50,$true),
  @(39.99,39.99,6,10,2,50,$false),
  @(39,39,6,10,2,50,$false),
  @(49,49,6,10.01,2,50,$false),
  @(1000,1000,6,20,2,50,$false),
  @(40,40,20,10,2,50,$true),
  @(40,40,20.01,10,2,50,$false),
  @(40,0,0,10,2,50,$false),
  @(40,40,-1,10,2,50,$false),
  @(40,40,6,-1,2,50,$false),
  @(40,40,6,10,9,50,$false)
)
foreach ($case in $cases) {
  $result=[GalaxyRealRiskPolicy]::LabsRealUsdRiskAllowed($case[0],$case[1],$case[2],$case[3],$case[4],$case[5])
  if ($result -ne $case[6]) { throw 'Real risk policy boundary failed' }
}
foreach ($invalid in @([double]::NaN,[double]::PositiveInfinity)) {
  foreach ($field in 0..3) {
    $values=@(40.0,40.0,6.0,10.0);$values[$field]=$invalid
    if ([GalaxyRealRiskPolicy]::LabsRealUsdRiskAllowed($values[0],$values[1],$values[2],$values[3],2,50)) { throw 'Nonfinite value accepted' }
  }
}
if (-not [GalaxyRealRiskPolicy]::LabsRealUsdPolicyApplies(2,'USD')) { throw 'Real USD mode not selected' }
foreach ($identity in @(@(0,'USD'),@(1,'USD'),@(2,'EUR'),@(2,''))) {
  if ([GalaxyRealRiskPolicy]::LabsRealUsdPolicyApplies($identity[0],$identity[1])) { throw 'Original policy changed for another account mode or currency' }
}
Write-Output 'Real USD policy: 26 mode, currency, capital, stop budget, margin and finite-value boundaries passed.'
