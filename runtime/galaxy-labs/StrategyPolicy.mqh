#ifndef GALAXY_STRATEGY_POLICY
#define GALAXY_STRATEGY_POLICY
// Policy v1. All candle/context inputs are observations available at decision time.
double StrategyClamp(double value) {return MathMax(0,MathMin(1,value));}
int StrategySweepSide(double open,double high,double low,double bid,double levelLow,double levelHigh,double atr,double tick,int secondsLeft)
{
 if(secondsLeft<1||secondsLeft>5||!MathIsValidNumber(atr)||atr<=0||tick<=0||high<=low||bid<low||bid>high||open<low||open>high||levelLow>=levelHigh)return 0;
 double buffer=MathMax(2*tick,.05*atr),range=high-low;
 bool buy=low<=levelLow-buffer&&bid>=levelLow+buffer&&(MathMin(open,bid)-low)/range>=.60&&(bid-low)/range>=.70;
 bool sell=high>=levelHigh+buffer&&bid<=levelHigh-buffer&&(high-MathMax(open,bid))/range>=.60&&(high-bid)/range>=.70;
 return buy==sell?0:(buy?1:-1);
}
bool StrategyInitialRisk(bool buy,double entry,double stop,double deviation)
{
 double distance=buy?entry-stop:stop-entry;
 return MathIsValidNumber(entry)&&MathIsValidNumber(stop)&&MathIsValidNumber(deviation)&&entry>0&&stop>0&&deviation>=0&&distance>0&&distance+deviation<=10.000000001;
}
int StrategyRunnerPullback(double open,double high,double low,double close,double ema,double atr,int trend)
{
 if(!MathIsValidNumber(atr)||atr<=0||high<=low||ema<=0||trend==0)return 0;
 double tolerance=.15*atr;
 bool touch=low<=ema+tolerance&&high>=ema-tolerance;
 if(!touch)return 0;
 if(trend>0&&close>ema&&close>open&&(close-open)/(high-low)>=.50)return 1;
 if(trend<0&&close<ema&&close<open&&(open-close)/(high-low)>=.50)return -1;
 return 0;
}
bool StrategyRunnerRetest(bool buy,double low,double high,double close,double level,double atr,int barsSince)
{
 return MathIsValidNumber(atr)&&atr>0&&barsSince>=1&&barsSince<=3&&high>low&&low<=level+.15*atr&&high>=level-.15*atr&&(buy?close>level:close<level);
}
double StrategyProtection(bool runner,double advance,double initialR,double atr)
{
 if(!runner)return advance>=5?1:0;
 if(initialR<=0||atr<=0)return 0;
 if(advance>=2*initialR)return MathMax(initialR,advance-2*atr);
 return advance>=MathMax(initialR,2)?1:0;
}
// Components saturate at these documented v1 ratios; hard rules still apply.
double StrategySweepQuality(double wick,double reclaimATR,double levelStrength,double trendStrength,double spreadATR)
{return 35*StrategyClamp(wick/.80)+25*StrategyClamp(reclaimATR/.25)+15*StrategyClamp(levelStrength)+15*StrategyClamp(trendStrength)+10*StrategyClamp(1-spreadATR/.25);}
double StrategyRunnerQuality(double trendATR,double confirmation,double momentumATR,double roomATR,double spreadATR)
{return 30*StrategyClamp(trendATR/.5)+25*StrategyClamp(confirmation)+20*StrategyClamp(momentumATR/.8)+15*StrategyClamp(roomATR/3)+10*StrategyClamp(1-spreadATR/.25);}
#endif
