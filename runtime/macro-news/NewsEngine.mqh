#ifndef GALAXY_MACRO_NEWS_ENGINE
#define GALAXY_MACRO_NEWS_ENGINE
#include <Trade/Trade.mqh>
#include "NewsPolicy.mqh"

input bool NewsProtectionEnabled=true;
input bool NewsTradingEnabled=true; // Owner authorized execution; member account leases still gate entries.
input bool NewsSimulation=false;
input bool NewsDemoOnly=false;
input string NewsRiskApproval="OWNER_20261206_44_OF_49_BROKER_LIMITS";
input bool NewsEnableNFP=true;
input bool NewsEnableCPI=true;
input bool NewsEnablePPI=true;
input ulong NewsMagicNumber=97260101;
input double NewsFixedLots=0.0; // 0 inherits the account's currently configured original lot.
input double NewsRiskPercent=0.0; // Optional alternative sizing; never combine with fixed lots.
input double NewsStopLossUSD=0.0; // Owner instruction: no SL on news orders; traditional SL is unchanged.
input double NewsTakeProfitNFPUSD=30.0; // Instrument PRICE movement from executed entry, not account profit.
input double NewsTakeProfitCPIUSD=15.0;
input double NewsTakeProfitPPIUSD=15.0;
input int NewsPendingExpirySeconds=120; // Seconds AFTER the publication; pending orders only.
input double NewsMaxSpreadUSD=0.0; // 0 explicitly disables the custom cap; broker rules still apply.
input double NewsMaxDailyLoss=0.0; // 0 explicitly disables the daily-loss gate, as requested by owner.
input bool NewsBrokerMarginOnly=true; // News-only: validate actual broker funds; no inherited percentage reserve.
input double NewsCapitalLossPercent=44.0/49.0*100.0; // Per-operation terminal-managed loss closure, not a server SL.
input bool NewsReduceRealLotToFit=true; // Owner allows reduction, never enlargement, down to the broker minimum.
input int NewsMaxConcurrentPositions=1;
input int NewsMaxQuoteAgeSeconds=3;
input int NewsMaxClockSkewSeconds=2;
input int NewsExecutionToleranceSeconds=2;

struct NewsCalendarRow { string key,family; long release,verified; bool allowed; };
NewsCalendarRow newsRows[];
CTrade newsTrade;
bool newsBlocked=true,newsFeedValid=false,newsClockValid=false,newsEmergency=false;
long newsFeedClock=0,newsResume=3600,newsRelease=0,newsLastPulse=0;
string newsState="BLOCKED",newsReason="INITIALIZING",newsEventKey="";
string newsCapitalTriggeredKey="";
double newsAsk=0,newsBid=0,newsEntry=0;
long newsQuoteTime=0,newsOffset=0;
ulong newsTicket=0;
ulong newsPositionId=0;
uint newsRetcode=0;

string NewsJson(string value)
{
   StringReplace(value,"\\","\\\\");StringReplace(value,"\"","\\\"");
   StringReplace(value,"\r"," ");StringReplace(value,"\n"," ");return value;
}

void NewsAudit(string state,string reason)
{
   if(state==newsState && reason==newsReason) return;
   newsState=state;newsReason=reason;
   int file=FileOpen("macro-news-audit.csv",FILE_READ|FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_SHARE_READ,',',CP_UTF8);
   if(file==INVALID_HANDLE) return;
   FileSeek(file,0,SEEK_END);
   FileWrite(file,(long)TimeGMT(),newsEventKey,newsRelease,state,reason,
      newsBid,newsAsk,newsAsk-newsBid,newsQuoteTime,newsEntry,(long)newsTicket,(long)newsRetcode,newsOffset);
   FileFlush(file);FileClose(file);
   Print("Macro News: ",state," / ",reason);
}

bool NewsReadCalendar()
{
   int file=FileOpen("macro-news-calendar.csv",FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE,',',CP_UTF8);
   if(file==INVALID_HANDLE) return false;
   string version=FileReadString(file);
   long clock=StringToInteger(FileReadString(file));
   bool synchronized=FileReadString(file)=="1";
   long resume=StringToInteger(FileReadString(file));
   bool emergency=FileReadString(file)=="1";
   if(version!="1" || clock<=0 || resume!=3600) { FileClose(file);return false; }
   NewsCalendarRow incoming[];
   int count=0;
   while(!FileIsEnding(file))
   {
      string key=FileReadString(file);
      if(key=="" && FileIsEnding(file)) break;
      string family=FileReadString(file);
      long release=StringToInteger(FileReadString(file)),verified=StringToInteger(FileReadString(file));
      string allowed=FileReadString(file);
      if(StringLen(key)!=16 || (family!="US_NFP" && family!="US_CPI" && family!="US_PPI") ||
         release<=0 || verified<=0 || verified>clock+2 || (allowed!="0" && allowed!="1") || count>=256)
      { FileClose(file);return false; }
      for(int k=0;k<StringLen(key);k++)
      {
         ushort c=StringGetCharacter(key,k);
         if(!((c>='0'&&c<='9')||(c>='a'&&c<='f'))) { FileClose(file);return false; }
      }
      ArrayResize(incoming,count+1);
      incoming[count].key=key;incoming[count].family=family;incoming[count].release=release;
      incoming[count].verified=verified;incoming[count].allowed=(allowed=="1");count++;
   }
   FileClose(file);
   ArrayResize(newsRows,count);
   for(int i=0;i<count;i++) newsRows[i]=incoming[i];
   newsFeedClock=clock;newsClockValid=synchronized;newsResume=resume;newsEmergency=emergency;
   bool coveredNFP=false,coveredCPI=false,coveredPPI=false;
   for(int i=0;i<count;i++)
   {
      if(clock-newsRows[i].verified>86400) continue;
      if(newsRows[i].family=="US_NFP") coveredNFP=true;
      if(newsRows[i].family=="US_CPI") coveredCPI=true;
      if(newsRows[i].family=="US_PPI") coveredPPI=true;
   }
   return coveredNFP && coveredCPI && coveredPPI && MathAbs((double)((long)TimeGMT()-clock))<=10;
}

bool NewsFamilyEnabled(string family)
{
   return (family=="US_NFP"&&NewsEnableNFP)||(family=="US_CPI"&&NewsEnableCPI)||(family=="US_PPI"&&NewsEnablePPI);
}

