// Additive wrapper: private original source is copied unchanged, never committed.
#define OnInit GalaxyOriginalOnInit
#define OnTick GalaxyOriginalOnTick
#define OnDeinit GalaxyOriginalOnDeinit
#include "DevnexOriginal.mqh"
#undef OnInit
#undef OnTick
#undef OnDeinit
bool NewsOriginalRisk(double lots,double price,double stop);
bool NewsOriginalMargin(double margin);
#include "NewsEngine.mqh"
bool newsTraditionalWasAllowed=false;

bool NewsOriginalRisk(double lots,double price,double stop)
{
   return LoteAceptable(ORDER_TYPE_BUY,lots,price,stop);
}
bool NewsOriginalMargin(double margin)
{
   double available=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   return MathIsValidNumber(margin) && MathIsValidNumber(available) && margin>=0 && available>0 &&
      MargenLibreMaxPct>0 && MargenLibreMaxPct<=100 && margin<=available*MargenLibreMaxPct/100.0;
}
int OnInit()
{
   int result=GalaxyOriginalOnInit();
   if(result!=INIT_SUCCEEDED) return result;
   if(!EventSetTimer(1)) return INIT_FAILED;
   NewsPulse(magicEA,LoteDeseado,true);
   return INIT_SUCCEEDED;
}
void OnTimer() { NewsPulse(magicEA,LoteDeseado,true); }
void OnTradeTransaction(const MqlTradeTransaction &transaction,const MqlTradeRequest &request,const MqlTradeResult &result)
{
   if(transaction.symbol==_Symbol) NewsOnTradeTransaction(transaction);
}
void OnTick()
{
   NewsManageOnTick();
   NewsPulse(magicEA,LoteDeseado,true);
   bool allowed=NewsTraditionalAllowed();
   if(allowed && !newsTraditionalWasAllowed) ultimaBarra=0;
   newsTraditionalWasAllowed=allowed;
   if(allowed) GalaxyOriginalOnTick();else GestionarStops();
}
void OnDeinit(const int reason)
{
   EventKillTimer();GalaxyOriginalOnDeinit(reason);
}
