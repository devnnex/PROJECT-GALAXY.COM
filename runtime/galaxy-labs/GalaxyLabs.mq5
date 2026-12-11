// Galaxy Labs community-only runtime. The original strategy is a private build dependency.
#define GALAXY_LIQUIDITY_RUNTIME
bool StrategyOwnPositionSelected();
bool StrategyMagicOwned(ulong magic);
bool StrategyEntryUncertain();
void StrategyLoadScopeState();
bool StrategyRangesAllowed();
string StrategyPositionFieldsSelected();
bool GalaxyTradingSymbolAllowed();
bool LabsAcceptLot(ENUM_ORDER_TYPE type,double lots,double price,double stop);
bool LabsFinalEntryCheck(ENUM_ORDER_TYPE type,double lots,double price,double stop);
bool NewsTraditionalAllowed();
bool GalaxyCustomNewsTarget(ulong ticket,double &target);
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
#include "RealRiskPolicy.mqh"
#include "RealRiskBroker.mqh"
bool NewsOriginalRisk(double lots,double price,double stop);
bool NewsOriginalSideRisk(ENUM_ORDER_TYPE type,double lots,double price,double stop);
bool NewsExecutionAuthorized();
bool NewsOriginalMargin(double margin);
#include "NewsEngine.mqh"
#include "TradeControl.mqh"

input long LabsExpectedLogin=0;
input int LabsAccountMode=0; // 0=demo, 2=real; server is fixed for each mode.
input string LabsExpectedServer="";
input string LabsExpectedSymbol="XAUUSD";
bool GalaxyTradingSymbolAllowed(){return GalaxyGoldSymbolAllowed(_Symbol,LabsExpectedSymbol);}
input long LabsAnalyticsSince=0; // Connection creation time in UTC seconds; never changes strategy inputs.
bool labsInitialized=false;
bool labsRequestedEnabled=false;
bool labsWasEnabled=false;
long labsCommandVersion=0;
datetime labsValidUntil=0;
datetime labsAnalyticsLast=0;
datetime labsAnalyticsBrokerSince=0;
long labsAnalyticsVersion=0;
double labsLotSize=0.0;
bool labsLotSizeValid=true;

bool LabsUsesRealUsdPolicy()
{
   return LabsRealUsdPolicyApplies(AccountInfoInteger(ACCOUNT_TRADE_MODE),AccountInfoString(ACCOUNT_CURRENCY));
}
double GalaxyChooseManualLot(ENUM_ORDER_TYPE type,double price,double stop,double cap)
{
   double previous=LabsRequestedLot;LabsRequestedLot=cap;
   double lot=ElegirLote(type,price,stop);LabsRequestedLot=previous;return lot;
}
bool LabsManualAllowed()
{
   return labsInitialized && LabsIdentity() && LabsPermissions() && TimeGMT()<labsValidUntil;
}

bool LabsAcceptLot(ENUM_ORDER_TYPE type,double lots,double price,double stop)
{
   if(!LabsUsesRealUsdPolicy()) return LoteAceptable(type,lots,price,stop);
   return RealUsdBrokerLotAllowed(type,_Symbol,lots,price,stop,magicEA,(ulong)MathRound(DesviacionMaximaUSD/_Point));
}

bool LabsFinalEntryCheck(ENUM_ORDER_TYPE type,double lots,double price,double stop)
{
   // Recheck the chosen volume after the search, immediately before order submission.
   return StrategyRangesAllowed() && GalaxyTradeEntryAllowed() && NewsTraditionalAllowed() && (!LabsUsesRealUsdPolicy() || LabsAcceptLot(type,lots,price,stop)) && NewsTraditionalAllowed();
}

