"""Synthetic statistical/control fixtures; these do not measure market profitability."""
import copy
import hashlib
import math
import unittest
from strategy_learning import prepare_samples, train_candidate, evaluate_model, model_probabilities, run_once
from strategy_transport import build_control, model_wire, model_sha, sanitize_events, validate_model


def samples(count=420, costs=True):
    rows=[]
    for i in range(count):
        good=i%2==0
        rows.append(dict(id=f'signal-{i}',groupId=f'adaptive_runner-breakout-BUY-{i}',
            at=1800000000+i*600,resolvedAt=1800000060+i*600,strategyId='adaptive_runner',policyVersion=1,
            features=[.9 if good else .1,.8 if good else -.8,.6 if good else -.6,.5 if good else -.5,.02,1.0,0.0,1.0],
            label=int(good),netReturnR=(2.9 if good else -1.1) if costs else None,reason='TP' if good else 'SL'))
    return rows


class LearningTests(unittest.TestCase):
    def test_group_dedup_and_temporal_purge_prevent_training_outcome_overlap(self):
        rows=samples();rows.append(copy.deepcopy(rows[-1]));rows[319]['resolvedAt']=rows[320]['at']+10
        split=prepare_samples(rows)
        self.assertIsNotNone(split)
        train,valid=split
        self.assertEqual(len(valid),100)
        self.assertTrue(all(row['resolvedAt']<valid[0]['at'] for row in train))
        self.assertEqual(len({row['groupId'] for row in train+valid}),len(train+valid))

    def test_missing_resolution_bad_features_insufficient_classes_and_old_window_do_not_train(self):
        for rows in (samples(299),[{**row,'label':1} for row in samples()],
                     [{**row,'resolvedAt':None} for row in samples()],
                     [{**row,'features':[float('nan')]*8} for row in samples()]):
            self.assertIsNone(prepare_samples(rows))
        rows=samples()
        self.assertIsNone(prepare_samples(rows,rows[-1]['resolvedAt']))

    def test_candidate_must_improve_forward_loss_and_economic_evidence(self):
        artifact=train_candidate('adaptive_runner',samples(),None,1800300000)
        self.assertIsNotNone(artifact)
        self.assertEqual(artifact['version'],1)
        metrics=artifact['metrics']
        self.assertLess(metrics['logLoss'],metrics['baselineLogLoss'])
        self.assertGreaterEqual(metrics['meanNetR'],metrics['baselineMeanNetR'])
        self.assertGreaterEqual(metrics['validationCostSamples'],100)
        self.assertGreaterEqual(metrics['selectedCostSamples'],30)
        self.assertEqual(artifact['sha256'],model_sha(artifact,'adaptive_runner'))

    def test_unknown_costs_cannot_become_zero_cost_evidence_or_promote(self):
        self.assertIsNone(train_candidate('adaptive_runner',samples(costs=False),None,1800300000))

    def test_constant_features_and_inferior_candidate_do_not_promote(self):
        rows=[{**row,'features':[0.0]*8} for row in samples()]
        self.assertIsNone(train_candidate('adaptive_runner',rows,None,1800300000))
        active=train_candidate('adaptive_runner',samples(),None,1800300000)
        self.assertIsNone(train_candidate('adaptive_runner',samples(),active,1800300000))

    def test_inference_rejects_bad_shapes_and_is_bounded(self):
        artifact=train_candidate('adaptive_runner',samples(),None,1800300000)
        probabilities=model_probabilities(artifact,[rows['features'] for rows in samples(10)])
        self.assertTrue(all(0<=value<=1 for value in probabilities))
        bad={**artifact,'scale':[0.0]*8}
        with self.assertRaises(ValueError):model_probabilities(bad,[[0.0]*8])

    def test_run_once_preserves_models_when_dataset_is_not_ready(self):
        calls=[]
        class API:
            def call(self,payload):calls.append(payload);return {'samples':samples(20),'activeModel':None}
        summary=run_once(API(),now=1800300000)
        self.assertEqual(summary['promoted'],0)
        self.assertEqual({row['action'] for row in calls},{'worker-strategy-training'})

    def test_learning_requires_a_valid_active_artifact_hash_for_the_requested_strategy(self):
        active=train_candidate('adaptive_runner',samples(),None,1800300000)
        active['weights']=[.1]*8;active['bias']=0
        active['sha256']=model_sha(active,'adaptive_runner')
        # This weaker but valid incumbent permits a real new candidate to improve.
        self.assertIsNotNone(train_candidate('adaptive_runner',samples(840),active,1800600000))
        for digest in ('0'*64,model_sha(active,'liquidity_sweep'),None):
            with self.subTest(digest=digest):
                self.assertIsNone(train_candidate('adaptive_runner',samples(840),{**active,'sha256':digest},1800600000))

    def test_run_once_confirms_the_direct_published_artifact_receipt(self):
        calls=[]
        class API:
            def call(self,payload):
                calls.append(payload)
                if payload['action']=='worker-strategy-training':
                    return {'samples':samples() if payload['strategyId']=='adaptive_runner' else [],'activeModel':None}
                return copy.deepcopy(payload['model'])
        self.assertEqual(run_once(API(),now=1800300000),{'checked':2,'promoted':1,'collecting':1,'deferred':0})
        self.assertEqual(sum(row['action']=='worker-strategy-model' for row in calls),1)

    def test_run_once_rejects_legacy_flags_wrong_versions_hashes_and_corrupted_receipts(self):
        cases=[lambda model:{'accepted':True},lambda model:{**model,'version':model['version']+1},
               lambda model:{**model,'version':True},lambda model:{**model,'sha256':'0'*64},
               lambda model:{**model,'weights':[0]*8},lambda model:None,lambda model:[]]
        for receipt in cases:
            class API:
                def call(self,payload):
                    if payload['action']=='worker-strategy-training':
                        return {'samples':samples() if payload['strategyId']=='adaptive_runner' else [],'activeModel':None}
                    return receipt(copy.deepcopy(payload['model']))
            with self.subTest(receipt=receipt):
                self.assertEqual(run_once(API(),now=1800300000),{'checked':2,'promoted':0,'collecting':1,'deferred':1})


