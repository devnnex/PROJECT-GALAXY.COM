// Offline native fixtures: CTrade and every broker account/position API are mocked.
#property script_show_inputs
#include "StrategyExitPolicy.mqh"
string qaSymbol="QA_FLEET";bool qaBuy=true,qaActive=true,qaReject=false,qaFail=false;
double qaEntry=2500,qaSL=2490,qaTP=2515,qaBid=2505,qaAsk=2505.2;
int qaModify=0,qaClose=0,qaChecks=0;ulong qaID=910001,qaClock=1000;
bool UsarSeguimientoAnterior=false,galaxyHoldBE=false;
double ActivarPrimerSeguroUSD=10,PrimerSeguroUSD=1,ActivarProteccionUSD=12,AsegurarMovimientoUSD=10,ActivarBEPips=500,TamanoPipOro=.01,DistanciaTrailingUSD=5,PasoTrailingUSD=.1,ObjetivoMovimientoUSD=15,DesviacionMaximaUSD=1;
ulong NewsMagicNumber=900001;datetime galaxyManualCloseBar=0;
long FakeAccount(ENUM_ACCOUNT_INFO_INTEGER field){if(field==ACCOUNT_LOGIN)return 910001;if(field==ACCOUNT_TRADE_MODE)return 0;return 1;}
long FakeTerminal(ENUM_TERMINAL_INFO_INTEGER field){return 1;}
long FakeMQL(ENUM_MQL_INFO_INTEGER field){return 1;}
double FakeSymbolDouble(string symbol,ENUM_SYMBOL_INFO_DOUBLE field){return .01;}
long FakeSymbolInteger(string symbol,ENUM_SYMBOL_INFO_INTEGER field){return 10;}
int FakePositions(){return qaActive?1:0;}
ulong FakeTicket(int index){return qaActive?510001:0;}
bool FakeSelect(ulong ticket){return qaActive&&ticket==510001;}
string FakePositionString(ENUM_POSITION_PROPERTY_STRING field){return qaSymbol;}
long FakePositionInteger(ENUM_POSITION_PROPERTY_INTEGER field){if(field==POSITION_IDENTIFIER)return (long)qaID;if(field==POSITION_TICKET)return 510001;if(field==POSITION_TYPE)return qaBuy?POSITION_TYPE_BUY:POSITION_TYPE_SELL;return 123;}
double FakePositionDouble(ENUM_POSITION_PROPERTY_DOUBLE field){if(field==POSITION_PRICE_OPEN)return qaEntry;if(field==POSITION_SL)return qaSL;if(field==POSITION_TP)return qaTP;if(field==POSITION_VOLUME)return .01;return -5;}
ulong FakeClock(){return qaClock;}
datetime FakeBar(string symbol,ENUM_TIMEFRAMES timeframe,int shift){return (datetime)2000000000;}
bool GalaxyManualQuote(MqlTick &quote){ZeroMemory(quote);quote.bid=qaBid;quote.ask=qaAsk;return true;}
bool GalaxyPositionNet(double &net){net=-5;return true;}
double PrecioAlTick(double value,bool down){return down?MathFloor(value/.01)*.01:MathCeil(value/.01)*.01;}
bool StopPermitido(bool buy,double stop,MqlTick &quote){return buy?stop<=quote.bid-.1:stop>=quote.ask+.1;}
double GalaxyStopPolicy(bool hold,bool buy,double entry,double close,double advance,double distance){return buy?close-distance:close+distance;}
class FakeTrade {public:
 void SetAsyncMode(bool value){} void SetTypeFillingBySymbol(string symbol){} void SetDeviationInPoints(ulong value){}
 bool PositionModify(ulong ticket,double sl,double tp){qaModify++;if(qaReject)return false;qaSL=sl;qaTP=tp;return true;}
 bool PositionClose(ulong ticket){qaClose++;if(qaReject)return false;qaActive=false;return true;}
 uint ResultRetcode(){return qaReject?TRADE_RETCODE_REJECT:TRADE_RETCODE_DONE;}
};
#define _Symbol qaSymbol
#define _Point 0.01
#define _Digits 2
#define CTrade FakeTrade
#define AccountInfoInteger FakeAccount
#define TerminalInfoInteger FakeTerminal
#define MQLInfoInteger FakeMQL
#define SymbolInfoDouble FakeSymbolDouble
#define SymbolInfoInteger FakeSymbolInteger
#define PositionsTotal FakePositions
#define PositionGetTicket FakeTicket
#define PositionSelectByTicket FakeSelect
#define PositionGetString FakePositionString
#define PositionGetInteger FakePositionInteger
#define PositionGetDouble FakePositionDouble
#define GetTickCount64 FakeClock
#define iTime FakeBar
#include "FleetTrade.mqh"
void Check(bool condition,string name){qaChecks++;if(!condition){qaFail=true;Print("QA FLEET FAIL: ",name);}}
void Reset(bool buy=true){
 for(int i=0;i<ArraySize(galaxyOverrides);i++)FileDelete(GalaxyOverrideFile(galaxyOverrides[i].id),FILE_COMMON);
 ArrayResize(galaxyOverrides,0);qaID++;qaActive=true;qaBuy=buy;qaReject=false;qaModify=0;qaClose=0;qaEntry=2500;qaSL=buy?2490:2510;qaTP=buy?2515:2485;qaBid=buy?2505:2494.8;qaAsk=qaBid+.2;qaClock+=100000;
}
void OnStart(){
 galaxyActiveScope="qa-fleet-fixtures";
 Reset();Check(GalaxyFleetAction("BE_ONE",510001,IntegerToString((long)qaID),-1,-1,-1)=="BE_APPLIED"&&MathAbs(qaSL-2501)<1e-8,"buy immediate protection +1");
 qaBid=2512;qaAsk=2512.2;Check(GalaxyApplyOverride(510001)=="BE_APPLIED"&&MathAbs(qaSL-2510)<1e-8,"default +12 locks +10");
 qaBid=2508;qaAsk=2508.2;GalaxyApplyOverride(510001);Check(MathAbs(qaSL-2510)<1e-8,"never loosen an existing stop");
 Reset(false);Check(GalaxyFleetAction("BE_ONE",510001,IntegerToString((long)qaID),-1,-1,-1)=="BE_APPLIED"&&MathAbs(qaSL-2499)<1e-8,"sell immediate protection +1");
 Reset();qaBid=2500.5;qaAsk=2500.7;Check(GalaxyFleetAction("BE_ONE",510001,IntegerToString((long)qaID),-1,-1,-1)=="BE_ARMED"&&qaSL==2490,"arms until broker permits positive stop");
 qaBid=2502;qaAsk=2502.2;Check(GalaxyApplyOverride(510001)=="BE_APPLIED"&&qaSL==2501,"armed protection follows valid price");
 Reset();Check(GalaxyFleetAction("MODIFY",510001,IntegerToString((long)qaID),8,20,3)=="MODIFIED"&&qaSL==2502&&qaTP==2520,"custom SL TP and trailing");
 qaBid=2506;qaAsk=2506.2;GalaxyApplyOverride(510001);Check(qaSL==2503,"custom trailing advances");
 int before=qaModify;GalaxyApplyOverride(510001);Check(qaModify==before,"unchanged stop sends no broker request");
 ArrayResize(galaxyOverrides,0);Check(GalaxyOverrideStopsSelected(),"override survives process memory loss");
 qaEntry=2501;Check(!GalaxyOverrideStopsSelected(),"netting entry change invalidates old override");
 Reset();qaTP=0;qaBid=2509;qaAsk=2509.2;Check(GalaxyFleetAction("MODIFY",510001,IntegerToString((long)qaID),8,5,0)=="INVALID_STOPS","rejects target behind market");
 Check(!GalaxyOverrideStopsSelected(),"rejected settings roll back");
 Reset();qaReject=true;Check(GalaxyFleetAction("MODIFY",510001,IntegerToString((long)qaID),8,20,0)=="ORDER_REJECTED","broker rejection is explicit");
 Reset();Check(GalaxyFleetAction("CLOSE",510001,"wrong",-1,-1,-1)=="POSITION_CHANGED"&&qaClose==0,"exact position identity required");
 Check(GalaxyFleetAction("CLOSE",510001,IntegerToString((long)qaID),-1,-1,-1)=="CLOSED"&&qaClose==1&&!qaActive,"explicit close works on losing position");
 Reset();Check(GalaxySaveEntryOverride(qaID,qaEntry,true,10,25,0),"entry preferences persist against actual fill");double target=0;Check(GalaxyCustomNewsTarget(510001,target)&&target==2525,"news target honors explicit position target");
 Check(!FleetDistance(0)&&FleetDistance(0,true)&&!FleetDistance(10001)&&FleetDistance(-1),"bounded stop distances");
 Reset();int file=FileOpen("qa-fleet-result.json",FILE_WRITE|FILE_TXT|FILE_ANSI);if(file!=INVALID_HANDLE){FileWriteString(file,"{\"passed\":"+(qaFail?"false":"true")+",\"assertions\":"+IntegerToString(qaChecks)+"}");FileClose(file);}Print("GALAXY_FLEET_QA ",qaFail?"FAIL":"PASS"," assertions=",qaChecks);
}