bool NewsOriginalRisk(double lots,double price,double stop)
{
   return LabsAcceptLot(ORDER_TYPE_BUY,lots,price,stop);
}
bool NewsOriginalSideRisk(ENUM_ORDER_TYPE type,double lots,double price,double stop) { return LabsAcceptLot(type,lots,price,stop); }
bool NewsExecutionAuthorized() { return LabsEntryEnabled() && GalaxyAutomaticAllowed() && StrategyRangesAllowed(); }
bool NewsOriginalMargin(double margin)
{
   double available=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   return MathIsValidNumber(margin) && MathIsValidNumber(available) && margin>=0 && available>0 &&
      MargenLibreMaxPct>0 && MargenLibreMaxPct<=100 && margin<=available*MargenLibreMaxPct/100.0;
}

#include "AccountAnalytics.mqh"

bool LabsIdentity()
{
   if(LabsAccountMode!=ACCOUNT_TRADE_MODE_DEMO && LabsAccountMode!=ACCOUNT_TRADE_MODE_REAL) return false;
   string expectedServer=LabsExpectedServer!=""?LabsExpectedServer:(LabsAccountMode==ACCOUNT_TRADE_MODE_DEMO ? "Deriv-Demo" : "DerivSVG-Server");
   return LabsExpectedLogin>0 &&
      AccountInfoInteger(ACCOUNT_LOGIN)==LabsExpectedLogin &&
      AccountInfoInteger(ACCOUNT_TRADE_MODE)==LabsAccountMode &&
      AccountInfoString(ACCOUNT_SERVER)==expectedServer && _Symbol==LabsExpectedSymbol && _Period==PERIOD_M5;
}

bool LabsPermissions()
{
   return (bool)TerminalInfoInteger(TERMINAL_CONNECTED) &&
      (bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) && (bool)MQLInfoInteger(MQL_TRADE_ALLOWED) &&
      (bool)AccountInfoInteger(ACCOUNT_TRADE_ALLOWED) && (bool)AccountInfoInteger(ACCOUNT_TRADE_EXPERT);
}

bool LabsDigits(const string value)
{
   if(StringLen(value)<1 || StringLen(value)>16) return false;
   for(int i=0;i<StringLen(value);i++)
      if(StringGetCharacter(value,i)<'0' || StringGetCharacter(value,i)>'9') return false;
   return true;
}

void LabsReadControl()
{
   labsRequestedEnabled=false;
   int file=FileOpen("galaxy-labs-control.csv",FILE_READ|FILE_CSV|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE,',',CP_UTF8);
   if(file==INVALID_HANDLE) return;
   string version=FileReadString(file),enabled=FileReadString(file),until=FileReadString(file),lot=FileReadString(file);
   FileClose(file);
   if(!LabsDigits(version) || (enabled!="0" && enabled!="1") || !LabsDigits(until)) return;
   long incoming=StringToInteger(version);
   datetime expiry=(datetime)StringToInteger(until),now=TimeGMT();
   if(incoming<labsCommandVersion || incoming<=0 || expiry<=now || expiry>now+120) return;
   labsCommandVersion=incoming;
   labsValidUntil=expiry;
   double requested=0.0;
   if(lot!="auto")
   {
      int dots=0;
      if(StringLen(lot)<1 || StringLen(lot)>24) return;
      for(int i=0;i<StringLen(lot);i++)
      {
         ushort character=StringGetCharacter(lot,i);
         if(character=='.') { if(++dots>1) return; }
         else if(character<'0' || character>'9') return;
      }
      requested=StringToDouble(lot);
      if(!MathIsValidNumber(requested) || requested<=0.0 || requested>1000000.0) return;
   }
   labsLotSize=requested;
   double minimum=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN),maximum=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX),step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   labsLotSizeValid=(requested==0.0 || (minimum>0.0 && step>0.0 && requested>=minimum-1e-9 && requested<=maximum+1e-9 && MathAbs(requested/step-MathRound(requested/step))<0.000001));
   labsRequestedEnabled=(enabled=="1" && labsLotSizeValid);
}

bool LabsEntryEnabled()
{
   return labsInitialized && LabsIdentity() && LabsPermissions() && labsRequestedEnabled && TimeGMT()<labsValidUntil;
}

