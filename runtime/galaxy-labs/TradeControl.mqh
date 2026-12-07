#ifndef GALAXY_TRADE_CONTROL
#define GALAXY_TRADE_CONTROL
#include "TradeStopPolicy.mqh"
bool galaxyHoldBE=false;
bool galaxyControlReady=false;
long galaxyPreferenceRevision=0,galaxyControlRead=0;
datetime galaxyManualCloseBar=0;
string galaxyCloseRequest="",galaxyCloseResult="";
double GalaxyStopPrice(bool buy,double entry,double close,double advance)
{
   return GalaxyStopPolicy(galaxyHoldBE,buy,entry,close,advance,DistanciaTrailingUSD);
}
bool GalaxyTradeEntryAllowed() { return galaxyControlReady && galaxyManualCloseBar!=iTime(_Symbol,PERIOD_M5,0); }
bool GalaxyBotPosition()
{
   ulong magic=(ulong)PositionGetInteger(POSITION_MAGIC);
   return PositionGetString(POSITION_SYMBOL)==_Symbol && (magic==magicEA || magic==NewsMagicNumber);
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
void GalaxyTradePulse()
{
   long now=(long)TimeGMT();if(galaxyControlRead==now) return;galaxyControlRead=now;
   int file=FileOpen("galaxy-trade-control.csv",FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE,',',CP_UTF8);
   if(file==INVALID_HANDLE) return;
   string schema=FileReadString(file);long published=StringToInteger(FileReadString(file));
   string login=FileReadString(file),scope=FileReadString(file);
   long revision=StringToInteger(FileReadString(file));string hold=FileReadString(file);
   string request=FileReadString(file),position=FileReadString(file),ticketText=FileReadString(file);
   long expiry=StringToInteger(FileReadString(file));FileClose(file);
   if(schema!="1" || published<=0 || published>now+2 || login!=IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) ||
      !GalaxySafeToken(scope) || revision<galaxyPreferenceRevision || (hold!="0" && hold!="1")) return;
   // A lost API connection never resets an already accepted protection preference.
   galaxyHoldBE=(hold=="1");galaxyPreferenceRevision=revision;
   if(now-published<=30) galaxyControlReady=true;
   if(request=="none" || !GalaxySafeToken(request,true)) return;
   galaxyCloseRequest=request;
   string ledger="galaxy-close-"+login+"-"+request+".csv";
   if(FileIsExist(ledger,FILE_COMMON))
   {
      int saved=FileOpen(ledger,FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON,0,CP_UTF8);
      if(saved!=INVALID_HANDLE) { galaxyCloseResult=FileReadString(saved);StringTrimRight(galaxyCloseResult);FileClose(saved); }
      return;
   }
   if(now-published>30 || expiry<now || expiry>now+60) { galaxyCloseResult="EXPIRED";return; }
   // Exclusive durable claim BEFORE any broker request: a restart cannot resend.
   int claim=FileOpen(ledger,FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON,0,CP_UTF8);
   if(claim==INVALID_HANDLE) return;
   FileWriteString(claim,"UNCONFIRMED                     ");FileFlush(claim);
   galaxyCloseResult="POSITION_CHANGED";
   ulong ticket=(ulong)StringToInteger(ticketText);
   if(ticket>0 && PositionSelectByTicket(ticket) && GalaxyBotPosition() &&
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
   string stored=galaxyCloseResult;while(StringLen(stored)<32) stored+=" ";
   FileSeek(claim,0,SEEK_SET);FileWriteString(claim,stored);FileFlush(claim);FileClose(claim);
}
string GalaxyTradeSnapshot()
{
   string current="null";
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong ticket=PositionGetTicket(i);if(ticket==0 || !GalaxyBotPosition()) continue;
      double net=0;bool known=GalaxyPositionNet(net);
      current="{\"ticket\":\""+IntegerToString((long)ticket)+"\",\"positionId\":\""+IntegerToString(PositionGetInteger(POSITION_IDENTIFIER))+
         "\",\"kind\":\""+((ulong)PositionGetInteger(POSITION_MAGIC)==magicEA?"traditional":"news")+"\",\"net\":"+(known?DoubleToString(net,8):"null")+
         ",\"inProfit\":"+((known && GalaxyCloseProfitAllowed(net,PositionGetDouble(POSITION_PROFIT)))?"true":"false")+"}";break;
   }
   return "{\"version\":1,\"ready\":"+(galaxyControlReady?"true":"false")+",\"holdBreakEven\":"+(galaxyHoldBE?"true":"false")+",\"preferenceRevision\":"+IntegerToString(galaxyPreferenceRevision)+
      ",\"position\":"+current+",\"lastRequest\":\""+galaxyCloseRequest+"\",\"lastResult\":\""+galaxyCloseResult+"\"}";
}
#endif