bool NewsOwnPosition(ulong originalMagic)
{
   if(PositionGetString(POSITION_SYMBOL)!=_Symbol) return false;
   return (ulong)PositionGetInteger(POSITION_MAGIC)==originalMagic || (originalMagic==magicEA && GalaxyManagedStopPosition());
}

bool NewsNet(double &net)
{
   // Include known paid entry costs and swap; future exit commission/slippage is unknown.
   ulong id=(ulong)PositionGetInteger(POSITION_IDENTIFIER);
   net=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
   if(!HistorySelectByPosition(id)) return false;
   for(int j=0;j<HistoryDealsTotal();j++)
   {
      ulong deal=HistoryDealGetTicket(j);
      long entry=HistoryDealGetInteger(deal,DEAL_ENTRY);
      if((entry==DEAL_ENTRY_IN || entry==DEAL_ENTRY_INOUT) &&
         (ulong)HistoryDealGetInteger(deal,DEAL_MAGIC)!=(ulong)PositionGetInteger(POSITION_MAGIC)) return false;
      net+=HistoryDealGetDouble(deal,DEAL_COMMISSION)+HistoryDealGetDouble(deal,DEAL_FEE)+
         HistoryDealGetDouble(deal,DEAL_PROFIT)+HistoryDealGetDouble(deal,DEAL_SWAP);
   }
   return MathIsValidNumber(net);
}

void NewsProtect(ulong originalMagic,long now)
{
   // Closures keep the original strategy's attribution in existing PNL analytics.
   newsTrade.SetExpertMagicNumber(originalMagic);
   bool window=false;
   for(int n=0;n<ArraySize(newsRows);n++)
   {
      if(!newsRows[n].allowed || !NewsGuardWindow(now,newsRows[n].release,(int)newsResume)) continue;
      window=true;newsRelease=newsRows[n].release;newsEventKey=newsRows[n].key;
      for(int i=PositionsTotal()-1;i>=0;i--)
      {
         ulong ticket=PositionGetTicket(i);
         if(ticket==0 || !NewsOwnPosition(originalMagic)) continue;
         double net=0;bool netKnown=NewsNet(net);
         // Mixed netting positions are not exclusively owned and must never be closed.
         if(!netKnown) { NewsAudit("BLOCKED","POSITION_OWNERSHIP_OR_COSTS_UNVERIFIED");continue; }
         if(now<newsRelease-120 && !NewsMustClose(now,newsRelease,net)) continue;
         if(!PositionSelectByTicket(ticket) || !NewsOwnPosition(originalMagic)) continue;
         bool sent=newsTrade.PositionClose(ticket);newsRetcode=newsTrade.ResultRetcode();
         bool stillOpen=PositionSelectByTicket(ticket);
         NewsAudit("BLOCKED",sent && !stillOpen ? "TRADITIONAL_CLOSED_CONFIRMED" : "TRADITIONAL_CLOSE_PENDING");
      }
      // Cancel only original pending orders belonging to this strategy's exact magic.
      for(int i=OrdersTotal()-1;i>=0;i--)
      {
         ulong ticket=OrderGetTicket(i);
         if(ticket>0 && OrderGetString(ORDER_SYMBOL)==_Symbol && (ulong)OrderGetInteger(ORDER_MAGIC)==originalMagic)
         { newsTrade.OrderDelete(ticket);newsRetcode=newsTrade.ResultRetcode(); }
      }
   }
   newsBlocked=window || !newsFeedValid || !newsClockValid || newsEmergency;
}

bool NewsRiskConfigured()
{
   return StringLen(NewsRiskApproval)>0 &&
      NewsExitPolicyValid(NewsStopLossUSD,NewsTakeProfitNFPUSD,NewsTakeProfitCPIUSD,NewsTakeProfitPPIUSD,NewsRiskPercent) &&
      NewsPendingExpirySeconds>0 && NewsPendingExpirySeconds<=86400 && NewsOptionalLimitValid(NewsMaxSpreadUSD) &&
      NewsOptionalLimitValid(NewsMaxDailyLoss) && NewsMaxConcurrentPositions>0 && MathIsValidNumber(NewsFixedLots) && NewsFixedLots>=0 &&
      MathIsValidNumber(NewsCapitalLossPercent) && NewsCapitalLossPercent>0 && NewsCapitalLossPercent<100 &&
      NewsRiskPercent>=0 && NewsRiskPercent<=100 && !(NewsFixedLots>0 && NewsRiskPercent>0) &&
      NewsMaxQuoteAgeSeconds>0 && NewsMaxClockSkewSeconds>0 &&
      NewsExecutionToleranceSeconds>=0 && NewsExecutionToleranceSeconds<60 && NewsMagicNumber>0;
}

double NewsTargetDistance(string family)
{
   if(family=="US_NFP") return NewsTakeProfitNFPUSD;
   if(family=="US_CPI") return NewsTakeProfitCPIUSD;
   if(family=="US_PPI") return NewsTakeProfitPPIUSD;
   return 0.0;
}

bool NewsTargetKeyValid(string key)
{
   if(StringLen(key)!=16) return false;
   for(int i=0;i<16;i++)
   {
      ushort c=StringGetCharacter(key,i);
      if(!((c>='0'&&c<='9')||(c>='a'&&c<='f'))) return false;
   }
   return true;
}

string NewsTargetFile(string key)
{
   return "galaxy-news-target-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+_Symbol+"-"+key+".csv";
}

string NewsLossLatchFile(string key)
{
   return "galaxy-news-loss-trigger-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+_Symbol+"-"+key+".lock";
}

bool NewsSaveTarget(NewsCalendarRow &row)
{
   if(!NewsTargetKeyValid(row.key)) return false;
   if(FileIsExist(NewsLossLatchFile(row.key),FILE_COMMON)) return false;
   double capital=AccountInfoDouble(ACCOUNT_EQUITY);
   double lossLimit=NewsCapitalLossLimit(capital,NewsCapitalLossPercent,(int)AccountInfoInteger(ACCOUNT_CURRENCY_DIGITS));
   if(lossLimit<=0) return false;
   int file=FileOpen(NewsTargetFile(row.key),FILE_COMMON|FILE_WRITE|FILE_CSV|FILE_ANSI,',',CP_UTF8);
   if(file==INVALID_HANDLE) return false;
   uint written=FileWrite(file,"2",row.family,DoubleToString(NewsTargetDistance(row.family),8),row.release,
      DoubleToString(capital,8),DoubleToString(lossLimit,8),AccountInfoString(ACCOUNT_CURRENCY));
   FileFlush(file);FileClose(file);return written>0;
}

