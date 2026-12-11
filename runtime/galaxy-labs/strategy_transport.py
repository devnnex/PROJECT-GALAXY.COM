"""Bounded, account-bound strategy files and observations. No credentials in payloads."""
import hashlib
import math
import re
import uuid

STRATEGIES=('ranges','liquidity_sweep','adaptive_runner')
LEARNING_STRATEGIES=STRATEGIES[1:]
FEATURE_COUNT=8


def finite(value,minimum=-1e6,maximum=1e6):
    return type(value) in (int,float) and math.isfinite(value) and minimum<=value<=maximum


def integer(value,minimum=0,maximum=9007199254740991):
    return type(value) is int and minimum<=value<=maximum


def strategy_settings(job):
    strategy,revision=job.get('strategyId','ranges'),job.get('strategyRevision',0)
    if strategy not in STRATEGIES or not integer(revision):raise ValueError('INVALID_STRATEGY')
    return strategy,revision


def build_control(job,now):
    strategy,revision=strategy_settings(job)
    identity=job.get('id');login=job.get('login');server=job.get('server');symbol=job.get('symbol','XAUUSD')
    mode={'demo':0,'real':2}.get(job.get('accountType'))
    try:valid_uuid=str(uuid.UUID(identity))==identity
    except (TypeError,ValueError,AttributeError):valid_uuid=False
    if (not valid_uuid or not isinstance(login,str) or not re.fullmatch(r'[1-9][0-9]{0,17}',login)
        or not isinstance(server,str) or not re.fullmatch(r'[A-Za-z][A-Za-z0-9 ._-]{2,79}',server)
        or not isinstance(symbol,str) or not re.fullmatch(r'(?:XAUUSD|GOLD)[A-Za-z0-9._-]{0,12}',symbol,re.I)
        or mode is None or not finite(now,1,4102444800)):raise ValueError('INVALID_IDENTITY')
    published=int(now)
    return f'1,{published},{published+60},{login},{mode},{server},{symbol},{identity},{revision},{strategy}\n'


def validate_model(model):
    if (not isinstance(model,dict) or not integer(model.get('version'),1)
        or not integer(model.get('policyVersion'),1,1) or not integer(model.get('featureVersion'),1,1)):raise ValueError('INVALID_MODEL')
    if not integer(model.get('trainSamples'),200) or not integer(model.get('validationSamples'),100) or not finite(model.get('bias'),-20,20):raise ValueError('INVALID_MODEL')
    for key in ('weights','mean','scale'):
        values=model.get(key)
        if not isinstance(values,list) or len(values)!=FEATURE_COUNT:raise ValueError('INVALID_MODEL')
        low,high=(-20,20) if key=='weights' else ((1e-6,1e6) if key=='scale' else (-1e6,1e6))
        if not all(finite(value,low,high) for value in values):raise ValueError('INVALID_MODEL')
    return model


def model_payload(model,strategy):
    validate_model(model)
    if strategy not in LEARNING_STRATEGIES:raise ValueError('INVALID_STRATEGY')
    head=f"{strategy},{model['version']},1,1,{model['trainSamples']},{model['validationSamples']},{model['bias']:.10f}"
    return head+'\n'+'\n'.join(','.join(f'{value:.10f}' for value in model[key]) for key in ('weights','mean','scale'))+'\n'


def model_sha(model,strategy):
    return hashlib.sha256(model_payload(model,strategy).encode('utf-8')).hexdigest()


def model_wire(model,strategy):
    payload=model_payload(model,strategy);digest=hashlib.sha256(payload.encode('utf-8')).hexdigest()
    if model.get('sha256')!=digest:raise ValueError('INVALID_MODEL_HASH')
    return '1,'+digest+','+payload


def sanitize_events(events):
    if not isinstance(events,list) or len(events)>128:raise ValueError('INVALID_SAMPLES')
    result=[]
    for row in events:
        if not isinstance(row,dict):raise ValueError('INVALID_SAMPLE')
        if any(not isinstance(row.get(key),str) or not re.fullmatch(r'[A-Za-z0-9_.:|+\-]{1,160}',row[key]) for key in ('id','groupId')):raise ValueError('INVALID_SAMPLE')
        if row.get('strategyId') not in LEARNING_STRATEGIES or type(row.get('policyVersion')) is not int or row['policyVersion']!=1:raise ValueError('INVALID_SAMPLE')
        if not integer(row.get('at'),1,4102444800):raise ValueError('INVALID_SAMPLE')
        resolved=row.get('resolvedAt')
        if resolved is not None and not integer(resolved,row['at'],4102444800):raise ValueError('INVALID_SAMPLE')
        label=row.get('label')
        if label is not None and (type(label) is not int or label not in (0,1) or resolved is None):raise ValueError('INVALID_SAMPLE')
        features=row.get('features')
        if not isinstance(features,list) or len(features)!=FEATURE_COUNT or not all(finite(value) for value in features):raise ValueError('INVALID_SAMPLE')
        net=row.get('netReturnR')
        if net is not None and not finite(net):raise ValueError('INVALID_SAMPLE')
        reason=row.get('reason','')
        if not isinstance(reason,str) or not re.fullmatch(r'[A-Za-z0-9_\-]{0,100}',reason):raise ValueError('INVALID_SAMPLE')
        result.append(dict(id=row['id'],groupId=row['groupId'],at=row['at'],resolvedAt=resolved,strategyId=row['strategyId'],
            policyVersion=1,features=features,label=label,netReturnR=net,reason=reason))
    return result
