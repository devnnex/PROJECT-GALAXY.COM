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
#endif