string LabsBool(bool value) { return value ? "true" : "false"; }

string LabsJson(string value)
{
   StringReplace(value,"\\","\\\\");
   StringReplace(value,"\"","\\\"");
   StringReplace(value,"\r","\\r");
   StringReplace(value,"\n","\\n");
   return value;
}

long LabsServerOffset()
{
   // Persist the initial broker cutoff; a later DST change must not move it.
   return (long)(MathRound((double)(TimeTradeServer()-TimeGMT())/60.0)*60);
}

bool LabsAnalyticsCutoff()
{
   if(labsAnalyticsBrokerSince>0) return true;
   if(LabsAnalyticsSince<=0 || LabsAnalyticsSince>(long)TimeGMT()+10) return false;
   int file=FileOpen("galaxy-labs-analytics-cutoff.csv",FILE_READ|FILE_CSV|FILE_ANSI,',',CP_UTF8);
   if(file!=INVALID_HANDLE)
   {
      string login=FileReadString(file),since=FileReadString(file),cutoff=FileReadString(file);
      FileClose(file);
      if(login==IntegerToString(LabsExpectedLogin) && since==IntegerToString(LabsAnalyticsSince) && LabsDigits(cutoff))
      {
         labsAnalyticsBrokerSince=(datetime)StringToInteger(cutoff);
         return labsAnalyticsBrokerSince>0;
      }
      return false; // Existing cutoff from a different connection is never reused.
   }
   long offset=LabsServerOffset();
   if(offset < -64800 || offset > 64800) return false;
   datetime cutoff=(datetime)(LabsAnalyticsSince+offset);
   file=FileOpen("galaxy-labs-analytics-cutoff.csv",FILE_WRITE|FILE_CSV|FILE_ANSI,',',CP_UTF8);
   if(file==INVALID_HANDLE) return false;
   FileWrite(file,IntegerToString(LabsExpectedLogin),IntegerToString(LabsAnalyticsSince),IntegerToString((long)cutoff));
   FileFlush(file);FileClose(file);
   labsAnalyticsBrokerSince=cutoff;
   return true;
}

bool LabsAnalytics()
{
   labsAnalyticsLast=TimeGMT();labsAnalyticsVersion=labsCommandVersion;
   if(!labsInitialized || !LabsIdentity() || !(bool)TerminalInfoInteger(TERMINAL_CONNECTED) || !LabsAnalyticsCutoff()) return false;
   datetime utcNow=TimeGMT(),brokerNow=TimeTradeServer();
   LabsMetrics aggregate,daily[];datetime firstDay=0;double floating=0;int excludedMixed=0;
   int digits=(int)AccountInfoInteger(ACCOUNT_CURRENCY_DIGITS);
   if(!LabsCollectMetrics(labsAnalyticsBrokerSince,brokerNow,digits,aggregate,daily,firstDay,floating,excludedMixed))return false;
   int days=ArraySize(daily);
   string text="{\"login\":\""+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"\",\"server\":\""+LabsJson(AccountInfoString(ACCOUNT_SERVER))+
      "\",\"mode\":"+IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+",\"symbol\":\""+LabsJson(_Symbol)+"\",\"period\":"+
      IntegerToString((long)_Period)+",\"commandVersion\":"+IntegerToString(labsCommandVersion)+",\"positions\":"+IntegerToString(PositionsTotal())+
      ",\"orders\":"+IntegerToString(OrdersTotal())+",\"analytics\":{\"schemaVersion\":2,\"asOf\":"+
      IntegerToString((long)utcNow)+",\"since\":"+IntegerToString(LabsAnalyticsSince)+",\"dayBasis\":\"broker\",\"serverUtcOffsetSeconds\":"+
      IntegerToString(LabsServerOffset())+",\"excludedMixedPositions\":"+IntegerToString(excludedMixed)+",\"currency\":\""+
      LabsJson(AccountInfoString(ACCOUNT_CURRENCY))+"\",\"currencyDigits\":"+IntegerToString(digits)+
      ",\"balance\":"+DoubleToString(AccountInfoDouble(ACCOUNT_BALANCE),8)+",\"equity\":"+DoubleToString(AccountInfoDouble(ACCOUNT_EQUITY),8)+
      ",\"floatingBot\":"+DoubleToString(floating,8)+","+LabsMetricsJson(aggregate)+",\"daily\":[";
   for(int i=0;i<days;i++)
   {
      string date=TimeToString((datetime)((long)firstDay+i*86400),TIME_DATE);StringReplace(date,".","-");
      text+=(i>0 ? "," : "")+"{\"date\":\""+date+"\","+LabsMetricsJson(daily[i])+"}";
   }
   text+="]}}";
   int file=FileOpen("galaxy-labs-analytics.tmp",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);
   if(file==INVALID_HANDLE) return false;
   FileWriteString(file,text);FileFlush(file);FileClose(file);
   if(!FileMove("galaxy-labs-analytics.tmp",0,"galaxy-labs-analytics.json",FILE_REWRITE)) return false;
   labsAnalyticsLast=utcNow;labsAnalyticsVersion=labsCommandVersion;
   return true;
}

