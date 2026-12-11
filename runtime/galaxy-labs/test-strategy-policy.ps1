$ErrorActionPreference='Stop'
$source=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'StrategyPolicy.mqh'))
$body=($source -split "`n" | Where-Object {$_ -notmatch '^#'}) -join "`n"
$body=$body.Replace('double Strategy','public static double Strategy').Replace('bool Strategy','public static bool Strategy').Replace('int Strategy','public static int Strategy')
Add-Type -TypeDefinition (@'
using System;
public static class LiquidityPolicy {
 static double MathMax(double a,double b){return Math.Max(a,b);} static double MathMin(double a,double b){return Math.Min(a,b);}
 static double MathAbs(double a){return Math.Abs(a);} static double MathFloor(double a){return Math.Floor(a);} static double MathCeil(double a){return Math.Ceiling(a);}
 static bool MathIsValidNumber(double a){return !double.IsNaN(a)&&!double.IsInfinity(a);}
'@ + $body + '}')
$cases=0
foreach($seconds in @(1,2,3,4,5)){
 if([LiquidityPolicy]::StrategySweepSide(2500,2500.2,2498,2500,2499,2504,2,.01,$seconds) -ne 1){throw 'Buy sweep pre-close rejected'};$cases++
 if([LiquidityPolicy]::StrategySweepSide(2500,2502,2499.8,2500,2496,2501,2,.01,$seconds) -ne -1){throw 'Sell sweep pre-close rejected'};$cases++
}
foreach($seconds in @(-1,0,6,100,300)){
 if([LiquidityPolicy]::StrategySweepSide(2500,2500.2,2498,2500,2499,2504,2,.01,$seconds) -ne 0){throw 'Sweep outside pre-close window'};$cases++
}
if([LiquidityPolicy]::StrategySweepSide(2500,2500,2500,2500,2499,2501,2,.01,3) -ne 0){throw 'Zero range accepted'};$cases++
if([LiquidityPolicy]::StrategySweepSide(2500,2500.2,2498,2500,2499,2504,[double]::NaN,.01,3) -ne 0){throw 'Missing ATR accepted'};$cases++
foreach($buy in @($true,$false)){
 $sign=1;if(-not $buy){$sign=-1}
 if(-not [LiquidityPolicy]::StrategyInitialRisk($buy,2500,2500-$sign*9.7,.3)){throw 'Exact SL10 including deviation rejected'};$cases++
 if([LiquidityPolicy]::StrategyInitialRisk($buy,2500,2500-$sign*9.71,.3)){throw 'SL beyond10 accepted'};$cases++
 if([LiquidityPolicy]::StrategyInitialRisk($buy,2500,2500+$sign,.3)){throw 'Wrong-side stop accepted'};$cases++
}
if([LiquidityPolicy]::StrategyRunnerPullback(2500,2502,2499.9,2501.6,2500,2,1) -ne 1){throw 'Closed bullish pullback rejected'};$cases++
if([LiquidityPolicy]::StrategyRunnerPullback(2500,2500.1,2498,2498.4,2500,2,-1) -ne -1){throw 'Closed bearish pullback rejected'};$cases++
if([LiquidityPolicy]::StrategyRunnerPullback(2500,2502,2499.9,2501.6,2500,2,0) -ne 0){throw 'Missing trend accepted'};$cases++
foreach($bars in @(1,2,3)){if(-not [LiquidityPolicy]::StrategyRunnerRetest($true,2499.9,2502,2501,2500,2,$bars)){throw 'Valid retest rejected'};$cases++}
if([LiquidityPolicy]::StrategyRunnerRetest($true,2499.9,2502,2501,2500,2,4)){throw 'Expired retest accepted'};$cases++
if([LiquidityPolicy]::StrategyProtection($false,4.99,3,1) -ne 0 -or [LiquidityPolicy]::StrategyProtection($false,5,3,1) -ne 1){throw 'Sweep protection boundary'};$cases+=2
if([LiquidityPolicy]::StrategyProtection($true,3,3,1) -ne 1 -or [LiquidityPolicy]::StrategyProtection($true,6,3,1) -ne 4){throw 'Runner R protection'};$cases+=2
if([LiquidityPolicy]::StrategySweepQuality(0,0,0,0,.25) -ne 0 -or [LiquidityPolicy]::StrategySweepQuality(.8,.25,1,1,0) -ne 100){throw 'Sweep quality endpoints'};$cases+=2
if([LiquidityPolicy]::StrategySweepQuality(4,20,10,10,0) -ne 100 -or [LiquidityPolicy]::StrategySweepQuality(-1,-1,-1,-1,10) -ne 0){throw 'Sweep quality saturation'};$cases+=2
if([LiquidityPolicy]::StrategyRunnerQuality(0,0,0,0,.25) -ne 0 -or [LiquidityPolicy]::StrategyRunnerQuality(.5,1,.8,3,0) -ne 100){throw 'Runner quality endpoints'};$cases+=2
if([LiquidityPolicy]::StrategyRunnerQuality(20,20,20,20,0) -ne 100 -or [LiquidityPolicy]::StrategyRunnerQuality(-1,-1,-1,-1,10) -ne 0){throw 'Runner quality saturation'};$cases+=2
Write-Output "Liquidity actual policy: $cases assertions passed."
