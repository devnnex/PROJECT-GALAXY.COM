// Offline script: all broker functions are replaced by local fixtures below.
// Never instantiates CTrade, logs in, sends a real order or modifies a real position.
#property script_show_inputs
#include "NewsPolicy.mqh"
string testSymbol="QA_NEWS_STRADDLE";
long testNow=2000000000,testRelease=2000000060;
ulong testClock=1000;
int selected=-1,sendCount=0,modifyCount=0,deleteCount=0,assertions=0;
bool qaAuthorized=true,rejectSell=false,fill=false,lateCheck=false,revokeAfterBuy=false,unknownSell=false,fillAfterBuy=false;
bool qaFailed=false;
string eventKey="abcdef0123456789",newsEventKey="",newsState="",newsReason="";
long newsRelease=0,newsOffset=0,newsFeedClock=2000000000;
double quoteBid=4250,quoteAsk=4250.2,newsEntry=0;
ulong newsTicket=0;uint newsRetcode=0;
bool newsFeedValid=true,newsClockValid=true,newsEmergency=false;
bool NewsSimulation=false,NewsTradingEnabled=true,NewsDemoOnly=false,NewsReduceRealLotToFit=true,NewsBrokerMarginOnly=true;
double NewsFixedLots=.01,NewsRiskPercent=0,NewsStopLossUSD=0,NewsMaxSpreadUSD=0;
int NewsPendingExpirySeconds=120,NewsMaxClockSkewSeconds=2,NewsMaxQuoteAgeSeconds=3,NewsExecutionToleranceSeconds=2,NewsMaxConcurrentPositions=1;
ulong NewsMagicNumber=900000991;
struct NewsCalendarRow {string key,family;long release,verified;bool allowed;};
NewsCalendarRow newsRows[];
struct TestOrder {MqlTradeRequest request;ulong ticket;bool active,visible;};
TestOrder orders[8];
long FakeTimeGMT(){return testNow;}
long FakeTimeTradeServer(){return testNow;}
ulong FakeGetTickCount64(){testClock+=150;return testClock;}
long FakeAccountInfoInteger(ENUM_ACCOUNT_INFO_INTEGER field){if(field==ACCOUNT_LOGIN)return 900000991;if(field==ACCOUNT_CURRENCY_DIGITS)return 2;return 0;}
double FakeAccountInfoDouble(ENUM_ACCOUNT_INFO_DOUBLE field){return 1000;}
string FakeAccountInfoString(ENUM_ACCOUNT_INFO_STRING field){return "USD";}
double FakeSymbolInfoDouble(string symbol,ENUM_SYMBOL_INFO_DOUBLE field){if(field==SYMBOL_VOLUME_MAX)return 10;if(field==SYMBOL_TRADE_CONTRACT_SIZE)return 100;return .01;}
long FakeSymbolInfoInteger(string symbol,ENUM_SYMBOL_INFO_INTEGER field){if(field==SYMBOL_EXPIRATION_MODE)return SYMBOL_EXPIRATION_SPECIFIED;return 0;}
bool FakeSymbolInfoTick(string symbol,MqlTick &tick){ZeroMemory(tick);tick.bid=quoteBid;tick.ask=quoteAsk;tick.time=(datetime)testNow;return true;}
int FakePositionsTotal(){return 0;}
ulong FakePositionGetTicket(int index){return 0;}
string FakePositionGetString(ENUM_POSITION_PROPERTY_STRING field){return "";}
long FakePositionGetInteger(ENUM_POSITION_PROPERTY_INTEGER field){return 0;}
bool FakeHistorySelect(datetime start,datetime end){return true;}
int FakeHistoryDealsTotal(){return fill?1:0;}
ulong FakeHistoryDealGetTicket(int index){return fill?9999:0;}
long FakeHistoryDealGetInteger(ulong ticket,ENUM_DEAL_PROPERTY_INTEGER field){if(field==DEAL_ENTRY)return DEAL_ENTRY_IN;if(field==DEAL_MAGIC)return (long)NewsMagicNumber;if(field==DEAL_ORDER)return 100;return 0;}
string FakeHistoryDealGetString(ulong ticket,ENUM_DEAL_PROPERTY_STRING field){if(field==DEAL_SYMBOL)return testSymbol;return "GN:"+eventKey;}
string FakeHistoryOrderGetString(ulong ticket,ENUM_ORDER_PROPERTY_STRING field){return "GN:"+eventKey;}
int FakeOrdersTotal(){int count=0;for(int i=0;i<8;i++)if(orders[i].active && orders[i].visible)count++;return count;}
ulong FakeOrderGetTicket(int index){for(int i=0;i<8;i++)if(orders[i].active && orders[i].visible){if(index--==0){selected=i;return orders[i].ticket;}}return 0;}
bool FakeOrderSelect(ulong ticket){for(int i=0;i<8;i++)if(orders[i].ticket==ticket && orders[i].active && orders[i].visible){selected=i;return true;}return false;}
string FakeOrderGetString(ENUM_ORDER_PROPERTY_STRING field){if(selected<0)return "";if(field==ORDER_SYMBOL)return orders[selected].request.symbol;return orders[selected].request.comment;}
long FakeOrderGetInteger(ENUM_ORDER_PROPERTY_INTEGER field){if(selected<0)return 0;if(field==ORDER_MAGIC)return (long)orders[selected].request.magic;if(field==ORDER_TYPE)return orders[selected].request.type;if(field==ORDER_TYPE_TIME)return orders[selected].request.type_time;if(field==ORDER_TIME_EXPIRATION)return (long)orders[selected].request.expiration;return 0;}
double FakeOrderGetDouble(ENUM_ORDER_PROPERTY_DOUBLE field){if(selected<0)return 0;if(field==ORDER_PRICE_OPEN)return orders[selected].request.price;if(field==ORDER_SL)return orders[selected].request.sl;if(field==ORDER_TP)return orders[selected].request.tp;return orders[selected].request.volume;}
bool FakeOrderCalcMargin(ENUM_ORDER_TYPE type,string symbol,double lots,double price,double &margin){margin=1;return true;}
bool FakeOrderCalcProfit(ENUM_ORDER_TYPE type,string symbol,double lots,double price,double stop,double &profit){profit=-1;return true;}
bool FakeOrderCheck(MqlTradeRequest &request,MqlTradeCheckResult &check){ZeroMemory(check);check.margin_free=999;if(lateCheck && request.action==TRADE_ACTION_MODIFY)testNow=testRelease-1;return true;}
bool FakeOrderSend(MqlTradeRequest &request,MqlTradeResult &result)
{
 ZeroMemory(result);
 if(request.action==TRADE_ACTION_MODIFY){modifyCount++;if(!FakeOrderSelect(request.order))return false;orders[selected].request.price=request.price;orders[selected].request.sl=request.sl;orders[selected].request.tp=request.tp;result.retcode=TRADE_RETCODE_DONE;return true;}
 sendCount++;
 if(request.type==ORDER_TYPE_SELL_STOP && rejectSell){result.retcode=TRADE_RETCODE_REJECT;return false;}
 for(int i=0;i<8;i++)if(!orders[i].active){orders[i].request=request;orders[i].ticket=(ulong)(100+i);orders[i].active=true;orders[i].visible=!(unknownSell && request.type==ORDER_TYPE_SELL_STOP);result.order=orders[i].ticket;result.retcode=TRADE_RETCODE_PLACED;if(revokeAfterBuy && request.type==ORDER_TYPE_BUY_STOP)qaAuthorized=false;if(fillAfterBuy && request.type==ORDER_TYPE_BUY_STOP)fill=true;return orders[i].visible;}
 return false;
}
class TestTrade {public:bool OrderDelete(ulong ticket){if(!FakeOrderSelect(ticket))return false;orders[selected].active=false;deleteCount++;return true;}uint ResultRetcode(){return TRADE_RETCODE_DONE;}};
TestTrade newsTrade;
bool NewsTargetKeyValid(string key){return StringLen(key)==16;}
bool NewsLoadTarget(string key,double &distance,long &release){distance=15;release=testRelease;return key==eventKey;}
string NewsLedgerName(long release){return "qa-news-straddle-"+IntegerToString(release)+".lock";}
bool NewsFamilyEnabled(string family){return true;}
bool NewsExecutionAuthorized(){return qaAuthorized;}
bool NewsRiskConfigured(){return true;}
bool NewsPermissions(){return true;}
bool NewsHasExposure(){return FakeOrdersTotal()>0;}
bool NewsBrokerAttemptExists(NewsCalendarRow &row){return false;}
bool NewsSaveTarget(NewsCalendarRow &row){return true;}
double NewsTargetDistance(string family){return 15;}
bool LabsRealUsdPolicyApplies(long mode,string currency){return false;}
bool NewsRealLotFits(double lots,double price,double stop,double target,long release,bool buy=true){return true;}
double NewsFitRealLot(double cap,double price,double stop,double target,long release,bool buy=true){return cap;}
bool NewsLossBudget(double risk,bool known){return true;}
bool NewsOriginalSideRisk(ENUM_ORDER_TYPE type,double lots,double price,double stop){return true;}
bool NewsOriginalMargin(double margin){return true;}
double PrecioAlTick(double price,bool down){return down?MathFloor(price/.01)*.01:MathCeil(price/.01)*.01;}
void NewsAudit(string state,string reason){newsState=state;newsReason=reason;}
#define _Symbol testSymbol
#define _Point 0.01
#define _Digits 2
#define TimeGMT FakeTimeGMT
#define TimeTradeServer FakeTimeTradeServer
#define GetTickCount64 FakeGetTickCount64
#define AccountInfoInteger FakeAccountInfoInteger
#define AccountInfoDouble FakeAccountInfoDouble
#define AccountInfoString FakeAccountInfoString
#define SymbolInfoDouble FakeSymbolInfoDouble
#define SymbolInfoInteger FakeSymbolInfoInteger
#define SymbolInfoTick FakeSymbolInfoTick
#define PositionsTotal FakePositionsTotal
#define PositionGetTicket FakePositionGetTicket
#define PositionGetString FakePositionGetString
#define PositionGetInteger FakePositionGetInteger
#define HistorySelect FakeHistorySelect
#define HistoryDealsTotal FakeHistoryDealsTotal
#define HistoryDealGetTicket FakeHistoryDealGetTicket
#define HistoryDealGetInteger FakeHistoryDealGetInteger
#define HistoryDealGetString FakeHistoryDealGetString
#define HistoryOrderGetString FakeHistoryOrderGetString
#define OrdersTotal FakeOrdersTotal
#define OrderGetTicket FakeOrderGetTicket
#define OrderSelect FakeOrderSelect
#define OrderGetString FakeOrderGetString
#define OrderGetInteger FakeOrderGetInteger
#define OrderGetDouble FakeOrderGetDouble
#define OrderCalcMargin FakeOrderCalcMargin
#define OrderCalcProfit FakeOrderCalcProfit
#define OrderCheck FakeOrderCheck
#define OrderSend FakeOrderSend
#include "NewsStraddle.mqh"
void Check(bool value,string label){assertions++;if(!value){qaFailed=true;Print("QA FAIL ",label);}}
void ResetCase(int sequence)
{
 ZeroMemory(orders);selected=-1;sendCount=0;modifyCount=0;deleteCount=0;qaAuthorized=true;rejectSell=false;fill=false;lateCheck=false;revokeAfterBuy=false;unknownSell=false;fillAfterBuy=false;
 testRelease=2000000060+sequence*1000;testNow=testRelease-60;newsFeedClock=testNow;quoteBid=4250;quoteAsk=4250.2;
 eventKey=StringFormat("abcdef012345%04d",sequence);ArrayResize(newsRows,1);newsRows[0].key=eventKey;newsRows[0].family="US_CPI";newsRows[0].release=testRelease;newsRows[0].verified=testNow;newsRows[0].allowed=true;
 FileDelete(NewsLedgerName(testRelease),FILE_COMMON);
 for(int i=0;i<3;i++)FileDelete(NewsEventMarker(eventKey,i==0?"cancel":i==1?"filled":"frozen"),FILE_COMMON);
}
void OnStart()
{
 ResetCase(1);NewsSubmit(newsRows[0],.01,true,123);
 Check(FakeOrdersTotal()==2 && sendCount==2,"pair placed once");Check(MathAbs(orders[0].request.price-4260.2)<1e-8 && MathAbs(orders[1].request.price-4240)<1e-8,"side levels");
 Check(orders[0].request.tp==0 && orders[1].request.tp==0,"target waits for actual fill");
 datetime expiry=orders[0].request.expiration;
 testNow=testRelease-30;newsFeedClock=testNow;quoteBid=4252;quoteAsk=4252.2;NewsFollowPending();
 Check(modifyCount==2,"pair follows ticks");Check(MathAbs(orders[0].request.price-4262.2)<1e-8 && MathAbs(orders[1].request.price-4242)<1e-8,"follow levels");Check(orders[0].request.expiration==expiry,"expiry preserved");
 testNow=testRelease-1;quoteBid=4300;quoteAsk=4300.2;NewsFollowPending();Check(modifyCount==2,"frozen at T minus one");
 testNow=testRelease-5;newsFeedClock=testNow;NewsFollowPending();Check(modifyCount==2,"durable freeze survives clock rollback");
 NewsSubmit(newsRows[0],.01,true,123);Check(sendCount==2,"no replay after reload");
 fill=true;NewsFollowPending();Check(FakeOrdersTotal()==0,"history fill cancels survivors even before position appears");
 ResetCase(2);rejectSell=true;NewsSubmit(newsRows[0],.01,true,123);Check(FakeOrdersTotal()==0 && deleteCount==1,"second side failure cancels first");NewsSubmit(newsRows[0],.01,true,123);Check(sendCount==2,"no resend after rejection");
 ResetCase(3);revokeAfterBuy=true;NewsSubmit(newsRows[0],.01,true,123);Check(FakeOrdersTotal()==0 && sendCount==1,"revoked account cannot send second");
 ResetCase(4);unknownSell=true;NewsSubmit(newsRows[0],.01,true,123);Check(FakeOrdersTotal()==0,"uncertain send cancels visible survivor");for(int i=0;i<8;i++)orders[i].visible=true;NewsFollowPending();Check(FakeOrdersTotal()==0,"late order cancelled by durable setup marker");
 ResetCase(5);NewsSubmit(newsRows[0],.01,true,123);testNow=testRelease-2;newsFeedClock=testNow;quoteBid=4260;quoteAsk=4260.2;lateCheck=true;NewsFollowPending();Check(modifyCount==0,"deadline rechecked after broker preflight");
 ResetCase(6);NewsSubmit(newsRows[0],.01,true,123);orders[2]=orders[0];orders[2].ticket=900;orders[2].request.magic=123;fill=true;NewsFollowPending();Check(FakeOrdersTotal()==1 && FakeOrderSelect(900),"fill cancellation preserves foreign magic");
 ResetCase(7);fillAfterBuy=true;NewsSubmit(newsRows[0],.01,true,123);Check(sendCount==1 && FakeOrdersTotal()==0,"partial first fill cancels residual and prevents second submission");
 int file=FileOpen("qa-straddle-result.txt",FILE_WRITE|FILE_TXT|FILE_ANSI);if(file!=INVALID_HANDLE){FileWriteString(file,(qaFailed?"FAILED ":"PASSED ")+IntegerToString(assertions));FileClose(file);}Print("QA straddle assertions: ",assertions);
}