bool NewsLoadTarget(string key,double &distance,long &release)
{
   if(!NewsTargetKeyValid(key)) return false;
   int file=FileOpen(NewsTargetFile(key),FILE_COMMON|FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ,',',CP_UTF8);
   if(file!=INVALID_HANDLE)
   {
      string version=FileReadString(file),family=FileReadString(file);
      distance=StringToDouble(FileReadString(file));release=StringToInteger(FileReadString(file));
      FileClose(file);
      return (version=="1"||version=="2") && (family=="US_NFP"||family=="US_CPI"||family=="US_PPI") &&
         MathIsValidNumber(distance) && distance>0 && release>0;
   }
   // Compatibility with a verified in-memory row when no new order was submitted.
   for(int i=0;i<ArraySize(newsRows);i++) if(newsRows[i].key==key)
   { distance=NewsTargetDistance(newsRows[i].family);release=newsRows[i].release;return distance>0; }
   return false;
}

bool NewsLoadCapitalProtection(string key,double &capital,double &lossLimit)
{
   if(!NewsTargetKeyValid(key)) return false;
   int file=FileOpen(NewsTargetFile(key),FILE_COMMON|FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ,',',CP_UTF8);
   if(file==INVALID_HANDLE) return false;
   string version=FileReadString(file),family=FileReadString(file);
   FileReadString(file);FileReadString(file); // Target distance and release UTC.
   if(version!="2") { FileClose(file);return false; } // Never invent a past position's initial equity.
   capital=StringToDouble(FileReadString(file));lossLimit=StringToDouble(FileReadString(file));
   string currency=FileReadString(file);FileClose(file);
   return (family=="US_NFP"||family=="US_CPI"||family=="US_PPI") &&
      currency==AccountInfoString(ACCOUNT_CURRENCY) && MathIsValidNumber(capital) &&
      MathIsValidNumber(lossLimit) && capital>0 && lossLimit>0 && lossLimit<capital;
}

string NewsLedgerName(long release)
{
   // One durable authority per ACCOUNT + SYMBOL + publication instant, not per component.
   return "galaxy-news-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+_Symbol+"-"+IntegerToString(release)+".lock";
}

bool NewsHasExposure()
{
   for(int i=0;i<PositionsTotal();i++)
      if(PositionGetTicket(i)>0 && PositionGetString(POSITION_SYMBOL)==_Symbol) return true;
   for(int i=0;i<OrdersTotal();i++)
      if(OrderGetTicket(i)>0 && OrderGetString(ORDER_SYMBOL)==_Symbol) return true;
   return false;
}

bool NewsBrokerAttemptExists(NewsCalendarRow &row)
{
   if(!HistorySelect((datetime)(row.release-86400+newsOffset),TimeTradeServer())) return true;
   for(int i=0;i<HistoryOrdersTotal();i++)
   {
      ulong ticket=HistoryOrderGetTicket(i);
      if(HistoryOrderGetString(ticket,ORDER_SYMBOL)!=_Symbol ||
         (ulong)HistoryOrderGetInteger(ticket,ORDER_MAGIC)!=NewsMagicNumber) continue;
      long placed=(long)HistoryOrderGetInteger(ticket,ORDER_TIME_SETUP)-newsOffset;
      if(HistoryOrderGetString(ticket,ORDER_COMMENT)=="GN:"+row.key ||
         (placed>=row.release-60 && placed<row.release)) return true;
   }
   return false;
}

bool NewsLossBudget(double newRisk,bool riskAtStopKnown)
{
   if(!NewsOptionalLimitValid(NewsMaxDailyLoss)) return false;
   if(NewsMaxDailyLoss==0.0) return true; // Disabled is an approved policy, not an unconfigured blocker.
   long now=(long)TimeGMT(),start=(now/86400)*86400;
   if(!HistorySelect((datetime)(start+newsOffset),TimeTradeServer())) return false;
   double net=0;
   for(int i=0;i<HistoryDealsTotal();i++)
   {
      ulong deal=HistoryDealGetTicket(i);
      if((ulong)HistoryDealGetInteger(deal,DEAL_MAGIC)!=NewsMagicNumber) continue;
      net+=HistoryDealGetDouble(deal,DEAL_PROFIT)+HistoryDealGetDouble(deal,DEAL_COMMISSION)+
         HistoryDealGetDouble(deal,DEAL_SWAP)+HistoryDealGetDouble(deal,DEAL_FEE);
   }
   for(int i=0;i<PositionsTotal();i++)
      if(PositionGetTicket(i)>0 && (ulong)PositionGetInteger(POSITION_MAGIC)==NewsMagicNumber)
         net+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
   // With no SL this is a gate on already incurred/floating losses, NOT a bound
   // on the prospective loss of the position. Never label its risk as zero.
   if(!riskAtStopKnown) return MathMax(0.0,-net)<NewsMaxDailyLoss;
   return MathMax(0.0,-net)+newRisk<=NewsMaxDailyLoss;
}

bool NewsPermissions()
{
   return (bool)TerminalInfoInteger(TERMINAL_CONNECTED) && (bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) &&
      (bool)MQLInfoInteger(MQL_TRADE_ALLOWED) && (bool)AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) &&
      (bool)AccountInfoInteger(ACCOUNT_TRADE_EXPERT) && SymbolInfoInteger(_Symbol,SYMBOL_TRADE_MODE)==SYMBOL_TRADE_MODE_FULL &&
      (SymbolInfoInteger(_Symbol,SYMBOL_ORDER_MODE)&SYMBOL_ORDER_STOP)!=0 &&
      (SymbolInfoInteger(_Symbol,SYMBOL_ORDER_MODE)&SYMBOL_ORDER_TP)!=0 &&
      (NewsStopLossUSD<=0 || (SymbolInfoInteger(_Symbol,SYMBOL_ORDER_MODE)&SYMBOL_ORDER_SL)!=0);
}

