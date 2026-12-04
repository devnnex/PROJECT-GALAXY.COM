#ifndef GALAXY_REAL_RISK_POLICY_MQH
#define GALAXY_REAL_RISK_POLICY_MQH

// Account-currency amounts. The caller applies this policy only to REAL + USD.
bool LabsRealUsdPolicyApplies(long accountMode,string accountCurrency)
{
   return accountMode==2 && accountCurrency=="USD";
}

bool LabsRealUsdRiskAllowed(double equity,double freeMargin,double margin,double stopLoss,int currencyDigits,double marginPercent)
{
   if(!MathIsValidNumber(equity) || !MathIsValidNumber(freeMargin) || !MathIsValidNumber(margin) ||
      !MathIsValidNumber(stopLoss) || !MathIsValidNumber(marginPercent)) return false;
   if(equity<40.0 || freeMargin<=0.0 || margin<0.0 || stopLoss<0.0 ||
      currencyDigits<0 || currencyDigits>8 || marginPercent<=0.0 || marginPercent>100.0) return false;
   // Match the broker account's money precision, without increasing the budget.
   double estimatedLoss=NormalizeDouble(stopLoss,currencyDigits);
   return estimatedLoss<=10.0 && margin<=freeMargin*marginPercent/100.0;
}

#endif