#include "StrategyEngine.mqh"

void LabsHeartbeat()
{
   double referenceCapital=0,referenceLot=0;
   bool capitalReady=!LabsUsesRealUsdPolicy() || RealUsdMinimumEvidence(_Symbol,StopInicialPips*TamanoPipOro,referenceCapital,referenceLot);
   string text="{\"login\":\""+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"\""+
      ",\"server\":\""+LabsJson(AccountInfoString(ACCOUNT_SERVER))+"\",\"mode\":"+
      IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+
      ",\"symbol\":\""+LabsJson(_Symbol)+"\",\"period\":"+IntegerToString((long)_Period)+
      ",\"initialized\":"+LabsBool(labsInitialized)+
      ",\"connected\":"+LabsBool((bool)TerminalInfoInteger(TERMINAL_CONNECTED))+
      ",\"terminalTradeAllowed\":"+LabsBool((bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))+
      ",\"mqlTradeAllowed\":"+LabsBool((bool)MQLInfoInteger(MQL_TRADE_ALLOWED))+
      ",\"accountTradeAllowed\":"+LabsBool((bool)AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))+
      ",\"accountExpertAllowed\":"+LabsBool((bool)AccountInfoInteger(ACCOUNT_TRADE_EXPERT))+
      ",\"entryEnabled\":"+LabsBool(LabsEntryEnabled())+
      ",\"commandVersion\":"+IntegerToString(labsCommandVersion)+
      ",\"lotControlVersion\":1,\"lotSize\":"+(labsLotSize>0.0 ? DoubleToString(labsLotSize,8) : "null")+
      ",\"lotSizeValid\":"+LabsBool(labsLotSizeValid)+
      ",\"volumeMin\":"+DoubleToString(SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN),8)+
      ",\"volumeMax\":"+DoubleToString(SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX),8)+
      ",\"volumeStep\":"+DoubleToString(SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP),8)+
      ",\"riskPolicyVersion\":2,\"realUsdRiskPolicy\":"+LabsBool(LabsUsesRealUsdPolicy())+
      ",\"accountCurrency\":\""+LabsJson(AccountInfoString(ACCOUNT_CURRENCY))+"\""+
      ",\"realCapitalReady\":"+LabsBool(capitalReady)+
      ",\"realMinimumCapital\":"+(referenceCapital>0?DoubleToString(referenceCapital,8):"null")+
      ",\"realReferenceLot\":"+(referenceLot>0?DoubleToString(referenceLot,8):"null")+
      ",\"realReferenceMoveUSD\":"+(StopInicialPips*TamanoPipOro>0?DoubleToString(StopInicialPips*TamanoPipOro,8):"null")+
      ",\"positions\":"+IntegerToString(PositionsTotal())+
      ",\"orders\":"+IntegerToString(OrdersTotal())+StrategySnapshotFields()+"}";
   int file=FileOpen("galaxy-labs-heartbeat.tmp",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);
   if(file==INVALID_HANDLE) return;
   FileWriteString(file,text);
   FileFlush(file);
   FileClose(file);
   FileMove("galaxy-labs-heartbeat.tmp",0,"galaxy-labs-heartbeat.json",FILE_REWRITE);
}