bool NewsRealLotFits(double lots,double price,double stop,double target,long release)
{
   double margin=0,referencePnl=0;
   double referenceClose=stop>0?stop:price-10.0; // Entry-capital benchmark only; never attaches a news SL.
   if(referenceClose<=0 || !OrderCalcMargin(ORDER_TYPE_BUY,_Symbol,lots,price,margin) ||
      !OrderCalcProfit(ORDER_TYPE_BUY,_Symbol,lots,price,referenceClose,referencePnl) || referencePnl>=0 ||
      !LabsRealUsdRiskAllowed(AccountInfoDouble(ACCOUNT_EQUITY),AccountInfoDouble(ACCOUNT_MARGIN_FREE),
         margin,-referencePnl,(int)AccountInfoInteger(ACCOUNT_CURRENCY_DIGITS))) return false;
   MqlTradeRequest request={};MqlTradeCheckResult check={};
   request.action=TRADE_ACTION_PENDING;request.symbol=_Symbol;request.magic=NewsMagicNumber;
   request.type=ORDER_TYPE_BUY_STOP;request.volume=lots;request.price=price;request.sl=stop;request.tp=target;
   request.type_filling=ORDER_FILLING_RETURN;request.type_time=ORDER_TIME_SPECIFIED;
   request.expiration=(datetime)(release+NewsPendingExpirySeconds+newsOffset);
   return OrderCheck(request,check) && (check.retcode==0 || check.retcode==TRADE_RETCODE_DONE) &&
      MathIsValidNumber(check.margin_free) && check.margin_free>=0;
}

double NewsFitRealLot(double requested,double price,double stop,double target,long release)
{
   double minimum=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN),maximum=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX),step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(!MathIsValidNumber(requested) || minimum<=0 || maximum<minimum || step<=0 || requested<minimum) return 0;
   requested=MathMin(requested,maximum);
   long left=0,right=(long)MathFloor((requested-minimum)/step+1e-8),best=-1;
   while(left<=right)
   {
      if(!NewsSubmissionWindow((long)TimeGMT(),release,NewsExecutionToleranceSeconds)) return 0;
      long mid=left+(right-left)/2;double candidate=NormalizeDouble(minimum+(double)mid*step,8);
      if(NewsRealLotFits(candidate,price,stop,target,release)) { best=mid;left=mid+1; }
      else right=mid-1;
   }
   return best<0?0:NormalizeDouble(minimum+(double)best*step,8);
}

