// Offline fixture: account and position APIs plus persistence callback are local mocks.
#property script_show_inputs
string qaSymbol="QA_INTENT",qaComment="GM:10000000-0000-4000-8000-0000";
ulong GalaxyManualMagic=97260102,qaId=810001;double qaEntry=2500.5,qaSavedEntry=0;bool qaPersist=true,qaValid=false,qaFailed=false;int qaWrites=0,qaChecks=0;
long FakeAccount(ENUM_ACCOUNT_INFO_INTEGER field){return field==ACCOUNT_LOGIN?910002:0;}
bool FakeSelect(ulong ticket){return ticket==510002;}
string FakeString(ENUM_POSITION_PROPERTY_STRING field){return field==POSITION_SYMBOL?qaSymbol:qaComment;}
long FakeInteger(ENUM_POSITION_PROPERTY_INTEGER field){if(field==POSITION_IDENTIFIER)return (long)qaId;if(field==POSITION_MAGIC)return (long)GalaxyManualMagic;return POSITION_TYPE_BUY;}
double FakeDouble(ENUM_POSITION_PROPERTY_DOUBLE field){return qaEntry;}
double FakeSymbol(string symbol,ENUM_SYMBOL_INFO_DOUBLE field){return .01;}
bool GalaxyOverrideStopsSelected(){return qaValid;}
bool GalaxySaveEntryOverride(ulong id,double entry,bool buy,double sl,double tp,double trailing){qaWrites++;qaSavedEntry=entry;qaValid=qaPersist;return qaPersist&&id==qaId&&buy&&sl==10&&tp==0&&trailing==3;}
#define _Symbol qaSymbol
#define AccountInfoInteger FakeAccount
#define PositionSelectByTicket FakeSelect
#define PositionGetString FakeString
#define PositionGetInteger FakeInteger
#define PositionGetDouble FakeDouble
#define SymbolInfoDouble FakeSymbol
#include "ManualIntent.mqh"
void Check(bool condition,string name){qaChecks++;if(!condition){qaFailed=true;Print("QA INTENT FAIL ",name);}}
void OnStart(){
 FileDelete(GalaxyIntentFile(),FILE_COMMON);galaxyIntentRequest="10000000-0000-4000-8000-000000000001";galaxyIntentTag=qaComment;galaxyIntentTime=2000000000;galaxyIntentExplicit=true;galaxyIntentSL=10;galaxyIntentTP=0;galaxyIntentTrail=3;
 Check(GalaxySaveIntent(false),"request settings saved before any send");galaxyIntentExplicit=false;galaxyIntentSL=-1;galaxyIntentTP=-1;galaxyIntentTrail=-1;
 Check(GalaxyLoadIntent()&&galaxyIntentExplicit&&!galaxyIntentSeen&&galaxyIntentSL==10&&galaxyIntentTP==0&&galaxyIntentTrail==3,"restart restores exact TP0 and trailing");
 qaPersist=false;Check(!GalaxyRestoreIntentPosition(510002)&&!galaxyIntentSeen,"failed override persistence leaves confirmation pending");
 qaPersist=true;Check(GalaxyRestoreIntentPosition(510002)&&galaxyIntentSeen&&qaSavedEntry==2500.5,"delayed fill uses weighted native position entry");
 int previous=qaWrites;Check(GalaxyRestoreIntentPosition(510002)&&qaWrites==previous,"unchanged intent does not rewrite overrides");
 qaEntry=2500.7;Check(GalaxyRestoreIntentPosition(510002)&&qaSavedEntry==2500.7&&qaWrites==previous+1,"additional partial fill reconciles aggregate entry");
 Check(GalaxyPersistManualReceipt("UNCONFIRMED",0,0),"uncertain claim ledger exists");galaxyIntentReceiptConfirmed=true;Check(GalaxyLoadIntent()&&galaxyIntentSeen&&!galaxyIntentReceiptConfirmed,"restart retries receipt even after policy was saved");
 Check(GalaxyRestoreIntentPosition(510002)&&GalaxyPersistManualReceipt("OPENED",.01,510002),"confirmed native position repairs uncertain receipt without a broker send");
 int receipt=FileOpen(GalaxyManualReceiptFile(),FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,',',CP_UTF8);Check(receipt!=INVALID_HANDLE&&FileReadString(receipt)=="OPENED","repaired durable receipt is OPENED");if(receipt!=INVALID_HANDLE)FileClose(receipt);FileDelete(GalaxyManualReceiptFile(),FILE_COMMON);
 galaxyIntentSeen=false;galaxyIntentPosition=0;qaComment="FOREIGN";previous=qaWrites;Check(!GalaxyRestoreIntentPosition(510002)&&qaWrites==previous,"foreign position cannot acknowledge request");
 Check(GalaxyGoldSymbolAllowed("GOLD.pro","GOLD.pro")&&GalaxyGoldSymbolAllowed("XAUUSD.r","XAUUSD.r")&&!GalaxyGoldSymbolAllowed("EURUSD","EURUSD")&&!GalaxyGoldSymbolAllowed("XAUUSD.r","XAUUSD"),"only exact configured gold symbol");
 FileDelete(GalaxyIntentFile(),FILE_COMMON);int file=FileOpen("qa-manual-intent-result.json",FILE_WRITE|FILE_TXT|FILE_ANSI);if(file!=INVALID_HANDLE){FileWriteString(file,"{\"passed\":"+(qaFailed?"false":"true")+",\"assertions\":"+IntegerToString(qaChecks)+"}");FileClose(file);}Print("GALAXY_INTENT_QA ",qaFailed?"FAIL":"PASS"," assertions=",qaChecks);
}
