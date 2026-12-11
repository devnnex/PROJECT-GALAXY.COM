#ifndef GALAXY_MANUAL_INTENT
#define GALAXY_MANUAL_INTENT
#include "FleetPolicy.mqh"
bool galaxyIntentLoaded=false,galaxyIntentSeen=false,galaxyIntentExplicit=false,galaxyIntentSettingsValid=true;
bool galaxyIntentReceiptConfirmed=false;
string galaxyIntentTag="",galaxyIntentRequest="";
long galaxyIntentTime=0;
double galaxyIntentSL=-1,galaxyIntentTP=-1,galaxyIntentTrail=-1,galaxyIntentAppliedEntry=0;
ulong galaxyIntentPosition=0;
string GalaxyIntentFile(){return "galaxy-manual-intent-"+IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+"-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+_Symbol+".csv";}
bool GalaxySaveIntent(bool seen)
{
 int file=FileOpen(GalaxyIntentFile(),FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,',',CP_UTF8);if(file==INVALID_HANDLE)return false;
 uint written=FileWrite(file,galaxyIntentTag,galaxyIntentTime,seen?1:0,galaxyIntentRequest,"3",galaxyIntentExplicit?1:0,
 DoubleToString(galaxyIntentSL,8),DoubleToString(galaxyIntentTP,8),DoubleToString(galaxyIntentTrail,8),IntegerToString((long)galaxyIntentPosition),DoubleToString(galaxyIntentAppliedEntry,10));
 FileFlush(file);FileClose(file);if(written>0)galaxyIntentSeen=seen;return written>0;
}
bool GalaxyLoadIntent()
{
 int file=FileOpen(GalaxyIntentFile(),FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,',',CP_UTF8);if(file==INVALID_HANDLE)return false;
 galaxyIntentTag=FileReadString(file);galaxyIntentTime=StringToInteger(FileReadString(file));galaxyIntentSeen=FileReadString(file)=="1";galaxyIntentRequest=FileReadString(file);
 galaxyIntentExplicit=false;galaxyIntentPosition=0;galaxyIntentAppliedEntry=0;galaxyIntentSettingsValid=true;galaxyIntentReceiptConfirmed=false;
 if(!FileIsEnding(file)&&FileReadString(file)=="3")
 {
  galaxyIntentExplicit=FileReadString(file)=="1";galaxyIntentSL=StringToDouble(FileReadString(file));galaxyIntentTP=StringToDouble(FileReadString(file));galaxyIntentTrail=StringToDouble(FileReadString(file));
  galaxyIntentPosition=(ulong)StringToInteger(FileReadString(file));galaxyIntentAppliedEntry=StringToDouble(FileReadString(file));
  galaxyIntentSettingsValid=FleetDistance(galaxyIntentSL)&&FleetDistance(galaxyIntentTP,true)&&FleetDistance(galaxyIntentTrail,true);
 }
 FileClose(file);return true;
}
string GalaxyManualReceiptFile(){return "galaxy-entry-"+IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+"-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+galaxyIntentRequest+".csv";}
bool GalaxyPersistManualReceipt(string result,double volume,ulong ticket)
{
 if(StringLen(galaxyIntentRequest)!=36||"GM:"+StringSubstr(galaxyIntentRequest,0,28)!=galaxyIntentTag)return false;
 int file=FileOpen(GalaxyManualReceiptFile(),FILE_WRITE|FILE_TXT|FILE_ANSI|FILE_COMMON,0,CP_UTF8);if(file==INVALID_HANDLE)return false;
 string receipt=result+","+DoubleToString(volume,8)+","+IntegerToString((long)ticket);while(StringLen(receipt)<128)receipt+=" ";
 uint written=FileWriteString(file,receipt);FileFlush(file);FileClose(file);return written>0;
}
bool GalaxyRestoreIntentPosition(ulong ticket)
{
 if(!galaxyIntentExplicit)return galaxyIntentSeen||GalaxySaveIntent(true);
 if(!galaxyIntentSettingsValid||!PositionSelectByTicket(ticket)||PositionGetString(POSITION_SYMBOL)!=_Symbol||(ulong)PositionGetInteger(POSITION_MAGIC)!=GalaxyManualMagic)return false;
 ulong id=(ulong)PositionGetInteger(POSITION_IDENTIFIER);
 if(PositionGetString(POSITION_COMMENT)!=galaxyIntentTag&&id!=galaxyIntentPosition)return false;
 double entry=PositionGetDouble(POSITION_PRICE_OPEN),tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
 if(galaxyIntentSeen&&id==galaxyIntentPosition&&MathAbs(entry-galaxyIntentAppliedEntry)<tick*.5&&GalaxyOverrideStopsSelected())return true;
 if(!GalaxySaveEntryOverride(id,entry,PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY,galaxyIntentSL,galaxyIntentTP,galaxyIntentTrail))return false;
 galaxyIntentPosition=id;galaxyIntentAppliedEntry=entry;return GalaxySaveIntent(true);
}
#endif