void NewsSubmit(NewsCalendarRow &row,double inheritedLot,bool authorized,ulong originalMagic)
{
   long now=(long)TimeGMT();
   if(!NewsFamilyEnabled(row.family) || !row.allowed) return;
   if(!NewsSubmissionWindow(now,row.release,NewsExecutionToleranceSeconds)) return;
   if((newsState=="PENDING" || newsState=="TRIGGERED" || newsState=="PRE_NEWS_TRIGGER") && newsRelease==row.release) return;
   newsRelease=row.release;newsEventKey=row.key;
   if(FileIsExist(NewsLedgerName(row.release),FILE_COMMON)) return; // Existing authority: reconciliation only.
   newsTicket=0;newsRetcode=0;
   if(!newsFeedValid || !newsClockValid || now-row.verified>600 || now<row.verified || newsEmergency)
   { NewsAudit("BLOCKED","CALENDAR_OR_CLOCK_UNVERIFIED");return; }
   MqlTick tick;
   if(!SymbolInfoTick(_Symbol,tick) || tick.ask<=0 || tick.bid<=0 || tick.ask<tick.bid)
   { NewsAudit("BLOCKED","QUOTE_UNAVAILABLE");return; }
   newsAsk=tick.ask;newsBid=tick.bid;newsQuoteTime=(long)tick.time-newsOffset;
   long age=now-newsQuoteTime;
   double size=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   newsEntry=NormalizeDouble(NewsRoundEntry(tick.ask,size),_Digits);
   if(age< -NewsMaxClockSkewSeconds || age>NewsMaxQuoteAgeSeconds || newsEntry<tick.ask+10.0-1e-8)
   { NewsAudit("BLOCKED","QUOTE_STALE_OR_INVALID");return; }
   if(NewsSimulation)
   {
      // Simulations do not consume the real submission ledger or create an order.
      NewsAudit("VALIDATING",NewsRiskConfigured()?"SIMULATION_NO_ORDER":"SIMULATION_RISK_INCOMPLETE");return;
   }
   if(!NewsTradingEnabled || !authorized || !NewsRiskConfigured() || NewsMagicNumber==originalMagic ||
      (NewsDemoOnly && AccountInfoInteger(ACCOUNT_TRADE_MODE)!=ACCOUNT_TRADE_MODE_DEMO))
   { NewsAudit("BLOCKED","RISK_OR_EXECUTION_NOT_APPROVED");return; }
   if(!NewsPermissions() || NewsHasExposure() || PositionsTotal()>=NewsMaxConcurrentPositions)
   { NewsAudit("BLOCKED","PERMISSIONS_OR_EXISTING_EXPOSURE");return; }
   if(NewsBrokerAttemptExists(row)) { NewsAudit("BLOCKED","BROKER_HISTORY_ALREADY_ATTEMPTED");return; }
   if(!NewsSpreadAllowed(tick.bid,tick.ask,NewsMaxSpreadUSD) || (SymbolInfoInteger(_Symbol,SYMBOL_EXPIRATION_MODE)&SYMBOL_EXPIRATION_SPECIFIED)==0)
   { NewsAudit("BLOCKED","SPREAD_OR_SERVER_EXPIRY");return; }
   double minimumDistance=MathMax((double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL),
                                 (double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL))*_Point;
   if(newsEntry-tick.ask<minimumDistance) { NewsAudit("BLOCKED","BROKER_DISTANCE_INCOMPATIBLE");return; }
   bool hasStop=NewsStopLossUSD>0.0;
   double sl=hasStop?NormalizeDouble(MathFloor((newsEntry-NewsStopLossUSD)/size+1e-10)*size,_Digits):0.0;
   double tp=NormalizeDouble(NewsTargetPrice(newsEntry,NewsTargetDistance(row.family),size),_Digits);
   if((hasStop && (sl<=0 || newsEntry-sl<minimumDistance)) || tp<=0 || tp-newsEntry<minimumDistance)
   { NewsAudit("BLOCKED","STOPS_INVALID");return; }
   double lots=NewsFixedLots>0?NewsFixedLots:inheritedLot;
   double minimum=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN),maximum=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX),step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   if(minimum<=0 || maximum<minimum || step<=0 || SymbolInfoDouble(_Symbol,SYMBOL_TRADE_CONTRACT_SIZE)<=0)
   { NewsAudit("BLOCKED","CONTRACT_UNVERIFIED");return; }
   if(NewsRiskPercent>0)
   {
      double unitRisk=0;
      if(!OrderCalcProfit(ORDER_TYPE_BUY,_Symbol,minimum,newsEntry,sl,unitRisk) || unitRisk>=0)
      { NewsAudit("BLOCKED","RISK_CALCULATION_FAILED");return; }
      lots=MathFloor((AccountInfoDouble(ACCOUNT_EQUITY)*NewsRiskPercent/100.0/(-unitRisk/minimum))/step+1e-10)*step;
   }
   if(LabsRealUsdPolicyApplies(AccountInfoInteger(ACCOUNT_TRADE_MODE),AccountInfoString(ACCOUNT_CURRENCY)))
   {
      if(NewsReduceRealLotToFit) lots=NewsFitRealLot(lots,newsEntry,sl,tp,row.release);
      else if(!NewsRealLotFits(lots,newsEntry,sl,tp,row.release)) lots=0;
   }
   if(lots<minimum-1e-9 || lots>maximum+1e-9 || MathAbs(lots/step-MathRound(lots/step))>1e-6)
   { NewsAudit("BLOCKED","VOLUME_INVALID");return; }
   double loss=0,margin=0;
   if((hasStop && (!OrderCalcProfit(ORDER_TYPE_BUY,_Symbol,lots,newsEntry,sl,loss) || loss>=0)) ||
      !OrderCalcMargin(ORDER_TYPE_BUY,_Symbol,lots,newsEntry,margin) || !MathIsValidNumber(margin) ||
      !NewsBrokerMarginAllowed(AccountInfoDouble(ACCOUNT_MARGIN_FREE),margin) || !NewsLossBudget(-loss,hasStop))
   { NewsAudit("BLOCKED","LOSS_OR_MARGIN_LIMIT");return; }
   // Existing account-specific risk policy remains an additional gate.
   if(!NewsBrokerMarginOnly && (hasStop ? !NewsOriginalRisk(lots,newsEntry,sl) : !NewsOriginalMargin(margin)))
   { NewsAudit("BLOCKED","EXISTING_ACCOUNT_RISK_LIMIT");return; }
   MqlTradeRequest request={};MqlTradeCheckResult check={};MqlTradeResult result={};
   request.action=TRADE_ACTION_PENDING;request.symbol=_Symbol;request.magic=NewsMagicNumber;
   request.type=ORDER_TYPE_BUY_STOP;request.volume=lots;request.price=newsEntry;request.sl=sl;
   // A TP attached to the pending level could exit at the wrong distance on a gap.
   // Attach it from the actual fill in OnTradeTransaction, then verify/retry on ticks/timer.
   request.tp=tp; // Preflight target capability/geometry before leaving it unset until the fill.
   request.type_filling=ORDER_FILLING_RETURN;request.type_time=ORDER_TIME_SPECIFIED;
   request.expiration=(datetime)(row.release+NewsPendingExpirySeconds+newsOffset);
   request.comment="GN:"+row.key;
   if(!OrderCheck(request,check) || (check.retcode!=0 && check.retcode!=TRADE_RETCODE_DONE) ||
      !MathIsValidNumber(check.margin_free) || check.margin_free<0)
   { newsRetcode=check.retcode;NewsAudit("BLOCKED","ORDER_CHECK_REJECTED");return; }
   request.tp=0.0;
   // Recheck clock/quote and flatness immediately before the only send attempt.
   MqlTick finalTick;
   if(!NewsSubmissionWindow((long)TimeGMT(),row.release,NewsExecutionToleranceSeconds) || NewsHasExposure() ||
      !SymbolInfoTick(_Symbol,finalTick) || (long)TimeGMT()-((long)finalTick.time-newsOffset)>NewsMaxQuoteAgeSeconds ||
      finalTick.ask>tick.ask+size*0.01 || !NewsSpreadAllowed(finalTick.bid,finalTick.ask,NewsMaxSpreadUSD)) return;
   string ledger=NewsLedgerName(row.release);
   int authority=FileOpen(ledger,FILE_COMMON|FILE_READ|FILE_WRITE|FILE_TXT|FILE_ANSI);
   if(authority==INVALID_HANDLE) { NewsAudit("BLOCKED","AUTHORITY_BUSY");return; }
   if(FileSize(authority)>0) { FileClose(authority);NewsAudit("BLOCKED","ALREADY_ATTEMPTED_RECONCILE_ONLY");return; }
   if(!NewsSaveTarget(row)) { FileClose(authority);NewsAudit("ERROR","TARGET_METADATA_UNAVAILABLE");return; }
   // This record is flushed BEFORE submission and is never cleared automatically.
   FileWriteString(authority,"SUBMITTING "+row.key+" "+IntegerToString((long)TimeGMT()));FileFlush(authority);
   NewsAudit("SUBMITTING","ONE_DURABLE_ATTEMPT");
   if(!NewsSubmissionWindow((long)TimeGMT(),row.release,NewsExecutionToleranceSeconds))
   { FileClose(authority);NewsAudit("SKIPPED","EXECUTION_WINDOW_MISSED");return; }
   bool sent=OrderSend(request,result);newsRetcode=result.retcode;newsTicket=result.order;
   FileSeek(authority,0,SEEK_END);FileWriteString(authority,"\n"+IntegerToString((long)result.retcode)+" "+IntegerToString((long)result.order));
   FileFlush(authority);FileClose(authority);
   if(sent && (result.retcode==TRADE_RETCODE_PLACED || result.retcode==TRADE_RETCODE_DONE) && result.order>0 && OrderSelect(result.order))
   { newsEntry=OrderGetDouble(ORDER_PRICE_OPEN);NewsAudit("PENDING","BROKER_CONFIRMED"); }
   else NewsAudit("ERROR","SUBMISSION_UNCONFIRMED_NO_RESEND");
}

