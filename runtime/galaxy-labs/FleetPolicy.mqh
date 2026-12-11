#ifndef GALAXY_FLEET_POLICY
#define GALAXY_FLEET_POLICY
bool GalaxyGoldSymbolAllowed(string symbol,string expected)
{
 if(symbol!=expected)return false;StringToUpper(symbol);
 return StringFind(symbol,"XAUUSD")==0||StringFind(symbol,"GOLD")==0;
}
double FleetLock(bool buy,double entry,double distance,double tick)
{
 if(!MathIsValidNumber(entry)||!MathIsValidNumber(distance)||entry<=0||distance<0||tick<=0)return 0;
 double price=buy?entry+distance:entry-distance;
 return buy?MathCeil(price/tick-1e-10)*tick:MathFloor(price/tick+1e-10)*tick;
}
bool FleetBetterStop(bool buy,double current,double proposed,double tick)
{
 return MathIsValidNumber(proposed)&&proposed>0&&tick>0&&(current<=0||(buy?proposed>current+tick*.5:proposed<current-tick*.5));
}
bool FleetDistance(double value,bool zero=false)
{
 return MathIsValidNumber(value)&&(value==-1||(zero&&value==0)||(value>0&&value<=10000));
}
#endif
