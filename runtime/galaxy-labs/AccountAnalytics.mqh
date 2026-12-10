// Account trading analytics v2: read-only; never sends or changes orders.
#ifndef GALAXY_ACCOUNT_ANALYTICS
#define GALAXY_ACCOUNT_ANALYTICS
struct LabsMetrics
{
   double netProfit,grossProfit,grossLoss,commission,swap,fees;
   long closedTrades,winningTrades,losingTrades,breakevenTrades;
};

struct LabsPositionMetrics
{
   long firstMsc,lastMsc;
   datetime firstTime,lastTime;
   long firstEntry;
   bool ambiguous,isOpen,eligible;
   double net,inVolume,outVolume;
};

int LabsFindPosition(ulong &ids[],ulong key)
{
   int low=0,high=ArraySize(ids)-1;
   while(low<=high)
   {
      int middle=low+(high-low)/2;
      if(ids[middle]==key) return middle;
      if(ids[middle]<key) low=middle+1; else high=middle-1;
   }
   return -1;
}

void LabsAddMoney(LabsMetrics &metrics,double profit,double commission,double swap,double fees)
{
   metrics.netProfit+=profit+commission+swap+fees;
   if(profit>=0) metrics.grossProfit+=profit; else metrics.grossLoss-=profit;
   metrics.commission+=commission;metrics.swap+=swap;metrics.fees+=fees;
}

void LabsAddClose(LabsMetrics &metrics,double net,int currencyDigits)
{
   metrics.closedTrades++;
   double rounded=NormalizeDouble(net,currencyDigits);
   if(rounded>0) metrics.winningTrades++;
   else if(rounded<0) metrics.losingTrades++;
   else metrics.breakevenTrades++;
}

string LabsMetricsJson(LabsMetrics &metrics)
{
   return "\"netProfit\":"+DoubleToString(metrics.netProfit,8)+
      ",\"grossProfit\":"+DoubleToString(metrics.grossProfit,8)+
      ",\"grossLoss\":"+DoubleToString(metrics.grossLoss,8)+
      ",\"commission\":"+DoubleToString(metrics.commission,8)+
      ",\"swap\":"+DoubleToString(metrics.swap,8)+
      ",\"fees\":"+DoubleToString(metrics.fees,8)+
      ",\"closedTrades\":"+IntegerToString(metrics.closedTrades)+
      ",\"winningTrades\":"+IntegerToString(metrics.winningTrades)+
      ",\"losingTrades\":"+IntegerToString(metrics.losingTrades)+
      ",\"breakevenTrades\":"+IntegerToString(metrics.breakevenTrades);
}

