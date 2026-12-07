// Read-only account exposure evidence for a safe owner-terminal binary upgrade.
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots 0
int OnInit() { return EventSetTimer(1)?INIT_SUCCEEDED:INIT_FAILED; }
void OnTimer()
{
   string json="{\"schema\":1,\"login\":\""+IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))+"\",\"asOf\":"+
      IntegerToString((long)TimeGMT())+",\"connected\":"+(TerminalInfoInteger(TERMINAL_CONNECTED)?"true":"false")+
      ",\"positions\":"+IntegerToString(PositionsTotal())+",\"orders\":"+IntegerToString(OrdersTotal())+"}";
   int file=FileOpen("galaxy-runtime-probe.tmp",FILE_WRITE|FILE_TXT|FILE_ANSI,0,CP_UTF8);if(file==INVALID_HANDLE)return;
   FileWriteString(file,json);FileFlush(file);FileClose(file);
   FileMove("galaxy-runtime-probe.tmp",0,"galaxy-runtime-probe.json",FILE_REWRITE);
}
int OnCalculate(const int rates_total,const int prev_calculated,const datetime &time[],const double &open[],const double &high[],const double &low[],const double &close[],const long &tick_volume[],const long &volume[],const int &spread[]) { return rates_total; }
void OnDeinit(const int reason) { EventKillTimer(); }