class TransportTests(unittest.TestCase):
    def job(self):
        return dict(id='11111111-1111-4111-8111-111111111111',login='1234567',accountType='demo',
                    server='FTMO-Server3',symbol='XAUUSD.r',strategyId='liquidity_sweep',strategyRevision=4)

    def test_native_config_exact_identity_ttl_revision_and_no_credentials(self):
        text=build_control({**self.job(),'password':'never-write'},1000)
        self.assertEqual(text,'1,1000,1060,1234567,0,FTMO-Server3,XAUUSD.r,11111111-1111-4111-8111-111111111111,4,liquidity_sweep\n')
        for patch in ({'strategyId':'unknown'},{'strategyRevision':-1},{'strategyRevision':True},{'server':'FTMO\nPassword=x'}):
            with self.assertRaises(ValueError):build_control({**self.job(),**patch},1000)

    def test_native_model_wire_hash_covers_identity_coefficients_and_version(self):
        model=train_candidate('adaptive_runner',samples(),None,1800300000)
        text=model_wire(model,'adaptive_runner');lines=text.splitlines()
        header=lines[0].split(',')
        payload=','.join(header[2:])+'\n'+'\n'.join(lines[1:])+'\n'
        self.assertEqual(header[1],hashlib.sha256(payload.encode()).hexdigest())
        self.assertEqual(len(lines),4)
        self.assertTrue(all(len(line.split(','))==8 for line in lines[1:]))
        with self.assertRaises(ValueError):model_wire({**model,'bias':model['bias']+1},'adaptive_runner')
        with self.assertRaises(ValueError):model_wire(model,'liquidity_sweep')

    def test_native_model_versions_require_integers_and_reject_boolean_or_float_aliases(self):
        model=train_candidate('adaptive_runner',samples(),None,1800300000)
        for key in ('version','policyVersion','featureVersion'):
            for value in (True,1.0):
                with self.subTest(key=key,value=value):
                    with self.assertRaises(ValueError):validate_model({**model,key:value})

    def test_native_observations_are_bounded_and_unknown_costs_stay_null(self):
        record=samples(1,costs=False)[0]
        result=sanitize_events([{**record,'password':'never-publish'}])
        self.assertEqual(result[0]['netReturnR'],None)
        self.assertNotIn('password',result[0])
        with self.assertRaises(ValueError):sanitize_events([record]*129)
        for patch in ({'label':True},{'features':[float('inf')]*8},{'resolvedAt':record['at']-1}):
            with self.assertRaises(ValueError):sanitize_events([{**record,**patch}])


if __name__=='__main__':unittest.main()
