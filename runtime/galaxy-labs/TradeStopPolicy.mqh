#ifndef GALAXY_TRADE_STOP_POLICY
#define GALAXY_TRADE_STOP_POLICY
// Pure price policy; caller retains the strategy's BE trigger, tick rounding,
// minimum improvement, native stop-distance checks and existing TP.
double GalaxyStopPolicy(bool hold,bool buy,double entry,double close,double advance,double distance)
{
   if(hold && advance<20.0) return entry;
   return buy?MathMax(entry,close-distance):MathMin(entry,close+distance);
}
bool GalaxyCloseProfitAllowed(double net,double floating)
{
   return MathIsValidNumber(net) && MathIsValidNumber(floating) && net>0 && floating>0;
}
bool GalaxyAutomaticGate(bool account,bool ready,bool paused,bool manual,bool uncertain,bool sameBar)
{
   return account && ready && !paused && !manual && !uncertain && !sameBar;
}
bool GalaxyManualEntryGate(bool account,bool ready,bool exposure,bool uncertain,bool newsAllowed,bool sideAllowed,bool freshQuote)
{
   return account && ready && !exposure && !uncertain && newsAllowed && sideAllowed && freshQuote;
}
#endif
