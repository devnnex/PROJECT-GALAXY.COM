$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'NewsPolicy.mqh'))
$body=($source -split "`n" | Where-Object {$_ -notmatch '^#'}) -join "`n"
$body=$body.Replace('bool News','public static bool News').Replace('double News','public static double News')
Add-Type -TypeDefinition (@'
using System;
public static class MacroNewsPolicy {
 static bool MathIsValidNumber(double value) { return !double.IsNaN(value) && !double.IsInfinity(value); }
 static double MathCeil(double value) { return Math.Ceiling(value); }
 static double MathFloor(double value) { return Math.Floor(value); }
 static double NormalizeDouble(double value,int digits) { return Math.Round(value,digits,MidpointRounding.AwayFromZero); }
'@+$body+'}')
$release=1800000000L
foreach($offset in @(-61,-60,-30,-2,-1,0,1)) {
 if([MacroNewsPolicy]::NewsFollowWindow($release+$offset,$release) -ne ($offset -ge -60 -and $offset -lt -1)){throw 'Tracking/freeze boundary'}
}
foreach($tick in @(.01,.1,.25,1,2.5)) {
 foreach($price in @(4250,4250.001,4250.31)) {
  $buy=[MacroNewsPolicy]::NewsPendingLevel($true,$price,$price+.2,$tick)
  $sell=[MacroNewsPolicy]::NewsPendingLevel($false,$price,$price+.2,$tick)
  if($buy -lt $price+.2+10-1e-8 -or $buy -ge $price+.2+10+$tick+1e-8){throw 'Buy distance and tick normalization'}
  if($sell -gt $price-10+1e-8 -or $sell -le $price-10-$tick-1e-8){throw 'Sell distance and tick normalization'}
 }
}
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
$newCases=37
foreach($pair in @(@(0,$true),@(100,$true),@(-1,$false),@([double]::NaN,$false),@([double]::PositiveInfinity,$false))) {
 if([MacroNewsPolicy]::NewsOptionalLimitValid($pair[0]) -ne $pair[1]){throw 'Optional limit configuration'};$newCases++
}
foreach($case in @(@(4250,4251,0,$true),@(4250,4300,0,$true),@(4250,4251,1,$true),@(4250,4252,1,$false),@(0,4250,0,$false),@(4251,4250,0,$false),@(4250,4251,-1,$false),@(4250,[double]::NaN,0,$false))) {
 if([MacroNewsPolicy]::NewsSpreadAllowed($case[0],$case[1],$case[2]) -ne $case[3]){throw 'Broker/custom spread mode'};$newCases++
}
foreach($case in @(@(49,10,$true),@(49,49,$true),@(49,49.01,$false),@(0,0,$false),@(49,-1,$false),@(49,[double]::NaN,$false))) {
 if([MacroNewsPolicy]::NewsBrokerMarginAllowed($case[0],$case[1]) -ne $case[2]){throw 'Native margin gate'};$newCases++
}
foreach($case in @(@(49,44),@(98,88),@(100,89.8),@(1000,897.96))) {
 $limit=[MacroNewsPolicy]::NewsCapitalLossLimit($case[0],(44.0/49.0*100.0),2)
 if([Math]::Abs($limit-$case[1]) -gt 0.0000001){throw 'Capital reference loss fraction'};$newCases++
}
foreach($case in @(@(-43.99,44,$false,$false),@(-44,44,$false,$true),@(-44.01,44,$false,$true),@(1,44,$true,$true),@(-44,0,$false,$false),@([double]::NaN,44,$false,$false))) {
 if([MacroNewsPolicy]::NewsCapitalCloseRequired($case[0],$case[1],$case[2]) -ne $case[3]){throw 'Capital closure and durable latch'};$newCases++
}
if([MacroNewsPolicy]::NewsCapitalLossLimit(0.01,(44.0/49.0*100.0),2) -ne 0){throw 'Unrepresentable loss fraction accepted'};$newCases++
foreach($distance in @(15.0,30.0)) {
 foreach($entry in @(4250.0,4261.5,4298.31)) {
  foreach($tick in @(0.01,0.25,2.5)) {
   $target=[MacroNewsPolicy]::NewsSideTarget($false,$entry,$distance,$tick)
   if($target -gt $entry-$distance+1e-8 -or $target -le $entry-$distance-$tick-1e-8){throw 'Sell actual-fill target distance'};$newCases++
  }
 }
}
Write-Output "MQL policy: $(63+$newCases) actual-function time, target, spread, margin and capital-protection cases passed."
