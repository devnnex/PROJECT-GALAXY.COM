"""Authenticated file delivery tests; no broker or terminal is used."""
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import service


class TradeControlDeliveryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name)
        self.now = datetime.now(timezone.utc)
        self.identity = hashlib.sha256(b'0:1234567').hexdigest()
        self.scope = '00000000-0000-4000-8000-000000000001'
        self.status = self.folder / 'macro-news-status.json'
        self.status.write_text(json.dumps({'mode': 0, 'login': '1234567'}))
        (self.folder / 'slot-1.json').write_text(json.dumps({'id': self.scope, 'login': '1234567'}))
        self.control = dict(scope=self.scope, target='slot-1', connectionId=self.scope, identityKey=self.identity,
                            holdBreakEven=True, revision=1, command=None)

    def deliver(self, controls):
        with patch.object(service, 'terminal_targets', return_value=[('slot-1', self.folder, 'fixture-user')]), \
                patch.object(service, 'LABS_STATE_ROOT', self.folder), patch.object(service, 'atomic') as write:
            service.deliver_trade_controls(controls, self.now)
            return write.call_args_list

    def test_delivers_only_bound_preferences_and_exact_expiring_command(self):
        result = self.deliver([self.control])
        self.assertEqual(len(result), 1)
        self.assertIn(f',1234567,{self.scope},1,1,none,0,0,0', result[0].args[1])
        self.control['command'] = dict(id=self.scope, identityKey=self.identity, ticket='5001', positionId='4001',
                                       expiresAt=int(self.now.timestamp()) + 25)
        result = self.deliver([self.control])
        self.assertIn(f',{self.scope},4001,5001,', result[0].args[1])

    def test_rejects_foreign_accounts_changed_connections_paths_and_stale_reports(self):
        for changes in ({'identityKey': 'b'*64}, {'connectionId': 'changed'}, {'scope': '../owner-real'},
                        {'target': '../slot-1'}, {'holdBreakEven': 1}, {'revision': -1}):
            with self.subTest(changes=changes):
                self.assertEqual(self.deliver([{**self.control, **changes}]), [])
        os.utime(self.status, (self.now.timestamp()-21, self.now.timestamp()-21))
        self.assertEqual(self.deliver([self.control]), [])

    def test_rejects_expired_future_and_foreign_commands_without_issuing_file(self):
        command = dict(id=self.scope, identityKey=self.identity, ticket='5001', positionId='4001', expiresAt=int(self.now.timestamp())+20)
        for changes in ({'expiresAt': int(self.now.timestamp())-1}, {'expiresAt': int(self.now.timestamp())+61},
                        {'identityKey': 'b'*64}, {'ticket': '0'}, {'positionId': '../4001'}, {'id': '../request'}):
            with self.subTest(changes=changes):
                self.assertEqual(self.deliver([{**self.control, 'command': {**command, **changes}}]), [])

    def test_delivers_v2_manual_entries_with_exact_volume_mode_and_pause(self):
        self.status.write_text(json.dumps({'mode':0,'login':'1234567','tradeControl':{'version':2}}))
        command=dict(id=self.scope,identityKey=self.identity,action='BUY',lotCap=.01,expiresAt=int(self.now.timestamp())+9)
        calls=self.deliver([{**self.control,'autoPaused':True,'command':command}])
        self.assertEqual(len(calls),1);self.assertIn(',BUY,0.01000000,1,0',calls[0].args[1]);self.assertTrue(calls[0].args[1].startswith('2,'))
        for cap in (True,0,-.01,float('nan'),'0.01'):
            self.assertEqual(self.deliver([{**self.control,'command':{**command,'lotCap':cap}}]),[])

    def test_atomic_updates_from_multiple_channels_never_mix_contents(self):
        from concurrent.futures import ThreadPoolExecutor
        path=self.folder/'control.csv'
        with ThreadPoolExecutor(max_workers=2) as pool:
            list(pool.map(lambda value:service.atomic(path,value),['a'*8192,'b'*8192]))
        self.assertIn(path.read_text(),['a'*8192,'b'*8192]);self.assertEqual(list(self.folder.glob('*.macro-tmp')),[])

    def test_fleet_delivery_binds_exact_broker_symbol_and_position_settings(self):
        current={'mode':0,'login':'1234567','server':'FTMO-Server3','symbol':'XAUUSD.r','tradeControl':{'version':3}}
        self.status.write_text(json.dumps(current))
        state={'id':self.scope,'login':'1234567','server':'FTMO-Server3','symbol':'XAUUSD.r'}
        (self.folder/'slot-1.json').write_text(json.dumps(state))
        command=dict(id=self.scope,identityKey=self.identity,action='MODIFY',ticket='5001',positionId='4001',expiresAt=int(self.now.timestamp())+25,slDistance=10,tpDistance=15,trailingDistance=3)
        calls=self.deliver([{**self.control,'command':command}]);self.assertEqual(len(calls),1)
        self.assertTrue(calls[0].args[1].startswith('3,'));self.assertIn(',FTMO-Server3,XAUUSD.r,10.00000000,15.00000000,3.00000000',calls[0].args[1])
        current['server']='Eightcap-Demo';self.status.write_text(json.dumps(current));self.assertEqual(self.deliver([{**self.control,'command':command}]),[])

    def test_fast_cycle_is_independent_of_calendar_download_and_uses_bounded_authenticated_exchange(self):
        import io
        response=io.BytesIO(json.dumps({'controls':[],'hot':True}).encode());response.status=200
        with patch.dict(service.os.environ,{'GALAXY_MACRO_ENDPOINT':'https://fixture.invalid','GALAXY_LABS_WORKER_TOKEN':'fixture-token'}), \
             patch.object(service,'read_reports',return_value=[]) as reports,patch.object(service.urllib.request,'urlopen',return_value=response) as call:
            self.assertTrue(service.trade_control_cycle())
            payload=json.loads(call.call_args.args[0].data);self.assertEqual(payload['action'],'trade-sync');self.assertEqual(payload['events'],[])
            self.assertEqual(call.call_args.kwargs['timeout'],5);self.assertEqual(reports.call_args.kwargs,{'include_audit':False})


class OwnerUpgradeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name);self.now = datetime.now(timezone.utc)
        self.target = self.root/'terminal/MQL5/Experts/Devnex/Bot.ex5'
        self.target.parent.mkdir(parents=True);self.target.write_bytes(b'old')
        self.source = self.root/'new.ex5';self.source.write_bytes(b'new')
        self.folder = self.target.parents[2]/'Files';self.folder.mkdir()
        (self.folder/'macro-news-calendar.csv').write_text('1,1,1,3600,1\n')
        (self.folder/'macro-news-status.json').write_text(json.dumps({'mode':0,'login':'1234567','traditionalBlocked':True}))
        self.probe = self.folder/'galaxy-runtime-probe.json'
        self.proof = dict(schema=1,connected=True,login='1234567',positions=0,orders=0)
        self.probe.write_text(json.dumps(self.proof))
        self.marker = self.root/'owner-demo-upgrade.json'
        self.marker.write_text(json.dumps({'sha256':hashlib.sha256(b'new').hexdigest()}))

    def maintain(self):
        with patch.object(service,'ROOT',self.root),patch.object(service,'OWNER_UPGRADE_SOURCE',self.source), \
             patch.object(service,'OWNER_UPGRADE_TARGET',self.target),patch.object(service.subprocess,'run') as run, \
             patch.object(service,'atomic',side_effect=lambda path,content,user:path.write_text(content)):
            service.maintain_owner_upgrade(self.now)
            return run.call_args_list

    def test_keeps_open_positions_orders_and_foreign_evidence_running(self):
        for changes in ({'positions':1},{'orders':1},{'connected':False},{'login':'7654321'}):
            self.probe.write_text(json.dumps({**self.proof,**changes}))
            self.assertEqual(self.maintain(),[]);self.assertEqual(self.target.read_bytes(),b'old')

    def test_requires_native_flat_and_entry_disabled_then_releases_only_maintenance_pause(self):
        calls=self.maintain()
        self.assertEqual(calls[0].args[0],['systemctl','stop','mt5-terminal@demo.service'])
        self.assertEqual(calls[1].args[0],['systemctl','start','mt5-terminal@demo.service'])
        self.assertEqual(self.target.read_bytes(),b'new');self.assertFalse(self.marker.exists())
        self.assertEqual((self.folder/'macro-news-calendar.csv').read_text().splitlines()[0].split(',')[4],'0')

    def test_preserves_explicit_emergency_and_rejects_changed_binary(self):
        self.source.write_bytes(b'unexpected');self.assertEqual(self.maintain(),[])
        self.source.write_bytes(b'new');(self.root/'EMERGENCY_STOP').touch();self.maintain()
        self.assertEqual((self.folder/'macro-news-calendar.csv').read_text().splitlines()[0].split(',')[4],'1')


if __name__ == '__main__':
    unittest.main()