void LabsInitialize()
{
   LabsRequestedLot=(labsLotSize>0.0 ? labsLotSize : LoteDeseado);
   if(!labsInitialized && LabsIdentity() && (bool)TerminalInfoInteger(TERMINAL_CONNECTED))
      labsInitialized=(GalaxyOriginalOnInit()==INIT_SUCCEEDED);
}

int OnInit()
{
   if(LabsExpectedLogin<=0 || (LabsAccountMode!=ACCOUNT_TRADE_MODE_DEMO && LabsAccountMode!=ACCOUNT_TRADE_MODE_REAL) ||
      !GalaxyTradingSymbolAllowed() || _Period!=PERIOD_M5) return INIT_PARAMETERS_INCORRECT;
   if(!EventSetMillisecondTimer(250)) return INIT_FAILED;
   LabsReadControl();
   LabsInitialize();
   if(labsInitialized) LabsAnalytics();
   LabsHeartbeat();
   return INIT_SUCCEEDED;
}

void OnTimer()
{
   if(labsInitialized && LabsIdentity()) GalaxyTradePulse(labsLotSize>0.0?labsLotSize:LoteDeseado,LabsEntryEnabled(),LabsManualAllowed());
   static datetime last=0;if(last==TimeGMT())return;last=TimeGMT();
   LabsReadControl();
   LabsInitialize();
   if(labsInitialized && LabsIdentity()) { GalaxyTradePulse(labsLotSize>0.0?labsLotSize:LoteDeseado,LabsEntryEnabled(),LabsManualAllowed());StrategyPulse(LabsEntryEnabled());NewsPulse(magicEA,(labsLotSize>0.0?labsLotSize:LoteDeseado),LabsEntryEnabled() && GalaxyAutomaticAllowed() && StrategyRangesAllowed()); }
   if(!LabsEntryEnabled()) labsWasEnabled=false;
   if(labsInitialized && (TimeGMT()-labsAnalyticsLast>=30 || labsAnalyticsVersion!=labsCommandVersion)) LabsAnalytics();
   LabsHeartbeat();
}

void OnTick()
{
   if(!labsInitialized || !LabsIdentity()) return;
   GalaxyTradePulse(labsLotSize>0.0?labsLotSize:LoteDeseado,LabsEntryEnabled(),LabsManualAllowed());
   StrategyPulse(LabsEntryEnabled());
   NewsManageOnTick();
   NewsPulse(magicEA,(labsLotSize>0.0?labsLotSize:LoteDeseado),LabsEntryEnabled() && GalaxyAutomaticAllowed() && StrategyRangesAllowed());
   bool enabled=LabsEntryEnabled() && NewsTraditionalAllowed() && GalaxyTradeEntryAllowed() && StrategyRangesAllowed();
   if(enabled && !labsWasEnabled) ultimaBarra=0;
   labsWasEnabled=enabled;
   if(enabled) { LabsRequestedLot=(labsLotSize>0.0 ? labsLotSize : LoteDeseado); GalaxyOriginalOnTick(); }
   else GestionarStops(); // Pause and lease expiry stop entries while preserving existing SL management.
}

void OnTradeTransaction(const MqlTradeTransaction &transaction,const MqlTradeRequest &request,const MqlTradeResult &result)
{
   if(labsInitialized && LabsIdentity() && transaction.symbol==_Symbol) {StrategyOnTradeTransaction(transaction);NewsOnTradeTransaction(transaction);}
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   labsRequestedEnabled=false;
   labsInitialized=false;
   LabsHeartbeat();
   GalaxyOriginalOnDeinit(reason);
}
