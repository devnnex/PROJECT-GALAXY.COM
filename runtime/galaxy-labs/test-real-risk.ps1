# Compile the actual portable policy body into a test-only CLR class; no MT5 account or orders.
$ErrorActionPreference='Stop'
$policySource=[System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'RealRiskPolicy.mqh'))
$policyBody=($policySource -split "`n" | Where-Object { $_ -notmatch '^#' }) -join "`n"
$policyBody=$policyBody.Replace('bool LabsRealUsdRiskAllowed(', 'public static bool LabsRealUsdRiskAllowed(')
$policyBody=$policyBody.Replace('bool LabsRealUsdPolicyApplies(', 'public static bool LabsRealUsdPolicyApplies(')
$policyBody=$policyBody.Replace('double LabsRealUsdMinimumCapital(', 'public static double LabsRealUsdMinimumCapital(')
Add-Type -TypeDefinition (@'
using System;
public static class GalaxyRealRiskPolicy {
  static bool MathIsValidNumber(double value) { return !Double.IsNaN(value) && !Double.IsInfinity(value); }
  static double NormalizeDouble(double value,int digits) { return Math.Round(value,digits,MidpointRounding.AwayFromZero); }
  static double MathPow(double value,double exponent) { return Math.Pow(value,exponent); }
  static double MathCeil(double value) { return Math.Ceiling(value); }
'@ + $policyBody + '}')
$cases=@(
  @(11,11,6,10,2,$true),
  @(11,11,11,10,2,$true),
  @(10.99,11,6,10,2,$false),
  @(22,22,15,20,2,$true),
  @(21.99,22,15,20,2,$false),
  @(49,49,30,40,2,$true),
  @(49,49,30,45,2,$false),
  @(110,110,100,100,2,$true),
  @(11,5,6,10,2,$false),
  @(11,0,0,10,2,$false),
  @(11,11,-1,10,2,$false),
  @(11,11,6,0,2,$false),
  @(11,11,6,-1,2,$false),
  @(11,11,6,10,9,$false)
)
foreach ($case in $cases) {
  $result=[GalaxyRealRiskPolicy]::LabsRealUsdRiskAllowed($case[0],$case[1],$case[2],$case[3],$case[4])
  if ($result -ne $case[5]) { throw 'Real risk policy boundary failed' }
}
foreach ($invalid in @([double]::NaN,[double]::PositiveInfinity)) {
  foreach ($field in 0..3) {
    $values=@(40.0,40.0,6.0,10.0);$values[$field]=$invalid
    if ([GalaxyRealRiskPolicy]::LabsRealUsdRiskAllowed($values[0],$values[1],$values[2],$values[3],2)) { throw 'Nonfinite value accepted' }
  }
}
if (-not [GalaxyRealRiskPolicy]::LabsRealUsdPolicyApplies(2,'USD')) { throw 'Real USD mode not selected' }
foreach ($identity in @(@(0,'USD'),@(1,'USD'),@(2,'EUR'),@(2,''))) {
  if ([GalaxyRealRiskPolicy]::LabsRealUsdPolicyApplies($identity[0],$identity[1])) { throw 'Original policy changed for another account mode or currency' }
}
foreach($case in @(@(10,11),@(20,22),@(100,110),@(.101,.12))) {
 if([Math]::Abs([GalaxyRealRiskPolicy]::LabsRealUsdMinimumCapital($case[0],2)-$case[1]) -gt .00000001){throw 'Dynamic capital calculation'}
}
Write-Output 'Real USD policy v2: 31 actual-function mode, currency, adaptive-capital, margin and finite-value boundaries passed.'