bool NewsMaintainTarget(ulong ticket,double distance,string key)
{
   if(!PositionSelectByTicket(ticket) || PositionGetString(POSITION_SYMBOL)!=_Symbol ||
      (ulong)PositionGetInteger(POSITION_MAGIC)!=NewsMagicNumber ||
      (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE)!=POSITION_TYPE_BUY) return false;
   double entry=PositionGetDouble(POSITION_PRICE_OPEN),currentStop=PositionGetDouble(POSITION_SL);
   double size=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   double target=NormalizeDouble(NewsTargetPrice(entry,distance,size),_Digits);
   if(target<=0) { NewsAudit("ERROR","TARGET_CONFIGURATION_INVALID");return false; }
   ulong id=(ulong)PositionGetInteger(POSITION_IDENTIFIER);
   double operationNet=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
   if(!HistorySelectByPosition(id)) { NewsAudit("ERROR","TARGET_OWNERSHIP_UNVERIFIED");return false; }
   for(int j=0;j<HistoryDealsTotal();j++)
   {
      ulong deal=HistoryDealGetTicket(j);long kind=HistoryDealGetInteger(deal,DEAL_ENTRY);
      operationNet+=HistoryDealGetDouble(deal,DEAL_PROFIT)+HistoryDealGetDouble(deal,DEAL_SWAP)+
         HistoryDealGetDouble(deal,DEAL_COMMISSION)+HistoryDealGetDouble(deal,DEAL_FEE);
      if((kind==DEAL_ENTRY_IN || kind==DEAL_ENTRY_INOUT) &&
         (ulong)HistoryDealGetInteger(deal,DEAL_MAGIC)!=NewsMagicNumber)
      { NewsAudit("ERROR","TARGET_MIXED_POSITION");return false; }
   }
   if(!PositionSelectByTicket(ticket)) return false;
   double capital=0,lossLimit=0;
   if(NewsLoadCapitalProtection(key,capital,lossLimit))
   {
      bool latched=newsCapitalTriggeredKey==key || FileIsExist(NewsLossLatchFile(key),FILE_COMMON);
      if(NewsCapitalCloseRequired(operationNet,lossLimit,latched))
      {
         if(!latched)
         {
            newsCapitalTriggeredKey=key;
            int latch=FileOpen(NewsLossLatchFile(key),FILE_COMMON|FILE_WRITE|FILE_TXT|FILE_ANSI);
            if(latch!=INVALID_HANDLE) { FileWriteString(latch,"CAPITAL_PROTECTION_TRIGGERED");FileFlush(latch);FileClose(latch); }
         }
         bool sent=newsTrade.PositionClose(ticket);newsRetcode=newsTrade.ResultRetcode();
         bool confirmed=sent && !PositionSelectByTicket(ticket);
         NewsAudit(confirmed?"COMPLETED":"ERROR",confirmed?"CAPITAL_PROTECTION_CLOSE_CONFIRMED":"CAPITAL_PROTECTION_CLOSE_PENDING");
         return false;
      }
   }
   if(MathAbs(PositionGetDouble(POSITION_TP)-target)<size*0.25) return true;
   MqlTick quote;
   if(!SymbolInfoTick(_Symbol,quote) || quote.bid<=0 ||
      (long)TimeGMT()-((long)quote.time-newsOffset)>NewsMaxQuoteAgeSeconds)
   { NewsAudit("ERROR","TARGET_QUOTE_UNAVAILABLE");return false; }
   if(quote.bid>=target)
   {
      bool sent=newsTrade.PositionClose(ticket);newsRetcode=newsTrade.ResultRetcode();
      bool confirmed=sent && !PositionSelectByTicket(ticket);
      NewsAudit(confirmed?"COMPLETED":"ERROR",confirmed?"TARGET_CLOSE_CONFIRMED":"TARGET_CLOSE_PENDING");
      return false; // A completed close must not be overwritten with TRIGGERED.
   }
   bool sent=newsTrade.PositionModify(ticket,currentStop,target);newsRetcode=newsTrade.ResultRetcode();
   bool confirmed=sent && (newsRetcode==TRADE_RETCODE_DONE || newsRetcode==TRADE_RETCODE_NO_CHANGES) &&
      PositionSelectByTicket(ticket) && MathAbs(PositionGetDouble(POSITION_TP)-target)<size*0.25;
   if(!confirmed) NewsAudit("ERROR","TARGET_UPDATE_PENDING");
   return confirmed;
}

