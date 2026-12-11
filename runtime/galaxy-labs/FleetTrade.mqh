#ifndef GALAXY_FLEET_TRADE
#define GALAXY_FLEET_TRADE
#include "FleetPolicy.mqh"
string galaxyActiveScope="";
struct GalaxyPositionOverride {ulong id;double entry,slDistance,tpDistance,trailing;bool buy,be,valid;uint failures;ulong retryAfter;};
GalaxyPositionOverride galaxyOverrides[];
string GalaxyOverrideFile(ulong id)
{
 return "galaxy-position-"+IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+"-"+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"-"+galaxyActiveScope+"-"+IntegerToString((long)id)+".csv";
}
int GalaxyOverrideIndex(ulong id,bool create=false)
{
 for(int i=0;i<ArraySize(galaxyOverrides);i++)if(galaxyOverrides[i].id==id)return i;
 if(galaxyActiveScope=="")return -1;
 GalaxyPositionOverride row={};row.id=id;row.slDistance=-1;row.tpDistance=-1;row.trailing=-1;
 int file=FileOpen(GalaxyOverrideFile(id),FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,',');
 if(file!=INVALID_HANDLE)
 {
  row.entry=StringToDouble(FileReadString(file));row.buy=FileReadString(file)=="1";row.be=FileReadString(file)=="1";
  row.slDistance=StringToDouble(FileReadString(file));row.tpDistance=StringToDouble(FileReadString(file));row.trailing=StringToDouble(FileReadString(file));FileClose(file);
  row.valid=row.entry>0&&FleetDistance(row.slDistance)&&FleetDistance(row.tpDistance,true)&&FleetDistance(row.trailing,true);
 }
 if(!row.valid&&!create)return -1;
 ulong selectedTicket=(ulong)PositionGetInteger(POSITION_TICKET);
 int index=ArraySize(galaxyOverrides);if(index>=128){
  for(int candidate=0;candidate<index;candidate++){bool active=false;for(int n=0;n<PositionsTotal();n++)if(PositionGetTicket(n)>0&&(ulong)PositionGetInteger(POSITION_IDENTIFIER)==galaxyOverrides[candidate].id)active=true;
   if(!active){if(selectedTicket>0)PositionSelectByTicket(selectedTicket);galaxyOverrides[candidate]=row;return candidate;}}
  if(selectedTicket>0)PositionSelectByTicket(selectedTicket);
  return -1;
 }
 if(ArrayResize(galaxyOverrides,index+1)<index+1)return -1;
 galaxyOverrides[index]=row;return index;
}
bool GalaxySaveEntryOverride(ulong id,double entry,bool buy,double sl,double tp,double trailing)
{
 int index=GalaxyOverrideIndex(id,true);if(index<0)return false;
 galaxyOverrides[index].id=id;galaxyOverrides[index].entry=entry;galaxyOverrides[index].buy=buy;
 galaxyOverrides[index].slDistance=sl;galaxyOverrides[index].tpDistance=tp;galaxyOverrides[index].trailing=trailing;galaxyOverrides[index].valid=true;
 return GalaxyOverrideSave(index);
}
bool GalaxyOverrideSave(int index)
{
 GalaxyPositionOverride row=galaxyOverrides[index];
 int file=FileOpen(GalaxyOverrideFile(row.id),FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,',');if(file==INVALID_HANDLE)return false;
 uint size=FileWrite(file,DoubleToString(row.entry,10),row.buy?"1":"0",row.be?"1":"0",DoubleToString(row.slDistance,8),DoubleToString(row.tpDistance,8),DoubleToString(row.trailing,8));FileFlush(file);FileClose(file);return size>0;
}
bool GalaxyOverrideStopsSelected()
{
 if(PositionGetString(POSITION_SYMBOL)!=_Symbol)return false;
 int index=GalaxyOverrideIndex((ulong)PositionGetInteger(POSITION_IDENTIFIER));if(index<0||!galaxyOverrides[index].valid)return false;
 double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
 bool matches=galaxyOverrides[index].buy==(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)&&MathAbs(galaxyOverrides[index].entry-PositionGetDouble(POSITION_PRICE_OPEN))<tick*.5;
 return matches;
}
bool GalaxyCustomNewsTarget(ulong ticket,double &target)
{
 if(!PositionSelectByTicket(ticket)||!GalaxyOverrideStopsSelected())return false;
 int index=GalaxyOverrideIndex((ulong)PositionGetInteger(POSITION_IDENTIFIER));
 if(index<0||galaxyOverrides[index].tpDistance<0)return false;
 target=galaxyOverrides[index].tpDistance==0?0:FleetLock(galaxyOverrides[index].buy,galaxyOverrides[index].entry,galaxyOverrides[index].tpDistance,SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE));
 return true;
}
string GalaxyApplyOverride(ulong ticket)
{
 if(!PositionSelectByTicket(ticket)||!GalaxyOverrideStopsSelected())return "POSITION_CHANGED";
 int index=GalaxyOverrideIndex((ulong)PositionGetInteger(POSITION_IDENTIFIER));if(index<0)return "POSITION_CHANGED";
 if(GetTickCount64()<galaxyOverrides[index].retryAfter)return "UNCONFIRMED";
 GalaxyPositionOverride row=galaxyOverrides[index];MqlTick quote;if(!GalaxyManualQuote(quote))return "QUOTE_UNAVAILABLE";
 double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE),close=row.buy?quote.bid:quote.ask;
 double stop=PositionGetDouble(POSITION_SL),target=PositionGetDouble(POSITION_TP),desired=stop;
 double advance=row.buy?close-row.entry:row.entry-close;
 if(row.slDistance>0){double candidate=PrecioAlTick(row.buy?row.entry-row.slDistance:row.entry+row.slDistance,row.buy);if(FleetBetterStop(row.buy,desired,candidate,tick))desired=candidate;}
 ulong magic=(ulong)PositionGetInteger(POSITION_MAGIC);
 bool classic=magic!=NewsMagicNumber;
