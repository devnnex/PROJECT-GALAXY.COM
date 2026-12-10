#ifndef GALAXY_NEWS_POLICY
#define GALAXY_NEWS_POLICY
// Pure functions: shared by the real EA and executable boundary tests.
bool NewsGuardWindow(long now,long release,int resumeSeconds)
{
   return release>0 && resumeSeconds>=0 && now>=release-1800 && now<release+resumeSeconds;
}
bool NewsMustClose(long now,long release,double estimatedNet)
{
   return now>=release-1800 && (now>=release-120 || estimatedNet>=0.0);
}
bool NewsSubmissionWindow(long now,long release,int tolerance)
{
   return tolerance>=0 && tolerance<60 && now>=release-60 && now<=release-60+tolerance && now<release;
}
double NewsRoundEntry(double ask,double tick)
{
   if(!MathIsValidNumber(ask) || !MathIsValidNumber(tick) || ask<=0 || tick<=0) return 0;
   return MathCeil((ask+10.0)/tick-1e-10)*tick;
}
bool NewsFollowWindow(long now,long release)
{
   return release>60 && now>=release-60 && now<release-1;
}
double NewsPendingLevel(bool buy,double bid,double ask,double tick)
{
   if(!MathIsValidNumber(bid) || !MathIsValidNumber(ask) || !MathIsValidNumber(tick) || bid<=0 || ask<bid || tick<=0) return 0;
   if(buy) return NewsRoundEntry(ask,tick);
   double price=MathFloor((bid-10.0)/tick+1e-10)*tick;
   return price>0?price:0;
}
double NewsSideTarget(bool buy,double entry,double distance,double tick)
{
   if(buy) return NewsTargetPrice(entry,distance,tick);
   if(!MathIsValidNumber(entry) || !MathIsValidNumber(distance) || !MathIsValidNumber(tick) || entry<=0 || distance<=0 || tick<=0) return 0;
   double result=MathFloor((entry-distance)/tick+1e-10)*tick;
   return result>0?result:0;
}
double NewsTargetPrice(double executedEntry,double distance,double tick)
{
   if(!MathIsValidNumber(executedEntry) || !MathIsValidNumber(distance) || !MathIsValidNumber(tick) ||
      executedEntry<=0 || distance<=0 || tick<=0) return 0;
   return MathCeil((executedEntry+distance)/tick-1e-10)*tick;
}
bool NewsExitPolicyValid(double stopDistance,double nfpTarget,double cpiTarget,double ppiTarget,double riskPercent)
{
   return MathIsValidNumber(stopDistance) && MathIsValidNumber(nfpTarget) &&
      MathIsValidNumber(cpiTarget) && MathIsValidNumber(ppiTarget) && MathIsValidNumber(riskPercent) &&
      stopDistance>=0 && nfpTarget>0 && cpiTarget>0 && ppiTarget>0 &&
      riskPercent>=0 && riskPercent<=100 && (stopDistance>0 || riskPercent==0);
}
bool NewsOptionalLimitValid(double limit)
{
   return MathIsValidNumber(limit) && limit>=0.0;
}
bool NewsSpreadAllowed(double bid,double ask,double customMaximum)
{
   return MathIsValidNumber(bid) && MathIsValidNumber(ask) && bid>0 && ask>=bid &&
      NewsOptionalLimitValid(customMaximum) && (customMaximum==0.0 || ask-bid<=customMaximum);
}
bool NewsBrokerMarginAllowed(double freeMargin,double requiredMargin)
{
   return MathIsValidNumber(freeMargin) && MathIsValidNumber(requiredMargin) &&
      freeMargin>0 && requiredMargin>=0 && requiredMargin<=freeMargin;
}
double NewsCapitalLossLimit(double initialEquity,double lossPercent,int currencyDigits)
{
   if(!MathIsValidNumber(initialEquity) || !MathIsValidNumber(lossPercent) || initialEquity<=0 ||
      lossPercent<=0 || lossPercent>=100 || currencyDigits<0 || currencyDigits>8) return 0;
   double limit=NormalizeDouble(initialEquity*lossPercent/100.0,currencyDigits);
   return limit>0 && limit<initialEquity?limit:0;
}
bool NewsCapitalCloseRequired(double operationNet,double lossLimit,bool alreadyTriggered)
{
   if(alreadyTriggered) return true;
   return MathIsValidNumber(operationNet) && MathIsValidNumber(lossLimit) && lossLimit>0 && operationNet<=-lossLimit;
}
#endif
