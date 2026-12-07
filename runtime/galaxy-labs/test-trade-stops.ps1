$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'TradeStopPolicy.mqh'))
$body=($source -split "`n" | Where-Object {$_ -notmatch '^#'}) -join "`n"
$body=$body.Replace('double Galaxy','public static double Galaxy').Replace('bool Galaxy','public static bool Galaxy')
Add-Type -TypeDefinition (@'
using System;
public static class GalaxyTradeStops {
 static bool MathIsValidNumber(double x) { return !Double.IsNaN(x) && !Double.IsInfinity(x); }
 static double MathMax(double x,double y) { return Math.Max(x,y); }
 static double MathMin(double x,double y) { return Math.Min(x,y); }
'@ + $body + '}')
$cases=0
foreach($buy in @($true,$false)) {
 foreach($advance in @(5.0,10.0,19.99,20.0,25.0,30.0)) {
  $close=2500.0;if($buy){$close+=$advance}else{$close-=$advance}
  $normal=2500.0;if($buy){$normal=[Math]::Max(2500.0,$close-5.0)}else{$normal=[Math]::Min(2500.0,$close+5.0)}
  $held=2500.0;if($advance -ge 20){$held=$normal}
  if([Math]::Abs([GalaxyTradeStops]::GalaxyStopPolicy($false,$buy,2500,$close,$advance,5)-$normal) -gt 0.0000001){throw 'Original trailing changed'}
  if([Math]::Abs([GalaxyTradeStops]::GalaxyStopPolicy($true,$buy,2500,$close,$advance,5)-$held) -gt 0.0000001){throw 'BE/+20 policy mismatch'}
  $cases+=2
 }
}
foreach($pair in @(@(1.0,1.0,$true),@(0.0,1.0,$false),@(-1.0,1.0,$false),@(1.0,0.0,$false),@(1.0,-1.0,$false),@([Double]::NaN,1.0,$false),@(1.0,[Double]::PositiveInfinity,$false))) {
 if([GalaxyTradeStops]::GalaxyCloseProfitAllowed($pair[0],$pair[1]) -ne $pair[2]){throw 'Profit-only gate mismatch'}
 $cases++
}
if(-not [GalaxyTradeStops]::GalaxyAutomaticGate($true,$true,$false,$false,$false,$false)){throw 'Flat account should allow automatic entries'};$cases++
foreach($index in @(0,1,2,3,4,5)){
 $flags=@($true,$true,$false,$false,$false,$false);$flags[$index]=-not $flags[$index]
 if([GalaxyTradeStops]::GalaxyAutomaticGate($flags[0],$flags[1],$flags[2],$flags[3],$flags[4],$flags[5])){throw 'Automatic/manual exclusion failed'};$cases++
}
if(-not [GalaxyTradeStops]::GalaxyManualEntryGate($true,$true,$false,$false,$true,$true,$true)){throw 'Flat manual account should be eligible even with automatic paused'};$cases++
foreach($index in @(0,1,2,3,4,5,6)){
 $flags=@($true,$true,$false,$false,$true,$true,$true);$flags[$index]=-not $flags[$index]
 if([GalaxyTradeStops]::GalaxyManualEntryGate($flags[0],$flags[1],$flags[2],$flags[3],$flags[4],$flags[5],$flags[6])){throw 'Manual admission gate failed'};$cases++
}
Write-Output "Trade control: $cases actual-function buy/sell BE, trailing, profit-only and manual/automatic exclusion cases passed."
