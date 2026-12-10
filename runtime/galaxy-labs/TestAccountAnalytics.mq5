// Read-only fixtures: replaces all history and position APIs; no trading API is used.
#property script_show_inputs
struct DealFixture {ulong id;long entry,kind,when;double volume,profit,commission,swap,fee;};
DealFixture deals[];
int qaSelected=-1,qaAssertions=0;
bool qaHistory=true,qaFailed=false;
bool FixtureHistorySelect(datetime from,datetime to){return qaHistory;}
int FixtureHistoryDealsTotal(){return ArraySize(deals);}
ulong FixtureHistoryDealGetTicket(int index){return (ulong)(index+1);}
long FixtureHistoryDealGetInteger(ulong ticket,ENUM_DEAL_PROPERTY_INTEGER field)
{
 int i=(int)ticket-1;
 if(field==DEAL_TYPE)return deals[i].kind;
 if(field==DEAL_POSITION_ID)return (long)deals[i].id;
 if(field==DEAL_TIME)return deals[i].when;
 if(field==DEAL_TIME_MSC)return deals[i].when*1000;
 if(field==DEAL_ENTRY)return deals[i].entry;
 return 0; // Manual magic; intentionally no strategy/magic/symbol filter in collector.
}
double FixtureHistoryDealGetDouble(ulong ticket,ENUM_DEAL_PROPERTY_DOUBLE field)
{
 int i=(int)ticket-1;
 if(field==DEAL_VOLUME)return deals[i].volume;
 if(field==DEAL_PROFIT)return deals[i].profit;
 if(field==DEAL_COMMISSION)return deals[i].commission;
 if(field==DEAL_SWAP)return deals[i].swap;
 if(field==DEAL_FEE)return deals[i].fee;
 return 0;
}
int FixturePositionsTotal(){return 2;}
ulong FixturePositionGetTicket(int index){qaSelected=index;return (ulong)(900+index);}
long FixturePositionGetInteger(ENUM_POSITION_PROPERTY_INTEGER field){return 4+qaSelected;}
double FixturePositionGetDouble(ENUM_POSITION_PROPERTY_DOUBLE field)
{
 if(field==POSITION_PROFIT)return qaSelected==0?2.5:-4;
 if(field==POSITION_SWAP)return qaSelected==0?-.5:-.2;
 return 0;
}
#define HistorySelect FixtureHistorySelect
#define HistoryDealsTotal FixtureHistoryDealsTotal
#define HistoryDealGetTicket FixtureHistoryDealGetTicket
#define HistoryDealGetInteger FixtureHistoryDealGetInteger
#define HistoryDealGetDouble FixtureHistoryDealGetDouble
#define PositionsTotal FixturePositionsTotal
#define PositionGetTicket FixturePositionGetTicket
#define PositionGetInteger FixturePositionGetInteger
#define PositionGetDouble FixturePositionGetDouble
#include "AccountAnalytics.mqh"
void Add(ulong id,long entry,long when,double volume,double profit=0,double commission=0,double swap=0,double fee=0,long kind=DEAL_TYPE_BUY)
{
 int i=ArraySize(deals);ArrayResize(deals,i+1);
 deals[i].id=id;deals[i].entry=entry;deals[i].when=when;deals[i].volume=volume;deals[i].profit=profit;deals[i].commission=commission;deals[i].swap=swap;deals[i].fee=fee;deals[i].kind=kind;
}
void Check(bool value,string label){qaAssertions++;if(!value){qaFailed=true;Print("QA ACCOUNT FAIL ",label);}}
bool Equal(double actual,double expected){return MathAbs(actual-expected)<1e-8;}
void OnStart()
{
 LabsMetrics metrics,daily[];datetime first=0;double floating=0;int excluded=0;
 Add(1,DEAL_ENTRY_IN,100010,.02,0,-1);Add(1,DEAL_ENTRY_OUT,100020,.02,20,-1,-2,-.5);
 Add(2,DEAL_ENTRY_IN,100030,.02,0,-.5);Add(2,DEAL_ENTRY_OUT,100040,.01,-5,-.25);Add(2,DEAL_ENTRY_OUT,100050,.01,12,-.25);
 Add(3,DEAL_ENTRY_IN,100060,.01,0,-.2);Add(3,DEAL_ENTRY_OUT,100070,.01,-8,-.2);
 Add(0,DEAL_ENTRY_IN,100080,0,500,0,0,0,DEAL_TYPE_BALANCE);Add(0,DEAL_ENTRY_IN,100090,0,-200,0,0,0,DEAL_TYPE_BALANCE);
 Add(4,DEAL_ENTRY_IN,100081,.01,0,-.3);
 Add(6,DEAL_ENTRY_IN,80000,.01);Add(6,DEAL_ENTRY_OUT,85000,.01,100);
 Add(7,DEAL_ENTRY_IN,80000,.01,0,-1);Add(7,DEAL_ENTRY_OUT,100095,.01,10,-.5);
 Add(8,DEAL_ENTRY_IN,100096,.01);Add(8,DEAL_ENTRY_INOUT,100097,.02,3,0,0,-.1);Add(8,DEAL_ENTRY_OUT,100098,.01,-1);
 Add(9,DEAL_ENTRY_OUT,100099,.01,2);
 Check(LabsCollectMetrics(86400,259300,2,metrics,daily,first,floating,excluded),"collector accepts complete fixture");
 Check(Equal(metrics.grossProfit,47),"manual gains and realized reversals included; deposit excluded");
 Check(Equal(metrics.grossLoss,14),"manual losses included; withdrawal excluded");
 Check(Equal(metrics.commission,-4.2) && Equal(metrics.swap,-2) && Equal(metrics.fees,-.6),"only in-period trading costs included");
 Check(Equal(metrics.netProfit,26.2),"net conservation across all execution sources");
 Check(metrics.closedTrades==4 && metrics.winningTrades==3 && metrics.losingTrades==1,"full position count includes manual and pre-existing close");
 Check(excluded==2,"unclassifiable counts do not exclude money");
 Check(Equal(floating,-2.2),"floating includes all account positions even without matching history");
 Check(ArraySize(daily)==3 && first==86400,"broker calendar range");
 Check(Equal(daily[0].netProfit,26.2) && daily[0].closedTrades==4,"daily totals agree with aggregate");
 ArrayResize(deals,0);
 Add(20,DEAL_ENTRY_IN,100000,.02,0,-1);Add(20,DEAL_ENTRY_OUT,180000,.01,5);Add(20,DEAL_ENTRY_OUT,260000,.01,-2,-.5);
 Check(LabsCollectMetrics(86400,260100,2,metrics,daily,first,floating,excluded),"cross-day fixture");
 Check(Equal(daily[0].netProfit,-1) && Equal(daily[1].netProfit,5) && Equal(daily[2].netProfit,-2.5),"entry and partial-close money follows execution dates");
 Check(daily[0].closedTrades==0 && daily[1].closedTrades==0 && daily[2].closedTrades==1,"partial close cannot inflate trade count");
 Check(Equal(metrics.netProfit,1.5) && metrics.closedTrades==1 && metrics.winningTrades==1,"single lifecycle counted once");
 Check(LabsCollectMetrics(180001,260100,2,metrics,daily,first,floating,excluded) && Equal(metrics.netProfit,-2.5),"cash flow cutoff does not replay earlier partial realization");
 Check(metrics.closedTrades==1 && metrics.winningTrades==1,"win classification uses full lifecycle including costs");
 qaHistory=false;Check(!LabsCollectMetrics(86400,260100,2,metrics,daily,first,floating,excluded),"unavailable broker history rejects projection");
 int file=FileOpen("qa-account-analytics-result.txt",FILE_WRITE|FILE_TXT|FILE_ANSI);
 if(file!=INVALID_HANDLE){FileWriteString(file,(qaFailed?"FAILED ":"PASSED ")+IntegerToString(qaAssertions));FileClose(file);}
 Print("QA account analytics assertions: ",qaAssertions);
}
