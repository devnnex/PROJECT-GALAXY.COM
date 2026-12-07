// Additive wrapper: a private adapter redirects real risk checks; original source is never modified/published.
bool OwnerAcceptLot(ENUM_ORDER_TYPE type,double lots,double price,double stop);
bool OwnerFinalEntryCheck(ENUM_ORDER_TYPE type,double lots,double price,double stop);
double GalaxyStopPrice(bool buy,double entry,double close,double advance);
string GalaxyTradeSnapshot();
#define OnInit GalaxyOriginalOnInit
#define OnTick GalaxyOriginalOnTick
#define OnDeinit GalaxyOriginalOnDeinit
#include "DevnexOriginal.mqh"
#undef OnInit
#undef OnTick
#undef OnDeinit
#include "RealRiskBroker.mqh"
bool NewsOriginalRisk(double lots,double price,double stop);
bool NewsOriginalMargin(double margin);
#include "NewsEngine.mqh"
#include "TradeControl.mqh"
bool newsTraditionalWasAllowed=false;

bool OwnerAcceptLot(ENUM_ORDER_TYPE type,double lots,double price,double stop)
{
   if(!LabsRealUsdPolicyApplies(AccountInfoInteger(ACCOUNT_TRADE_MODE),AccountInfoString(ACCOUNT_CURRENCY)))
      return LoteAceptable(type,lots,price,stop);
   return RealUsdBrokerLotAllowed(type,_Symbol,lots,price,stop,magicEA,(ulong)MathRound(DesviacionMaximaUSD/_Point));
}
bool OwnerFinalEntryCheck(ENUM_ORDER_TYPE type,double lots,double price,double stop)
{
   return GalaxyTradeEntryAllowed() && NewsTraditionalAllowed() &&
      (!LabsRealUsdPolicyApplies(AccountInfoInteger(ACCOUNT_TRADE_MODE),AccountInfoString(ACCOUNT_CURRENCY)) ||
       OwnerAcceptLot(type,lots,price,stop)) && NewsTraditionalAllowed();
}

bool NewsOriginalRisk(double lots,double price,double stop)
{
   return OwnerAcceptLot(ORDER_TYPE_BUY,lots,price,stop);
}
bool NewsOriginalMargin(double margin)
{
   double available=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   return MathIsValidNumber(margin) && MathIsValidNumber(available) && margin>=0 && available>0 &&
      MargenLibreMaxPct>0 && MargenLibreMaxPct<=100 && margin<=available*MargenLibreMaxPct/100.0;
}
int OnInit()
{
   OwnerRequestedLot=LoteDeseado;
   int result=GalaxyOriginalOnInit();
   if(result!=INIT_SUCCEEDED) return result;
   if(!EventSetTimer(1)) return INIT_FAILED;
   NewsPulse(magicEA,LoteDeseado,true);
   return INIT_SUCCEEDED;
}
void OnTimer() { GalaxyTradePulse();NewsPulse(magicEA,LoteDeseado,true); }
void OnTradeTransaction(const MqlTradeTransaction &transaction,const MqlTradeRequest &request,const MqlTradeResult &result)
{
   if(transaction.symbol==_Symbol) NewsOnTradeTransaction(transaction);
}
void OnTick()
{
   GalaxyTradePulse();
   NewsManageOnTick();
   NewsPulse(magicEA,LoteDeseado,true);
   bool allowed=NewsTraditionalAllowed() && GalaxyTradeEntryAllowed();
   if(allowed && !newsTraditionalWasAllowed) ultimaBarra=0;
   newsTraditionalWasAllowed=allowed;
   if(allowed) GalaxyOriginalOnTick();else GestionarStops();
}
void OnDeinit(const int reason)
{
   EventKillTimer();GalaxyOriginalOnDeinit(reason);
}