#ifdef GALAXY_LIQUIDITY_RUNTIME
 if(StrategyOwnPositionSelected())classic=false;
#endif
 if(classic)
 {
  if(!UsarSeguimientoAnterior||row.trailing>=0)
  {double locked=StrategyProfitStage(advance,ActivarPrimerSeguroUSD,PrimerSeguroUSD,ActivarProteccionUSD,AsegurarMovimientoUSD);if(locked>0){double candidate=FleetLock(row.buy,row.entry,locked,tick);if(FleetBetterStop(row.buy,desired,candidate,tick))desired=candidate;}}
  else if(advance>=ActivarBEPips*TamanoPipOro){double candidate=GalaxyStopPolicy(galaxyHoldBE,row.buy,row.entry,close,advance,DistanciaTrailingUSD);if(FleetBetterStop(row.buy,desired,candidate,tick))desired=candidate;}
 }
 if(row.be){double candidate=FleetLock(row.buy,row.entry,1,tick);if(FleetBetterStop(row.buy,desired,candidate,tick)&&StopPermitido(row.buy,candidate,quote))desired=candidate;}
 if(row.trailing>0&&advance>=row.trailing){double candidate=PrecioAlTick(row.buy?MathMax(row.entry,close-row.trailing):MathMin(row.entry,close+row.trailing),row.buy);if(FleetBetterStop(row.buy,desired,candidate,MathMax(tick,PasoTrailingUSD*2))&&StopPermitido(row.buy,candidate,quote))desired=candidate;}
 if(row.tpDistance>=0)target=row.tpDistance==0?0:FleetLock(row.buy,row.entry,row.tpDistance,tick);
 else if(classic&&!UsarSeguimientoAnterior)target=FleetLock(row.buy,row.entry,ObjetivoMovimientoUSD,tick);
 double minimum=MathMax((double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL),(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_FREEZE_LEVEL))*_Point;
 if(desired>0&&!StopPermitido(row.buy,desired,quote))desired=stop;
 if(target>0&&(row.buy?target-quote.bid:quote.ask-target)<minimum)return "INVALID_STOPS";
 bool change=MathAbs(desired-stop)>tick*.5||MathAbs(target-PositionGetDouble(POSITION_TP))>tick*.5;
 if(change)
 {
  CTrade modify;modify.SetAsyncMode(false);
  bool sent=modify.PositionModify(ticket,NormalizeDouble(desired,_Digits),NormalizeDouble(target,_Digits));
  if(!sent||(modify.ResultRetcode()!=TRADE_RETCODE_DONE&&modify.ResultRetcode()!=TRADE_RETCODE_NO_CHANGES)){
   galaxyOverrides[index].failures++;galaxyOverrides[index].retryAfter=GetTickCount64()+(ulong)MathMin(30000,500*MathPow(2,MathMin(6,galaxyOverrides[index].failures)));return "ORDER_REJECTED";
  }
  galaxyOverrides[index].failures=0;galaxyOverrides[index].retryAfter=0;
  if(!PositionSelectByTicket(ticket)||MathAbs(PositionGetDouble(POSITION_SL)-desired)>tick*.5||MathAbs(PositionGetDouble(POSITION_TP)-target)>tick*.5)return "UNCONFIRMED";
 }
 if(row.be){double lock=FleetLock(row.buy,row.entry,1,tick);double current=PositionGetDouble(POSITION_SL);return current>0&&(row.buy?current>=lock-tick*.25:current<=lock+tick*.25)?"BE_APPLIED":"BE_ARMED";}
 return "MODIFIED";
}
void GalaxyFleetProtect()
{
 static ulong last=0;ulong now=GetTickCount64();if(now-last<100)return;last=now;
 for(int i=PositionsTotal()-1;i>=0;i--){ulong ticket=PositionGetTicket(i);if(ticket>0&&GalaxyOverrideStopsSelected())GalaxyApplyOverride(ticket);}
}
string GalaxyFleetAction(string action,ulong ticket,string position,double sl,double tp,double trailing)
{
 if(ticket==0||!PositionSelectByTicket(ticket)||PositionGetString(POSITION_SYMBOL)!=_Symbol||IntegerToString(PositionGetInteger(POSITION_IDENTIFIER))!=position)return "POSITION_CHANGED";
 if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)||!MQLInfoInteger(MQL_TRADE_ALLOWED)||!AccountInfoInteger(ACCOUNT_TRADE_ALLOWED))return "TRADING_UNAVAILABLE";
 MqlTick quote;if(!GalaxyManualQuote(quote))return "QUOTE_UNAVAILABLE";
 if(action=="CLOSE")
 {
  galaxyManualCloseBar=iTime(_Symbol,PERIOD_M5,0);
  CTrade close;close.SetAsyncMode(false);close.SetTypeFillingBySymbol(_Symbol);close.SetDeviationInPoints((ulong)MathRound(DesviacionMaximaUSD/_Point));
  bool sent=close.PositionClose(ticket);uint ret=close.ResultRetcode();
  return sent&&(ret==TRADE_RETCODE_DONE||ret==TRADE_RETCODE_DONE_PARTIAL)&&!PositionSelectByTicket(ticket)?"CLOSED":"UNCONFIRMED";
 }
 if((action!="MODIFY"&&action!="BE_ONE")||!FleetDistance(sl)||!FleetDistance(tp,true)||!FleetDistance(trailing,true))return "ORDER_REJECTED";
 ulong id=(ulong)PositionGetInteger(POSITION_IDENTIFIER);int index=GalaxyOverrideIndex(id,true);if(index<0)return "ORDER_REJECTED";
 GalaxyPositionOverride previous=galaxyOverrides[index],row=previous;
 row.entry=PositionGetDouble(POSITION_PRICE_OPEN);row.buy=PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY;row.valid=true;
 if(action=="BE_ONE")row.be=true;
 else {if(sl>=0)row.slDistance=sl;if(tp>=0)row.tpDistance=tp;if(trailing>=0)row.trailing=trailing;}
 galaxyOverrides[index]=row;
 if(!GalaxyOverrideSave(index)){galaxyOverrides[index]=previous;return "ORDER_REJECTED";}
 string result=GalaxyApplyOverride(ticket);
 if(result=="INVALID_STOPS"||result=="ORDER_REJECTED"){galaxyOverrides[index]=previous;GalaxyOverrideSave(index);}
 return result;
}
string GalaxyFleetPositions()
{
 string json="[";int count=0;
 for(int i=PositionsTotal()-1;i>=0&&count<16;i--)
 {
  ulong ticket=PositionGetTicket(i);if(ticket==0||PositionGetString(POSITION_SYMBOL)!=_Symbol)continue;
  double net=0;bool known=GalaxyPositionNet(net);ulong id=(ulong)PositionGetInteger(POSITION_IDENTIFIER);
  int index=GalaxyOverrideIndex(id);bool armed=index>=0&&galaxyOverrides[index].valid&&galaxyOverrides[index].be;
  string metadata="";
#ifdef GALAXY_LIQUIDITY_RUNTIME
  metadata=StrategyPositionFieldsSelected();
#endif
  json+=(count++>0?",":"")+"{\"ticket\":\""+IntegerToString((long)ticket)+"\",\"positionId\":\""+IntegerToString((long)id)+"\",\"side\":\""+(PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY?"BUY":"SELL")+"\",\"volume\":"+DoubleToString(PositionGetDouble(POSITION_VOLUME),8)+",\"entry\":"+DoubleToString(PositionGetDouble(POSITION_PRICE_OPEN),10)+",\"sl\":"+DoubleToString(PositionGetDouble(POSITION_SL),10)+",\"tp\":"+DoubleToString(PositionGetDouble(POSITION_TP),10)+",\"net\":"+(known?DoubleToString(net,8):"null")+",\"breakEvenArmed\":"+(armed?"true":"false")+metadata+"}";
 }
 return json+"]";
}
#endif
