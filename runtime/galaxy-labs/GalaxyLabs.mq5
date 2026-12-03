// Galaxy Labs community-only runtime. The original strategy is a private build dependency.
#define OnInit GalaxyOriginalOnInit
#define OnTick GalaxyOriginalOnTick
#define OnDeinit GalaxyOriginalOnDeinit
#include "DevnexOriginal.mqh"
#undef OnInit
#undef OnTick
#undef OnDeinit

input long LabsExpectedLogin=0;
input int LabsAccountMode=0; // 0=demo, 2=real; server is fixed for each mode.
bool labsInitialized=false;
bool labsRequestedEnabled=false;
bool labsWasEnabled=false;
long labsCommandVersion=0;
datetime labsValidUntil=0;

bool LabsIdentity()
{
   if(LabsAccountMode!=ACCOUNT_TRADE_MODE_DEMO && LabsAccountMode!=ACCOUNT_TRADE_MODE_REAL) return false;
   string expectedServer=(LabsAccountMode==ACCOUNT_TRADE_MODE_DEMO ? "Deriv-Demo" : "DerivSVG-Server");
   return LabsExpectedLogin>0 &&
      AccountInfoInteger(ACCOUNT_LOGIN)==LabsExpectedLogin &&
      AccountInfoInteger(ACCOUNT_TRADE_MODE)==LabsAccountMode &&
      AccountInfoString(ACCOUNT_SERVER)==expectedServer && _Symbol=="XAUUSD" && _Period==PERIOD_M5;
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
   string version=FileReadString(file),enabled=FileReadString(file),until=FileReadString(file);
   FileClose(file);
   if(!LabsDigits(version) || (enabled!="0" && enabled!="1") || !LabsDigits(until)) return;
   long incoming=StringToInteger(version);
   datetime expiry=(datetime)StringToInteger(until),now=TimeGMT();
   if(incoming<labsCommandVersion || incoming<=0 || expiry<=now || expiry>now+120) return;
   labsCommandVersion=incoming;
   labsValidUntil=expiry;
   labsRequestedEnabled=(enabled=="1");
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

void LabsHeartbeat()
{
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
      ",\"positions\":"+IntegerToString(PositionsTotal())+
      ",\"orders\":"+IntegerToString(OrdersTotal())+"}";
   int file=FileOpen("galaxy-labs-heartbeat.tmp",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);
   if(file==INVALID_HANDLE) return;
   FileWriteString(file,text);
   FileFlush(file);
   FileClose(file);
   FileMove("galaxy-labs-heartbeat.tmp",0,"galaxy-labs-heartbeat.json",FILE_REWRITE);
}

void LabsInitialize()
{
   if(!labsInitialized && LabsIdentity() && (bool)TerminalInfoInteger(TERMINAL_CONNECTED))
      labsInitialized=(GalaxyOriginalOnInit()==INIT_SUCCEEDED);
}

int OnInit()
{
   if(LabsExpectedLogin<=0 || (LabsAccountMode!=ACCOUNT_TRADE_MODE_DEMO && LabsAccountMode!=ACCOUNT_TRADE_MODE_REAL) ||
      _Symbol!="XAUUSD" || _Period!=PERIOD_M5) return INIT_PARAMETERS_INCORRECT;
   if(!EventSetTimer(1)) return INIT_FAILED;
   LabsReadControl();
   LabsInitialize();
   LabsHeartbeat();
   return INIT_SUCCEEDED;
}

void OnTimer()
{
   LabsReadControl();
   LabsInitialize();
   if(!LabsEntryEnabled()) labsWasEnabled=false;
   LabsHeartbeat();
}

void OnTick()
{
   if(!labsInitialized || !LabsIdentity()) return;
   bool enabled=LabsEntryEnabled();
   if(enabled && !labsWasEnabled) ultimaBarra=0;
   labsWasEnabled=enabled;
   if(enabled) GalaxyOriginalOnTick();
   else GestionarStops(); // Pause and lease expiry stop entries while preserving existing SL management.
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   labsRequestedEnabled=false;
   labsInitialized=false;
   LabsHeartbeat();
   GalaxyOriginalOnDeinit(reason);
}
