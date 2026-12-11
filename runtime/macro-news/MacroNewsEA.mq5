// Additive wrapper: a private adapter redirects real risk checks; original source is never modified/published.
bool GalaxyTradingSymbolAllowed(){return _Symbol=="XAUUSD";}
bool GalaxyCustomNewsTarget(ulong ticket,double &target);
bool OwnerAcceptLot(ENUM_ORDER_TYPE type,double lots,double price,double stop);
bool OwnerFinalEntryCheck(ENUM_ORDER_TYPE type,double lots,double price,double stop);
double GalaxyStopPrice(bool buy,double entry,double close,double advance);
string GalaxyTradeSnapshot();
bool GalaxyManagedStopPosition();
double GalaxyChooseManualLot(ENUM_ORDER_TYPE type,double price,double stop,double cap);
#define OnInit GalaxyOriginalOnInit
#define OnTick GalaxyOriginalOnTick
#define OnDeinit GalaxyOriginalOnDeinit
#include "DevnexOriginal.mqh"
#undef OnInit
#undef OnTick
#undef OnDeinit
#include "RealRiskBroker.mqh"
bool NewsOriginalRisk(double lots,double price,double stop);
bool NewsOriginalSideRisk(ENUM_ORDER_TYPE type,double lots,double price,double stop);
bool NewsExecutionAuthorized();
bool NewsOriginalMargin(double margin);
#include "NewsEngine.mqh"
#include "TradeControl.mqh"
bool newsTraditionalWasAllowed=false;
double GalaxyChooseManualLot(ENUM_ORDER_TYPE type,double price,double stop,double cap)
{
   double previous=OwnerRequestedLot;OwnerRequestedLot=cap;
   double lot=ElegirLote(type,price,stop);OwnerRequestedLot=previous;return lot;
}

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
bool NewsOriginalSideRisk(ENUM_ORDER_TYPE type,double lots,double price,double stop) { return OwnerAcceptLot(type,lots,price,stop); }
bool NewsExecutionAuthorized() { return GalaxyAutomaticAllowed(); }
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
   if(!EventSetMillisecondTimer(250)) return INIT_FAILED;
   GalaxyTradePulse(LoteDeseado,true,true);NewsPulse(magicEA,LoteDeseado,GalaxyAutomaticAllowed());
   return INIT_SUCCEEDED;
}
void OnTimer() { GalaxyTradePulse(LoteDeseado,true,true);NewsPulse(magicEA,LoteDeseado,GalaxyAutomaticAllowed()); }
void OnTradeTransaction(const MqlTradeTransaction &transaction,const MqlTradeRequest &request,const MqlTradeResult &result)
{
   if(transaction.symbol==_Symbol) NewsOnTradeTransaction(transaction);
}
void OnTick()
{
   GalaxyTradePulse(LoteDeseado,true,true);
   NewsManageOnTick();
   NewsPulse(magicEA,LoteDeseado,GalaxyAutomaticAllowed());
   bool allowed=NewsTraditionalAllowed() && GalaxyTradeEntryAllowed();
   if(allowed && !newsTraditionalWasAllowed) ultimaBarra=0;
   newsTraditionalWasAllowed=allowed;
   if(allowed) GalaxyOriginalOnTick();else GestionarStops();
}
void OnDeinit(const int reason)
{
   EventKillTimer();GalaxyOriginalOnDeinit(reason);
}
