#ifndef GALAXY_TRADE_CONTROL
#define GALAXY_TRADE_CONTROL
#include "TradeStopPolicy.mqh"
bool galaxyHoldBE=false;
bool galaxyControlReady=false;
long galaxyPreferenceRevision=0;
long galaxyConfigurationClock=0;
ulong galaxyControlRead=0;
datetime galaxyManualCloseBar=0;
string galaxyCloseRequest="",galaxyCloseResult="";
bool GalaxyControlFresh() { long age=(long)TimeGMT()-galaxyConfigurationClock;return galaxyControlReady && age>=-2 && age<=10; }
bool GalaxyOverrideStopsSelected();
bool GalaxyPositionNet(double &net);
bool GalaxySaveEntryOverride(ulong id,double entry,bool buy,double sl,double tp,double trailing);
#include "ManualTrade.mqh"
#include "FleetTrade.mqh"
double GalaxyStopPrice(bool buy,double entry,double close,double advance)
{
   return GalaxyStopPolicy(galaxyHoldBE,buy,entry,close,advance,DistanciaTrailingUSD);
}
bool GalaxyTradeEntryAllowed() { return GalaxyAutomaticAllowed(); }
bool GalaxyBotPosition()
{
#ifdef GALAXY_LIQUIDITY_RUNTIME
   if(StrategyOwnPositionSelected())return true;
#endif
   ulong magic=(ulong)PositionGetInteger(POSITION_MAGIC);
   return PositionGetString(POSITION_SYMBOL)==_Symbol && (magic==magicEA || magic==NewsMagicNumber || (GalaxyManualMagicValid() && magic==GalaxyManualMagic));
}
bool GalaxyPositionNet(double &net)
{
   double floating=PositionGetDouble(POSITION_PROFIT),volume=PositionGetDouble(POSITION_VOLUME);
   net=floating+PositionGetDouble(POSITION_SWAP);
   ulong id=(ulong)PositionGetInteger(POSITION_IDENTIFIER),magic=(ulong)PositionGetInteger(POSITION_MAGIC);
   if(!HistorySelectByPosition(id)) return false;
   double costs=0,entered=0;
   for(int j=0;j<HistoryDealsTotal();j++)
   {
      ulong deal=HistoryDealGetTicket(j);long direction=HistoryDealGetInteger(deal,DEAL_ENTRY);
      if(direction==DEAL_ENTRY_INOUT) return false; // Mixed/reversed netting exposure is not an eligible manual target.
      if(direction!=DEAL_ENTRY_IN) continue;
      if((ulong)HistoryDealGetInteger(deal,DEAL_MAGIC)!=magic) return false;
      entered+=HistoryDealGetDouble(deal,DEAL_VOLUME);
      costs+=HistoryDealGetDouble(deal,DEAL_COMMISSION)+HistoryDealGetDouble(deal,DEAL_FEE);
   }
   if(entered<=0 || volume<=0 || volume>entered+1e-8) return false;
   net+=costs*volume/entered;
   return MathIsValidNumber(net);
}
bool GalaxySafeToken(string token,bool request=false)
{
   if(StringLen(token)<1 || StringLen(token)>64) return false;
   for(int i=0;i<StringLen(token);i++)
   {
      ushort c=StringGetCharacter(token,i);
      if(!((c>='0'&&c<='9') || (c>='a'&&c<='z') || c=='-')) return false;
   }
   return !request || StringLen(token)==36;
}
void GalaxyTradePulse(double configuredLot,bool automaticAccount,bool manualAccount)
{
   galaxyConfiguredLot=configuredLot;galaxyAccountAuto=automaticAccount;galaxyAccountManual=manualAccount;
   ulong elapsed=GetTickCount64();if(elapsed-galaxyControlRead<200)return;galaxyControlRead=elapsed;
   long now=(long)TimeGMT();GalaxyManualRefresh();
   // Read a fresh persisted configuration before considering pending-order cancellation on startup.
   if(galaxyControlReady || galaxyManualExposure || galaxyManualUncertain || galaxyAutoPaused)GalaxyCancelAutomaticPending();
   int file=FileOpen("galaxy-trade-control.csv",FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE,',',CP_UTF8);
   if(file==INVALID_HANDLE) return;
   string schema=FileReadString(file);long published=StringToInteger(FileReadString(file));
   string login=FileReadString(file),scope=FileReadString(file);
   long revision=StringToInteger(FileReadString(file));string hold=FileReadString(file);
   string request=FileReadString(file),position=FileReadString(file),ticketText=FileReadString(file);
   long expiry=StringToInteger(FileReadString(file));
   double fleetSL=-1,fleetTP=-1,fleetTrail=-1;string fleetServer="",fleetSymbol="";
   string action="CLOSE_PROFIT",cap="0",paused="0",mode=IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE));
   if(schema=="2"||schema=="3"){action=FileReadString(file);cap=FileReadString(file);paused=FileReadString(file);mode=FileReadString(file);}
   if(schema=="3"){fleetServer=FileReadString(file);fleetSymbol=FileReadString(file);fleetSL=StringToDouble(FileReadString(file));fleetTP=StringToDouble(FileReadString(file));fleetTrail=StringToDouble(FileReadString(file));}
   FileClose(file);
   if(schema=="3"&&(fleetServer!=AccountInfoString(ACCOUNT_SERVER)||fleetSymbol!=_Symbol||!FleetDistance(fleetSL)||!FleetDistance(fleetTP,true)||!FleetDistance(fleetTrail,true)))return;
   if((schema!="1" && schema!="2" && schema!="3") || published<=0 || published>now+2 || login!=IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) || mode!=IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE)) ||
      !GalaxySafeToken(scope) || revision<galaxyPreferenceRevision || (hold!="0" && hold!="1")) return;
   if((paused!="0" && paused!="1") || (action!="CLOSE_PROFIT" && action!="BUY" && action!="SELL" && !(schema=="3"&&(action=="MODIFY"||action=="CLOSE"||action=="BE_ONE"))))return;
   // A lost API connection never resets an already accepted protection preference.
   galaxyHoldBE=(hold=="1");galaxyPreferenceRevision=revision;
   galaxyConfigurationClock=published;
   galaxyAutoPaused=paused=="1";bool changedScope=galaxyActiveScope!=scope;galaxyActiveScope=scope;
