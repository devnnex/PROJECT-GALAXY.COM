$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'NewsPolicy.mqh'))
$body=($source -split "`n" | Where-Object {$_ -notmatch '^#'}) -join "`n"
$body=$body.Replace('bool News','public static bool News').Replace('double News','public static double News')
Add-Type -TypeDefinition (@'
using System;
public static class MacroNewsPolicy {
 static bool MathIsValidNumber(double value) { return !double.IsNaN(value) && !double.IsInfinity(value); }
 static double MathCeil(double value) { return Math.Ceiling(value); }
'@+$body+'}')
$release=1800000000L
foreach($pair in @(@(-1801,$false),@(-1800,$true),@(-121,$true),@(-120,$true),@(0,$true),@(3599,$true),@(3600,$false))) {
 if([MacroNewsPolicy]::NewsGuardWindow($release+$pair[0],$release,3600) -ne $pair[1]){throw 'Traditional gate boundary'}
}
foreach($pair in @(@(-1800,-1,$false),@(-1800,0,$true),@(-1800,1,$true),@(-121,-0.01,$false),@(-120,-100,$true),@(-119,-100,$true))) {
 if([MacroNewsPolicy]::NewsMustClose($release+$pair[0],$release,$pair[1]) -ne $pair[2]){throw 'Exit boundary'}
}
foreach($pair in @(@(-61,$false),@(-60,$true),@(-59,$true),@(-58,$true),@(-57,$false),@(-1,$false),@(0,$false),@(60,$false))) {
 if([MacroNewsPolicy]::NewsSubmissionWindow($release+$pair[0],$release,2) -ne $pair[1]){throw 'Submission window'}
}
foreach($tick in @(0.01,0.1,0.25,1,2.5)) {
 foreach($ask in @(4250.0,4250.001,4250.31)) {
  $entry=[MacroNewsPolicy]::NewsRoundEntry($ask,$tick)
  if($entry -lt $ask+10-0.00000001 -or $entry -ge $ask+10+$tick+0.00000001){throw 'Upward tick normalization'}
 }
}
foreach($value in @([double]::NaN,[double]::PositiveInfinity,0,-1)) {
 if([MacroNewsPolicy]::NewsRoundEntry($value,0.01) -ne 0){throw 'Invalid quote accepted'}
}
foreach($distance in @(15.0,30.0)) {
 foreach($entry in @(4250.0,4261.5,4298.31)) {
  foreach($tick in @(0.01,0.25,2.5)) {
   $target=[MacroNewsPolicy]::NewsTargetPrice($entry,$distance,$tick)
   if($target -lt $entry+$distance-0.00000001 -or $target -ge $entry+$distance+$tick+0.00000001){throw 'Actual-fill target distance'}
  }
 }
}
if(-not [MacroNewsPolicy]::NewsExitPolicyValid(0,30,15,15,0)){throw 'Approved no-SL fixed/inherited lot policy rejected'}
if([MacroNewsPolicy]::NewsExitPolicyValid(0,30,15,15,1)){throw 'Percentage sizing without SL accepted'}
if([MacroNewsPolicy]::NewsExitPolicyValid(-1,30,15,15,0)){throw 'Negative SL accepted'}
if([MacroNewsPolicy]::NewsExitPolicyValid(0,30,0,15,0)){throw 'Missing family TP accepted'}
if([MacroNewsPolicy]::NewsExitPolicyValid(0,[double]::NaN,15,15,0)){throw 'Nonfinite TP accepted'}
Write-Output 'MQL policy: 63 actual-function gate, exit, execution-window, no-SL and actual-fill target cases passed.'
