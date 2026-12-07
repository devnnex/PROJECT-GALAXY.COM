#ifndef GALAXY_REAL_RISK_POLICY_MQH
#define GALAXY_REAL_RISK_POLICY_MQH

// Account-currency amounts. The caller applies this policy only to REAL + USD.
bool LabsRealUsdPolicyApplies(long accountMode,string accountCurrency)
{
   return accountMode==2 && accountCurrency=="USD";
}

double LabsRealUsdMinimumCapital(double stopLoss,int currencyDigits)
{
   if(!MathIsValidNumber(stopLoss) || stopLoss<=0 || currencyDigits<0 || currencyDigits>8) return 0;
   double scale=MathPow(10.0,currencyDigits);
   return MathCeil(stopLoss*1.10*scale-1e-8)/scale;
}

bool LabsRealUsdRiskAllowed(double equity,double freeMargin,double margin,double stopLoss,int currencyDigits)
{
   if(!MathIsValidNumber(equity) || !MathIsValidNumber(freeMargin) || !MathIsValidNumber(margin) ||
      !MathIsValidNumber(stopLoss)) return false;
   if(equity<=0.0 || freeMargin<=0.0 || margin<0.0 || stopLoss<=0.0) return false;
   // Derive capital from the actual broker-calculated loss, never from an assumed
   // contract size, fixed USD40 floor, or fixed USD10 monetary budget.
   double requiredCapital=LabsRealUsdMinimumCapital(stopLoss,currencyDigits);
   return requiredCapital>0 && equity>=requiredCapital && margin<=freeMargin;
}

#endif