#ifdef GALAXY_LIQUIDITY_RUNTIME
   StrategyLoadScopeState(); // Restore unknown automatic entry BEFORE accepting a manual request on startup.
#endif
   if(changedScope)GalaxyManualRefresh();GalaxyCancelAutomaticPending();GalaxyFleetProtect();
   if((schema=="2"||schema=="3") && now-published<=30) galaxyControlReady=true;
   if(request=="none" || !GalaxySafeToken(request,true)) return;
   galaxyCloseRequest=request;
   string ledger=(action=="CLOSE_PROFIT"?"galaxy-close-":"galaxy-entry-"+mode+"-")+login+"-"+request+".csv";
   if(FileIsExist(ledger,FILE_COMMON))
   {
      int saved=FileOpen(ledger,FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,',',CP_UTF8);
      if(saved!=INVALID_HANDLE) { galaxyCloseResult=FileReadString(saved);StringTrimRight(galaxyCloseResult);galaxyLastVolume=StringToDouble(FileReadString(saved));galaxyLastTicket=(ulong)StringToInteger(FileReadString(saved));FileClose(saved); }
      return;
   }
   if(now-published>30 || expiry<now || expiry>now+60) { galaxyCloseResult="EXPIRED";return; }
   // Exclusive durable claim BEFORE any broker request: a restart cannot resend.
   int claim=FileOpen(ledger,FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON,0,CP_UTF8);
   if(claim==INVALID_HANDLE) return;
   string initial="UNCONFIRMED,0,0";while(StringLen(initial)<128)initial+=" ";
   if(FileWriteString(claim,initial)==0){FileClose(claim);return;}FileFlush(claim);
   galaxyLastVolume=0;galaxyLastTicket=0;
   galaxyCloseResult="POSITION_CHANGED";
   ulong ticket=(ulong)StringToInteger(ticketText);
   if(schema=="3"&&(action=="MODIFY"||action=="CLOSE"||action=="BE_ONE"))galaxyCloseResult=GalaxyFleetAction(action,ticket,position,fleetSL,fleetTP,fleetTrail);
   else if(action!="CLOSE_PROFIT")galaxyCloseResult=GalaxyManualSubmit(request,action,StringToDouble(cap),expiry,schema=="3",fleetSL,fleetTP,fleetTrail);
   else if(ticket>0 && PositionSelectByTicket(ticket) && GalaxyBotPosition() &&
      IntegerToString(PositionGetInteger(POSITION_IDENTIFIER))==position)
   {
      double net=0;MqlTick quote;
      bool fresh=SymbolInfoTick(_Symbol,quote) && quote.bid>0 && quote.ask>=quote.bid &&
         MathAbs((double)((long)TimeTradeServer()-(long)quote.time))<=3;
      if(!fresh) galaxyCloseResult="QUOTE_UNAVAILABLE";
      else if(!GalaxyPositionNet(net) || !GalaxyCloseProfitAllowed(net,PositionGetDouble(POSITION_PROFIT))) galaxyCloseResult="NOT_IN_PROFIT";
      else if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED)) galaxyCloseResult="TRADING_UNAVAILABLE";
      else
      {
         galaxyManualCloseBar=iTime(_Symbol,PERIOD_M5,0);
         CTrade closeTrade;closeTrade.SetAsyncMode(false);closeTrade.SetExpertMagicNumber((ulong)PositionGetInteger(POSITION_MAGIC));
         closeTrade.SetTypeFillingBySymbol(_Symbol);closeTrade.SetDeviationInPoints((ulong)MathRound(DesviacionMaximaUSD/_Point));
         // Final position/net recheck after local history and quote lookups.
         if(!PositionSelectByTicket(ticket) || !GalaxyBotPosition() || IntegerToString(PositionGetInteger(POSITION_IDENTIFIER))!=position) galaxyCloseResult="POSITION_CHANGED";
         else if(!GalaxyPositionNet(net) || !GalaxyCloseProfitAllowed(net,PositionGetDouble(POSITION_PROFIT))) galaxyCloseResult="NOT_IN_PROFIT";
         else if(closeTrade.PositionClose(ticket) && closeTrade.ResultRetcode()==TRADE_RETCODE_DONE && !PositionSelectByTicket(ticket)) galaxyCloseResult="CLOSED";
         else galaxyCloseResult="UNCONFIRMED";
      }
   }
   string stored=galaxyCloseResult+","+DoubleToString(galaxyLastVolume,8)+","+IntegerToString((long)galaxyLastTicket);while(StringLen(stored)<128) stored+=" ";
   FileSeek(claim,0,SEEK_SET);FileWriteString(claim,stored);FileFlush(claim);FileClose(claim);
}
string GalaxyTradeSnapshot()
{
   string current="null";
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong ticket=PositionGetTicket(i);if(ticket==0 || !GalaxyBotPosition()) continue;
      double net=0;bool known=GalaxyPositionNet(net);
      bool automaticPosition=(ulong)PositionGetInteger(POSITION_MAGIC)==magicEA;
#ifdef GALAXY_LIQUIDITY_RUNTIME
      automaticPosition=automaticPosition||StrategyOwnPositionSelected();
#endif
      current="{\"ticket\":\""+IntegerToString((long)ticket)+"\",\"positionId\":\""+IntegerToString(PositionGetInteger(POSITION_IDENTIFIER))+
         "\",\"kind\":\""+(automaticPosition?"traditional":((ulong)PositionGetInteger(POSITION_MAGIC)==GalaxyManualMagic?"manual":"news"))+
         "\",\"side\":\""+(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY?"BUY":"SELL")+"\",\"volume\":"+DoubleToString(PositionGetDouble(POSITION_VOLUME),8)+",\"net\":"+(known?DoubleToString(net,8):"null")+
         ",\"inProfit\":"+((known && GalaxyCloseProfitAllowed(net,PositionGetDouble(POSITION_PROFIT)))?"true":"false")+"}";break;
   }
   return "{\"version\":3,\"ready\":"+(GalaxyControlFresh()?"true":"false")+",\"holdBreakEven\":"+(galaxyHoldBE?"true":"false")+",\"preferenceRevision\":"+IntegerToString(galaxyPreferenceRevision)+
      ",\"autoPaused\":"+(galaxyAutoPaused?"true":"false")+",\"accountEnabled\":"+(galaxyAccountManual?"true":"false")+
      ",\"manualExposure\":"+(galaxyManualExposure?"true":"false")+",\"uncertain\":"+(GalaxyEntryUncertain()?"true":"false")+
      ",\"exposure\":"+((PositionsTotal()>0 || OrdersTotal()>0)?"true":"false")+",\"automationState\":\""+GalaxyAutomationState()+"\""+
      ",\"canBuy\":"+(GalaxyCanOpen(true)?"true":"false")+",\"canSell\":"+(GalaxyCanOpen(false)?"true":"false")+
      ",\"requestedLot\":"+DoubleToString(MathMax(0,galaxyConfiguredLot),8)+",\"stopDistanceUSD\":"+DoubleToString(StopInicialPips*TamanoPipOro,8)+
      ",\"lastVolume\":"+DoubleToString(galaxyLastVolume,8)+",\"lastTicket\":\""+IntegerToString((long)galaxyLastTicket)+"\""+
      ",\"positions\":"+GalaxyFleetPositions()+",\"exitMode\":\""+(UsarSeguimientoAnterior?"legacy":"fixed")+"\",\"position\":"+current+",\"lastRequest\":\""+galaxyCloseRequest+"\",\"lastResult\":\""+galaxyCloseResult+"\"}";
}
#endif
