#ifndef GALAXY_MANUAL_TRADE
#define GALAXY_MANUAL_TRADE
input ulong GalaxyManualMagic=97260102;
double galaxyConfiguredLot=0,galaxyLastVolume=0;
ulong galaxyLastTicket=0;
bool galaxyAccountAuto=false,galaxyAccountManual=false,galaxyAutoPaused=false;
bool galaxyManualExposure=false,galaxyManualUncertain=false,galaxyHadManual=false;
bool GalaxyEntryUncertain()
{
 bool uncertain=galaxyManualUncertain;
#ifdef GALAXY_LIQUIDITY_RUNTIME
 uncertain=uncertain||StrategyEntryUncertain();
#endif
 return uncertain;
}
#include "ManualIntent.mqh"
bool GalaxyManualMagicValid() { return GalaxyManualMagic>0 && GalaxyManualMagic!=magicEA && GalaxyManualMagic!=NewsMagicNumber; }
bool GalaxyManagedStopPosition()
{
   ulong magic=(ulong)PositionGetInteger(POSITION_MAGIC);
   bool restoring=galaxyIntentExplicit&&galaxyManualUncertain&&!galaxyIntentSeen&&magic==GalaxyManualMagic&&
      (PositionGetString(POSITION_COMMENT)==galaxyIntentTag||(galaxyIntentPosition>0&&(ulong)PositionGetInteger(POSITION_IDENTIFIER)==galaxyIntentPosition));
   return !restoring && !GalaxyOverrideStopsSelected() && PositionGetString(POSITION_SYMBOL)==_Symbol && (magic==magicEA || (GalaxyManualMagicValid() && magic==GalaxyManualMagic));
}
bool GalaxyConfirmManualReceipt(string result,double volume,ulong ticket)
{
   bool saved=GalaxyPersistManualReceipt(result,volume,ticket);
   if(galaxyCloseRequest==""||galaxyCloseRequest==galaxyIntentRequest){galaxyCloseRequest=galaxyIntentRequest;galaxyCloseResult=result;galaxyLastVolume=volume;galaxyLastTicket=ticket;}
   return saved;
}
void GalaxyClearIntent()
{
   if(FileDelete(GalaxyIntentFile(),FILE_COMMON)) { galaxyManualUncertain=false;galaxyIntentTag="";galaxyIntentSeen=false; }
}
void GalaxyManualRefresh()
{
   if(!galaxyIntentLoaded)
   {
      galaxyIntentLoaded=true;
      if(FileIsExist(GalaxyIntentFile(),FILE_COMMON))
      {
         galaxyManualUncertain=true;
         GalaxyLoadIntent();
      }
   }
   if(!TerminalInfoInteger(TERMINAL_CONNECTED))return;
   bool own=false;double ownVolume=0;ulong ownTicket=0;galaxyManualExposure=false;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      if(PositionGetTicket(i)==0) continue;ulong magic=(ulong)PositionGetInteger(POSITION_MAGIC);
      if(magic==GalaxyManualMagic){own=true;if(PositionGetString(POSITION_SYMBOL)==_Symbol&&(PositionGetString(POSITION_COMMENT)==galaxyIntentTag||(galaxyIntentPosition>0&&(ulong)PositionGetInteger(POSITION_IDENTIFIER)==galaxyIntentPosition))){ownVolume=PositionGetDouble(POSITION_VOLUME);ownTicket=(ulong)PositionGetInteger(POSITION_TICKET);}}
      bool automaticMagic=magic==magicEA||magic==NewsMagicNumber;
#ifdef GALAXY_LIQUIDITY_RUNTIME
      automaticMagic=automaticMagic||StrategyMagicOwned(magic);
#endif
      if(!automaticMagic) galaxyManualExposure=true;
   }
   for(int i=OrdersTotal()-1;i>=0;i--)
   {
      if(OrderGetTicket(i)==0) continue;ulong magic=(ulong)OrderGetInteger(ORDER_MAGIC);
      if(magic==GalaxyManualMagic) own=true;
      bool automaticMagic=magic==magicEA||magic==NewsMagicNumber;
#ifdef GALAXY_LIQUIDITY_RUNTIME
      automaticMagic=automaticMagic||StrategyMagicOwned(magic);
#endif
      if(!automaticMagic) galaxyManualExposure=true;
   }
   if(galaxyManualUncertain&&ownTicket>0&&GalaxyRestoreIntentPosition(ownTicket)&&!galaxyIntentReceiptConfirmed)galaxyIntentReceiptConfirmed=GalaxyConfirmManualReceipt("OPENED",ownVolume,ownTicket);
   if(galaxyManualUncertain && !own && galaxyIntentSeen && galaxyIntentReceiptConfirmed) GalaxyClearIntent();
   static long reconciled=0;long now=(long)TimeGMT();
   if(galaxyManualUncertain && !own && (!galaxyIntentSeen || !galaxyIntentReceiptConfirmed) && galaxyIntentTag!="" && now!=reconciled)
   {
      reconciled=now;
      if((long)TimeTradeServer()>galaxyIntentTime+5 && HistorySelect((datetime)MathMax(0,galaxyIntentTime-60),TimeTradeServer()+60))
         for(int i=HistoryOrdersTotal()-1;i>=0;i--)
         {
            ulong ticket=HistoryOrderGetTicket(i);
            if((ulong)HistoryOrderGetInteger(ticket,ORDER_MAGIC)!=GalaxyManualMagic || HistoryOrderGetString(ticket,ORDER_SYMBOL)!=_Symbol || HistoryOrderGetString(ticket,ORDER_COMMENT)!=galaxyIntentTag) continue;
            long state=HistoryOrderGetInteger(ticket,ORDER_STATE);
            if(state==ORDER_STATE_FILLED || state==ORDER_STATE_REJECTED || state==ORDER_STATE_CANCELED || state==ORDER_STATE_EXPIRED)
            {
               double filled=HistoryOrderGetDouble(ticket,ORDER_VOLUME_INITIAL)-HistoryOrderGetDouble(ticket,ORDER_VOLUME_CURRENT);
               galaxyIntentReceiptConfirmed=GalaxyConfirmManualReceipt(filled>0?"OPENED":"ORDER_REJECTED",MathMax(0,filled),filled>0?ticket:0);if(galaxyIntentReceiptConfirmed)GalaxyClearIntent();break;
            }
         }
   }
   bool manual=galaxyManualExposure || galaxyManualUncertain;
   if(galaxyHadManual && !manual) galaxyManualCloseBar=iTime(_Symbol,PERIOD_M5,0);
   galaxyHadManual=manual;
}
bool GalaxyAutomaticAllowed()
{
   return GalaxyAutomaticGate(galaxyAccountAuto,GalaxyControlFresh(),galaxyAutoPaused,galaxyManualExposure,galaxyManualUncertain,galaxyManualCloseBar==iTime(_Symbol,PERIOD_M5,0));
}
bool GalaxyManualQuote(MqlTick &quote)
{
   return SymbolInfoTick(_Symbol,quote) && quote.bid>0 && quote.ask>=quote.bid && MathAbs((double)((long)TimeTradeServer()-(long)quote.time))<=3;
}
bool GalaxyCanOpen(bool buy)
{
   MqlTick quote;
   return GalaxyManualEntryGate(galaxyAccountManual && GalaxyManualMagicValid(),GalaxyControlFresh(),PositionsTotal()>0 || OrdersTotal()>0,GalaxyEntryUncertain(),NewsTraditionalAllowed(),HorarioYPermisos(buy),GalaxyManualQuote(quote)) &&
      galaxyConfiguredLot>0 &&
      (SpreadMaximoUSD<=0 || quote.ask-quote.bid<=SpreadMaximoUSD);
}
void GalaxyCancelAutomaticPending()
{
   static long last=0;long now=(long)TimeGMT();if(now==last || (!galaxyAutoPaused && !galaxyManualExposure && !galaxyManualUncertain && GalaxyControlFresh()))return;last=now;
   CTrade cancel;cancel.SetAsyncMode(false);
   for(int i=OrdersTotal()-1;i>=0;i--)
   {
      ulong ticket=OrderGetTicket(i);if(ticket==0 || OrderGetString(ORDER_SYMBOL)!=_Symbol)continue;
      ulong magic=(ulong)OrderGetInteger(ORDER_MAGIC);if(magic==magicEA || magic==NewsMagicNumber)cancel.OrderDelete(ticket);
   }
}
string GalaxyAutomationState()
{
   if(GalaxyEntryUncertain() && !galaxyManualExposure)return "VERIFYING";
   if(galaxyManualExposure)return "MANUAL";
   if(galaxyAutoPaused)return "PAUSED";
   if(!galaxyAccountAuto)return "ACCOUNT_PAUSED";
   if(!GalaxyControlFresh())return "VERIFYING";
   if(!NewsTraditionalAllowed())return "NEWS";
   return "AUTO";
}
string GalaxyManualSubmit(string request,string action,double cap,long expiry,bool explicitLot=false,double requestedSL=-1,double requestedTP=-1,double requestedTrail=-1)
{
   bool buy=action=="BUY";if(action!="BUY" && action!="SELL")return "ORDER_REJECTED";
   if(PositionsTotal()>0 || OrdersTotal()>0 || GalaxyEntryUncertain())return "EXPOSURE_EXISTS";
   if(!galaxyAccountManual || !GalaxyManualMagicValid() || !HorarioYPermisos(buy))return "TRADING_UNAVAILABLE";
   if(!NewsTraditionalAllowed())return "NEWS_BLOCKED";
   if(!MathIsValidNumber(cap) || cap<=0 || cap>1000000 || (!explicitLot&&MathAbs(cap-galaxyConfiguredLot)>1e-8))return "LOT_CHANGED";
   MqlTick quote;if(!GalaxyManualQuote(quote))return "QUOTE_UNAVAILABLE";
   if(SpreadMaximoUSD>0 && quote.ask-quote.bid>SpreadMaximoUSD)return "RISK_REJECTED";
   ENUM_ORDER_TYPE type=buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL;
   double price=buy?quote.ask:quote.bid;
   double distance=explicitLot&&requestedSL>0?requestedSL:StopInicialPips*TamanoPipOro;
   double stop=PrecioAlTick(buy?price-distance:price+distance,buy);
   if(distance<=0 || stop<=0 || !StopPermitido(buy,stop,quote))return "RISK_REJECTED";
   double lots=GalaxyChooseManualLot(type,price,stop,cap);
   if(lots<=0 || lots>cap+1e-8 || (explicitLot&&MathAbs(lots-cap)>1e-8) || !RealUsdBrokerOrderCheck(type,_Symbol,lots,price,stop,GalaxyManualMagic,(ulong)MathRound(DesviacionMaximaUSD/_Point)))return "RISK_REJECTED";
   // Durable intent also blocks automatic entries if a synchronous send times out.
   galaxyIntentRequest=request;galaxyIntentTag="GM:"+StringSubstr(request,0,28);galaxyIntentTime=(long)TimeTradeServer();galaxyManualUncertain=true;galaxyIntentLoaded=true;
   galaxyIntentExplicit=explicitLot;galaxyIntentSL=requestedSL;galaxyIntentTP=requestedTP;galaxyIntentTrail=requestedTrail;galaxyIntentPosition=0;galaxyIntentAppliedEntry=0;galaxyIntentSettingsValid=true;galaxyIntentReceiptConfirmed=false;
   if(!GalaxySaveIntent(false))return "ORDER_REJECTED";
   if((long)TimeGMT()>expiry) { GalaxyClearIntent();return "EXPIRED"; }
   MqlTick latest;if(!GalaxyManualQuote(latest) || MathAbs((buy?latest.ask:latest.bid)-price)>DesviacionMaximaUSD) { GalaxyClearIntent();return "QUOTE_UNAVAILABLE"; }
   if(PositionsTotal()>0 || OrdersTotal()>0 || !NewsTraditionalAllowed() || !galaxyAccountManual) { GalaxyClearIntent();return "EXPOSURE_EXISTS"; }
   CTrade entry;entry.SetAsyncMode(false);entry.SetExpertMagicNumber(GalaxyManualMagic);entry.SetTypeFillingBySymbol(_Symbol);
   entry.SetDeviationInPoints((ulong)MathRound(DesviacionMaximaUSD/_Point));
   double target=explicitLot&&requestedTP>0?(buy?price+requestedTP:price-requestedTP):0;
   bool sent=buy?entry.Buy(lots,_Symbol,price,stop,target,galaxyIntentTag):entry.Sell(lots,_Symbol,price,stop,target,galaxyIntentTag);
   uint result=entry.ResultRetcode();
   if(sent && (result==TRADE_RETCODE_DONE || result==TRADE_RETCODE_DONE_PARTIAL) && entry.ResultDeal()>0 && HistoryDealSelect(entry.ResultDeal()) &&
      (ulong)HistoryDealGetInteger(entry.ResultDeal(),DEAL_MAGIC)==GalaxyManualMagic && HistoryDealGetString(entry.ResultDeal(),DEAL_SYMBOL)==_Symbol)
   {
      galaxyLastVolume=HistoryDealGetDouble(entry.ResultDeal(),DEAL_VOLUME);galaxyLastTicket=(ulong)HistoryDealGetInteger(entry.ResultDeal(),DEAL_ORDER);
      galaxyIntentPosition=(ulong)HistoryDealGetInteger(entry.ResultDeal(),DEAL_POSITION_ID);GalaxySaveIntent(false);
      galaxyManualCloseBar=iTime(_Symbol,PERIOD_M5,0);GalaxyManualRefresh();return galaxyIntentSeen?"OPENED":"UNCONFIRMED";
   }
   if(result==TRADE_RETCODE_REJECT || result==TRADE_RETCODE_INVALID || result==TRADE_RETCODE_INVALID_VOLUME || result==TRADE_RETCODE_INVALID_PRICE ||
      result==TRADE_RETCODE_INVALID_STOPS || result==TRADE_RETCODE_TRADE_DISABLED || result==TRADE_RETCODE_MARKET_CLOSED || result==TRADE_RETCODE_NO_MONEY ||
      result==TRADE_RETCODE_PRICE_CHANGED || result==TRADE_RETCODE_PRICE_OFF || result==TRADE_RETCODE_REQUOTE)
   { GalaxyClearIntent();return "ORDER_REJECTED"; }
   return "UNCONFIRMED";
}
#endif
