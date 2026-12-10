$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'StrategyExitPolicy.mqh'))
$body=($source -split "`n" | Where-Object {$_ -notmatch '^#'}) -join "`n"
$body=$body.Replace('double Strategy','public static double Strategy').Replace('bool Strategy','public static bool Strategy')
Add-Type -TypeDefinition (@'
using System;
public static class FixedStrategyExit {
 static bool MathIsValidNumber(double value) { return !Double.IsNaN(value) && !Double.IsInfinity(value); }
'@ + $body + '}')
$cases=0
foreach($buy in @($true,$false)) {
 $sign=-1;if($buy){$sign=1}
 if([FixedStrategyExit]::StrategyTargetPrice($false,$buy,2500,15) -ne (2500+$sign*15)){throw 'Incorrect target'};$cases++
 if([FixedStrategyExit]::StrategyTargetPrice($true,$buy,2500,15) -ne 0){throw 'Legacy TP changed'};$cases++
 foreach($advance in @(-10.0,0.0,5.0,10.0,11.99,12.0,12.01,14.99,15.0,20.0,30.0)) {
  $expected=0;if($advance -ge 12){$expected=10}elseif($advance -ge 10){$expected=1}
  if([FixedStrategyExit]::StrategyProfitStage($advance,10,1,12,10) -ne $expected){throw 'Two-stage +10/+1 then +12/+10 policy mismatch'};$cases++
  if([FixedStrategyExit]::StrategyFixedLockReady($advance,12) -ne ($advance -ge 12)){throw 'Incorrect protection trigger'};$cases++
  if([FixedStrategyExit]::StrategyLockedPrice($buy,2500,10) -ne (2500+$sign*10)){throw 'Profit lock must remain fixed'};$cases++
 }
 $locked=2500+$sign*10
 if([FixedStrategyExit]::StrategyStopImproves($buy,$locked,$locked,.01,.01)){throw 'Repeated lock must not resubmit'};$cases++
 if([FixedStrategyExit]::StrategyStopImproves($buy,2500+$sign*11,$locked,.01,.01)){throw 'Cannot loosen an existing better stop'};$cases++
 if(-not [FixedStrategyExit]::StrategyStopImproves($buy,2500-$sign*10,$locked,.01,.01)){throw 'Initial SL must improve at trigger'};$cases++
}
if(-not [FixedStrategyExit]::StrategyFixedExitValid(15,12,10)){throw 'Defaults must be valid'};$cases++
foreach($values in @(@(12,12,10),@(15,10,12),@(15,12,0),@([double]::NaN,12,10),@(15,[double]::PositiveInfinity,10))) {
 if([FixedStrategyExit]::StrategyFixedExitValid($values[0],$values[1],$values[2])){throw 'Invalid fixed exit configuration accepted'};$cases++
}
Write-Output "Fixed exit: $cases buy/sell target, trigger, lock, monotonic stops and legacy cases passed."
