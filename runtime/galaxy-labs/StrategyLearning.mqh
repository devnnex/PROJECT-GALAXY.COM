#ifndef GALAXY_STRATEGY_LEARNING
#define GALAXY_STRATEGY_LEARNING
struct StrategyModel {bool present,valid;long version,train,validation;double bias,weights[8],mean[8],scale[8];};
StrategyModel strategyModel;
bool StrategyNumber(string raw,double &value,double bound=1000000)
{
 if(StringLen(raw)<1||StringLen(raw)>48)return false;
 bool digit=false,dot=false,exponent=false,exponentDigit=false;
 for(int i=0;i<StringLen(raw);i++){ushort c=StringGetCharacter(raw,i);
  if(c>='0'&&c<='9'){if(exponent)exponentDigit=true;else digit=true;}
  else if(c=='.'){if(dot||exponent)return false;dot=true;}
  else if(c=='e'||c=='E'){if(exponent||!digit)return false;exponent=true;}
  else if(c=='+'||c=='-'){if(i>0&&StringGetCharacter(raw,i-1)!='e'&&StringGetCharacter(raw,i-1)!='E')return false;}
  else return false;
 }
 value=StringToDouble(raw);return digit&&(!exponent||exponentDigit)&&MathIsValidNumber(value)&&MathAbs(value)<=bound;
}
string StrategyHash(string payload)
{
 uchar bytes[],key[],digest[];int count=StringToCharArray(payload,bytes,0,WHOLE_ARRAY,CP_UTF8);if(count<=0)return "";ArrayResize(bytes,count-1);
 if(CryptEncode(CRYPT_HASH_SHA256,bytes,key,digest)!=32)return "";
 string hash="";for(int i=0;i<32;i++)hash+=StringFormat("%02x",digest[i]);return hash;
}
bool StrategyUInt(string raw,long &value)
{
 if(StringLen(raw)<1||StringLen(raw)>15)return false;for(int i=0;i<StringLen(raw);i++){ushort c=StringGetCharacter(raw,i);if(c<'0'||c>'9')return false;}
 value=StringToInteger(raw);return value>=0;
}
void StrategyReadModel(string strategy)
{
 ZeroMemory(strategyModel);
 if(!FileIsExist("galaxy-strategy-model.csv"))return;
 strategyModel.present=true;
 int file=FileOpen("galaxy-strategy-model.csv",FILE_READ|FILE_TXT|FILE_ANSI|FILE_SHARE_READ|FILE_SHARE_WRITE,0,CP_UTF8);if(file==INVALID_HANDLE)return;
 if(FileSize(file)>8192){FileClose(file);return;}
 string head=FileReadString(file),weights=FileReadString(file),mean=FileReadString(file),scale=FileReadString(file);
 bool extra=false;while(!FileIsEnding(file)){if(FileReadString(file)!="")extra=true;}FileClose(file);
 string fields[],rows[3];rows[0]=weights;rows[1]=mean;rows[2]=scale;
 if(extra||StringSplit(head,',',fields)!=9||fields[0]!="1"||fields[2]!=strategy||StringLen(fields[1])!=64)return;
 long policy,feature;
 if(!StrategyUInt(fields[3],strategyModel.version)||strategyModel.version<1||!StrategyUInt(fields[4],policy)||policy!=1||!StrategyUInt(fields[5],feature)||feature!=1||
    !StrategyUInt(fields[6],strategyModel.train)||strategyModel.train<200||!StrategyUInt(fields[7],strategyModel.validation)||strategyModel.validation<100||!StrategyNumber(fields[8],strategyModel.bias,20))return;
 string payload="";for(int i=2;i<9;i++)payload+=(i>2?",":"")+fields[i];payload+="\n"+weights+"\n"+mean+"\n"+scale+"\n";
 if(StrategyHash(payload)!=fields[1])return;
 for(int row=0;row<3;row++){string items[];if(StringSplit(rows[row],',',items)!=8)return;for(int i=0;i<8;i++){
  double value;if(!StrategyNumber(items[i],value,row==0?20:1000000)||(row==2&&value<.000001))return;
  if(row==0)strategyModel.weights[i]=value;else if(row==1)strategyModel.mean[i]=value;else strategyModel.scale[i]=value;
 }}strategyModel.valid=true;
}
double StrategyPredict(double &features[])
{
 if(!strategyModel.valid||ArraySize(features)!=8)return -1;
 double z=strategyModel.bias;for(int i=0;i<8;i++){if(!MathIsValidNumber(features[i]))return -1;double standardized=(features[i]-strategyModel.mean[i])/strategyModel.scale[i];z+=strategyModel.weights[i]*MathMax(-8,MathMin(8,standardized));}
 return 1/(1+MathExp(-MathMax(-40,MathMin(40,z))));
}
struct StrategyObservation {string id,group,strategy,features,reason;long at,resolved,last,deadline;int side,label;double entry,stop,target,net;bool finished,costKnown,manual;ulong position;double risk;};
StrategyObservation strategyObservations[];
bool StrategyObservationExists(string id){for(int i=0;i<ArraySize(strategyObservations);i++)if(strategyObservations[i].id==id)return true;return false;}
string StrategyBase();
bool StrategySaveObservations()
{
 string name=StrategyBase()+"-observations.csv";
 int file=FileOpen(name+".tmp",FILE_WRITE|FILE_CSV|FILE_ANSI|FILE_COMMON,'|',CP_UTF8);if(file==INVALID_HANDLE)return false;
 bool ok=true;for(int i=0;i<ArraySize(strategyObservations);i++){StrategyObservation r=strategyObservations[i];
  if(FileWrite(file,r.id,r.group,r.strategy,r.features,r.reason,r.at,r.resolved,r.last,r.deadline,r.side,r.label,DoubleToString(r.entry,10),DoubleToString(r.stop,10),DoubleToString(r.target,10),DoubleToString(r.net,10),r.finished?1:0,r.costKnown?1:0,r.manual?1:0,IntegerToString((long)r.position),DoubleToString(r.risk,10))==0)ok=false;
 }FileFlush(file);FileClose(file);return ok&&FileMove(name+".tmp",FILE_COMMON,name,FILE_REWRITE|FILE_COMMON);
}
void StrategyLoadObservations()
{
 int file=FileOpen(StrategyBase()+"-observations.csv",FILE_READ|FILE_CSV|FILE_ANSI|FILE_COMMON,'|',CP_UTF8);if(file==INVALID_HANDLE)return;
 if(FileSize(file)>262144){FileClose(file);return;}
 while(!FileIsEnding(file)&&ArraySize(strategyObservations)<128){StrategyObservation r={};
  r.id=FileReadString(file);r.group=FileReadString(file);r.strategy=FileReadString(file);r.features=FileReadString(file);r.reason=FileReadString(file);
  r.at=StringToInteger(FileReadString(file));r.resolved=StringToInteger(FileReadString(file));r.last=StringToInteger(FileReadString(file));r.deadline=StringToInteger(FileReadString(file));r.side=(int)StringToInteger(FileReadString(file));r.label=(int)StringToInteger(FileReadString(file));
  r.entry=StringToDouble(FileReadString(file));r.stop=StringToDouble(FileReadString(file));r.target=StringToDouble(FileReadString(file));r.net=StringToDouble(FileReadString(file));r.finished=FileReadString(file)=="1";r.costKnown=FileReadString(file)=="1";r.manual=FileReadString(file)=="1";r.position=(ulong)StringToInteger(FileReadString(file));r.risk=StringToDouble(FileReadString(file));
  if(StringLen(r.id)<3||r.at<=0||r.entry<=0||r.stop<=0||StringLen(r.features)>512)break;
  if(!r.finished){r.finished=true;r.label=-1;r.reason="restart_tick_gap";r.resolved=(long)TimeGMT();}
  int n=ArraySize(strategyObservations);ArrayResize(strategyObservations,n+1);strategyObservations[n]=r;
 }FileClose(file);
}
string StrategyObservationJson(StrategyObservation &row)
{
 return "{\"id\":\""+row.id+"\",\"groupId\":\""+row.group+"\",\"at\":"+IntegerToString(row.at)+",\"resolvedAt\":"+(row.finished?IntegerToString(row.resolved):"null")+",\"strategyId\":\""+row.strategy+"\",\"policyVersion\":1,\"features\":"+row.features+",\"label\":"+(row.label<0?"null":IntegerToString(row.label))+",\"netReturnR\":"+(row.costKnown&&!row.manual?DoubleToString(row.net,10):"null")+",\"reason\":\""+row.reason+"\"}";
}
void StrategyWriteObservations()
{
 StrategySaveObservations();
 string json="{\"schema\":1,\"login\":\""+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"\",\"mode\":"+IntegerToString(AccountInfoInteger(ACCOUNT_TRADE_MODE))+",\"server\":\""+LabsJson(AccountInfoString(ACCOUNT_SERVER))+"\",\"symbol\":\""+LabsJson(_Symbol)+"\",\"commandVersion\":"+IntegerToString(labsCommandVersion)+",\"events\":[";
 for(int i=0;i<ArraySize(strategyObservations);i++)json+=(i>0?",":"")+StrategyObservationJson(strategyObservations[i]);json+="]}";
 int file=FileOpen("galaxy-strategy-observations.tmp",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);if(file==INVALID_HANDLE)return;
 bool ok=FileWriteString(file,json)>0;FileFlush(file);FileClose(file);if(ok)FileMove("galaxy-strategy-observations.tmp",0,"galaxy-strategy-observations.json",FILE_REWRITE);
}
void StrategyObserve(string id,string group,string strategy,int side,double entry,double stop,double &features[])
{
 for(int i=0;i<ArraySize(strategyObservations);i++)if(strategyObservations[i].id==id)return;
 int n=ArraySize(strategyObservations);if(n>=128){for(int i=1;i<n;i++)strategyObservations[i-1]=strategyObservations[i];n--;ArrayResize(strategyObservations,n);}
 if(ArrayResize(strategyObservations,n+1)!=n+1)return;StrategyObservation row={};row.id=id;row.group=group;row.strategy=strategy;row.at=(long)TimeGMT();row.last=row.at*1000;row.side=side;row.entry=entry;row.stop=stop;row.label=-1;
 row.target=entry+side*(strategy=="liquidity_sweep"?10:3*MathAbs(entry-stop));row.deadline=row.at+(strategy=="liquidity_sweep"?12:48)*300;row.reason="observing";
 row.features="[";for(int i=0;i<8;i++)row.features+=(i>0?",":"")+DoubleToString(features[i],10);row.features+="]";strategyObservations[n]=row;StrategyWriteObservations();
}
void StrategyObservationPulse(MqlTick &quote)
{
 long now=(quote.time_msc>0?quote.time_msc:(long)quote.time*1000)-LabsServerOffset()*1000;bool changed=false;
 for(int i=0;i<ArraySize(strategyObservations);i++){
  if(strategyObservations[i].finished)continue;StrategyObservation row=strategyObservations[i];if(now<=row.last)continue;
  double close=row.side>0?quote.bid:quote.ask;
  if(now-row.last>3000){row.finished=true;row.reason="tick_gap";}
  else if(row.side>0?close<=row.stop:close>=row.stop){row.finished=true;row.label=0;row.reason="initial_stop_first";}
  else if(row.side>0?close>=row.target:close<=row.target){row.finished=true;row.label=1;row.reason="target_first";}
  else if(now/1000>=row.deadline){row.finished=true;row.reason="unresolved_horizon";}
  row.last=now;if(row.finished){row.resolved=now/1000;changed=true;}strategyObservations[i]=row;
 }if(changed)StrategyWriteObservations();
}
void StrategyLinkObservation(string candidate,ulong position,double risk,bool manual)
{
 for(int i=0;i<ArraySize(strategyObservations);i++)if(strategyObservations[i].id==candidate){
  if(strategyObservations[i].position==position&&strategyObservations[i].risk==risk&&strategyObservations[i].manual==manual)return;
  strategyObservations[i].position=position;strategyObservations[i].risk=risk;strategyObservations[i].manual=manual;StrategyWriteObservations();return;
 }
}
void StrategyClosedObservations()
{
 static long last=0;long now=(long)TimeGMT();if(last==now)return;last=now;bool changed=false;
 for(int i=0;i<ArraySize(strategyObservations);i++){
  StrategyObservation r=strategyObservations[i];if(r.position==0||r.risk<=0||r.costKnown||r.manual)continue;
  bool active=false;for(int j=PositionsTotal()-1;j>=0;j--)if(PositionGetTicket(j)>0&&(ulong)PositionGetInteger(POSITION_IDENTIFIER)==r.position){active=true;break;}if(active||!HistorySelectByPosition(r.position))continue;
  double entryVolume=0,exitVolume=0,net=0;bool mixed=false;int deals=HistoryDealsTotal();
  for(int j=0;j<deals;j++){ulong deal=HistoryDealGetTicket(j);long direction=HistoryDealGetInteger(deal,DEAL_ENTRY),reason=HistoryDealGetInteger(deal,DEAL_REASON);ulong magic=(ulong)HistoryDealGetInteger(deal,DEAL_MAGIC);
   if(direction==DEAL_ENTRY_INOUT||HistoryDealGetString(deal,DEAL_SYMBOL)!=_Symbol)mixed=true;
   if(direction==DEAL_ENTRY_IN){entryVolume+=HistoryDealGetDouble(deal,DEAL_VOLUME);if(magic!=(r.strategy=="liquidity_sweep"?97261211:97261212))mixed=true;}
   if(direction==DEAL_ENTRY_OUT||direction==DEAL_ENTRY_OUT_BY){exitVolume+=HistoryDealGetDouble(deal,DEAL_VOLUME);if(reason==DEAL_REASON_CLIENT||reason==DEAL_REASON_MOBILE||reason==DEAL_REASON_WEB)mixed=true;}
   net+=HistoryDealGetDouble(deal,DEAL_PROFIT)+HistoryDealGetDouble(deal,DEAL_SWAP)+HistoryDealGetDouble(deal,DEAL_COMMISSION)+HistoryDealGetDouble(deal,DEAL_FEE);
  }
  if(entryVolume<=0||MathAbs(entryVolume-exitVolume)>1e-8||!MathIsValidNumber(net))continue;
  if(mixed){r.manual=true;r.reason="manual_or_mixed_cost_excluded";}else{r.net=net/r.risk;r.costKnown=true;}
  r.resolved=MathMax(r.resolved,now);strategyObservations[i]=r;changed=true;
 }if(changed)StrategyWriteObservations();
}
#endif
