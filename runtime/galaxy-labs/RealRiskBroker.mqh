#ifndef GALAXY_REAL_RISK_BROKER_MQH
#define GALAXY_REAL_RISK_BROKER_MQH
#include "RealRiskPolicy.mqh"

bool RealUsdBrokerOrderCheck(ENUM_ORDER_TYPE type,string symbol,double lots,double price,double stop,ulong magic,ulong deviation)
{
   if(type!=ORDER_TYPE_BUY && type!=ORDER_TYPE_SELL) return false;
   long modes=SymbolInfoInteger(symbol,SYMBOL_FILLING_MODE);
   MqlTradeRequest request={};MqlTradeCheckResult check={};
   request.action=TRADE_ACTION_DEAL;request.symbol=symbol;request.type=type;request.volume=lots;
   request.price=price;request.sl=stop;request.magic=magic;request.deviation=deviation;
   if((modes&SYMBOL_FILLING_FOK)!=0) request.type_filling=ORDER_FILLING_FOK;
   else if((modes&SYMBOL_FILLING_IOC)!=0) request.type_filling=ORDER_FILLING_IOC;
   else if(SymbolInfoInteger(symbol,SYMBOL_TRADE_EXEMODE)!=SYMBOL_TRADE_EXECUTION_MARKET)
      request.type_filling=ORDER_FILLING_RETURN;
   else return false;
   return OrderCheck(request,check) && (check.retcode==0 || check.retcode==TRADE_RETCODE_DONE) &&
      MathIsValidNumber(check.margin_free) && check.margin_free>=0;
}

bool RealUsdBrokerLotAllowed(ENUM_ORDER_TYPE type,string symbol,double lots,double price,double stop,ulong magic,ulong deviation)
{
   double margin=0,atStop=0;
   if(!OrderCalcMargin(type,symbol,lots,price,margin) || !OrderCalcProfit(type,symbol,lots,price,stop,atStop) ||
      !MathIsValidNumber(margin) || !MathIsValidNumber(atStop) || atStop>=0) return false;
   return LabsRealUsdRiskAllowed(AccountInfoDouble(ACCOUNT_EQUITY),AccountInfoDouble(ACCOUNT_MARGIN_FREE),
      margin,-atStop,(int)AccountInfoInteger(ACCOUNT_CURRENCY_DIGITS)) &&
      RealUsdBrokerOrderCheck(type,symbol,lots,price,stop,magic,deviation);
}

bool RealUsdMinimumEvidence(string symbol,double referenceMove,double &requiredCapital,double &minimumLot)
{
   requiredCapital=0;minimumLot=SymbolInfoDouble(symbol,SYMBOL_VOLUME_MIN);
   MqlTick quote;double atStop=0,margin=0;
   if(minimumLot<=0 || referenceMove<=0 || !SymbolInfoTick(symbol,quote) || quote.ask<=referenceMove ||
      !OrderCalcProfit(ORDER_TYPE_BUY,symbol,minimumLot,quote.ask,quote.ask-referenceMove,atStop) ||
      !OrderCalcMargin(ORDER_TYPE_BUY,symbol,minimumLot,quote.ask,margin) || atStop>=0) return false;
   requiredCapital=LabsRealUsdMinimumCapital(-atStop,(int)AccountInfoInteger(ACCOUNT_CURRENCY_DIGITS));
   return LabsRealUsdRiskAllowed(AccountInfoDouble(ACCOUNT_EQUITY),AccountInfoDouble(ACCOUNT_MARGIN_FREE),
      margin,-atStop,(int)AccountInfoInteger(ACCOUNT_CURRENCY_DIGITS));
}
#endif
