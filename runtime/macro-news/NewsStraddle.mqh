#ifndef GALAXY_NEWS_STRADDLE
#define GALAXY_NEWS_STRADDLE

string NewsEventMarker(string key,string kind)
{
   return "galaxy-news-"+kind+"-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+_Symbol+"-"+key+".lock";
}
bool NewsMarkEvent(string key,string kind)
{
   if(!NewsTargetKeyValid(key)) return false;
   if(FileIsExist(NewsEventMarker(key,kind),FILE_COMMON)) return true;
   int file=FileOpen(NewsEventMarker(key,kind),FILE_COMMON|FILE_WRITE|FILE_TXT|FILE_ANSI);
   if(file==INVALID_HANDLE)return false;
   uint written=FileWriteString(file,IntegerToString((long)TimeGMT()));FileFlush(file);FileClose(file);return written>0;
}
bool NewsEventFilled(string key,long release)
{
   if(!NewsTargetKeyValid(key)) return true;
   if(FileIsExist(NewsEventMarker(key,"filled"),FILE_COMMON)) return true;
   for(int i=PositionsTotal()-1;i>=0;i--)
      if(PositionGetTicket(i)>0 && PositionGetString(POSITION_SYMBOL)==_Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC)==NewsMagicNumber && StringFind(PositionGetString(POSITION_COMMENT),"GN:"+key)==0)
      {NewsMarkEvent(key,"filled");return true;}
   // Includes fills already closed before reconnect; never recreate the other side.
   if(!HistorySelect((datetime)(release-120+newsOffset),TimeTradeServer()+5)) return true;
   for(int i=HistoryDealsTotal()-1;i>=0;i--)
   {
      ulong deal=HistoryDealGetTicket(i);long entry=HistoryDealGetInteger(deal,DEAL_ENTRY);
      if((entry!=DEAL_ENTRY_IN && entry!=DEAL_ENTRY_INOUT) || (ulong)HistoryDealGetInteger(deal,DEAL_MAGIC)!=NewsMagicNumber || HistoryDealGetString(deal,DEAL_SYMBOL)!=_Symbol) continue;
      string comment=HistoryDealGetString(deal,DEAL_COMMENT);
      ulong order=(ulong)HistoryDealGetInteger(deal,DEAL_ORDER);
      if(StringFind(comment,"GN:"+key)==0 || StringFind(HistoryOrderGetString(order,ORDER_COMMENT),"GN:"+key)==0)
      {NewsMarkEvent(key,"filled");return true;}
   }
   return false;
}
void NewsCancelEventPending(string key)
{
   for(int i=OrdersTotal()-1;i>=0;i--)
   {
      ulong ticket=OrderGetTicket(i);
      if(ticket==0 || OrderGetString(ORDER_SYMBOL)!=_Symbol || (ulong)OrderGetInteger(ORDER_MAGIC)!=NewsMagicNumber || OrderGetString(ORDER_COMMENT)!="GN:"+key) continue;
      bool sent=newsTrade.OrderDelete(ticket);newsRetcode=newsTrade.ResultRetcode();
      if(!sent || OrderSelect(ticket)) NewsAudit("ERROR","OCO_CANCEL_PENDING");
   }
}
bool NewsFreshQuote(MqlTick &quote)
{
   if(!SymbolInfoTick(_Symbol,quote) || !NewsSpreadAllowed(quote.bid,quote.ask,NewsMaxSpreadUSD)) return false;
   long age=(long)TimeGMT()-((long)quote.time-newsOffset);
   return age>=-NewsMaxClockSkewSeconds && age<=NewsMaxQuoteAgeSeconds;
}
bool NewsPairEnvironment(string key)
{
   if(PositionsTotal()>=NewsMaxConcurrentPositions)return false;
   for(int i=PositionsTotal()-1;i>=0;i--)if(PositionGetTicket(i)>0 && PositionGetString(POSITION_SYMBOL)==_Symbol)return false;
   for(int i=OrdersTotal()-1;i>=0;i--)
      if(OrderGetTicket(i)>0 && OrderGetString(ORDER_SYMBOL)==_Symbol &&
         ((ulong)OrderGetInteger(ORDER_MAGIC)!=NewsMagicNumber || OrderGetString(ORDER_COMMENT)!="GN:"+key))return false;
   return true;
}
bool NewsSideRequest(NewsCalendarRow &row,bool buy,double cap,MqlTick &quote,MqlTradeRequest &request)
{
   double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   double price=NormalizeDouble(NewsPendingLevel(buy,quote.bid,quote.ask,tick),_Digits);
   double minimum=MathMax((double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL),(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL))*_Point;
   if(price<=0 || (buy?price-quote.ask:quote.bid-price)<minimum) return false;
   double stop=NewsStopLossUSD>0?PrecioAlTick(buy?price-NewsStopLossUSD:price+NewsStopLossUSD,buy):0;
   double target=NormalizeDouble(NewsSideTarget(buy,price,NewsTargetDistance(row.family),tick),_Digits);
   if(target<=0 || (buy?target-price:price-target)<minimum || (NewsStopLossUSD>0 && (stop<=0 || (buy?price-stop:stop-price)<minimum))) return false;
   ENUM_ORDER_TYPE type=buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL;
   double lots=cap,unit=0,step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP),minLot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN),maxLot=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   if(minLot<=0 || step<=0 || maxLot<minLot || SymbolInfoDouble(_Symbol,SYMBOL_TRADE_CONTRACT_SIZE)<=0) return false;
   if(NewsRiskPercent>0)
   {
      if(!OrderCalcProfit(type,_Symbol,minLot,price,stop,unit) || unit>=0) return false;
      lots=MathFloor((AccountInfoDouble(ACCOUNT_EQUITY)*NewsRiskPercent/100.0/(-unit/minLot))/step+1e-10)*step;
   }
   if(LabsRealUsdPolicyApplies(AccountInfoInteger(ACCOUNT_TRADE_MODE),AccountInfoString(ACCOUNT_CURRENCY)))
   {
      if(NewsReduceRealLotToFit) lots=NewsFitRealLot(lots,price,stop,target,row.release,buy);
      else if(!NewsRealLotFits(lots,price,stop,target,row.release,buy)) return false;
   }
   if(lots<minLot-1e-9 || lots>maxLot+1e-9 || MathAbs(lots/step-MathRound(lots/step))>1e-6) return false;
   double loss=0,margin=0;
   if((stop>0 && (!OrderCalcProfit(type,_Symbol,lots,price,stop,loss) || loss>=0)) ||
      !OrderCalcMargin(type,_Symbol,lots,price,margin) || !NewsBrokerMarginAllowed(AccountInfoDouble(ACCOUNT_MARGIN_FREE),margin) || !NewsLossBudget(-loss,stop>0)) return false;
   if(!NewsBrokerMarginOnly && (stop>0?!NewsOriginalSideRisk(type,lots,price,stop):!NewsOriginalMargin(margin))) return false;
   ZeroMemory(request);request.action=TRADE_ACTION_PENDING;request.type=buy?ORDER_TYPE_BUY_STOP:ORDER_TYPE_SELL_STOP;
   request.symbol=_Symbol;request.magic=NewsMagicNumber;request.volume=lots;request.price=price;request.sl=stop;request.tp=0;
   request.type_filling=ORDER_FILLING_RETURN;request.type_time=ORDER_TIME_SPECIFIED;request.expiration=(datetime)(row.release+NewsPendingExpirySeconds+newsOffset);request.comment="GN:"+row.key;
   MqlTradeCheckResult check={};request.tp=target;
   bool valid=OrderCheck(request,check) && (check.retcode==0 || check.retcode==TRADE_RETCODE_DONE) && MathIsValidNumber(check.margin_free) && check.margin_free>=0;
   request.tp=0;return valid;
}
void NewsSubmit(NewsCalendarRow &row,double inheritedLot,bool authorized,ulong originalMagic)
{
   long now=(long)TimeGMT();
   if(!NewsFamilyEnabled(row.family) || !row.allowed || !NewsSubmissionWindow(now,row.release,NewsExecutionToleranceSeconds)) return;
   if(FileIsExist(NewsLedgerName(row.release),FILE_COMMON)) return;
   newsRelease=row.release;newsEventKey=row.key;
   if(!newsFeedValid || !newsClockValid || now-row.verified>600 || now<row.verified || newsEmergency){NewsAudit("BLOCKED","CALENDAR_OR_CLOCK_UNVERIFIED");return;}
   MqlTick quote;if(!NewsFreshQuote(quote)){NewsAudit("BLOCKED","QUOTE_UNAVAILABLE");return;}
   if(NewsSimulation){NewsAudit("VALIDATING","SIMULATION_NO_ORDER");return;}
   if(!authorized || !NewsTradingEnabled || !NewsExecutionAuthorized() || !NewsRiskConfigured() || originalMagic==NewsMagicNumber || (NewsDemoOnly && AccountInfoInteger(ACCOUNT_TRADE_MODE)!=ACCOUNT_TRADE_MODE_DEMO)) return;
   if(!NewsPermissions() || NewsHasExposure() || PositionsTotal()>=NewsMaxConcurrentPositions || NewsBrokerAttemptExists(row)) return;
   if((SymbolInfoInteger(_Symbol,SYMBOL_EXPIRATION_MODE)&SYMBOL_EXPIRATION_SPECIFIED)==0) return;
   MqlTradeRequest buy={},sell={};double cap=NewsFixedLots>0?NewsFixedLots:inheritedLot;
   if(!NewsSideRequest(row,true,cap,quote,buy) || !NewsSideRequest(row,false,cap,quote,sell)){NewsAudit("BLOCKED","STRADDLE_BROKER_PREFLIGHT_FAILED");return;}
   int authority=FileOpen(NewsLedgerName(row.release),FILE_COMMON|FILE_READ|FILE_WRITE|FILE_TXT|FILE_ANSI);
   if(authority==INVALID_HANDLE) return;
   if(FileSize(authority)>0 || !NewsSaveTarget(row)){FileClose(authority);return;}
   // A crash during pair setup leaves a durable cancel instruction for every survivor.
   if(!NewsMarkEvent(row.key,"cancel")){FileClose(authority);return;}
   FileWriteString(authority,"STRADDLE_SUBMITTING "+row.key);FileFlush(authority);
   bool complete=true;
   for(int side=0;side<2;side++)
   {
      if(!NewsSubmissionWindow((long)TimeGMT(),row.release,NewsExecutionToleranceSeconds) || !NewsExecutionAuthorized() || !NewsPairEnvironment(row.key) || NewsEventFilled(row.key,row.release) || !NewsFreshQuote(quote)) {complete=false;break;}
      // Revalidate after the first order reserves margin, using the latest quote.
      MqlTradeRequest request={};
      if(!NewsSideRequest(row,side==0,side==0?buy.volume:sell.volume,quote,request)){complete=false;break;}
      if(!NewsSubmissionWindow((long)TimeGMT(),row.release,NewsExecutionToleranceSeconds) || !NewsExecutionAuthorized() || !NewsPairEnvironment(row.key) || NewsEventFilled(row.key,row.release)){complete=false;break;}
      MqlTradeResult result={};bool sent=OrderSend(request,result);newsRetcode=result.retcode;newsTicket=result.order;
      FileSeek(authority,0,SEEK_END);FileWriteString(authority,"\n"+IntegerToString(side)+" "+IntegerToString((long)result.retcode)+" "+IntegerToString((long)result.order));FileFlush(authority);
      if(!sent || (result.retcode!=TRADE_RETCODE_PLACED && result.retcode!=TRADE_RETCODE_DONE) || result.order==0 || !OrderSelect(result.order)){complete=false;break;}
      newsEntry=OrderGetDouble(ORDER_PRICE_OPEN);
   }
   if(complete && !FileDelete(NewsEventMarker(row.key,"cancel"),FILE_COMMON))complete=false;
   FileClose(authority);
   if(!complete || NewsEventFilled(row.key,row.release))
   {
      // No replay after an uncertain send. Cancel any surviving side; never market-close a fill here.
      NewsMarkEvent(row.key,"cancel");NewsCancelEventPending(row.key);NewsAudit("ERROR","STRADDLE_SETUP_RECONCILE_ONLY");return;
   }
   NewsAudit("PENDING","STRADDLE_BROKER_CONFIRMED");
}
void NewsFollowPending()
{
   static ulong last=0;ulong clock=GetTickCount64();if(clock-last<100)return;last=clock;
   for(int i=OrdersTotal()-1;i>=0;i--)
   {
      ulong ticket=OrderGetTicket(i);
      if(ticket==0 || OrderGetString(ORDER_SYMBOL)!=_Symbol || (ulong)OrderGetInteger(ORDER_MAGIC)!=NewsMagicNumber) continue;
      string comment=OrderGetString(ORDER_COMMENT),key=StringSubstr(comment,3);
      if(comment!="GN:"+key || !NewsTargetKeyValid(key)) continue;
      double distance=0;long release=0;if(!NewsLoadTarget(key,distance,release))continue;
      if(FileIsExist(NewsEventMarker(key,"cancel"),FILE_COMMON) || NewsEventFilled(key,release)){NewsCancelEventPending(key);continue;}
      long now=(long)TimeGMT();
      if(now>=release-1){NewsMarkEvent(key,"frozen");continue;}
      if(!NewsFollowWindow(now,release) || FileIsExist(NewsEventMarker(key,"frozen"),FILE_COMMON)) continue;
      if(!NewsTradingEnabled || NewsSimulation || !NewsExecutionAuthorized() || !newsFeedValid || !newsClockValid || newsEmergency || MathAbs((double)(now-newsFeedClock))>10 || !NewsPermissions()) continue;
      bool calendar=false;for(int n=0;n<ArraySize(newsRows);n++)if(newsRows[n].key==key && newsRows[n].release==release && newsRows[n].allowed && NewsFamilyEnabled(newsRows[n].family))calendar=true;
      if(!calendar || !OrderSelect(ticket))continue;
      ENUM_ORDER_TYPE type=(ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);if(type!=ORDER_TYPE_BUY_STOP && type!=ORDER_TYPE_SELL_STOP)continue;
      bool buy=type==ORDER_TYPE_BUY_STOP;double oldPrice=OrderGetDouble(ORDER_PRICE_OPEN),tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
      MqlTick quote;if(!NewsFreshQuote(quote))continue;
      double price=NormalizeDouble(NewsPendingLevel(buy,quote.bid,quote.ask,tick),_Digits);
      double minimum=MathMax((double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL),(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL))*_Point;
      if(price<=0 || tick<=0 || MathAbs(price-oldPrice)<tick*.5 || (buy?price-quote.ask:quote.bid-price)<minimum || (buy?oldPrice-quote.ask:quote.bid-oldPrice)<=minimum)continue;
      MqlTradeRequest request={};MqlTradeCheckResult check={};MqlTradeResult result={};
      request.action=TRADE_ACTION_MODIFY;request.order=ticket;request.symbol=_Symbol;request.price=price;
      double oldStop=OrderGetDouble(ORDER_SL),stopDistance=MathAbs(oldPrice-oldStop);
      request.sl=oldStop>0?PrecioAlTick(buy?price-stopDistance:price+stopDistance,buy):0;
      request.tp=OrderGetDouble(ORDER_TP);request.type_time=(ENUM_ORDER_TYPE_TIME)OrderGetInteger(ORDER_TYPE_TIME);request.expiration=(datetime)OrderGetInteger(ORDER_TIME_EXPIRATION);
      if(!OrderCheck(request,check) || (check.retcode!=0 && check.retcode!=TRADE_RETCODE_DONE))continue;
      if(!NewsFollowWindow((long)TimeGMT(),release) || !NewsExecutionAuthorized() || NewsEventFilled(key,release) || !OrderSelect(ticket))continue;
      bool sent=OrderSend(request,result);newsRetcode=result.retcode;
      if(sent && (result.retcode==TRADE_RETCODE_DONE || result.retcode==TRADE_RETCODE_NO_CHANGES) && OrderSelect(ticket) && MathAbs(OrderGetDouble(ORDER_PRICE_OPEN)-price)<tick*.25)newsEntry=price;
   }
}
#endif