bool LabsCollectMetrics(datetime cutoff,datetime brokerNow,int digits,LabsMetrics &aggregate,LabsMetrics &daily[],datetime &firstDay,double &floating,int &excludedMixed)
{
   if(!HistorySelect(0,brokerNow)) return false;
   int total=HistoryDealsTotal();
   ulong ids[];
   if(ArrayResize(ids,total)<total) return false;
   int used=0;
   for(int i=0;i<total;i++)
   {
      ulong ticket=HistoryDealGetTicket(i);
      long kind=HistoryDealGetInteger(ticket,DEAL_TYPE);
      if((kind!=DEAL_TYPE_BUY && kind!=DEAL_TYPE_SELL)) continue;
      ulong id=(ulong)HistoryDealGetInteger(ticket,DEAL_POSITION_ID);
      if(id>0) ids[used++]=id;
   }
   ArrayResize(ids,used);ArraySort(ids);
   int unique=0;
   for(int i=0;i<used;i++) if(i==0 || ids[i]!=ids[i-1]) ids[unique++]=ids[i];
   ArrayResize(ids,unique);
   LabsPositionMetrics positions[];
   if(ArrayResize(positions,unique)<unique) return false;
   ZeroMemory(positions);
   for(int i=0;i<total;i++)
   {
      ulong ticket=HistoryDealGetTicket(i);
      long kind=HistoryDealGetInteger(ticket,DEAL_TYPE);
      if((kind!=DEAL_TYPE_BUY && kind!=DEAL_TYPE_SELL)) continue;
      int index=LabsFindPosition(ids,(ulong)HistoryDealGetInteger(ticket,DEAL_POSITION_ID));
      if(index<0) continue;
      long msc=HistoryDealGetInteger(ticket,DEAL_TIME_MSC),entry=HistoryDealGetInteger(ticket,DEAL_ENTRY);
      datetime when=(datetime)HistoryDealGetInteger(ticket,DEAL_TIME);
      if(positions[index].firstMsc==0 || msc<positions[index].firstMsc)
      {
         positions[index].firstMsc=msc;positions[index].firstTime=when;
         positions[index].firstEntry=entry;
      }
      if(msc>=positions[index].lastMsc) { positions[index].lastMsc=msc;positions[index].lastTime=when; }
      double volume=HistoryDealGetDouble(ticket,DEAL_VOLUME);
      if(entry==DEAL_ENTRY_IN)
      {
         positions[index].inVolume+=volume;
      }
      else if(entry==DEAL_ENTRY_INOUT) positions[index].ambiguous=true; // Netting reversals cannot be split into independent trades safely.
      else if(entry==DEAL_ENTRY_OUT || entry==DEAL_ENTRY_OUT_BY) positions[index].outVolume+=volume;
      positions[index].net+=HistoryDealGetDouble(ticket,DEAL_PROFIT)+HistoryDealGetDouble(ticket,DEAL_COMMISSION)+
         HistoryDealGetDouble(ticket,DEAL_SWAP)+HistoryDealGetDouble(ticket,DEAL_FEE);
   }
   excludedMixed=0;
   for(int i=0;i<unique;i++)
   {
      positions[i].eligible=positions[i].firstEntry==DEAL_ENTRY_IN && !positions[i].ambiguous;
      if((positions[i].ambiguous || positions[i].firstEntry!=DEAL_ENTRY_IN) && positions[i].lastTime>=cutoff) excludedMixed++;
   }
   floating=0;
   for(int i=0;i<PositionsTotal();i++)
   {
      if(PositionGetTicket(i)==0) continue;
      floating+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      int index=LabsFindPosition(ids,(ulong)PositionGetInteger(POSITION_IDENTIFIER));
      if(index<0) continue;
      positions[index].isOpen=true;
   }
   datetime lastDay=(datetime)(((long)brokerNow/86400)*86400);
   firstDay=(datetime)MathMax((long)lastDay-91*86400,((long)cutoff/86400)*86400);
   int days=(int)(((long)lastDay-(long)firstDay)/86400)+1;
   if(days<1 || days>92) return false;
   ZeroMemory(aggregate);
   if(ArrayResize(daily,days)<days) return false;
   ZeroMemory(daily);
   for(int i=0;i<total;i++)
   {
      ulong ticket=HistoryDealGetTicket(i);
      long kind=HistoryDealGetInteger(ticket,DEAL_TYPE);
      if((kind!=DEAL_TYPE_BUY && kind!=DEAL_TYPE_SELL)) continue;
      datetime when=(datetime)HistoryDealGetInteger(ticket,DEAL_TIME);
      if(when<cutoff) continue; // Realized account cash flows, including manual and mixed positions.
      double profit=HistoryDealGetDouble(ticket,DEAL_PROFIT),commission=HistoryDealGetDouble(ticket,DEAL_COMMISSION);
      double swap=HistoryDealGetDouble(ticket,DEAL_SWAP),fees=HistoryDealGetDouble(ticket,DEAL_FEE);
      LabsAddMoney(aggregate,profit,commission,swap,fees);
      int day=(int)(((long)when-(long)firstDay)/86400);
      if(when>=firstDay && day>=0 && day<days) LabsAddMoney(daily[day],profit,commission,swap,fees);
   }
   for(int i=0;i<unique;i++)
   {
      if(positions[i].lastTime<cutoff || !positions[i].eligible || positions[i].isOpen || positions[i].inVolume<=0 ||
         positions[i].outVolume<=0 || MathAbs(positions[i].inVolume-positions[i].outVolume)>0.0000001) continue;
      LabsAddClose(aggregate,positions[i].net,digits);
      int day=(int)(((long)positions[i].lastTime-(long)firstDay)/86400);
      if(positions[i].lastTime>=firstDay && day>=0 && day<days) LabsAddClose(daily[day],positions[i].net,digits);
   }
   return true;
}
#endif
