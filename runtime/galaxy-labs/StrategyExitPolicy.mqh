#ifndef GALAXY_STRATEGY_EXIT_POLICY
#define GALAXY_STRATEGY_EXIT_POLICY
// Price distances for the traditional strategy. No account-currency conversion.
bool StrategyFixedExitValid(double target,double trigger,double locked)
{
   return MathIsValidNumber(target) && MathIsValidNumber(trigger) && MathIsValidNumber(locked) &&
      target>trigger && trigger>locked && locked>0.0;
}
double StrategyTargetPrice(bool legacy,bool buy,double entry,double distance)
{
   if(legacy) return 0.0;
   return buy?entry+distance:entry-distance;
}
bool StrategyFixedLockReady(double advance,double trigger)
{
   return MathIsValidNumber(advance) && advance>=trigger;
}
double StrategyProfitStage(double advance,double firstTrigger,double firstLock,double finalTrigger,double finalLock)
{
   if(!MathIsValidNumber(advance)) return 0.0;
   if(advance>=finalTrigger) return finalLock;
   if(advance>=firstTrigger) return firstLock;
   return 0.0;
}
double StrategyLockedPrice(bool buy,double entry,double locked)
{
   return buy?entry+locked:entry-locked;
}
bool StrategyStopImproves(bool buy,double previous,double next,double minimum,double tick)
{
   return previous<=0.0 || (buy && next>=previous+minimum-tick*0.25) ||
      (!buy && next<=previous-minimum+tick*0.25);
}
#endif
