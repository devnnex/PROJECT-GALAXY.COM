#!/usr/bin/python3
"""Versioned, chronologically validated numeric learning, outside the trading loop."""
import fcntl
import json
import math
import os
from pathlib import Path
import statistics
import time
import urllib.request
from strategy_transport import LEARNING_STRATEGIES,FEATURE_COUNT,finite,integer,validate_model,model_sha,sanitize_events


def prepare_samples(rows,after=0):
    if not isinstance(rows,list) or len(rows)>5000:return None
    grouped={}
    for source in rows:
        try:row=sanitize_events([source])[0]
        except (ValueError,TypeError):continue
        if row['label'] is None or row['resolvedAt'] is None:continue
        old=grouped.get(row['groupId'])
        if old is None or (row['netReturnR'] is not None and old['netReturnR'] is None):grouped[row['groupId']]=row
    ordered=sorted(grouped.values(),key=lambda row:(row['at'],row['groupId']))
    known=[row for row in ordered if row['netReturnR'] is not None]
    valid=(known if len(known)>=100 else ordered)[-100:]
    if len(valid)<100 or valid[0]['at']<=after:return None
    first=valid[0]['at'];validation_groups={row['groupId'] for row in valid}
    train=[row for row in ordered if row['at']<first and row['resolvedAt']<first and row['groupId'] not in validation_groups]
    if len(train)<200:return None
    if any(sum(row['label']==label for row in train)<30 or sum(row['label']==label for row in valid)<10 for label in (0,1)):return None
    return train,valid


def _sigmoid(value):
    return 1/(1+math.exp(-max(-40,min(40,value))))


def model_probabilities(model,rows):
    validate_model(model);result=[]
    for features in rows:
        if not isinstance(features,list) or len(features)!=FEATURE_COUNT or not all(finite(value) for value in features):raise ValueError('INVALID_FEATURES')
        normalized=[max(-8,min(8,(features[i]-model['mean'][i])/model['scale'][i])) for i in range(FEATURE_COUNT)]
        result.append(_sigmoid(model['bias']+sum(model['weights'][i]*normalized[i] for i in range(FEATURE_COUNT))))
    return result


def _loss(labels,probabilities):
    return sum(-label*math.log(max(1e-9,p))-(1-label)*math.log(max(1e-9,1-p)) for label,p in zip(labels,probabilities))/len(labels)


def _drawdown(returns):
    equity=0;peak=0;maximum=0
    for value in returns:equity+=value;peak=max(peak,equity);maximum=max(maximum,peak-equity)
    return maximum


def evaluate_model(model,rows):
    probabilities=model_probabilities(model,[row['features'] for row in rows]);labels=[row['label'] for row in rows]
    known=[row for row in rows if row['netReturnR'] is not None]
    selected=[row for row,p in zip(rows,probabilities) if p>=.55 and row['netReturnR'] is not None]
    selected_returns=[row['netReturnR'] if p>=.55 else 0 for row,p in zip(rows,probabilities) if row['netReturnR'] is not None]
    return dict(logLoss=_loss(labels,probabilities),meanNetR=statistics.fmean(row['netReturnR'] for row in selected) if selected else None,
        maxDrawdownR=_drawdown(selected_returns),validationCostSamples=len(known),selectedCostSamples=len(selected))


