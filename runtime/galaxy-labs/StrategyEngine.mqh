#ifndef GALAXY_STRATEGY_ENGINE
#define GALAXY_STRATEGY_ENGINE
#include "StrategyPolicy.mqh"
#include "StrategyLearning.mqh"
const ulong StrategySweepMagic=97261211,StrategyRunnerMagic=97261212;
string strategyActive="ranges",strategyDesired="ranges",strategyScope="",strategyStatus="stale",strategySignal="null",strategyIntent="";
long strategyRevision=0,strategyDesiredRevision=0,strategyPublished=0,strategyExpiry=0;
bool strategyLoaded=false,strategyFresh=false,strategyUncertain=false,strategyPersistenceValid=true;
datetime strategyRunnerBar=0;
string StrategyBase(){return "galaxy-strategy-"+IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+"-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+strategyScope;}
bool StrategyAtomic(string name,string data,bool common=true)
{
 int flags=FILE_WRITE|FILE_TXT|FILE_ANSI|(common?FILE_COMMON:0);int file=FileOpen(name+".tmp",flags,0,CP_UTF8);if(file==INVALID_HANDLE)return false;
 bool ok=FileWriteString(file,data)>0;FileFlush(file);FileClose(file);return ok&&FileMove(name+".tmp",common?FILE_COMMON:0,name,FILE_REWRITE|(common?FILE_COMMON:0));
}
bool StrategySaveState()
{return StrategyAtomic(StrategyBase()+".csv",strategyActive+","+IntegerToString(strategyRevision)+","+strategyDesired+","+IntegerToString(strategyDesiredRevision)+","+strategyIntent+"\n");}
int StrategyClaim(string name,string data)
{
 // No share flags: concurrent charts cannot both own this exact attempt.
 int file=FileOpen(name,FILE_READ|FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON,0,CP_UTF8);if(file==INVALID_HANDLE)return INVALID_HANDLE;
 if(FileSize(file)>0){FileClose(file);return INVALID_HANDLE;}
 if(FileWriteString(file,data)==0){FileClose(file);return INVALID_HANDLE;}FileFlush(file);return file;
}
void StrategyAbortUnsent()
{string old=strategyIntent;strategyIntent="";if(StrategySaveState())strategyUncertain=false;else strategyIntent=old;}
bool StrategyMagicOwned(ulong magic){return magic==StrategySweepMagic||magic==StrategyRunnerMagic;}
bool StrategyOwnPositionSelected()
{
 ulong magic=(ulong)PositionGetInteger(POSITION_MAGIC);return PositionGetString(POSITION_SYMBOL)==_Symbol&&StrategyMagicOwned(magic);
}
bool StrategyUnresolved(){return strategyUncertain||galaxyManualUncertain;}
bool StrategyEntryUncertain(){return strategyUncertain||!strategyPersistenceValid;}
void StrategyLoadScopeState()
{
 if(strategyLoaded&&strategyScope!=galaxyActiveScope){strategyPersistenceValid=false;strategyUncertain=true;return;}
 if(strategyLoaded||!GalaxySafeToken(galaxyActiveScope,true))return;
 strategyScope=galaxyActiveScope;strategyLoaded=true;StrategyLoadObservations();string name=StrategyBase()+".csv";
 if(!FileIsExist(name,FILE_COMMON))return;
 int saved=FileOpen(name,FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,',',CP_UTF8);if(saved==INVALID_HANDLE){strategyPersistenceValid=false;strategyUncertain=true;return;}
 if(FileSize(saved)>1024){FileClose(saved);strategyPersistenceValid=false;strategyUncertain=true;return;}
 strategyActive=FileReadString(saved);strategyRevision=StringToInteger(FileReadString(saved));strategyDesired=FileReadString(saved);strategyDesiredRevision=StringToInteger(FileReadString(saved));strategyIntent=FileReadString(saved);FileClose(saved);
 if((strategyActive!="ranges"&&strategyActive!="liquidity_sweep"&&strategyActive!="adaptive_runner")||strategyRevision<0||strategyDesiredRevision<strategyRevision){strategyPersistenceValid=false;strategyUncertain=true;return;}
 strategyUncertain=strategyIntent!="";
}
void StrategyReadControl()
{
 StrategyLoadScopeState();
 strategyFresh=false;strategyStatus="stale";
 if(!strategyPersistenceValid)return;
 int file=FileOpen("galaxy-strategy-control.csv",FILE_READ|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE,0,CP_UTF8);if(file==INVALID_HANDLE)return;
 if(FileSize(file)>2048){FileClose(file);return;}
 string line=FileReadString(file);bool extra=false;while(!FileIsEnding(file)){if(FileReadString(file)!="")extra=true;}FileClose(file);
 string f[];if(extra||StringSplit(line,',',f)!=10||f[0]!="1")return;
 long published,expiry,login,mode,revision,now=(long)TimeGMT();
 if(!StrategyUInt(f[1],published)||!StrategyUInt(f[2],expiry)||!StrategyUInt(f[3],login)||!StrategyUInt(f[4],mode)||!StrategyUInt(f[8],revision)||
    published>now+2||expiry<=now||expiry-published>60||expiry<=published||login!=AccountInfoInteger(ACCOUNT_LOGIN)||mode!=AccountInfoInteger(ACCOUNT_TRADE_MODE)||
    (mode!=0&&mode!=2)||f[5]!=AccountInfoString(ACCOUNT_SERVER)||f[6]!=_Symbol||!GalaxySafeToken(f[7],true)||galaxyActiveScope!=f[7]||
    (f[9]!="ranges"&&f[9]!="liquidity_sweep"&&f[9]!="adaptive_runner"))return;
 if(strategyScope!=""&&strategyScope!=f[7])return;strategyScope=f[7];
 if(revision<strategyDesiredRevision||(revision==strategyDesiredRevision&&f[9]!=strategyDesired)||published<strategyPublished)return;
 if(revision>strategyDesiredRevision){string previous=strategyDesired;long previousRevision=strategyDesiredRevision;strategyDesired=f[9];strategyDesiredRevision=revision;
  if(!StrategySaveState()){strategyDesired=previous;strategyDesiredRevision=previousRevision;return;}}
 strategyPublished=published;strategyExpiry=expiry;strategyFresh=true;
 if(strategyActive!=strategyDesired||strategyRevision!=strategyDesiredRevision){
  strategyStatus=(PositionsTotal()>0||OrdersTotal()>0||StrategyUnresolved())?"waiting_exposure":"pending";
  if(strategyStatus=="pending"){
   string previous=strategyActive;long previousRevision=strategyRevision;strategyActive=strategyDesired;strategyRevision=strategyDesiredRevision;
   if(!StrategySaveState()){strategyActive=previous;strategyRevision=previousRevision;return;}strategySignal="null";ZeroMemory(strategyModel);
  }
 }
 if(strategyActive==strategyDesired&&strategyRevision==strategyDesiredRevision)strategyStatus="active";
 if(strategyActive!="ranges"){StrategyReadModel(strategyActive);if(strategyModel.present&&!strategyModel.valid)strategyStatus="model_invalid";}
}
bool StrategyRangesAllowed(){return strategyFresh&&TimeGMT()<strategyExpiry&&strategyStatus=="active"&&strategyActive=="ranges"&&strategyDesired=="ranges"&&!StrategyUnresolved();}
struct StrategyPosition {ulong id;string strategy,candidate;long model;bool buy,extended,manual,pendingExit;double entry,stop,risk,volume,money,lastSL,lastTP,previousSL,previousTP;};
string StrategyPositionFile(ulong id){return StrategyBase()+"-position-"+IntegerToString((long)id)+".csv";}
bool StrategySavePosition(StrategyPosition &p)
{
 return StrategyAtomic(StrategyPositionFile(p.id),p.strategy+","+p.candidate+","+IntegerToString(p.model)+","+(p.buy?"1":"0")+","+(p.extended?"1":"0")+","+(p.manual?"1":"0")+","+
 DoubleToString(p.entry,10)+","+DoubleToString(p.stop,10)+","+DoubleToString(p.risk,10)+","+DoubleToString(p.volume,10)+","+DoubleToString(p.money,10)+","+DoubleToString(p.lastSL,10)+","+DoubleToString(p.lastTP,10)+","+(p.pendingExit?"1":"0")+","+DoubleToString(p.previousSL,10)+","+DoubleToString(p.previousTP,10)+"\n");
}
bool StrategyLoadPosition(ulong id,StrategyPosition &p)
{
 int file=FileOpen(StrategyPositionFile(id),FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,',',CP_UTF8);if(file==INVALID_HANDLE)return false;
 if(FileSize(file)>2048){FileClose(file);return false;}
 p.id=id;p.strategy=FileReadString(file);p.candidate=FileReadString(file);p.model=StringToInteger(FileReadString(file));p.buy=FileReadString(file)=="1";p.extended=FileReadString(file)=="1";p.manual=FileReadString(file)=="1";
 p.entry=StringToDouble(FileReadString(file));p.stop=StringToDouble(FileReadString(file));p.risk=StringToDouble(FileReadString(file));p.volume=StringToDouble(FileReadString(file));p.money=StringToDouble(FileReadString(file));p.lastSL=StringToDouble(FileReadString(file));p.lastTP=StringToDouble(FileReadString(file));p.pendingExit=FileReadString(file)=="1";p.previousSL=StringToDouble(FileReadString(file));p.previousTP=StringToDouble(FileReadString(file));FileClose(file);
 return (p.strategy=="liquidity_sweep"||p.strategy=="adaptive_runner")&&p.entry>0&&p.stop>0&&p.risk>0&&MathIsValidNumber(p.risk)&&p.money>=0;
}
string StrategyPositionFieldsSelected()
{
 if(!StrategyOwnPositionSelected())return "";StrategyPosition p;if(!StrategyLoadPosition((ulong)PositionGetInteger(POSITION_IDENTIFIER),p))return "";
 return ",\"strategyId\":\""+p.strategy+"\",\"exitPolicy\":\""+(p.strategy=="liquidity_sweep"?"sweep_v1":"runner_v1")+"\",\"modelVersion\":"+(p.model>0?IntegerToString(p.model):"null")+",\"initialR\":"+DoubleToString(p.risk,10)+",\"manualManagement\":"+(p.manual?"true":"false");
}
double StrategyATR(){int handle=iATR(_Symbol,PERIOD_M5,14);if(handle==INVALID_HANDLE)return 0;double values[1];int copied=CopyBuffer(handle,0,1,1,values);IndicatorRelease(handle);return copied==1&&MathIsValidNumber(values[0])?values[0]:0;}
int StrategyTrend(double &strength)
{
 int fast=iMA(_Symbol,PERIOD_M15,20,0,MODE_EMA,PRICE_CLOSE),slow=iMA(_Symbol,PERIOD_M15,50,0,MODE_EMA,PRICE_CLOSE),adx=iADX(_Symbol,PERIOD_M15,14),atr=iATR(_Symbol,PERIOD_M15,14);
 double f[1],s[1],a[1],r[1];bool ok=fast!=INVALID_HANDLE&&slow!=INVALID_HANDLE&&adx!=INVALID_HANDLE&&atr!=INVALID_HANDLE;
 if(ok)ok=CopyBuffer(fast,0,1,1,f)==1&&CopyBuffer(slow,0,1,1,s)==1&&CopyBuffer(adx,0,1,1,a)==1&&CopyBuffer(atr,0,1,1,r)==1;
 if(fast!=INVALID_HANDLE)IndicatorRelease(fast);if(slow!=INVALID_HANDLE)IndicatorRelease(slow);if(adx!=INVALID_HANDLE)IndicatorRelease(adx);if(atr!=INVALID_HANDLE)IndicatorRelease(atr);
 if(ok)ok=MathIsValidNumber(f[0])&&MathIsValidNumber(s[0])&&MathIsValidNumber(a[0])&&MathIsValidNumber(r[0])&&f[0]>0&&s[0]>0&&r[0]>0;
 strength=ok?MathAbs(f[0]-s[0])/r[0]:0;if(!ok||a[0]<20||f[0]==s[0])return 0;return f[0]>s[0]?1:-1;
}
bool StrategyRecoverCandidatePosition(StrategyPosition &p,string candidate)
{
 int file=FileOpen(StrategyBase()+"-attempt-"+candidate+".csv",FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,',',CP_UTF8);if(file==INVALID_HANDLE)return false;
 string state=FileReadString(file);p.strategy=FileReadString(file);p.model=StringToInteger(FileReadString(file));p.stop=StringToDouble(FileReadString(file));FileClose(file);
 p.id=(ulong)PositionGetInteger(POSITION_IDENTIFIER);p.candidate=candidate;p.buy=PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY;p.entry=PositionGetDouble(POSITION_PRICE_OPEN);p.volume=PositionGetDouble(POSITION_VOLUME);p.risk=MathAbs(p.entry-p.stop);p.extended=false;p.manual=false;p.pendingExit=false;p.previousSL=0;p.previousTP=0;p.lastSL=PositionGetDouble(POSITION_SL);p.lastTP=PositionGetDouble(POSITION_TP);p.money=0;
 double profit=0;if(OrderCalcProfit(p.buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL,_Symbol,p.volume,p.entry,p.stop,profit))p.money=MathAbs(profit);
 if(p.risk<=0||p.stop<=0||p.entry<=0)return false;return StrategySavePosition(p);
}
bool StrategyRecoverPosition(StrategyPosition &p)
{string tag=PositionGetString(POSITION_COMMENT);return StringFind(tag,"GS:")==0&&StrategyRecoverCandidatePosition(p,StringSubstr(tag,3));}
void StrategyBindDeal(ulong deal,string candidate)
{
 if(deal==0||candidate==""||!HistoryDealSelect(deal)||HistoryDealGetString(deal,DEAL_SYMBOL)!=_Symbol)return;
 ulong magic=(ulong)HistoryDealGetInteger(deal,DEAL_MAGIC),id=(ulong)HistoryDealGetInteger(deal,DEAL_POSITION_ID);long direction=HistoryDealGetInteger(deal,DEAL_ENTRY);
 if((magic!=StrategySweepMagic&&magic!=StrategyRunnerMagic)||direction!=DEAL_ENTRY_IN||id==0)return;
 for(int i=PositionsTotal()-1;i>=0;i--)if(PositionGetTicket(i)>0&&StrategyOwnPositionSelected()&&(ulong)PositionGetInteger(POSITION_IDENTIFIER)==id){StrategyPosition p;if(!StrategyLoadPosition(id,p))StrategyRecoverCandidatePosition(p,candidate);return;}
}
void StrategyReconcileIntent()
{
 if(!strategyUncertain||strategyIntent==""||strategyScope=="")return;
 for(int i=PositionsTotal()-1;i>=0;i--){ulong ticket=PositionGetTicket(i);if(ticket==0||!StrategyOwnPositionSelected())continue;
  StrategyPosition p;bool loaded=StrategyLoadPosition((ulong)PositionGetInteger(POSITION_IDENTIFIER),p);if((!loaded||p.candidate!=strategyIntent)&&PositionGetString(POSITION_COMMENT)!="GS:"+strategyIntent)continue;
  if(!loaded&&!StrategyRecoverPosition(p))return;
  // A partially filled order remains uncertain until its broker order is terminal.
  if(OrdersTotal()>0)return;string old=strategyIntent;strategyIntent="";if(StrategySaveState())strategyUncertain=false;else strategyIntent=old;return;
 }
 if(!HistorySelect(0,TimeTradeServer()+60))return;
 for(int i=HistoryOrdersTotal()-1;i>=0;i--){ulong order=HistoryOrderGetTicket(i);if(HistoryOrderGetString(order,ORDER_SYMBOL)!=_Symbol||HistoryOrderGetString(order,ORDER_COMMENT)!="GS:"+strategyIntent)continue;
  ulong magic=(ulong)HistoryOrderGetInteger(order,ORDER_MAGIC);long state=HistoryOrderGetInteger(order,ORDER_STATE);if((magic!=StrategySweepMagic&&magic!=StrategyRunnerMagic)||(state!=ORDER_STATE_FILLED&&state!=ORDER_STATE_REJECTED&&state!=ORDER_STATE_CANCELED&&state!=ORDER_STATE_EXPIRED))continue;
  string old=strategyIntent;strategyIntent="";if(StrategySaveState())strategyUncertain=false;else strategyIntent=old;return;
 }
}
void StrategySignalValue(string key,string value)
{
 string token="\""+key+"\":";int start=StringFind(strategySignal,token);if(start<0)return;start+=StringLen(token);int end=StringFind(strategySignal,",",start);if(end<0)end=StringFind(strategySignal,"}",start);if(end<start)return;
 strategySignal=StringSubstr(strategySignal,0,start)+value+StringSubstr(strategySignal,end);
}
void StrategyVerifySignal(StrategyPosition &p,double target)
{
 if(StringFind(strategySignal,"\"id\":\""+p.candidate+"\"")<0)return;
 StrategySignalValue("state","\"executed\"");StrategySignalValue("entry",DoubleToString(p.entry,10));StrategySignalValue("sl",DoubleToString(p.stop,10));StrategySignalValue("tp",DoubleToString(target,10));StrategySignalValue("slDistance",DoubleToString(p.risk,10));StrategySignalValue("tpDistance",DoubleToString(MathAbs(target-p.entry),10));StrategySignalValue("estimatedLoss",p.money>0?DoubleToString(p.money,8):"null");StrategySignalValue("modelVersion",p.model>0?IntegerToString(p.model):"null");
 if(p.risk>10)StrategySignalValue("reason","\"fill_stop_distance_exceeded_10\"");
}
void StrategyManage()
{
 if(strategyScope=="")return;StrategyReconcileIntent();MqlTick q;if(!GalaxyManualQuote(q))return;
 double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE),atr=StrategyATR();if(tick<=0)return;
 for(int i=PositionsTotal()-1;i>=0;i--){ulong ticket=PositionGetTicket(i);if(ticket==0||!StrategyOwnPositionSelected())continue;
  StrategyPosition p;if(!StrategyLoadPosition((ulong)PositionGetInteger(POSITION_IDENTIFIER),p)&&!StrategyRecoverPosition(p))continue;
  StrategyLinkObservation(p.candidate,p.id,p.money,p.manual);
  if(GalaxyOverrideStopsSelected()){if(!p.manual){p.manual=true;StrategySavePosition(p);StrategyLinkObservation(p.candidate,p.id,p.money,true);}continue;}if(p.manual)continue;
  double entry=PositionGetDouble(POSITION_PRICE_OPEN),volume=PositionGetDouble(POSITION_VOLUME),stop=PositionGetDouble(POSITION_SL),target=PositionGetDouble(POSITION_TP);
  if(p.pendingExit){
   if(MathAbs(stop-p.lastSL)<=tick*.5&&MathAbs(target-p.lastTP)<=tick*.5){p.pendingExit=false;if(!StrategySavePosition(p))continue;}
   else if(MathAbs(stop-p.previousSL)<=tick*.5&&MathAbs(target-p.previousTP)<=tick*.5)continue; // Unknown broker modification: wait for exact evidence, never resend.
   else {p.manual=true;p.pendingExit=false;StrategySavePosition(p);StrategyLinkObservation(p.candidate,p.id,p.money,true);continue;}
  }
  if(MathAbs(entry-p.entry)>tick*.25||volume>p.volume+1e-8){p.entry=entry;p.volume=volume;p.risk=MathAbs(entry-p.stop);double profit=0;if(OrderCalcProfit(p.buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL,_Symbol,volume,entry,p.stop,profit))p.money=MathAbs(profit);if(!StrategySavePosition(p))continue;}
  StrategyVerifySignal(p,target);
  // External/manual changes take durable ownership, including terminal changes.
  if((MathAbs(stop-p.lastSL)>tick*.5||MathAbs(target-p.lastTP)>tick*.5)&&!strategyUncertain){p.manual=true;StrategySavePosition(p);StrategyLinkObservation(p.candidate,p.id,p.money,true);continue;}
  double close=p.buy?q.bid:q.ask,advance=p.buy?close-entry:entry-close,desiredSL=stop;
  bool runner=p.strategy=="adaptive_runner",wasExtended=p.extended;double distance=runner?(p.extended?60:30):10;
  double strength=0;int trend=0;if(runner&&!p.extended&&advance>=20&&advance<30)trend=StrategyTrend(strength);
  if(runner&&!p.extended&&advance>=20&&advance<30&&trend==(p.buy?1:-1)){p.extended=true;distance=60;}
  double desiredTP=PrecioAlTick(entry+(p.buy?distance:-distance),!p.buy);
  double locked=StrategyProtection(runner,advance,p.risk,atr);if(locked>0){double candidate=PrecioAlTick(entry+(p.buy?locked:-locked),p.buy);if((stop<=0||(p.buy?candidate>stop+tick*.5:candidate<stop-tick*.5))&&StopPermitido(p.buy,candidate,q))desiredSL=candidate;}
  double minDistance=MathMax((double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL),(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL))*_Point;
  if((p.buy?desiredTP-q.bid:q.ask-desiredTP)<minDistance)desiredTP=target;
  if(MathAbs(desiredSL-stop)<tick*.5&&MathAbs(desiredTP-target)<tick*.5)continue;
  // Save intended exits BEFORE modifying. A restart cannot restore another policy.
  p.pendingExit=true;p.previousSL=stop;p.previousTP=target;p.lastSL=desiredSL;p.lastTP=desiredTP;if(!StrategySavePosition(p))continue;
  CTrade strategyTrade;strategyTrade.SetAsyncMode(false);bool sent=strategyTrade.PositionModify(ticket,desiredSL,desiredTP);
  uint ret=strategyTrade.ResultRetcode();
  if(sent&&(ret==TRADE_RETCODE_DONE||ret==TRADE_RETCODE_NO_CHANGES)&&PositionSelectByTicket(ticket)&&MathAbs(PositionGetDouble(POSITION_SL)-desiredSL)<=tick*.5&&MathAbs(PositionGetDouble(POSITION_TP)-desiredTP)<=tick*.5){p.pendingExit=false;StrategySavePosition(p);}
  else if(ret==TRADE_RETCODE_REJECT||ret==TRADE_RETCODE_INVALID||ret==TRADE_RETCODE_INVALID_STOPS||ret==TRADE_RETCODE_FROZEN||ret==TRADE_RETCODE_MARKET_CLOSED||ret==TRADE_RETCODE_PRICE_OFF){p.pendingExit=false;p.extended=wasExtended;p.lastSL=stop;p.lastTP=target;StrategySavePosition(p);}
 }
 StrategyObservationPulse(q);
 StrategyClosedObservations();
}
void StrategySetSignal(string id,int side,string setup,string state,double quality,string components,double entry,double stop,double target,double estimated,string reason)
{
 strategySignal="{\"id\":\""+id+"\",\"at\":"+IntegerToString((long)TimeGMT())+",\"side\":\""+(side>0?"BUY":"SELL")+"\",\"setup\":\""+setup+"\",\"state\":\""+state+"\",\"quality\":"+DoubleToString(quality,2)+",\"components\":"+components+",\"entry\":"+DoubleToString(entry,10)+",\"sl\":"+DoubleToString(stop,10)+",\"tp\":"+DoubleToString(target,10)+",\"slDistance\":"+DoubleToString(MathAbs(entry-stop),10)+",\"tpDistance\":"+DoubleToString(MathAbs(entry-target),10)+",\"estimatedLoss\":"+(estimated>=0?DoubleToString(estimated,8):"null")+",\"currency\":\""+LabsJson(AccountInfoString(ACCOUNT_CURRENCY))+"\",\"reason\":\""+reason+"\",\"modelVersion\":"+(strategyModel.valid?IntegerToString(strategyModel.version):"null")+"}";
}
void StrategyPulse(bool entryAllowed)
{
 static ulong lastRead=0;ulong ms=GetTickCount64();if(ms-lastRead>=200){lastRead=ms;StrategyReadControl();}StrategyManage();
 if(!strategyFresh||TimeGMT()>=strategyExpiry||strategyActive=="ranges"||strategyActive!=strategyDesired||strategyRevision!=strategyDesiredRevision)return;
 MqlTick q;if(!GalaxyManualQuote(q))return;double atr=StrategyATR(),tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);if(atr<=0||tick<=0)return;
 MqlRates bars[];ArraySetAsSeries(bars,true);if(CopyRates(_Symbol,PERIOD_M5,0,55,bars)!=55)return;
 if(q.time<bars[0].time)return;
 for(int j=0;j<55;j++)if(bars[j].time<=0||!MathIsValidNumber(bars[j].high)||!MathIsValidNumber(bars[j].low)||bars[j].low<=0||bars[j].high<bars[j].low||bars[j].open<bars[j].low||bars[j].open>bars[j].high||(j>0&&(long)bars[j-1].time-(long)bars[j].time!=300))return;
 int side=0;string setup="sweep";double stop=0,quality=0,strength=0;int trend=StrategyTrend(strength);double spread=q.ask-q.bid,wick=0,reclaim=0,momentum=0;
 bool runner=strategyActive=="adaptive_runner";double levelLow=bars[1].low,levelHigh=bars[1].high,levelStrength=0,roomATR=0,confirmation=0;
 for(int j=2;j<=24;j++){levelLow=MathMin(levelLow,bars[j].low);levelHigh=MathMax(levelHigh,bars[j].high);}
 double buffer=MathMax(2*tick,.05*atr);
 if(!runner){
  int left=(int)((long)bars[0].time+300-(long)TimeTradeServer());side=StrategySweepSide(bars[0].open,bars[0].high,bars[0].low,q.bid,levelLow,levelHigh,atr,tick,left);if(side==0)return;
  wick=side>0?(MathMin(bars[0].open,q.bid)-bars[0].low)/(bars[0].high-bars[0].low):(bars[0].high-MathMax(bars[0].open,q.bid))/(bars[0].high-bars[0].low);
  reclaim=(side>0?q.bid-levelLow:levelHigh-q.bid)/atr;stop=side>0?bars[0].low-buffer:bars[0].high+spread+buffer;
  int touches=0;for(int j=1;j<=24;j++)if(MathAbs((side>0?bars[j].low:bars[j].high)-(side>0?levelLow:levelHigh))<=.15*atr)touches++;
  levelStrength=StrategyClamp(touches/3.0);quality=StrategySweepQuality(wick,reclaim,levelStrength,trend==side?1:.5,spread/atr);momentum=MathAbs(q.bid-bars[0].open)/atr;
 }else{
  // Only the first observed tick of a NEW bar is eligible; startup waits a full bar.
  if(strategyRunnerBar==0){strategyRunnerBar=bars[0].time;return;}if(strategyRunnerBar==bars[0].time)return;strategyRunnerBar=bars[0].time;
  if((long)q.time-(long)bars[0].time>3||trend==0)return;
  for(int shift=2;shift<=4&&side==0;shift++){
   double level=trend>0?bars[shift+1].high:bars[shift+1].low;for(int j=shift+2;j<=shift+24;j++)level=trend>0?MathMax(level,bars[j].high):MathMin(level,bars[j].low);
   bool broke=trend>0?bars[shift].close>level:bars[shift].close<level;
   if(broke&&StrategyRunnerRetest(trend>0,bars[1].low,bars[1].high,bars[1].close,level,atr,shift-1)){side=trend;setup="breakout_retest";confirmation=StrategyClamp(MathAbs(bars[1].close-level)/atr/.25);}
  }
  if(side==0){int ema=iMA(_Symbol,PERIOD_M5,20,0,MODE_EMA,PRICE_CLOSE);double value[1];bool ok=ema!=INVALID_HANDLE&&CopyBuffer(ema,0,1,1,value)==1;if(ema!=INVALID_HANDLE)IndicatorRelease(ema);if(!ok)return;
   side=StrategyRunnerPullback(bars[1].open,bars[1].high,bars[1].low,bars[1].close,value[0],atr,trend);setup="trend_pullback";if(bars[1].high>bars[1].low)confirmation=StrategyClamp(MathAbs(bars[1].close-bars[1].open)/(bars[1].high-bars[1].low)/.8);}
  if(side==0)return;double extreme=side>0?bars[1].low:bars[1].high;for(int j=2;j<=3;j++)extreme=side>0?MathMin(extreme,bars[j].low):MathMax(extreme,bars[j].high);
  stop=side>0?extreme-buffer:extreme+spread+buffer;momentum=MathAbs(bars[1].close-bars[1].open)/atr;
  double room=side>0?levelHigh-q.ask:q.bid-levelLow;roomATR=room>0?room/atr:3;quality=StrategyRunnerQuality(strength,confirmation,momentum,roomATR,spread/atr);
 }
 bool buy=side>0;double entry=buy?q.ask:q.bid;stop=PrecioAlTick(stop,buy);double target=PrecioAlTick(entry+side*(runner?30:10),!buy);
 long utcBar=(long)bars[0].time-LabsServerOffset();string candidate=(runner?"r":"s")+IntegerToString(utcBar)+(buy?"b":"s");
 // Freeze the first qualifying observation. Later ticks cannot substitute future
 // features or a different shadow entry into this same deterministic sample.
 if(StrategyObservationExists(candidate))return;
 string group=strategyActive+":"+setup+":"+(buy?"BUY":"SELL")+":"+IntegerToString(utcBar);
 double f[8];f[0]=wick;f[1]=reclaim;f[2]=strength;f[3]=momentum;f[4]=spread/atr;f[5]=(runner?bars[1].high-bars[1].low:bars[0].high-bars[0].low)/atr;double phase=6.283185307179586*((long)TimeGMT()%86400)/86400.0;f[6]=MathSin(phase);f[7]=MathCos(phase);
 string components=runner?"{\"trend\":"+DoubleToString(30*StrategyClamp(strength/.5),2)+",\"confirmation\":"+DoubleToString(25*confirmation,2)+",\"momentum\":"+DoubleToString(20*StrategyClamp(momentum/.8),2)+",\"room\":"+DoubleToString(15*StrategyClamp(roomATR/3),2)+",\"execution\":"+DoubleToString(10*StrategyClamp(1-spread/atr/.25),2)+"}":"{\"rejection\":"+DoubleToString(35*StrategyClamp(wick/.8),2)+",\"reclaim\":"+DoubleToString(25*StrategyClamp(reclaim/.25),2)+",\"level\":"+DoubleToString(15*levelStrength,2)+",\"context\":"+DoubleToString(trend==side?15:7.5,2)+",\"execution\":"+DoubleToString(10*StrategyClamp(1-spread/atr/.25),2)+"}";
 string reason="";double estimated=-1;
 if(!StrategyInitialRisk(buy,entry,stop,DesviacionMaximaUSD))reason="stop_price_distance_exceeds_10";
 else {StrategyObserve(candidate,group,strategyActive,side,entry,stop,f);if(quality<75)reason="technical_quality_below_75";}
 if(reason==""&&strategyModel.present&&!strategyModel.valid)reason="model_invalid";
 if(reason==""&&strategyModel.valid&&StrategyPredict(f)<.55)reason="model_filter";
 if(reason==""&&(!entryAllowed||!GalaxyAutomaticAllowed()||!NewsTraditionalAllowed()||!HorarioYPermisos(buy)))reason="entry_protection";
 if(reason==""&&(PositionsTotal()>0||OrdersTotal()>0||StrategyUnresolved()))reason="exposure_or_uncertain";
 if(reason==""&&SpreadMaximoUSD>0&&spread>SpreadMaximoUSD)reason="spread_limit";
 ENUM_ORDER_TYPE type=buy?ORDER_TYPE_BUY:ORDER_TYPE_SELL;double lot=0;
 if(reason==""){
  if(labsLotSize>0){lot=labsLotSize;if(!LabsAcceptLot(type,lot,entry,stop))reason="explicit_lot_rejected";}
  else lot=ElegirLote(type,entry,stop);
  double profit=0;if(lot>0&&OrderCalcProfit(type,_Symbol,lot,entry,stop,profit))estimated=MathAbs(profit);
  if(reason==""&&(lot<=0||!StopPermitido(buy,stop,q)||!RealUsdBrokerOrderCheck(type,_Symbol,lot,entry,stop,runner?StrategyRunnerMagic:StrategySweepMagic,(ulong)MathRound(DesviacionMaximaUSD/_Point))))reason="risk_or_broker_rejected";
 }
 string claim=StrategyBase()+"-attempt-"+candidate+".csv";if(reason==""&&FileIsExist(claim,FILE_COMMON))reason="already_attempted";
 StrategySetSignal(candidate,side,setup,reason==""?"candidate":"blocked",quality,components,entry,stop,target,estimated,reason);
 if(reason!="")return;
 string data="UNCONFIRMED,"+strategyActive+","+IntegerToString(strategyModel.valid?strategyModel.version:0)+","+DoubleToString(stop,10)+"\n";
 int claimHandle=StrategyClaim(claim,data);if(claimHandle==INVALID_HANDLE)return;strategyIntent=candidate;strategyUncertain=true;if(!StrategySaveState()){FileClose(claimHandle);return;}
 MqlTick latest;if(!GalaxyManualQuote(latest)||!StrategyInitialRisk(buy,buy?latest.ask:latest.bid,stop,DesviacionMaximaUSD)||MathAbs((buy?latest.ask:latest.bid)-entry)>DesviacionMaximaUSD||PositionsTotal()>0||OrdersTotal()>0||!LabsEntryEnabled()||!NewsTraditionalAllowed()||!GalaxyAutomaticAllowed()){FileClose(claimHandle);StrategyAbortUnsent();return;}
 CTrade strategyTrade;strategyTrade.SetAsyncMode(false);strategyTrade.SetExpertMagicNumber(runner?StrategyRunnerMagic:StrategySweepMagic);strategyTrade.SetTypeFillingBySymbol(_Symbol);strategyTrade.SetDeviationInPoints((ulong)MathRound(DesviacionMaximaUSD/_Point));
 bool sent=buy?strategyTrade.Buy(lot,_Symbol,entry,stop,target,"GS:"+candidate):strategyTrade.Sell(lot,_Symbol,entry,stop,target,"GS:"+candidate);
 FileClose(claimHandle);
 if(sent)StrategyBindDeal(strategyTrade.ResultDeal(),candidate);
 StrategyReconcileIntent();uint ret=strategyTrade.ResultRetcode();
 if(sent&&(ret==TRADE_RETCODE_DONE||ret==TRADE_RETCODE_DONE_PARTIAL)){
  StrategyPosition p;for(int i=PositionsTotal()-1;i>=0;i--)if(PositionGetTicket(i)>0&&StrategyOwnPositionSelected()&&PositionGetString(POSITION_COMMENT)=="GS:"+candidate&&StrategyLoadPosition((ulong)PositionGetInteger(POSITION_IDENTIFIER),p)){
   entry=p.entry;estimated=p.money;target=entry+side*(runner?30:10);reason=p.risk>10?"fill_stop_distance_exceeded_10":"filled_reconciling";break;
  }
  StrategySetSignal(candidate,side,setup,"executed",quality,components,entry,stop,target,estimated,reason);
 }
 else if(ret==TRADE_RETCODE_REJECT||ret==TRADE_RETCODE_INVALID||ret==TRADE_RETCODE_INVALID_VOLUME||ret==TRADE_RETCODE_INVALID_PRICE||ret==TRADE_RETCODE_INVALID_STOPS||ret==TRADE_RETCODE_TRADE_DISABLED||ret==TRADE_RETCODE_MARKET_CLOSED||ret==TRADE_RETCODE_NO_MONEY||ret==TRADE_RETCODE_PRICE_CHANGED||ret==TRADE_RETCODE_PRICE_OFF||ret==TRADE_RETCODE_REQUOTE){string old=strategyIntent;strategyIntent="";if(StrategySaveState())strategyUncertain=false;else strategyIntent=old;}
}
void StrategyOnTradeTransaction(const MqlTradeTransaction &transaction)
{if(strategyUncertain&&transaction.symbol==_Symbol&&transaction.deal>0){StrategyBindDeal(transaction.deal,strategyIntent);StrategyReconcileIntent();}}
string StrategySnapshotFields()
{
 string learning=strategyModel.present&&!strategyModel.valid?"paused":(strategyModel.valid?"validated":"collecting");
 return ",\"strategyControlVersion\":1,\"activeStrategyId\":\""+strategyActive+"\",\"activeStrategyRevision\":"+IntegerToString(strategyRevision)+",\"strategyStatus\":\""+strategyStatus+"\",\"strategySignal\":"+strategySignal+",\"strategyLearning\":{\"state\":\""+learning+"\",\"version\":"+(strategyModel.valid?IntegerToString(strategyModel.version):"null")+",\"samples\":"+IntegerToString(strategyModel.valid?strategyModel.train:0)+",\"validationSamples\":"+IntegerToString(strategyModel.valid?strategyModel.validation:0)+"}";
}
#endif
