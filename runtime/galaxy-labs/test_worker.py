import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import Mock

spec = importlib.util.spec_from_file_location('galaxy_labs_worker', Path(__file__).with_name('worker.py'))
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)
worker.OWNER_LOGINS={'700001','700002'}


class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.run = Mock()
        self.clock = lambda: 1000
        self.runtime = worker.Runtime(self.root/'slots', self.root/'state', runner=self.run,
                                      decrypt=lambda value: 'fixture-secret', clock=self.clock,
                                      owner_resolver=lambda slot: None)
        self.job = dict(id='11111111-1111-4111-8111-111111111111', slot=1, login='1234567',
                        encryptedPassword='ciphertext', desiredState='active', version=1,
                        accountType='demo',server='Deriv-Demo',expiresAt=None,
                        createdAt='1970-01-01T00:15:00Z',
                        leaseToken='22222222-2222-4222-8222-222222222222')
        self.heartbeat = dict(login='1234567', server='Deriv-Demo', mode=0, symbol='XAUUSD', period=5,
                              initialized=True, connected=True, terminalTradeAllowed=True,
                              mqlTradeAllowed=True, accountTradeAllowed=True,
                              accountExpertAllowed=True, entryEnabled=False,
                              commandVersion=1, positions=0, orders=0)

    def tearDown(self):
        self.temp.cleanup()

    def test_strategy_configuration_is_bound_before_first_start_and_updates_without_restart(self):
        current={**self.job,'strategyId':'liquidity_sweep','strategyRevision':1,'strategyModel':None}
        self.runtime.process(current)
        file=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-strategy-control.csv'
        self.assertEqual(file.read_text(),'1,1000,1060,1234567,0,Deriv-Demo,XAUUSD,11111111-1111-4111-8111-111111111111,1,liquidity_sweep\n')
        self.beat(entryEnabled=True);self.runtime.process(current);self.run.reset_mock()
        self.runtime.process({**current,'strategyId':'adaptive_runner','strategyRevision':2})
        self.assertTrue(file.read_text().endswith(',2,adaptive_runner\n'))
        self.assertFalse(any(call.args[0][:2]==['systemctl','stop'] for call in self.run.call_args_list))

    def test_invalid_strategy_input_fails_closed_before_credentials_or_start(self):
        for patch in ({'strategyId':'unknown'},{'strategyRevision':True},{'strategyRevision':-1}):
            with self.assertRaises(worker.Rejected):self.runtime.process({**self.job,**patch})
        self.run.assert_not_called()

    def test_protected_owner_handoff_requires_exact_operator_binding(self):
        current={**self.job,'login':'700001','accountType':'real','server':'DerivSVG-Server'}
        original=worker.PROTECTED_CONNECTIONS
        try:
            worker.PROTECTED_CONNECTIONS={'700001':{key:current[key] for key in ('id','server','accountType')}}
            self.assertEqual(worker.validate_job(current),current)
            for patch in ({'id':'33333333-3333-4333-8333-333333333333'}, {'accountType':'demo','server':'Deriv-Demo'}):
                with self.assertRaises(worker.Rejected):worker.validate_job({**current,**patch})
            with self.assertRaises(worker.Rejected):worker.validate_job({**current,'login':'700002'})
        finally:worker.PROTECTED_CONNECTIONS=original

    def test_new_strategy_never_enables_a_legacy_native_terminal(self):
        current={**self.job,'strategyId':'liquidity_sweep','strategyRevision':1}
        self.runtime.process(current);self.beat(entryEnabled=True)
        report=self.runtime.process(current)
        self.assertEqual(report['messageCode'],'UPDATING_BOT')
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertIn(',0,',control.read_text())

    def test_validated_model_history_survives_first_initialization_and_missing_artifact(self):
        from strategy_transport import model_sha
        model=dict(version=1,policyVersion=1,featureVersion=1,weights=[0]*8,mean=[0]*8,scale=[1]*8,bias=0,trainSamples=200,validationSamples=100)
        model['sha256']=model_sha(model,'liquidity_sweep')
        current={**self.job,'strategyId':'liquidity_sweep','strategyRevision':1,'strategyModel':model}
        self.runtime.process(current)
        self.beat(strategyControlVersion=1)
        self.runtime.process({**current,'strategyModel':None})
        model_path=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-strategy-model.csv'
        self.assertEqual(model_path.read_text(),'INVALID\n')

    def test_strategy_heartbeat_fields_are_projected_without_extra_private_fields(self):
        self.beat(strategyControlVersion=1,activeStrategyId='ranges',activeStrategyRevision=0,strategyStatus='pending',
            strategySignal=None,strategyLearning={'state':'collecting','version':None,'samples':2,'validationSamples':0},password='never')
        report=self.runtime.heartbeat(self.job)
        self.assertEqual(report['activeStrategyId'],'ranges');self.assertEqual(report['strategyStatus'],'pending')
        self.assertNotIn('password',report)

    def test_observation_forwarding_is_identity_bound_idempotent_and_costs_not_invented(self):
        current={**self.job,'strategyId':'liquidity_sweep','strategyRevision':1}
        self.runtime.process(current);self.beat()
        event={'id':'sample-1','groupId':'sweep-BUY-1','at':950,'resolvedAt':999,'strategyId':'liquidity_sweep',
               'policyVersion':1,'features':[.8,.2,.1,.1,.01,1,0,1],'label':1,'netReturnR':None,'reason':'TP'}
        folder=self.root/'slots/slot-1/terminal/MQL5/Files';snapshot=folder/'galaxy-strategy-observations.json'
        proof={**self.heartbeat,'schema':1,'events':[event]};snapshot.write_text(json.dumps(proof))
        import os
        os.utime(snapshot,(1000,1000));send=Mock(return_value={'accepted':True})
        self.assertTrue(self.runtime.publish_strategy_samples(current,self.runtime.heartbeat(current),send))
        self.assertIsNone(send.call_args.args[0]['samples'][0]['netReturnR'])
        self.assertTrue(self.runtime.publish_strategy_samples(current,self.runtime.heartbeat(current),send));self.assertEqual(send.call_count,1)
        proof['server']='OtherBroker';snapshot.write_text(json.dumps(proof));os.utime(snapshot,(1000,1000))
        self.assertFalse(self.runtime.publish_strategy_samples(current,self.runtime.heartbeat(current),send));self.assertEqual(send.call_count,1)

    def test_multibroker_presets_bind_server_symbol_and_native_mode(self):
        for broker,server,symbol in [('ftmo','FTMO-Server3','XAUUSD'),('eightcap','Eightcap-Demo','XAUUSD.r'),('fundingpips','FundingPips-Demo','GOLD'),('vantage','VantageInternational-Demo','GOLD.pro'),('other','OtherBroker-Live','XAUUSDm')]:
            current=dict(self.job,broker=broker,server=server,symbol=symbol)
            worker.validate_job(current)
        for changes in ({'server':'FTMO-Server3\nPassword=x'},{'symbol':'EURUSD'},{'server':'https://broker.example'},{'broker':'unknown'}):
            with self.assertRaises(worker.Rejected):worker.validate_job({**self.job,'broker':'ftmo','server':'FTMO-Server3',**changes})

    def beat(self, **updates):
        file = self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json'
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(json.dumps(dict(self.heartbeat, **updates)), encoding='utf-8')
        import os
        os.utime(file, (1000,1000))

    def test_rejects_wrong_slots_account_pairings_and_injected_logins(self):
        for changes in (dict(slot=13),dict(slot=0),dict(slot=True),dict(slot='../demo'),dict(login='700001'),
                        dict(login='700002'),dict(login='1\nPassword=x'),dict(server='DerivSVG-Server'),
                        dict(accountType='real'),dict(accountType='unknown'),dict(server=None),
                        dict(accountType='real',server='DerivSVG-Server',login='700001'),
                        dict(accountType='real',server='DerivSVG-Server',login='700002'),
                        dict(expiresAt='not-a-date'),dict(expiresAt='1970-01-01T00:17:00'),
                        dict(expiresAt=1020),dict(desiredState='real'),dict(version=-1)):
            with self.subTest(changes=changes), self.assertRaises(worker.Rejected):
                worker.validate_job(dict(self.job, **changes))
        self.run.assert_not_called()
        for key in ('accountType','server','expiresAt','createdAt'):
            incomplete=dict(self.job)
            del incomplete[key]
            with self.subTest(missing=key), self.assertRaises(worker.Rejected):
                worker.validate_job(incomplete)

    def test_observed_adaptive_capital_reaches_bridge_without_private_fields(self):
        self.beat(riskPolicyVersion=2, realUsdRiskPolicy=True, accountCurrency='USD',
                  realCapitalReady=True, realMinimumCapital=11,
                  realReferenceLot=.01, realReferenceMoveUSD=10, password='fixture-secret')
        observed = self.runtime.heartbeat(self.job)
        self.assertEqual(observed['riskPolicyVersion'], 2)
        self.assertEqual(observed['realMinimumCapital'], 11)
        self.assertEqual(observed['realReferenceLot'], .01)
        self.assertEqual(observed['realReferenceMoveUSD'], 10)
        self.assertNotIn('password', observed)

    def test_initial_start_is_disabled_and_success_needs_actual_heartbeat(self):
        first = self.runtime.process(self.job)
        self.assertEqual(first['status'], 'provisioning')
        control = self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(), '1,0,1060,auto\n')
        self.beat()
        second = self.runtime.process(self.job)
        self.assertEqual(second['status'], 'provisioning')
        self.assertEqual(control.read_text(), '1,1,1060,auto\n')
        self.beat(entryEnabled=True)
        self.assertEqual(self.runtime.process(self.job)['status'], 'active')
        self.assertTrue(all(call.args[0]==['systemctl','start','galaxy-labs-terminal@1.service']
                            for call in self.run.call_args_list))

    def analytics_file(self,job=None,**updates):
        job=job or self.job
        stats=dict(schemaVersion=1,asOf=1000,since=900,currency='USD',currencyDigits=2,
                   dayBasis='broker',serverUtcOffsetSeconds=0,excludedMixedPositions=0,
                   balance=10008,equity=10010,floatingBot=2,netProfit=8,grossProfit=12,grossLoss=3,
                   commission=-2,swap=1,fees=0,closedTrades=2,winningTrades=1,losingTrades=1,breakevenTrades=0)
        stats['daily']=[dict(date='1970-01-01',**{key:stats[key] for key in worker.ANALYTICS_MONEY+worker.ANALYTICS_COUNTS})]
        stats.update(updates)
        source=dict(login=job['login'],server=job['server'],mode=worker.ACCOUNT_TYPES[job['accountType']][1],
                    symbol='XAUUSD',period=5,commandVersion=job['version'],positions=0,orders=0,analytics=stats)
        file=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-analytics.json'
        file.parent.mkdir(parents=True,exist_ok=True)
        file.write_text(json.dumps(source),encoding='utf-8')
        import os
        os.utime(file,(1000,1000))
        return file,source

    def test_lot_change_waits_for_matching_disabled_version_before_granting_entries(self):
        self.runtime.process(self.job)
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        revised=dict(self.job,version=2,lotSize=.05)
        self.beat(lotControlVersion=1,lotSize=None,lotSizeValid=True,entryEnabled=True)
        self.assertEqual(self.runtime.process(revised)['status'],'provisioning')
        self.assertEqual(control.read_text(),'2,0,1060,0.05000000\n')
        self.beat(commandVersion=2,lotControlVersion=1,lotSize=.10,lotSizeValid=True)
        self.runtime.process(revised)
        self.assertIn(',0,1060,',control.read_text())
        self.beat(commandVersion=2,lotControlVersion=1,lotSize=.05,lotSizeValid=True)
        self.assertEqual(self.runtime.process(revised)['status'],'provisioning')
        self.assertEqual(control.read_text(),'2,1,1060,0.05000000\n')
        self.beat(commandVersion=2,lotControlVersion=1,lotSize=.05,lotSizeValid=True,entryEnabled=True)
        self.assertEqual(self.runtime.process(revised)['status'],'active')
        restored=dict(revised,version=3,lotSize=None)
        self.runtime.process(restored)
        self.assertEqual(control.read_text(),'3,0,1060,auto\n')

    def test_custom_volume_is_never_enabled_on_legacy_or_invalid_broker_proof(self):
        self.runtime.process(self.job)
        self.beat()
        self.assertEqual(self.runtime.process(dict(self.job,lotSize=.05))['messageCode'],'LOT_SIZE_UNSUPPORTED')
        self.beat(lotControlVersion=1,lotSize=.05,lotSizeValid=False)
        self.assertEqual(self.runtime.process(dict(self.job,lotSize=.05))['messageCode'],'LOT_SIZE_INVALID')
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(),'1,0,1060,0.05000000\n')
        for lot in (0,-1,True,'0.1',float('nan'),float('inf'),.000000001,1000001):
            with self.subTest(lot=lot),self.assertRaises(worker.Rejected):
                worker.validate_job(dict(self.job,lotSize=lot))

    def test_binary_upgrade_waits_for_disabled_flat_proof_and_preserves_observation_history(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True,positions=1)
        self.runtime.process(self.job)
        template=self.root/'template.ex5';template.write_bytes(b'N'*2048)
        target=self.root/'slots/slot-1/terminal/MQL5/Experts/Devnex/GalaxyLabs.ex5'
        target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(b'O'*2048)
        self.runtime.binary_template=template
        self.run.reset_mock()
        self.assertEqual(self.runtime.process(self.job)['messageCode'],'UPDATING_BOT')
        self.beat(entryEnabled=False,positions=1)
        self.assertEqual(self.runtime.process(self.job)['messageCode'],'UPDATING_BOT')
        self.assertFalse(any(call.args[0][:2]==['systemctl','stop'] for call in self.run.call_args_list))
        self.assertEqual(target.read_bytes(),b'O'*2048)
        self.beat(entryEnabled=False,positions=0)
        self.assertEqual(self.runtime.process(self.job)['messageCode'],'UPDATING_BOT')
        self.assertEqual(target.read_bytes(),b'N'*2048)
        state=worker.read_json(self.runtime.state_path(1))
        self.assertTrue(state['entriesEverEnabled']);self.assertTrue(state['heartbeatSeen'])
        self.assertNotIn('upgradeAuthorizedHash',state)
        self.assertFalse((self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').exists())

    def test_upgrade_crash_resumes_durable_flat_authorization_without_resetting_account(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True);self.runtime.process(self.job)
        template=self.root/'template.ex5';template.write_bytes(b'N'*2048)
        target=self.root/'slots/slot-1/terminal/MQL5/Experts/Devnex/GalaxyLabs.ex5'
        target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(b'O'*2048)
        self.runtime.binary_template=template;self.beat(entryEnabled=False)
        self.run.side_effect=lambda args: (_ for _ in ()).throw(OSError('fixture interrupted stop')) if args[:2]==['systemctl','stop'] else None
        with self.assertRaises(OSError):self.runtime.process(self.job)
        self.assertIn('upgradeAuthorizedHash',worker.read_json(self.runtime.state_path(1)))
        self.run.side_effect=None;self.run.reset_mock()
        self.assertEqual(self.runtime.process(self.job)['messageCode'],'UPDATING_BOT')
        self.assertEqual(target.read_bytes(),b'N'*2048)
        self.assertNotIn('upgradeAuthorizedHash',worker.read_json(self.runtime.state_path(1)))
        self.assertEqual([call.args[0][0] for call in self.run.call_args_list],['systemctl','systemctl'])

    def test_real_only_binary_release_does_not_restart_or_pause_existing_demo(self):
        import hashlib
        self.runtime.process(self.job);self.beat(entryEnabled=True)
        template=self.root/'template.ex5';template.write_bytes(b'N'*2048)
        target=self.root/'slots/slot-1/terminal/MQL5/Experts/Devnex/GalaxyLabs.ex5'
        target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(b'O'*2048)
        manifest=self.root/'release.json';manifest.write_text(json.dumps({'sha256':hashlib.sha256(template.read_bytes()).hexdigest(),'accountTypes':['real']}))
        self.runtime.binary_template=template;self.runtime.binary_release_manifest=manifest
        self.run.reset_mock()
        self.assertEqual(self.runtime.process(self.job)['status'],'active')
        self.assertEqual(target.read_bytes(),b'O'*2048)
        self.assertFalse(any(call.args[0][:2]==['systemctl','stop'] for call in self.run.call_args_list))
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(),'1,1,1060,auto\n')

    def test_failed_unobserved_account_can_apply_new_credential_revision(self):
        self.runtime.process(self.job)
        self.run.reset_mock()
        revised=dict(self.job,version=2,credentialsRevision=2,encryptedPassword='new-cipher')
        self.assertEqual(self.runtime.process(revised)['status'],'provisioning')
        calls=[call.args[0] for call in self.run.call_args_list]
        self.assertEqual(calls,[['systemctl','stop','galaxy-labs-terminal@1.service'],
            ['/usr/local/libexec/galaxy-labs-reset','1'],['systemctl','start','galaxy-labs-terminal@1.service']])
        saved=worker.read_json(self.runtime.state_path(1))
        self.assertEqual(saved['credentialsRevision'],2)
        self.assertFalse(saved['entriesEverEnabled'])
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(),'2,0,1060,auto\n')
        self.run.reset_mock()
        self.runtime.process(revised)
        self.assertFalse(any(call.args[0][0]=='/usr/local/libexec/galaxy-labs-reset' for call in self.run.call_args_list))

    def test_credentials_never_reset_observed_enabled_or_heartbeat_bearing_runtime(self):
        for evidence in ('heartbeatSeen','entriesEverEnabled','file'):
            with self.subTest(evidence=evidence):
                self.runtime.initialize(self.job)
                state=worker.read_json(self.runtime.state_path(1))
                if evidence=='file': self.beat(positions=1)
                else:
                    state[evidence]=True
                    self.runtime.save(1,state)
                self.run.reset_mock()
                with self.assertRaisesRegex(worker.Rejected,'CREDENTIALS_LOCKED'):
                    self.runtime.process(dict(self.job,version=2,credentialsRevision=2))
                self.run.assert_not_called()

    def test_credential_revision_is_validated_and_cannot_go_backwards(self):
        for revision in (0,-1,True,'2',2147483648):
            with self.subTest(revision=revision),self.assertRaises(worker.Rejected):
                worker.validate_job(dict(self.job,credentialsRevision=revision))
        self.runtime.process(dict(self.job,credentialsRevision=2))
        self.run.reset_mock()
        with self.assertRaisesRegex(worker.Rejected,'IDENTITY_MISMATCH'):
            self.runtime.process(dict(self.job,version=2,credentialsRevision=1))
        self.run.assert_not_called()

    def test_resource_wait_after_secret_reset_does_not_repeat_reset(self):
        self.runtime.process(self.job)
        self.runtime.startup_admission=lambda:False
        revised=dict(self.job,version=2,credentialsRevision=2)
        self.assertEqual(self.runtime.process(revised)['messageCode'],'RESOURCE_BUSY')
        self.run.reset_mock()
        self.assertEqual(self.runtime.process(revised)['messageCode'],'RESOURCE_BUSY')
        self.run.assert_not_called()
        self.runtime.startup_admission=lambda:True
        self.assertEqual(self.runtime.process(revised)['status'],'provisioning')
        self.assertEqual(worker.read_json(self.runtime.state_path(1))['credentialsRevision'],2)

    def test_analytics_cutoff_is_bound_to_creation_and_kept_private_in_preset(self):
        self.runtime.process(self.job)
        preset=self.root/'slots/slot-1/terminal/MQL5/Presets/galaxy-labs.set'
        self.assertIn('LabsAnalyticsSince=900\n',preset.read_text(encoding='utf-16'))
        with self.assertRaises(worker.Rejected):
            self.runtime.process(dict(self.job,createdAt='1970-01-01T00:15:01Z'))
        for created in ('invalid','1970-01-01T00:00:00Z','1970-01-01T00:15:00',900,None):
            with self.subTest(created=created), self.assertRaises(worker.Rejected):
                worker.validate_job(dict(self.job,createdAt=created))

    def test_analytics_projection_is_fresh_identity_bound_and_never_forwards_secrets(self):
        self.runtime.process(self.job)
        file,source=self.analytics_file()
        source['analytics']['password']='must-not-leave-runtime'
        file.write_text(json.dumps(source))
        import os
        os.utime(file,(1000,1000))
        report=self.runtime.analytics(self.job,self.heartbeat)
        self.assertEqual(report['netProfit'],8)
        self.assertNotIn('password',report)
        for field,value in [('login','9876543'),('mode',True),('commandVersion',2),('server','DerivSVG-Server')]:
            changed=dict(source,**{field:value});file.write_text(json.dumps(changed));os.utime(file,(1000,1000))
            with self.subTest(field=field): self.assertIsNone(self.runtime.analytics(self.job,self.heartbeat))
        file.write_text(json.dumps(source));os.utime(file,(900,900))
        self.assertIsNone(self.runtime.analytics(self.job,self.heartbeat))

    def test_analytics_rejects_nonfinite_inconsistent_counts_duplicate_days_and_unknown_units(self):
        self.runtime.process(self.job)
        cases=[dict(netProfit=float('nan')),dict(grossLoss=-3),dict(netProfit=7),dict(closedTrades=3),
               dict(winningTrades=True),dict(currency='USD<script>'),dict(since=899),dict(asOf=1011),
               dict(currencyDigits=9),dict(excludedMixedPositions=-1),dict(dayBasis='utc'),
               dict(serverUtcOffsetSeconds=64801),dict(daily=[dict(date='1970-01-02')])]
        for changes in cases:
            self.analytics_file(**changes)
            with self.subTest(changes=changes): self.assertIsNone(self.runtime.analytics(self.job,self.heartbeat))
        _,source=self.analytics_file()
        self.analytics_file(daily=source['analytics']['daily']*2)
        self.assertIsNone(self.runtime.analytics(self.job,self.heartbeat))

    def test_analytics_preserves_account_wide_scope_and_rejects_unknown_versions(self):
        self.runtime.process(self.job)
        self.analytics_file(schemaVersion=2)
        self.assertEqual(self.runtime.analytics(self.job,self.heartbeat)['schemaVersion'],2)
        for version in (0,3,'2',True,None):
            self.analytics_file(schemaVersion=version)
            with self.subTest(version=version):
                self.assertIsNone(self.runtime.analytics(self.job,self.heartbeat))

    def test_analytics_persists_delivery_ack_only_after_acceptance_and_retries_rejected_snapshot(self):
        self.runtime.process(self.job)
        self.analytics_file()
        sender=Mock(side_effect=[{'accepted':False},{'accepted':True}])
        self.runtime.analytics_sender=sender
        self.assertFalse(self.runtime.publish_analytics(self.job,self.heartbeat))
        state=self.root/'state/slot-1.json'
        self.assertNotIn('lastAnalyticsAsOf',json.loads(state.read_text()))
        self.assertTrue(self.runtime.publish_analytics(self.job,self.heartbeat))
        self.assertEqual(json.loads(state.read_text())['lastAnalyticsAsOf'],1000)
        self.assertTrue(self.runtime.publish_analytics(self.job,self.heartbeat))
        self.assertEqual(sender.call_count,2)
        payload=sender.call_args.args[0]
        self.assertEqual(payload['action'],'worker-analytics')
        self.assertEqual(payload['leaseToken'],self.job['leaseToken'])
        self.assertNotIn('encryptedPassword',payload)
        self.assertNotIn('fixture-secret',repr(payload))

    def test_final_flat_analytics_must_be_accepted_before_stopping_or_resetting_account(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True)
        self.runtime.process(self.job)
        disconnected=dict(self.job,desiredState='disconnected',version=2)
        self.beat(entryEnabled=False,commandVersion=2)
        self.run.reset_mock()
        sender=Mock(return_value={'accepted':False});self.runtime.analytics_sender=sender
        self.assertEqual(self.runtime.process(disconnected)['messageCode'],'DISCONNECTING')
        sender.assert_not_called()
        file,source=self.analytics_file(disconnected)
        source['positions']=1;file.write_text(json.dumps(source))
        import os
        os.utime(file,(1000,1000))
        self.assertEqual(self.runtime.process(disconnected)['messageCode'],'DISCONNECTING')
        sender.assert_not_called()
        self.analytics_file(disconnected)
        self.assertEqual(self.runtime.process(disconnected)['messageCode'],'DISCONNECTING')
        self.assertFalse(any(call.args[0][1]=='stop' for call in self.run.call_args_list))
        sender.return_value={'accepted':True}
        self.assertEqual(self.runtime.process(disconnected)['status'],'disconnected')
        self.assertEqual(json.loads((self.root/'state/slot-1.json').read_text())['lastAnalyticsAsOf'],1000)
        self.assertTrue(any(call.args[0][1]=='stop' for call in self.run.call_args_list))

    def test_stale_or_wrong_identity_cannot_be_reported_as_active(self):
        self.runtime.process(self.job)
        for updates, expected in [(dict(mode=2),'ACCOUNT_TYPE_MISMATCH'),
                                  (dict(mode=False),'ACCOUNT_TYPE_MISMATCH'),
                                  (dict(login=1234567),'IDENTITY_MISMATCH'),
                                  (dict(login=7654321),'IDENTITY_MISMATCH'),
                                  (dict(period=1),'IDENTITY_MISMATCH'),
                                  (dict(connected=False),'CONNECTION_LOST'),
                                  (dict(mqlTradeAllowed=False),'TRADING_NOT_ALLOWED')]:
            self.beat(**updates)
            report = self.runtime.process(self.job)
            self.assertNotEqual(report['status'],'active')
            self.assertEqual(report['messageCode'], expected)
        self.runtime.clock = lambda: 1030
        self.assertEqual(self.runtime.process(self.job)['status'],'reconnecting')

    def test_real_startup_is_fixed_to_server_and_waits_for_real_heartbeat(self):
        real=dict(self.job,accountType='real',server='DerivSVG-Server')
        self.runtime.process(real)
        terminal=self.root/'slots/slot-1/terminal'
        self.assertIn('Server=DerivSVG-Server\n',(terminal/'startup.ini').read_text(encoding='utf-16'))
        self.assertIn('LabsAccountMode=2\n',(terminal/'MQL5/Presets/galaxy-labs.set').read_text(encoding='utf-16'))
        self.beat()
        self.assertEqual(self.runtime.process(real)['messageCode'],'ACCOUNT_TYPE_MISMATCH')
        self.beat(mode=2,server='DerivSVG-Server')
        self.assertEqual(self.runtime.process(real)['status'],'provisioning')
        self.beat(mode=2,server='DerivSVG-Server',entryEnabled=True)
        self.assertEqual(self.runtime.process(real)['status'],'active')
        with self.assertRaises(worker.Rejected): self.runtime.process(dict(real,accountType='demo',server='Deriv-Demo'))
        self.beat(mode=2,server='DerivSVG-Server',entryEnabled=False,commandVersion=2)
        removed=self.runtime.process(dict(real,desiredState='disconnected',version=2))
        self.assertEqual(removed['heartbeat']['mode'],2)
        self.assertEqual(removed['heartbeat']['server'],'DerivSVG-Server')
        self.assertTrue(removed['credentialsRemoved'])

    def test_timer_caps_entry_lease_and_expired_active_waits_for_backend_pause_version(self):
        timed=dict(self.job,expiresAt='1970-01-01T00:16:45.500Z')
        self.runtime.process(timed)
        self.beat()
        self.runtime.process(timed)
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(),'1,1,1005,auto\n')
        self.runtime.clock=lambda:1006
        self.beat(entryEnabled=False,positions=1)
        report=self.runtime.process(timed)
        self.assertEqual(report['status'],'provisioning')
        self.assertEqual(control.read_text(),'1,0,1066,auto\n')
        paused=dict(timed,desiredState='paused',version=2)
        self.beat(entryEnabled=False,positions=1,commandVersion=2)
        self.assertEqual(self.runtime.process(paused)['status'],'paused')
        self.assertFalse(any(call.args[0][1]=='stop' for call in self.run.call_args_list))

    def test_expired_timer_does_not_block_disconnect_command_ack_or_durable_retry(self):
        timed=dict(self.job,expiresAt='1970-01-01T00:16:45Z')
        self.runtime.process(timed)
        self.beat(entryEnabled=True)
        self.runtime.process(timed)
        self.runtime.clock=lambda:1006
        disconnected=dict(timed,desiredState='disconnected',version=3)
        self.beat(entryEnabled=False,commandVersion=2)
        self.assertEqual(self.runtime.process(disconnected)['messageCode'],'DISCONNECTING')
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(),'3,0,1066,auto\n')
        self.beat(entryEnabled=False,commandVersion=3)
        def fail_reset(args):
            if args[0]=='/usr/local/libexec/galaxy-labs-reset': raise RuntimeError('fixture failure')
        self.run.side_effect=fail_reset
        with self.assertRaises(RuntimeError): self.runtime.process(disconnected)
        (self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').unlink()
        self.run.side_effect=None
        self.assertTrue(self.runtime.process(disconnected)['credentialsRemoved'])

    def test_pause_does_not_stop_terminal_or_discard_open_positions(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True,positions=1)
        self.runtime.process(self.job)
        paused = dict(self.job, desiredState='paused', version=2)
        self.beat(entryEnabled=False,positions=1,commandVersion=2)
        self.assertEqual(self.runtime.process(paused)['status'],'paused')
        self.assertFalse(any(call.args[0][1]=='stop' for call in self.run.call_args_list))

    def test_disconnect_waits_for_positions_before_removing_credentials(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True,positions=1)
        self.runtime.process(self.job)
        disconnected = dict(self.job, desiredState='disconnected', version=2)
        self.beat(entryEnabled=False,positions=1,commandVersion=2)
        self.assertEqual(self.runtime.process(disconnected)['messageCode'],'OPEN_POSITIONS')
        self.beat(entryEnabled=False,positions=0,orders=0,commandVersion=2)
        result = self.runtime.process(disconnected)
        self.assertEqual(result['status'],'disconnected')
        self.assertTrue(result['credentialsRemoved'])
        self.assertTrue(any('galaxy-labs-reset' in call.args[0][0] for call in self.run.call_args_list))

    def test_reassignment_and_old_commands_are_fenced(self):
        self.runtime.process(self.job)
        for changed in (dict(self.job,id='33333333-3333-4333-8333-333333333333'),
                        dict(self.job,version=0),dict(self.job,login='7654321')):
            with self.assertRaises(worker.Rejected):
                self.runtime.process(changed)

    def test_credentials_are_private_and_never_in_command_arguments_or_error_repr(self):
        self.runtime.process(self.job)
        ini = self.root/'slots/slot-1/terminal/startup.ini'
        self.assertEqual(ini.stat().st_mode & 0o777,0o600)
        self.assertIn('fixture-secret',ini.read_text(encoding='utf-16'))
        self.assertNotIn('fixture-secret',repr(self.run.call_args_list))
        self.runtime.decrypt = Mock(side_effect=ValueError('fixture-secret'))
        self.assertNotIn('fixture-secret',repr(worker.Rejected('AUTH_FAILED')))

    def test_restart_reconciliation_reuses_root_state_and_does_not_restart_terminal(self):
        self.runtime.process(self.job)
        self.run.reset_mock()
        replacement = worker.Runtime(self.root/'slots',self.root/'state',runner=self.run,
                                     decrypt=lambda value:'fixture-secret',clock=self.clock,
                                     owner_resolver=lambda slot:None)
        self.beat(entryEnabled=True)
        self.assertEqual(replacement.process(self.job)['status'],'active')
        self.run.assert_called_once_with(['systemctl','start','galaxy-labs-terminal@1.service'])

    def test_reboot_recovery_starts_existing_account_without_reinitializing_or_allowing_entries(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True)
        self.runtime.process(self.job)
        (self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').unlink()
        self.run.reset_mock()
        decrypt=Mock(side_effect=AssertionError('Saved account must not be initialized again'))
        replacement=worker.Runtime(self.root/'slots',self.root/'state',runner=self.run,
                                   decrypt=decrypt,clock=lambda:1200,owner_resolver=lambda slot:None)
        report=replacement.process(self.job)
        self.assertEqual(report['status'],'reconnecting')
        self.run.assert_called_once_with(['systemctl','start','galaxy-labs-terminal@1.service'])
        decrypt.assert_not_called()
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(),'1,0,1260,auto\n')
        self.assertIn('fixture-secret',(self.root/'slots/slot-1/terminal/startup.ini').read_text(encoding='utf-16'))

    def test_interrupted_reset_resumes_cleanup_without_requiring_stopped_terminal_heartbeat(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True)
        self.runtime.process(self.job)
        disconnected=dict(self.job,desiredState='disconnected',version=2)
        self.beat(entryEnabled=False,commandVersion=2)
        def fail_reset(args):
            if args[0]=='/usr/local/libexec/galaxy-labs-reset': raise RuntimeError('fixture reset failed')
        self.run.side_effect=fail_reset
        with self.assertRaises(RuntimeError): self.runtime.process(disconnected)
        state=json.loads((self.root/'state/slot-1.json').read_text())
        self.assertEqual(state['teardownAuthorizedVersion'],2)
        self.assertFalse(state['removed'])
        (self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').unlink()
        runner=Mock()
        replacement=worker.Runtime(self.root/'slots',self.root/'state',runner=runner,
                                   decrypt=lambda value:'unused',clock=self.clock,owner_resolver=lambda slot:None)
        report=replacement.process(disconnected)
        self.assertEqual(report['status'],'disconnected')
        self.assertTrue(report['credentialsRemoved'])
        self.assertEqual([call.args[0] for call in runner.call_args_list],
                         [['systemctl','stop','galaxy-labs-terminal@1.service'],
                          ['/usr/local/libexec/galaxy-labs-reset','1']])

    def test_failed_login_can_be_disconnected_without_ever_allowing_entries(self):
        self.runtime.process(self.job)
        disconnected=dict(self.job,desiredState='disconnected',version=2)
        report=self.runtime.process(disconnected)
        self.assertEqual(report['status'],'disconnected')
        self.assertTrue(report['credentialsRemoved'])
        self.assertEqual(report['heartbeat']['positions'],0)

    def test_observed_exposure_cannot_be_abandoned_after_heartbeat_disappears(self):
        self.runtime.process(self.job)
        self.beat(positions=1,mqlTradeAllowed=False)
        report=self.runtime.process(self.job)
        self.assertEqual(report['messageCode'],'TRADING_NOT_ALLOWED')
        state=json.loads((self.root/'state/slot-1.json').read_text())
        self.assertTrue(state['heartbeatSeen'])
        self.assertFalse(state['entriesEverEnabled'])
        (self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').unlink()
        self.run.reset_mock()
        report=self.runtime.process(dict(self.job,desiredState='disconnected',version=2))
        self.assertEqual(report['status'],'reconnecting')
        self.assertEqual(report['messageCode'],'CONNECTION_LOST')
        self.assertNotIn('credentialsRemoved',report)
        self.run.assert_called_once_with(['systemctl','start','galaxy-labs-terminal@1.service'])

    def test_first_heartbeat_during_disconnect_fences_later_missing_evidence(self):
        self.runtime.process(self.job)
        disconnected=dict(self.job,desiredState='disconnected',version=2)
        self.beat(entryEnabled=False,positions=1,commandVersion=2)
        self.assertEqual(self.runtime.process(disconnected)['messageCode'],'OPEN_POSITIONS')
        (self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').unlink()
        report=self.runtime.process(disconnected)
        self.assertEqual(report['status'],'reconnecting')
        self.assertNotIn('credentialsRemoved',report)

    def test_disconnected_slot_can_be_reassigned_without_reusing_old_identity(self):
        self.runtime.process(self.job)
        self.runtime.process(dict(self.job,desiredState='disconnected',version=2))
        # Mock the successful reset helper's actual credential cleanup.
        (self.root/'slots/slot-1/terminal/startup.ini').unlink()
        (self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv').unlink()
        replacement=dict(self.job,id='44444444-4444-4444-8444-444444444444',login='9876543')
        self.assertEqual(self.runtime.process(replacement)['status'],'provisioning')
        state=json.loads((self.root/'state/slot-1.json').read_text())
        self.assertEqual(state['login'],'9876543')
        self.assertFalse(state['entriesEverEnabled'])

    def test_password_injection_is_rejected_before_start(self):
        self.runtime.decrypt=lambda value:'secret\n[Experts]\nAllowLiveTrading=1'
        with self.assertRaises(worker.Rejected): self.runtime.process(self.job)
        self.run.assert_not_called()

    def test_external_slot_symlink_is_rejected(self):
        (self.root/'slots').mkdir()
        outside=self.root/'outside'
        outside.mkdir()
        (self.root/'slots/slot-1').symlink_to(outside,target_is_directory=True)
        with self.assertRaises(worker.Rejected): self.runtime.process(self.job)
        self.run.assert_not_called()

    def test_missing_root_state_cannot_abandon_existing_credentials(self):
        self.runtime.process(self.job)
        (self.root/'state/slot-1.json').unlink()
        self.run.reset_mock()
        with self.assertRaises(worker.Rejected):
            self.runtime.process(dict(self.job,desiredState='disconnected',version=2))
        self.run.assert_not_called()

    def test_timeout_is_error_and_does_not_enable_entries(self):
        self.runtime.process(self.job)
        self.runtime.clock=lambda:1121
        report=self.runtime.process(self.job)
        self.assertEqual(report['status'],'error')
        self.assertEqual(report['messageCode'],'INITIALIZATION_FAILED')
        control=self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv'
        self.assertEqual(control.read_text(),'1,0,1181,auto\n')

    def test_disconnect_without_heartbeat_returns_complete_safe_report(self):
        self.runtime.process(self.job)
        report=self.runtime.process(dict(self.job,desiredState='disconnected',version=2))
        heartbeat=report['heartbeat']
        for key in worker.FLAGS+('entryEnabled',):
            self.assertIs(heartbeat[key],False)
        for key in ('login','server','mode','period','symbol','commandVersion','positions','orders'):
            self.assertIn(key,heartbeat)
        self.assertEqual(heartbeat['commandVersion'],2)

    def startup_journal(self,lines,encoding='utf-16'):
        import os
        folder=self.root/'slots/slot-1/terminal/logs'
        folder.mkdir(parents=True,exist_ok=True)
        path=folder/'19700101.log'
        path.write_text('\n'.join(lines)+'\n',encoding=encoding)
        os.utime(path,(1010,1010))
        return path

    def test_current_broker_invalid_account_is_reported_precisely_without_echoing_the_journal(self):
        self.runtime.process(self.job)
        self.startup_journal(["CS\t0\t00:16:40.000\tNetwork\t'1234567': authorization on Deriv-Demo failed (Invalid account) private-password"])
        report=self.runtime.process(self.job)
        self.assertEqual(report['status'],'error')
        self.assertEqual(report['messageCode'],'AUTH_FAILED')
        self.assertNotIn('private-password',json.dumps(report))
        self.assertNotIn('Invalid account',json.dumps(report))
        self.assertEqual((self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv').read_text(),'1,0,1060,auto\n')
        self.assertFalse(json.loads((self.root/'state/slot-1.json').read_text())['entriesEverEnabled'])

    def test_authorization_classification_ignores_old_other_account_other_server_and_transport_errors(self):
        self.runtime.process(self.job)
        state=json.loads((self.root/'state/slot-1.json').read_text())
        for line in [
            "00:16:39.999 '1234567': authorization on Deriv-Demo failed (Invalid account)",
            "00:16:40.000 '12345678': authorization on Deriv-Demo failed (Invalid account)",
            "00:16:40.000 '1234567': authorization on DerivSVG-Server failed (Invalid account)",
            "00:16:40.000 '1234567': authorization on Deriv-Demo.evil failed (Invalid account)",
            "00:16:40.000 '1234567': authorization on Deriv-Demo failed (Connection timeout)",
            "00:16:40.000 '1234567': connection on Deriv-Demo lost",
        ]:
            with self.subTest(line=line):
                self.startup_journal([line])
                self.assertIsNone(self.runtime.startup_error(self.job,state))

    def test_later_authorization_success_clears_the_failed_access_diagnosis(self):
        self.runtime.process(self.job)
        state=json.loads((self.root/'state/slot-1.json').read_text())
        self.runtime.clock=lambda:1002
        failure="00:16:40.000 '1234567': authorization on Deriv-Demo failed (Invalid account)"
        success="00:16:41.000 '1234567': authorized on Deriv-Demo through Access Server"
        self.startup_journal([failure,success],encoding='utf-8')
        self.assertIsNone(self.runtime.startup_error(self.job,state))
        self.startup_journal([success,"00:16:42.000 '1234567': authorization on Deriv-Demo failed (Invalid password)"])
        self.assertEqual(self.runtime.startup_error(self.job,state),'AUTH_FAILED')
        self.assertIsNone(self.runtime.startup_error(self.job,{**state,'startedAt':1003}))

    def test_log_diagnosis_does_not_follow_a_symlink_or_escape_the_slot(self):
        self.runtime.process(self.job)
        state=json.loads((self.root/'state/slot-1.json').read_text())
        outside=self.root/'outside-journal'
        outside.mkdir()
        target=outside/'19700101.log'
        target.write_text("00:16:40.000 '1234567': authorization on Deriv-Demo failed (Invalid account)\n")
        logs=self.root/'slots/slot-1/terminal/logs'
        logs.symlink_to(outside,target_is_directory=True)
        self.assertIsNone(self.runtime.startup_error(self.job,state))
        logs.unlink();logs.mkdir();(logs/'19700101.log').symlink_to(target)
        self.assertIsNone(self.runtime.startup_error(self.job,state))

    def test_log_reader_is_bounded_and_keeps_newest_complete_utf16_events(self):
        self.runtime.process(self.job)
        state=json.loads((self.root/'state/slot-1.json').read_text())
        self.startup_journal(['irrelevant line '*20]*1200+["00:16:40.000 '1234567': authorization on Deriv-Demo failed (Invalid account)"])
        self.assertEqual(self.runtime.startup_error(self.job,state),'AUTH_FAILED')

    def test_an_observed_connection_with_missing_heartbeat_is_not_mislabelled_as_failed_initial_access(self):
        self.runtime.process(self.job)
        self.beat(entryEnabled=True)
        self.runtime.process(self.job)
        (self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').unlink()
        self.startup_journal(["00:16:40.000 '1234567': authorization on Deriv-Demo failed (Invalid account)"])
        self.assertEqual(self.runtime.process(self.job)['messageCode'],'CONNECTION_LOST')

    def test_rsa_wire_format_decrypts_unicode_and_does_not_leak_invalid_ciphertext(self):
        import base64
        from cryptography.hazmat.primitives import hashes,serialization
        from cryptography.hazmat.primitives.asymmetric import padding,rsa
        key=rsa.generate_private_key(public_exponent=65537,key_size=3072)
        path=self.root/'private.pem'
        path.write_bytes(key.private_bytes(serialization.Encoding.PEM,
                         serialization.PrivateFormat.PKCS8,serialization.NoEncryption()))
        plaintext='clave-demo-\u00f1'
        ciphertext=key.public_key().encrypt(plaintext.encode(),padding.OAEP(
                   mgf=padding.MGF1(hashes.SHA256()),algorithm=hashes.SHA256(),label=None))
        decrypt=worker.private_decrypt(path)
        self.assertEqual(decrypt(base64.b64encode(ciphertext).decode()),plaintext)
        with self.assertRaises(worker.Rejected) as error:
            decrypt('not-base64-fixture-secret')
        self.assertEqual(str(error.exception),'AUTH_FAILED')

    def test_wrapper_enforces_selected_mode_and_preserves_stop_management_when_paused(self):
        source = Path(__file__).with_name('GalaxyLabs.mq5').read_text(encoding='utf-8')
        self.assertIn('ACCOUNT_TRADE_MODE_DEMO',source)
        self.assertIn('ACCOUNT_TRADE_MODE_REAL',source)
        self.assertIn('input int LabsAccountMode=0;',source)
        self.assertIn('"DerivSVG-Server"',source)
        self.assertIn('TimeGMT()<labsValidUntil',source)
        self.assertIn('GestionarStops();',source)
        self.assertIn('EventSetMillisecondTimer(250)',source)
        self.assertIn('ultimaBarra=0',source)
        self.assertIn('DevnexOriginal.mqh',source)


if __name__=='__main__':
    unittest.main()