void NewsReconcile()
{
   newsTrade.SetExpertMagicNumber(NewsMagicNumber);
   long now=(long)TimeGMT();
   for(int i=OrdersTotal()-1;i>=0;i--)
   {
      ulong ticket=OrderGetTicket(i);
      if(ticket==0 || OrderGetString(ORDER_SYMBOL)!=_Symbol || (ulong)OrderGetInteger(ORDER_MAGIC)!=NewsMagicNumber) continue;
      string comment=OrderGetString(ORDER_COMMENT),key=StringSubstr(comment,3);
      long originalRelease=(long)OrderGetInteger(ORDER_TIME_EXPIRATION)-newsOffset-NewsPendingExpirySeconds;
      bool valid=false;
      for(int n=0;n<ArraySize(newsRows);n++)
         if(newsRows[n].key==key && newsRows[n].allowed && newsRows[n].release==originalRelease &&
            now<newsRows[n].release+NewsPendingExpirySeconds && NewsFamilyEnabled(newsRows[n].family)) valid=true;
      newsTicket=ticket;newsEventKey=key;
      if(!valid || newsEmergency || !newsFeedValid || !NewsTradingEnabled)
      {
         bool sent=newsTrade.OrderDelete(ticket);newsRetcode=newsTrade.ResultRetcode();
         NewsAudit(sent && !OrderSelect(ticket)?"CANCELLED":"ERROR",sent && !OrderSelect(ticket)?"CANCEL_CONFIRMED":"CANCEL_PENDING");
      }
      else { newsEntry=OrderGetDouble(ORDER_PRICE_OPEN);newsRelease=originalRelease;NewsAudit("PENDING","BROKER_CONFIRMED"); }
   }
   for(int i=0;i<PositionsTotal();i++)
   {
      if(PositionGetTicket(i)==0 || PositionGetString(POSITION_SYMBOL)!=_Symbol || (ulong)PositionGetInteger(POSITION_MAGIC)!=NewsMagicNumber) continue;
      newsTicket=(ulong)PositionGetInteger(POSITION_TICKET);
      newsPositionId=(ulong)PositionGetInteger(POSITION_IDENTIFIER);
      string key=StringSubstr(PositionGetString(POSITION_COMMENT),3);
      double distance=0;long release=0;
      if(NewsLoadTarget(key,distance,release))
      {
         newsRelease=release;newsEventKey=key;newsEntry=PositionGetDouble(POSITION_PRICE_OPEN);
         long opened=(long)PositionGetInteger(POSITION_TIME)-newsOffset;
         if(NewsMaintainTarget(newsTicket,distance,key))
            NewsAudit(opened<newsRelease?"PRE_NEWS_TRIGGER":"TRIGGERED","BROKER_POSITION_AND_TARGET_CONFIRMED");
      }
      else NewsAudit("ERROR","TARGET_EVENT_UNVERIFIED");
      // Position expiry is unrelated to pending expiry. Preserve any existing SL.
   }
   if(newsTicket>0 && !OrderSelect(newsTicket) && !PositionSelectByTicket(newsTicket) &&
      HistoryOrderSelect(newsTicket) && (ulong)HistoryOrderGetInteger(newsTicket,ORDER_MAGIC)==NewsMagicNumber)
   {
      long state=HistoryOrderGetInteger(newsTicket,ORDER_STATE);
      if(state==ORDER_STATE_EXPIRED) NewsAudit("EXPIRED","BROKER_EXPIRY_CONFIRMED");
      else if(state==ORDER_STATE_CANCELED) NewsAudit("CANCELLED","BROKER_CANCEL_CONFIRMED");
      else if(state==ORDER_STATE_REJECTED) NewsAudit("ERROR","BROKER_REJECT_CONFIRMED");
   }
   if(newsPositionId>0)
   {
      bool stillOpen=false;
      for(int i=0;i<PositionsTotal();i++)
         if(PositionGetTicket(i)>0 && (ulong)PositionGetInteger(POSITION_IDENTIFIER)==newsPositionId) stillOpen=true;
      if(!stillOpen && HistorySelectByPosition(newsPositionId))
      {
         double entered=0,exited=0;bool exclusive=true;
         for(int j=0;j<HistoryDealsTotal();j++)
         {
            ulong deal=HistoryDealGetTicket(j);long kind=HistoryDealGetInteger(deal,DEAL_ENTRY);
            if(kind==DEAL_ENTRY_IN || kind==DEAL_ENTRY_INOUT)
            {
               if((ulong)HistoryDealGetInteger(deal,DEAL_MAGIC)!=NewsMagicNumber ||
                  HistoryDealGetString(deal,DEAL_SYMBOL)!=_Symbol || kind==DEAL_ENTRY_INOUT) exclusive=false;
               entered+=HistoryDealGetDouble(deal,DEAL_VOLUME);
               string key=StringSubstr(HistoryDealGetString(deal,DEAL_COMMENT),3);
               double distance=0;long release=0;
               if(NewsLoadTarget(key,distance,release)) { newsEventKey=key;newsRelease=release; }
            }
            else if(kind==DEAL_ENTRY_OUT || kind==DEAL_ENTRY_OUT_BY) exited+=HistoryDealGetDouble(deal,DEAL_VOLUME);
         }
         if(exclusive && entered>0 && MathAbs(entered-exited)<1e-8)
         { NewsAudit("COMPLETED","BROKER_NEWS_EXIT_CONFIRMED");newsPositionId=0; }
      }
   }
}

void NewsOnTradeTransaction(const MqlTradeTransaction &transaction)
{
   if(transaction.type==TRADE_TRANSACTION_DEAL_ADD && HistoryDealSelect(transaction.deal) &&
      (ulong)HistoryDealGetInteger(transaction.deal,DEAL_MAGIC)==NewsMagicNumber &&
      HistoryDealGetString(transaction.deal,DEAL_SYMBOL)==_Symbol)
      newsPositionId=(ulong)HistoryDealGetInteger(transaction.deal,DEAL_POSITION_ID);
   NewsReconcile();NewsStatus();
}

void NewsManageOnTick()
{
   // Do not throttle protective exits to the one-second calendar/telemetry pulse.
   for(int i=0;i<PositionsTotal();i++)
      if(PositionGetTicket(i)>0 && PositionGetString(POSITION_SYMBOL)==_Symbol &&
         (ulong)PositionGetInteger(POSITION_MAGIC)==NewsMagicNumber)
      { NewsReconcile();return; }
}