def train_candidate(strategy,rows,active,now):
    if strategy not in LEARNING_STRATEGIES or not integer(int(now),1,4102444800):return None
    if active is not None:
        try:
            validate_model(active)
            if active.get('sha256')!=model_sha(active,strategy):return None
        except ValueError:return None
    split=prepare_samples(rows,active.get('validationThrough',0) if active else 0)
    if split is None:return None
    train,valid=split
    if any(row['strategyId']!=strategy for row in train+valid):return None
    if max(row['resolvedAt'] for row in train+valid)>now:return None
    mean=[statistics.fmean(row['features'][i] for row in train) for i in range(FEATURE_COUNT)]
    scale=[max(1e-6,statistics.pstdev(row['features'][i] for row in train)) for i in range(FEATURE_COUNT)]
    scale=[value if value>1e-6 else 1.0 for value in scale]
    normalized=[[max(-8,min(8,(row['features'][i]-mean[i])/scale[i])) for i in range(FEATURE_COUNT)] for row in train]
    weights=[0.0]*FEATURE_COUNT;bias=0.0;count=len(train)
    for epoch in range(160):
        gradient=[0.0]*FEATURE_COUNT;intercept=0.0
        for row,features in zip(train,normalized):
            error=_sigmoid(bias+sum(weight*x for weight,x in zip(weights,features)))-row['label'];intercept+=error
            for i in range(FEATURE_COUNT):gradient[i]+=error*features[i]
        rate=.12/(1+epoch*.005)
        bias=max(-20,min(20,bias-rate*intercept/count))
        weights=[max(-20,min(20,weight-rate*(gradient[i]/count+.005*weight))) for i,weight in enumerate(weights)]
    artifact=dict(version=active['version']+1 if active else 1,policyVersion=1,featureVersion=1,
        weights=[round(value,10) for value in weights],mean=[round(value,10) for value in mean],scale=[round(value,10) for value in scale],bias=round(bias,10),
        trainSamples=len(train),validationSamples=len(valid),trainingThrough=max(row['resolvedAt'] for row in train),
        validationThrough=max(row['resolvedAt'] for row in valid),trainedAt=int(now))
    metrics=evaluate_model(artifact,valid)
    prior=sum(row['label'] for row in train)/len(train)
    metrics['baselineLogLoss']=_loss([row['label'] for row in valid],[prior]*len(valid))
    known=[row['netReturnR'] for row in valid if row['netReturnR'] is not None]
    metrics['baselineMeanNetR']=statistics.fmean(known) if known else None
    metrics['baselineMaxDrawdownR']=_drawdown(known)
    metrics['activeLogLoss']=None
    if (metrics['validationCostSamples']<100 or metrics['selectedCostSamples']<30 or metrics['meanNetR'] is None
        or metrics['logLoss']>=metrics['baselineLogLoss']-1e-8 or metrics['meanNetR']<metrics['baselineMeanNetR']-1e-8
        or metrics['maxDrawdownR']>metrics['baselineMaxDrawdownR']+1e-8):return None
    if active:
        incumbent=evaluate_model(active,valid);metrics['activeLogLoss']=incumbent['logLoss']
        if (metrics['logLoss']>=incumbent['logLoss']-1e-8 or incumbent['meanNetR'] is None
            or metrics['meanNetR']<incumbent['meanNetR']-1e-8 or metrics['maxDrawdownR']>incumbent['maxDrawdownR']+1e-8):return None
    artifact['metrics']=metrics;artifact['sha256']=model_sha(artifact,strategy)
    return artifact


def run_once(api,now=None):
    now=int(time.time() if now is None else now);summary={'checked':0,'promoted':0,'collecting':0,'deferred':0}
    for strategy in LEARNING_STRATEGIES:
        try:
            data=api.call({'action':'worker-strategy-training','strategyId':strategy});summary['checked']+=1
            candidate=train_candidate(strategy,data.get('samples',[]),data.get('activeModel'),now)
            if candidate is None:summary['collecting']+=1;continue
            result=api.call({'action':'worker-strategy-model','strategyId':strategy,'model':candidate})
            if (isinstance(result,dict) and type(result.get('version')) is int
                and result['version']==candidate['version'] and result.get('sha256')==candidate['sha256']
                and model_sha(result,strategy)==candidate['sha256']):summary['promoted']+=1
            else:summary['deferred']+=1
        except (ValueError,TypeError,KeyError,OSError):summary['deferred']+=1
    return summary


class API:
    def __init__(self,endpoint,token,anon=''):
        if not endpoint.startswith('https://') or not token:raise ValueError('INVALID_CONFIGURATION')
        self.endpoint=endpoint;self.headers={'Content-Type':'application/json','x-galaxy-labs-worker':token}
        if anon:self.headers['apikey']=anon
    def call(self,payload):
        request=urllib.request.Request(self.endpoint,data=json.dumps(payload,allow_nan=False).encode(),headers=self.headers,method='POST')
        with urllib.request.urlopen(request,timeout=15) as response:
            raw=response.read(8388609)
            if len(raw)>8388608:raise ValueError('TRAINING_TOO_LARGE')
            return json.loads(raw)


def resources_ready():
    try:
        rows=dict(line.split(':',1) for line in Path('/proc/meminfo').read_text().splitlines())
        return int(rows['MemAvailable'].split()[0])>=1280*1024 and os.getloadavg()[0]<=max(1,os.cpu_count() or 1)
    except (OSError,KeyError,ValueError):return False


def main():
    if os.geteuid()!=0:raise SystemExit('Root required')
    os.umask(0o077)
    with open('/run/lock/galaxy-strategy-learning.lock','a') as lock:
        try:fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        except BlockingIOError:return
        if not resources_ready():print('Galaxy learning: deferred for resource headroom.');return
        api=API(os.environ['GALAXY_LABS_ENDPOINT'],os.environ['GALAXY_LABS_WORKER_TOKEN'],os.environ.get('SUPABASE_ANON_KEY',''))
        print('Galaxy learning: '+json.dumps(run_once(api),sort_keys=True),flush=True)


if __name__=='__main__':main()
