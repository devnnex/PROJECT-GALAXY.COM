// Offline native fixture: all account, quotes, positions and order submission are mocked.
#property script_show_inputs
string qaSymbol="QA_STRATEGY",galaxyActiveScope="00000000-0000-4000-8000-000000000001";
long qaNow=2000000097,labsCommandVersion=1;bool qaActive=false,qaDeny=false,qaBuy=true,qaAllowed=true,qaFail=false;int qaSends=0,qaModifies=0,qaChecks=0;
double qaEntry=2500.3,qaSL=2497.9,qaTP=2510.2,qaBid=2500,qaAsk=2500.2,labsLotSize=.01,LoteDeseado=.01,DesviacionMaximaUSD=.3,SpreadMaximoUSD=1.5;
ulong qaMagic=97261211,qaID=9900101;string qaComment="";
bool qaRejectModify=false;uint qaRet=TRADE_RETCODE_DONE;
string LabsJson(string v){return v;}
long LabsServerOffset(){return 0;}bool GalaxySafeToken(string v,bool request=false){return StringLen(v)==36;}
bool GalaxyAutomaticAllowed(){return qaAllowed;}bool NewsTraditionalAllowed(){return true;}bool HorarioYPermisos(bool buy){return true;}bool LabsEntryEnabled(){return qaAllowed;}
bool galaxyManualUncertain=false;bool qaOverride=false;bool GalaxyOverrideStopsSelected(){return qaOverride;}
bool LabsAcceptLot(ENUM_ORDER_TYPE type,double lots,double entry,double stop){return lots==.01;}
double ElegirLote(ENUM_ORDER_TYPE type,double entry,double stop){return .01;}
bool RealUsdBrokerOrderCheck(ENUM_ORDER_TYPE type,string symbol,double lots,double entry,double stop,ulong magic,ulong deviation){return lots==.01;}
double PrecioAlTick(double value,bool down){return (down?MathFloor(value/.01+1e-8):MathCeil(value/.01-1e-8))*.01;}
bool StopPermitido(bool buy,double stop,MqlTick &q){return buy?stop<=q.bid-.1:stop>=q.ask+.1;}
bool GalaxyManualQuote(MqlTick &q){ZeroMemory(q);q.bid=qaBid;q.ask=qaAsk;q.time=(datetime)qaNow;return true;}
int QaOpen(string name,int flags,short delimiter=9,uint codepage=CP_ACP){if(qaDeny&&(flags&FILE_WRITE)!=0)return INVALID_HANDLE;return FileOpen("qa-liquidity-"+name,flags,delimiter,codepage);}
bool QaExists(string name,int flags=0){return FileIsExist("qa-liquidity-"+name,flags);}
bool QaMove(string from,int flags,string to,int mode){return FileMove("qa-liquidity-"+from,flags,"qa-liquidity-"+to,mode);}
bool QaDelete(string name,int flags=0){return FileDelete("qa-liquidity-"+name,flags);}
long QaAccount(ENUM_ACCOUNT_INFO_INTEGER field){if(field==ACCOUNT_LOGIN)return 990001;if(field==ACCOUNT_TRADE_MODE)return 0;return 1;}
string QaAccountString(ENUM_ACCOUNT_INFO_STRING field){return field==ACCOUNT_SERVER?"QA_SERVER":"USD";}
double QaSymbol(string symbol,ENUM_SYMBOL_INFO_DOUBLE field){return .01;}
long QaSymbolInt(string symbol,ENUM_SYMBOL_INFO_INTEGER field){return 10;}
datetime QaTime(){return (datetime)qaNow;}int QaPositions(){return qaActive?1:0;}int QaOrders(){return 0;}
ulong QaTicket(int index){return qaActive?550001:0;}
bool QaSelect(ulong ticket){return qaActive&&ticket==550001;}
long QaPositionInt(ENUM_POSITION_PROPERTY_INTEGER field){if(field==POSITION_MAGIC)return (long)qaMagic;if(field==POSITION_IDENTIFIER)return (long)qaID;if(field==POSITION_TYPE)return qaBuy?POSITION_TYPE_BUY:POSITION_TYPE_SELL;return 550001;}
string QaPositionString(ENUM_POSITION_PROPERTY_STRING field){return field==POSITION_SYMBOL?qaSymbol:qaComment;}
double QaPositionDouble(ENUM_POSITION_PROPERTY_DOUBLE field){if(field==POSITION_PRICE_OPEN)return qaEntry;if(field==POSITION_SL)return qaSL;if(field==POSITION_TP)return qaTP;if(field==POSITION_VOLUME)return .01;return 0;}
int QaATR(string symbol,ENUM_TIMEFRAMES frame,int period){return 1;}
int QaMA(string symbol,ENUM_TIMEFRAMES frame,int period,int shift,ENUM_MA_METHOD method,ENUM_APPLIED_PRICE price){return period==20?2:3;}
int QaADX(string symbol,ENUM_TIMEFRAMES frame,int period){return 4;}
int QaBuffer(int handle,int buffer,int start,int count,double &values[]){values[0]=handle==1?2:(handle==2?2501:(handle==3?2500:25));return 1;}
bool QaRelease(int handle){return true;}
int QaRates(string symbol,ENUM_TIMEFRAMES frame,int start,int count,MqlRates &rates[]){ArrayResize(rates,count);for(int i=0;i<count;i++){rates[i].time=(datetime)(2000000097-297-i*300);rates[i].open=2500;rates[i].high=i==0?2500.2:2504;rates[i].low=i==0?2498:2499;rates[i].close=2500;}return count;}
bool QaProfit(ENUM_ORDER_TYPE type,string symbol,double volume,double entry,double stop,double &profit){profit=-MathAbs(entry-stop);return true;}
bool QaHistory(datetime from,datetime to){return true;}int QaHistoryOrders(){return 0;}
class QaTrade {public:
 void SetAsyncMode(bool v){}void SetExpertMagicNumber(ulong magic){qaMagic=magic;}void SetTypeFillingBySymbol(string s){}void SetDeviationInPoints(ulong p){}
 bool Buy(double lots,string symbol,double entry,double sl,double tp,string tag){qaSends++;qaActive=true;qaComment=tag;qaSL=sl;qaTP=tp;qaBuy=true;return true;}
 bool Sell(double lots,string symbol,double entry,double sl,double tp,string tag){qaSends++;qaActive=true;qaComment=tag;qaSL=sl;qaTP=tp;qaBuy=false;return true;}
 bool PositionModify(ulong ticket,double sl,double tp){qaModifies++;if(qaRejectModify)return false;qaSL=sl;qaTP=tp;return true;}uint ResultRetcode(){return qaRet;}ulong ResultDeal(){return 0;}
};
#define _Symbol qaSymbol
#define _Point .01
#define FileOpen QaOpen
#define FileIsExist QaExists
#define FileMove QaMove
#define FileDelete QaDelete
#define AccountInfoInteger QaAccount
#define AccountInfoString QaAccountString
#define SymbolInfoDouble QaSymbol
#define SymbolInfoInteger QaSymbolInt
#define TimeGMT QaTime
#define TimeTradeServer QaTime
#define PositionsTotal QaPositions
#define OrdersTotal QaOrders
#define PositionGetTicket QaTicket
#define PositionSelectByTicket QaSelect
#define PositionGetInteger QaPositionInt
#define PositionGetString QaPositionString
#define PositionGetDouble QaPositionDouble
#define iATR QaATR
#define iMA QaMA
#define iADX QaADX
#define CopyBuffer QaBuffer
#define IndicatorRelease QaRelease
#define CopyRates QaRates
#define OrderCalcProfit QaProfit
#define HistorySelect QaHistory
#define HistoryOrdersTotal QaHistoryOrders
#define CTrade QaTrade
#include "StrategyEngine.mqh"
void Check(bool v,string name){qaChecks++;if(!v){qaFail=true;Print("QA STRATEGY FAIL: ",name);}}
void Config(long revision,string mode="liquidity_sweep",long ttl=60,string server="QA_SERVER")
{int f=QaOpen("galaxy-strategy-control.csv",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);FileWriteString(f,"1,"+IntegerToString(qaNow)+","+IntegerToString(qaNow+ttl)+",990001,0,"+server+",QA_STRATEGY,"+galaxyActiveScope+","+IntegerToString(revision)+","+mode+"\n");FileClose(f);}
void OnStart()
{
 strategyScope=galaxyActiveScope;QaDelete(StrategyBase()+".csv",FILE_COMMON);QaDelete(StrategyPositionFile(qaID),FILE_COMMON);QaDelete(StrategyBase()+"-observations.csv",FILE_COMMON);QaDelete("galaxy-strategy-model.csv");
 string candidate="s1999999800b";QaDelete(StrategyBase()+"-attempt-"+candidate+".csv",FILE_COMMON);
 Check(StrategySweepSide(2500,2500.2,2498,2500,2499,2504,2,.01,1)==1,"native mirrored buy");
 Check(StrategySweepSide(2500,2502,2499.8,2500,2496,2501,2,.01,5)==-1,"native mirrored sell");
 Check(StrategySweepSide(2500,2500.2,2498,2500,2499,2504,2,.01,0)==0,"no retrospective prior candle");
 Config(1,"liquidity_sweep",61);StrategyReadControl();Check(!strategyFresh,"TTL over60 rejected");
 Config(1,"liquidity_sweep",60,"FOREIGN");StrategyReadControl();Check(!strategyFresh,"exact server required");
 Config(1);qaDeny=true;StrategyReadControl();Check(strategyRevision==0&&strategyActive=="ranges","failed persistence never confirms apply");qaDeny=false;
 Config(1);StrategyReadControl();Check(strategyRevision==1&&strategyActive=="liquidity_sweep"&&strategyStatus=="active","flat explicit strategy applies");
 Config(0,"ranges");StrategyReadControl();Check(!strategyFresh&&strategyActive=="liquidity_sweep","stale revision rejected");
 Config(1);StrategyReadControl();StrategyPulse(true);Check(qaSends==1,"single durable automatic submission");
 StrategyPulse(true);Check(qaSends==1,"same candle cannot resend");
 Check(MathAbs(qaTP-(qaEntry+10))<.001,"target reconciles actual average fill");
 StrategyPosition p;Check(StrategyLoadPosition(qaID,p)&&p.risk>0&&p.money>0,"immutable originating policy and initialR saved");
 qaBid=qaEntry+5;qaAsk=qaBid+.2;StrategyManage();Check(MathAbs(qaSL-(qaEntry+1))<.001,"SweepBE+1at+5");
 Config(2,"adaptive_runner");StrategyReadControl();Check(strategyActive=="liquidity_sweep"&&strategyStatus=="waiting_exposure","change queued while exposed");
 strategyLoaded=false;StrategyReadControl();Check(strategyActive=="liquidity_sweep"&&strategyDesiredRevision==2,"restart retains pending strategy and position policy");
 QaDelete("galaxy-strategy-control.csv");strategyLoaded=false;StrategyReadControl();Check(!strategyFresh&&strategyActive=="liquidity_sweep","expired config restart restores management only");
 StrategyManage();Check(StrategyLoadPosition(qaID,p)&&!p.manual&&qaSL>qaEntry,"management survives absent strategy lease");Config(2,"adaptive_runner");
 qaOverride=true;StrategyManage();qaOverride=false;Check(StrategyLoadPosition(qaID,p)&&p.manual,"manual modification priority persists");int changes=qaModifies;qaBid+=2;qaAsk+=2;StrategyManage();Check(qaModifies==changes,"manual ownership stops native exits");
 qaActive=false;StrategyReadControl();Check(strategyActive=="adaptive_runner"&&strategyRevision==2,"queued mode applies only flat");
 StrategyReadModel("adaptive_runner");Check(!strategyModel.present,"missing model collecting");
 int file=QaOpen("galaxy-strategy-model.csv",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);FileWriteString(file,"1,badhash,adaptive_runner,1,1,1,200,100,0\n0,0,0,0,0,0,0,0\n0,0,0,0,0,0,0,0\n1,1,1,1,1,1,1,1\n");FileClose(file);
 StrategyReadModel("adaptive_runner");Check(strategyModel.present&&!strategyModel.valid,"delivered invalid model blocks");
 StrategyReadControl();Check(strategyStatus=="model_invalid","active invalid artifact is explicit blocked status");
 string header="adaptive_runner,1,1,1,200,100,0.0000000000",weights="0,0,0,0,0,0,0,0",mean=weights,scale="1,1,1,1,1,1,1,1";
 string payload=header+"\n"+weights+"\n"+mean+"\n"+scale+"\n";file=QaOpen("galaxy-strategy-model.csv",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);FileWriteString(file,"1,"+StrategyHash(payload)+","+payload);FileClose(file);
 StrategyReadModel("adaptive_runner");double f[8]={};Check(strategyModel.valid&&MathAbs(StrategyPredict(f)-.5)<1e-9,"raw UTF8LF checksum and finite inference");
 strategyModel.weights[0]=1;f[0]=100;Check(MathAbs(StrategyPredict(f)-1/(1+MathExp(-8)))<1e-12,"learner parity per-feature outlier clipping");
 QaDelete("galaxy-strategy-model.csv");qaActive=true;qaMagic=97261212;qaID++;qaEntry=2500;qaBid=2520;qaAsk=2520.2;qaSL=2495;qaTP=2530;qaComment="";
 ZeroMemory(p);p.id=qaID;p.strategy="adaptive_runner";p.entry=2500;p.stop=2495;p.risk=5;p.volume=.01;p.money=5;p.buy=true;p.lastSL=qaSL;p.lastTP=qaTP;StrategySavePosition(p);StrategyManage();
 Check(qaTP==2560&&qaSL==2516,"Runner single extension60 and ATR trailing");qaBid=2523;qaAsk=2523.2;StrategyManage();Check(qaSL==2519,"Runner monotonic own trailing");
 qaBid=2518;qaAsk=2518.2;StrategyManage();Check(qaSL==2519,"Runner stop never loosens");
 qaSL=2495;qaTP=2530;qaBid=2520;qaAsk=2520.2;p.extended=false;p.manual=false;p.pendingExit=false;p.lastSL=qaSL;p.lastTP=qaTP;StrategySavePosition(p);
 qaRejectModify=true;qaRet=TRADE_RETCODE_REJECT;StrategyManage();Check(StrategyLoadPosition(qaID,p)&&!p.extended&&!p.pendingExit&&qaTP==2530,"rejected extension never commits60");
 qaBid=2498;qaAsk=2498.2;qaRejectModify=false;qaRet=TRADE_RETCODE_DONE;StrategyManage();Check(qaTP==2530,"rejected extension cannot retry by loss");
 qaBid=2520;qaAsk=2520.2;qaRejectModify=true;qaRet=TRADE_RETCODE_TIMEOUT;StrategyManage();Check(StrategyLoadPosition(qaID,p)&&p.pendingExit,"unknown exit is durably pending");
 changes=qaModifies;StrategyManage();Check(qaModifies==changes,"unknown exit does not resend");
 qaSL=p.lastSL;qaTP=p.lastTP;qaRejectModify=false;qaRet=TRADE_RETCODE_DONE;StrategyManage();Check(StrategyLoadPosition(qaID,p)&&!p.pendingExit&&!p.manual,"pending exit reconciles exact broker levels");
 qaActive=false;strategyIntent="unknown-fixture";strategyUncertain=true;StrategySaveState();strategyLoaded=false;StrategyReadControl();StrategyPulse(true);Check(StrategyEntryUncertain()&&strategyIntent=="unknown-fixture"&&qaSends==1,"unknown entry survives restart without resubmission");StrategyAbortUnsent();
 file=QaOpen("result.json",FILE_WRITE|FILE_TXT|FILE_ANSI);FileWriteString(file,"{\"passed\":"+(qaFail?"false":"true")+",\"assertions\":"+IntegerToString(qaChecks)+"}");FileClose(file);Print("GALAXY_STRATEGY_QA ",qaFail?"FAIL":"PASS"," assertions=",qaChecks);
}