void NewsStatus()
{
   double initialCapital=0,lossLimit=0;
   bool protectionKnown=NewsLoadCapitalProtection(newsEventKey,initialCapital,lossLimit);
   string protection=protectionKnown?"{\"capitalReference\":"+DoubleToString(initialCapital,8)+
      ",\"lossLimit\":"+DoubleToString(lossLimit,8)+",\"currency\":\""+NewsJson(AccountInfoString(ACCOUNT_CURRENCY))+
      "\",\"triggered\":"+((newsCapitalTriggeredKey==newsEventKey || FileIsExist(NewsLossLatchFile(newsEventKey),FILE_COMMON))?"true":"false")+"}":"null";
   string json="{\"schema\":1,\"login\":\""+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"\",\"asOf\":"+IntegerToString((long)TimeGMT())+",\"mode\":"+
      IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+",\"state\":\""+NewsJson(newsState)+"\",\"reason\":\""+NewsJson(newsReason)+
      "\",\"brokerOffset\":"+IntegerToString(newsOffset)+",\"ask\":"+(newsAsk>0?DoubleToString(newsAsk,_Digits):"null")+
      ",\"bid\":"+(newsBid>0?DoubleToString(newsBid,_Digits):"null")+",\"quoteTime\":"+IntegerToString(newsQuoteTime)+
      ",\"entry\":"+(newsEntry>0?DoubleToString(newsEntry,_Digits):"null")+",\"ticket\":\""+IntegerToString((long)newsTicket)+
      "\",\"eventKey\":\""+newsEventKey+"\",\"releaseUtc\":"+IntegerToString(newsRelease)+
      ",\"traditionalBlocked\":"+(newsBlocked?"true":"false")+",\"simulation\":"+(NewsSimulation?"true":"false")+
      ",\"retcode\":"+IntegerToString((long)newsRetcode)+",\"policy\":{\"takeProfitNFPUSD\":"+DoubleToString(NewsTakeProfitNFPUSD,8)+
      ",\"takeProfitCPIUSD\":"+DoubleToString(NewsTakeProfitCPIUSD,8)+",\"takeProfitPPIUSD\":"+DoubleToString(NewsTakeProfitPPIUSD,8)+
      ",\"stopLossUSD\":"+DoubleToString(NewsStopLossUSD,8)+",\"pendingExpirySeconds\":"+IntegerToString(NewsPendingExpirySeconds)+
      ",\"riskConfigured\":"+(NewsRiskConfigured()?"true":"false")+",\"maxSpreadUSD\":"+DoubleToString(NewsMaxSpreadUSD,8)+
      ",\"maxDailyLoss\":"+DoubleToString(NewsMaxDailyLoss,8)+",\"brokerMarginOnly\":"+(NewsBrokerMarginOnly?"true":"false")+
      ",\"capitalLossPercent\":"+DoubleToString(NewsCapitalLossPercent,10)+",\"tradingEnabled\":"+(NewsTradingEnabled?"true":"false")+
      ",\"demoOnly\":"+(NewsDemoOnly?"true":"false")+",\"reduceRealLotToFit\":"+(NewsReduceRealLotToFit?"true":"false")+
      ",\"realCapitalMultiplier\":1.10,\"realBenchmarkMoveUSD\":10.0},\"account\":{\"currency\":\""+NewsJson(AccountInfoString(ACCOUNT_CURRENCY))+
      "\",\"equity\":"+DoubleToString(AccountInfoDouble(ACCOUNT_EQUITY),8)+",\"margin\":"+DoubleToString(AccountInfoDouble(ACCOUNT_MARGIN),8)+
      ",\"freeMargin\":"+DoubleToString(AccountInfoDouble(ACCOUNT_MARGIN_FREE),8)+",\"stopOutMode\":"+
      IntegerToString(AccountInfoInteger(ACCOUNT_MARGIN_SO_MODE))+",\"stopOutLevel\":"+DoubleToString(AccountInfoDouble(ACCOUNT_MARGIN_SO_SO),8)+
      ",\"marginCallLevel\":"+DoubleToString(AccountInfoDouble(ACCOUNT_MARGIN_SO_CALL),8)+"},\"capitalProtection\":"+protection+",\"tradeControl\":"+GalaxyTradeSnapshot()+"}";
   int file=FileOpen("macro-news-status.tmp",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);
   if(file==INVALID_HANDLE) return;
   FileWriteString(file,json);FileFlush(file);FileClose(file);
   FileMove("macro-news-status.tmp",0,"macro-news-status.json",FILE_REWRITE);
}

void NewsPulse(ulong originalMagic,double inheritedLot,bool authorized)
{
   long now=(long)TimeGMT();
   if(now==newsLastPulse) return;newsLastPulse=now;
   // Exact supported symbol. Suffixes require verified deployment configuration.
   if(_Symbol!="XAUUSD") { newsBlocked=true;NewsAudit("BLOCKED","SYMBOL_NOT_AUTHORIZED");return; }
   newsTrade.SetAsyncMode(false);newsTrade.SetTypeFillingBySymbol(_Symbol);
   newsTrade.SetDeviationInPoints((ulong)MathRound(DesviacionMaximaUSD/_Point));
   long rawOffset=(long)TimeTradeServer()-now;
   newsOffset=(long)MathRound((double)rawOffset/60.0)*60;
   MqlTick current;
   if(SymbolInfoTick(_Symbol,current) && current.ask>0 && current.bid>0)
   { newsAsk=current.ask;newsBid=current.bid;newsQuoteTime=(long)current.time-newsOffset; }
   newsFeedValid=NewsReadCalendar();
   newsClockValid=newsClockValid && MathAbs((double)(rawOffset-newsOffset))<=NewsMaxClockSkewSeconds && MathAbs((double)newsOffset)<=64800;
   if(NewsProtectionEnabled) NewsProtect(originalMagic,now);else newsBlocked=false;
   NewsReconcile();
   for(int i=0;i<ArraySize(newsRows);i++)
      if(newsRows[i].allowed && NewsFamilyEnabled(newsRows[i].family)) NewsSubmit(newsRows[i],inheritedLot,authorized,originalMagic);
   if(!newsFeedValid || !newsClockValid) NewsAudit("BLOCKED","FEED_OR_CLOCK_UNAVAILABLE");
   else if(newsEmergency) NewsAudit("BLOCKED","EMERGENCY_STOP");
   else if(newsBlocked && newsState!="PENDING" && newsState!="PRE_NEWS_TRIGGER" && newsState!="TRIGGERED" && newsState!="VALIDATING")
      NewsAudit("BLOCKED",now>=newsRelease?"POST_NEWS_60_MINUTES":"PRE_NEWS_PROTECTION");
   else if(!newsBlocked && (newsState=="BLOCKED" || (newsState=="VALIDATING" && now>newsRelease+60))) NewsAudit("SCHEDULED","TRADITIONAL_STRATEGY_AVAILABLE");
   if(newsRelease>0 && now>newsRelease-60+NewsExecutionToleranceSeconds && now<newsRelease &&
      newsState!="PENDING" && newsState!="TRIGGERED" && newsState!="PRE_NEWS_TRIGGER" &&
      newsState!="ERROR" && newsState!="VALIDATING") NewsAudit("SKIPPED","EXECUTION_WINDOW_MISSED");
   NewsStatus();
}

bool NewsTraditionalAllowed()
{
   if(!NewsProtectionEnabled) return true;
   long now=(long)TimeGMT();
   if(newsBlocked || !newsFeedValid || !newsClockValid || newsEmergency || MathAbs((double)(now-newsFeedClock))>10) return false;
   for(int i=0;i<ArraySize(newsRows);i++)
      if(newsRows[i].allowed && NewsGuardWindow(now,newsRows[i].release,(int)newsResume)) return false;
   return true;
}
#endif
