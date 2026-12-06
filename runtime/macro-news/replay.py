#!/usr/bin/python3
"""Offline tick replay, never a broker connection or profitability assertion.

Requires point-in-time historical calendar records and explicit simulation costs.
Output is a model result; execution liquidity and fills cannot be reconstructed
from best-bid/ask ticks alone. Do not use the current live calendar as history.
"""
from datetime import datetime
import argparse
import csv
import json
import math

FAMILIES={'US_NFP','US_CPI','US_PPI'}


def stamp(value):
    when=datetime.fromisoformat(value.replace('Z','+00:00'))
    if when.tzinfo is None:raise ValueError('TIMEZONE_REQUIRED')
    return when.timestamp()


def replay(events,ticks,policy):
    required=['lots','tickSize','profitPerPriceUnitPerLot','stopLossUSD',
              'expirySeconds','maxSpreadUSD','commissionRoundTripPerLot','latencySeconds',
              'entrySlippageUSD','exitSlippageUSD','executionToleranceSeconds']
    if any(key not in policy or not isinstance(policy[key],(float,int)) or not math.isfinite(policy[key]) for key in required):
        raise ValueError('COMPLETE_EXPLICIT_SIMULATION_POLICY_REQUIRED')
    positive=['lots','tickSize','profitPerPriceUnitPerLot','expirySeconds','maxSpreadUSD']
    if any(policy[k]<=0 for k in positive) or any(policy[k]<0 for k in required if k not in positive) or policy['executionToleranceSeconds']>=60:
        raise ValueError('INVALID_POLICY')
    if any('known_at_utc' not in e or 'source_url' not in e or not e.get('historical_snapshot') for e in events):
        raise ValueError('POINT_IN_TIME_HISTORICAL_CALENDAR_REQUIRED')
    capital_percent=policy.get('capitalLossPercent')
    running_equity=policy.get('initialEquity')
    if capital_percent is not None and (not isinstance(capital_percent,(int,float)) or not math.isfinite(capital_percent) or
        not 0<capital_percent<100 or not isinstance(running_equity,(int,float)) or not math.isfinite(running_equity) or running_equity<=0):
        raise ValueError('EXPLICIT_CAPITAL_PROTECTION_REFERENCE_REQUIRED')
    ticks=sorted(ticks,key=lambda t:stamp(t['at_utc']))
    if any(not math.isfinite(float(t[k])) or float(t[k])<=0 for t in ticks for k in ('bid','ask')):
        raise ValueError('INVALID_TICKS')
    windows=set();outcomes=[];busy_until=float('-inf')
    for event in sorted(events,key=lambda e:stamp(e['scheduled_at_utc'])):
        if event.get('event_type') not in FAMILIES or not event.get('trading_allowed'):continue
        target_distance=policy.get('takeProfitByFamily',{}).get(event['event_type'],policy.get('takeProfitUSD'))
        if not isinstance(target_distance,(int,float)) or not math.isfinite(target_distance) or target_distance<=0:
            raise ValueError('EXPLICIT_FAMILY_TARGET_REQUIRED')
        release=stamp(event['scheduled_at_utc']);execution=release-60
        if stamp(event['known_at_utc'])>execution:raise ValueError('LOOKAHEAD_CALENDAR_REJECTED')
        if release in windows:continue
        windows.add(release)
        row={'event':event['event_id'],'family':event['event_type'],'state':'SKIPPED','net':None,'preNews':False}
        outcomes.append(row)
        if execution<busy_until:row.update(state='BLOCKED',reason='EXISTING_POSITION');continue
        loss_limit=None
        if capital_percent is not None:
            if running_equity<=0:row.update(state='BLOCKED',reason='NO_CAPITAL');continue
            digits=policy.get('currencyDigits',2)
            if not isinstance(digits,int) or not 0<=digits<=8:raise ValueError('INVALID_CURRENCY_PRECISION')
            loss_limit=round(running_equity*capital_percent/100.0,digits)
            if not 0<loss_limit<running_equity:row.update(state='BLOCKED',reason='UNREPRESENTABLE_PROTECTION');continue
            row.update(capitalReference=running_equity,lossLimit=loss_limit)
        quote=next((t for t in ticks if execution+policy['latencySeconds']<=stamp(t['at_utc'])<=execution+policy['executionToleranceSeconds']),None)
        if quote is None:row['reason']='MISSED_WINDOW';continue
        ask=float(quote['ask']);bid=float(quote['bid'])
        if ask-bid>policy['maxSpreadUSD']:row.update(state='BLOCKED',reason='SPREAD');continue
        level=math.ceil((ask+10)/policy['tickSize']-1e-10)*policy['tickSize']
        stop=level-policy['stopLossUSD'] if policy['stopLossUSD']>0 else None
        take=None
        row.update(state='PENDING',entryRequested=level)
        active=[t for t in ticks if stamp(t['at_utc'])>=stamp(quote['at_utc'])]
        opened=None;filled=0.0
        for tick in active:
            at=stamp(tick['at_utc']);ask=float(tick['ask']);bid=float(tick['bid'])
            if opened is None:
                if at>=release+policy['expirySeconds']:row.update(state='EXPIRED');break
                if ask<level:continue
                # Gap through the pending level fills at the observed executable
                # ask plus the EXPLICIT input model; never assume a guaranteed fill.
                opened=at;filled=max(level,ask)+policy['entrySlippageUSD']
                take=math.ceil((filled+target_distance)/policy['tickSize']-1e-10)*policy['tickSize']
                row.update(state='TRIGGERED',preNews=at<release,entryFilled=filled,entrySlippage=filled-level)
                row['target']=take;row['stop']=stop
            floating=(bid-filled)*policy['profitPerPriceUnitPerLot']*policy['lots']-policy['commissionRoundTripPerLot']*policy['lots']
            capital_close=loss_limit is not None and floating<=-loss_limit
            if capital_close or (stop is not None and bid<=stop) or bid>=take:
                exit_price=bid-policy['exitSlippageUSD']
                net=(exit_price-filled)*policy['profitPerPriceUnitPerLot']*policy['lots']-policy['commissionRoundTripPerLot']*policy['lots']
                row.update(state='COMPLETED',net=net,exit=exit_price,exitSlippage=policy['exitSlippageUSD'],reason='CAPITAL_PROTECTION' if capital_close else 'PRICE_EXIT')
                if running_equity is not None:running_equity+=net
                break
        if opened is not None:
            busy_until=at if row['state']=='COMPLETED' else float('inf')
    closed=[r for r in outcomes if r['net'] is not None]
    wins=[r['net'] for r in closed if r['net']>0];losses=[r['net'] for r in closed if r['net']<0]
    equity=peak=drawdown=0
    for r in closed:
        equity+=r['net'];peak=max(peak,equity);drawdown=max(drawdown,peak-equity)
    slip=[r['entrySlippage'] for r in outcomes if 'entrySlippage' in r]
    return {'type':'offline_bid_ask_simulation','limitations':'Best bid/ask cannot prove fill liquidity. Costs and slippage are explicit model inputs. Open trades are not scored. Drawdown uses closed trades, not intra-trade equity. Broker margin and live daily limits require terminal validation.',
        'events':len(outcomes),'placed':sum(r['state'] not in ('BLOCKED','SKIPPED') for r in outcomes),
        'triggered':sum('entryFilled' in r for r in outcomes),'expired':sum(r['state']=='EXPIRED' for r in outcomes),
        'preNewsTriggers':sum(r['preNews'] for r in outcomes),'closedTrades':len(closed),
        'winRate':len(wins)/len(closed) if closed else None,'netProfit':sum(wins)+sum(losses) if closed else None,
        'profitFactor':sum(wins)/(-sum(losses)) if losses else None,'maxClosedDrawdown':drawdown if closed else None,
        'expectancy':sum(r['net'] for r in closed)/len(closed) if closed else None,
        'averageEntrySlippage':sum(slip)/len(slip) if slip else None,'worstEntrySlippage':max(slip) if slip else None,
        'byFamily':{family:{'events':sum(r['family']==family for r in outcomes),
            'closed':sum(r['family']==family for r in closed),'net':sum(r['net'] for r in closed if r['family']==family) if any(r['family']==family for r in closed) else None} for family in sorted(FAMILIES)},'results':outcomes}


if __name__=='__main__':
    cli=argparse.ArgumentParser();cli.add_argument('--calendar',required=True);cli.add_argument('--ticks',required=True)
    cli.add_argument('--policy',required=True);cli.add_argument('--output',required=True);args=cli.parse_args()
    with open(args.calendar) as source:events=json.load(source)
    with open(args.ticks,newline='') as source:ticks=list(csv.DictReader(source))
    with open(args.policy) as source:policy=json.load(source)
    with open(args.output,'w') as output:json.dump(replay(events,ticks,policy),output,indent=2)
