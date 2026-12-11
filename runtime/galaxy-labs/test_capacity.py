"""Seven-slot scheduling and admission tests; no real terminal or account is used."""
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import threading
import unittest
from unittest.mock import Mock

spec = importlib.util.spec_from_file_location('galaxy_labs_capacity_worker', Path(__file__).with_name('worker.py'))
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)
worker.OWNER_LOGINS = {'700001', '700002'}


def job(slot=1, **updates):
    number = slot if type(slot) is int and slot > 0 else 1
    result = dict(id=f'{number:08d}-1111-4111-8111-111111111111', slot=slot,
                login=f'123456{number}', encryptedPassword='fixture-ciphertext', desiredState='active',
                version=1, accountType='demo', server='Deriv-Demo', expiresAt=None,
                createdAt='1970-01-01T00:15:00Z',
                leaseToken='22222222-2222-4222-8222-222222222222')
    result.update(updates)
    return result


class CapacityTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.runner = Mock()
        self.decrypt = Mock(return_value='synthetic-secret')
        self.now = 1000
        self.runtime = worker.Runtime(self.root/'slots', self.root/'state', runner=self.runner,
                                      decrypt=self.decrypt, clock=lambda: self.now,
                                      owner_resolver=lambda slot: None)

    def tearDown(self):
        self.temp.cleanup()

    def test_all_twelve_slots_initialize_in_isolated_directories_with_entries_disabled(self):
        self.assertEqual(worker.MAX_SLOTS, 12)
        for slot in range(1, 13):
            self.now = 1000 + (slot - 1) * 121
            current = job(slot)
            self.assertEqual(self.runtime.process(current)['status'], 'provisioning')
            folder = self.root/'slots'/f'slot-{slot}'/'terminal'
            state = json.loads((self.root/'state'/f'slot-{slot}.json').read_text())
            self.assertEqual(state['id'], current['id'])
            self.assertEqual(state['login'], current['login'])
            self.assertFalse(state['entriesEverEnabled'])
            self.assertEqual((folder/'MQL5/Files/galaxy-labs-control.csv').read_text(), f'1,0,{self.now + 60},auto\n')
            self.assertIn('Login='+current['login'], (folder/'startup.ini').read_text(encoding='utf-16'))
        self.assertEqual(self.runner.call_count, 12)
        for slot in (0, 13, -1, True, '7'):
            with self.subTest(slot=slot), self.assertRaises(worker.Rejected):
                worker.validate_job(job(slot))

    def test_low_resources_queue_a_new_account_without_writing_credentials_or_starting_it(self):
        self.runtime.startup_admission = Mock(return_value=False)
        report = self.runtime.process(job(7))
        self.assertEqual(report['status'], 'provisioning')
        self.assertEqual(report['messageCode'], 'RESOURCE_BUSY')
        self.assertNotIn('heartbeat', report)
        self.runner.assert_not_called()
        self.decrypt.assert_not_called()
        self.assertFalse((self.root/'state/slot-7.json').exists())
        self.runtime.startup_admission.return_value = True
        self.assertEqual(self.runtime.process(job(7))['messageCode'], 'PROVISIONING')
        self.runner.assert_called_once_with(['systemctl', 'start', 'galaxy-labs-terminal@7.service'])

    def test_startup_contention_does_not_block_the_poll_or_decrypt_another_accounts_password(self):
        self.runtime.startup_lock.acquire()
        try:
            report = self.runtime.process(job(3))
            self.assertEqual(report['messageCode'], 'RESOURCE_BUSY')
            self.runner.assert_not_called()
            self.decrypt.assert_not_called()
        finally:
            self.runtime.startup_lock.release()

    def beat(self, current, **updates):
        _, files = self.runtime.paths(current['slot'])
        proof = dict(login=current['login'], server=current['server'], mode=0, symbol='XAUUSD', period=5,
                     commandVersion=current['version'], positions=0, orders=0, entryEnabled=False,
                     **{key: True for key in worker.FLAGS})
        proof.update(updates)
        file = files/'galaxy-labs-heartbeat.json'
        file.write_text(json.dumps(proof))
        os.utime(file, (self.now, self.now))

    def test_warmup_fence_survives_controller_restart_until_a_valid_first_heartbeat(self):
        first, second = job(1), job(2)
        self.runtime.process(first)
        self.runner.reset_mock()
        self.decrypt.reset_mock()
        restarted = worker.Runtime(self.root/'slots', self.root/'state', runner=self.runner,
                                   decrypt=self.decrypt, clock=lambda: self.now,
                                   owner_resolver=lambda slot: None)
        self.assertEqual(restarted.process(second)['messageCode'], 'RESOURCE_BUSY')
        self.runner.assert_not_called()
        self.decrypt.assert_not_called()
        self.beat(first, connected=False)
        self.assertEqual(restarted.process(second)['messageCode'], 'RESOURCE_BUSY')
        self.runner.assert_not_called()
        self.beat(first)
        self.assertEqual(restarted.process(second)['messageCode'], 'PROVISIONING')
        self.runner.assert_called_once_with(['systemctl', 'start', 'galaxy-labs-terminal@2.service'])

    def test_type_simple_start_without_heartbeat_has_a_bounded_warmup_wait(self):
        self.runtime.process(job(1))
        self.runner.reset_mock()
        self.now = 1119
        self.assertEqual(self.runtime.process(job(7))['messageCode'], 'RESOURCE_BUSY')
        self.runner.assert_not_called()
        self.now = 1121
        self.assertEqual(self.runtime.process(job(7))['messageCode'], 'PROVISIONING')
        self.runner.assert_called_once_with(['systemctl', 'start', 'galaxy-labs-terminal@7.service'])

    def test_admission_limits_do_not_pause_or_reinitialize_an_existing_verified_account(self):
        current = job(1)
        self.runtime.process(current)
        _, files = self.runtime.paths(1)
        proof = dict(login=current['login'], server='Deriv-Demo', mode=0, symbol='XAUUSD', period=5,
                     commandVersion=1, positions=1, orders=0, entryEnabled=True,
                     **{key: True for key in worker.FLAGS})
        path = files/'galaxy-labs-heartbeat.json'
        path.write_text(json.dumps(proof))
        os.utime(path, (1000, 1000))
        self.runtime.startup_admission = Mock(return_value=False)
        self.runtime.active_probe = Mock(return_value=True)
        self.runner.reset_mock()
        self.decrypt.reset_mock()
        result = self.runtime.process(current)
        self.assertEqual(result['status'], 'active')
        self.assertEqual((files/'galaxy-labs-control.csv').read_text(), '1,1,1060,auto\n')
        self.runtime.startup_admission.assert_not_called()
        self.decrypt.assert_not_called()
        self.runner.assert_called_once_with(['systemctl', 'start', 'galaxy-labs-terminal@1.service'])

    def mark_verified(self, current):
        self.beat(current, entryEnabled=True)
        self.assertEqual(self.runtime.process(current)['status'], 'active')

    def cold_recovery_runtime(self):
        active = set()
        def start(args):
            if args[:2] == ['systemctl', 'start']:
                active.add(int(args[2].split('@')[1].split('.')[0]))
        self.runner.reset_mock()
        self.runner.side_effect = start
        self.runtime.active_probe = lambda slot: slot in active
        self.runtime.startup_admission = Mock(return_value=True)
        return active

    def test_recovery_clears_stale_proof_and_reuses_credentials_without_decrypting_or_reinitializing(self):
        current = job(1)
        self.runtime.process(current)
        self.mark_verified(current)
        config = self.root/'slots/slot-1/terminal/startup.ini'
        original = config.read_bytes()
        self.now = 2000
        self.cold_recovery_runtime()
        self.decrypt.reset_mock()
        result = self.runtime.process(current)
        self.assertEqual(result['status'], 'provisioning')
        self.assertEqual(result['messageCode'], 'PROVISIONING')
        self.decrypt.assert_not_called()
        self.assertEqual(config.read_bytes(), original)
        self.assertFalse((self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-heartbeat.json').exists())
        self.assertEqual((self.root/'slots/slot-1/terminal/MQL5/Files/galaxy-labs-control.csv').read_text(), '1,0,2060,auto\n')
        state = json.loads((self.root/'state/slot-1.json').read_text())
        self.assertTrue(state['entriesEverEnabled'])
        self.assertEqual(state['startedAt'], 2000)
        self.runner.assert_called_once_with(['systemctl', 'start', 'galaxy-labs-terminal@1.service'])

    def test_recovered_terminals_warm_up_one_at_a_time_before_new_accounts_start(self):
        first, second, new = job(1), job(2), job(7)
        self.runtime.process(first)
        self.mark_verified(first)
        self.now = 1200
        self.runtime.process(second)
        self.mark_verified(second)
        self.now = 2000
        active = self.cold_recovery_runtime()
        # Existing protected connections recover before brand-new allocations.
        self.assertEqual(self.runtime.process(new)['messageCode'], 'RESOURCE_BUSY')
        self.runner.assert_not_called()
        self.assertEqual(self.runtime.process(first)['messageCode'], 'PROVISIONING')
        self.assertEqual(active, {1})
        self.assertEqual(self.runtime.process(second)['messageCode'], 'RESOURCE_BUSY')
        self.assertEqual(active, {1})
        # The controller can restart during recovery without forgetting that fence.
        restarted = worker.Runtime(self.root/'slots', self.root/'state', runner=self.runner,
                                   decrypt=self.decrypt, clock=lambda: self.now,
                                   owner_resolver=lambda slot: None, active_probe=lambda slot: slot in active,
                                   startup_admission=lambda: True)
        self.assertEqual(restarted.process(second)['messageCode'], 'RESOURCE_BUSY')
        self.beat(first)
        self.assertEqual(restarted.process(second)['messageCode'], 'PROVISIONING')
        self.assertEqual(active, {1, 2})
        self.assertFalse((self.root/'state/slot-7.json').exists())

    def test_a_recent_reboot_does_not_make_inactive_connections_wait_on_each_others_old_warmup(self):
        first, second = job(1), job(2)
        self.runtime.process(first)
        self.mark_verified(first)
        self.runtime.process(second)
        self.mark_verified(second)
        self.now = 1005  # Both saved startedAt values are still less than 120 seconds old.
        active = self.cold_recovery_runtime()
        self.assertEqual(self.runtime.process(first)['messageCode'], 'PROVISIONING')
        self.assertEqual(active, {1})
        self.assertEqual(self.runtime.process(second)['messageCode'], 'RESOURCE_BUSY')
        self.assertEqual(active, {1})
        self.beat(first)
        self.assertEqual(self.runtime.process(second)['messageCode'], 'PROVISIONING')
        self.assertEqual(active, {1, 2})

    def test_a_failed_unobserved_login_can_be_cancelled_when_resources_are_low(self):
        self.runtime.process(job(1))
        self.runtime.active_probe = Mock(return_value=False)
        self.runtime.startup_admission = Mock(return_value=False)
        self.runner.reset_mock()
        self.decrypt.reset_mock()
        result = self.runtime.process(job(1, desiredState='disconnected', version=2))
        self.assertEqual(result['status'], 'disconnected')
        self.assertTrue(result['credentialsRemoved'])
        self.runtime.startup_admission.assert_not_called()
        self.decrypt.assert_not_called()
        self.assertEqual([call.args[0] for call in self.runner.call_args_list],
                         [['systemctl', 'stop', 'galaxy-labs-terminal@1.service'],
                          ['/usr/local/libexec/galaxy-labs-reset', '1']])

    def test_resource_admission_checks_available_memory_and_cpu_load_and_fails_closed(self):
        path = self.root/'meminfo'
        def admitted(memory=1280*1024, load=2.5, cpus=2):
            path.write_text(f'MemTotal: 5408000 kB\nMemAvailable: {memory} kB\n')
            return worker.resource_admission(path, load_reader=lambda: (load, 0, 0), cpu_reader=lambda: cpus)
        self.assertTrue(admitted())
        self.assertFalse(admitted(memory=1280*1024-1))
        self.assertFalse(admitted(load=2.5001))
        self.assertFalse(admitted(load=float('nan')))
        self.assertFalse(admitted(cpus=None))
        path.write_text('MemAvailable: unavailable\n')
        self.assertFalse(worker.resource_admission(path, load_reader=lambda: (0, 0, 0), cpu_reader=lambda: 2))
        self.assertFalse(worker.resource_admission(self.root/'missing', load_reader=lambda: (0, 0, 0), cpu_reader=lambda: 2))


class DispatcherTests(unittest.TestCase):
    def test_a_slow_first_slot_cannot_starve_the_other_six_or_duplicate_its_own_work(self):
        entered = threading.Event()
        release = threading.Event()
        reached = {slot: threading.Event() for slot in range(2, 8)}
        calls = []
        lock = threading.Lock()
        def handle(current):
            with lock:
                calls.append(current['slot'])
            if current['slot'] == 1:
                entered.set()
                release.wait(5)
            else:
                reached[current['slot']].set()
        dispatcher = worker.JobDispatcher(handle)
        try:
            dispatcher.dispatch([job(slot) for slot in range(1, 8)])
            self.assertTrue(entered.wait(2))
            self.assertTrue(all(event.wait(2) for event in reached.values()))
            first_future = dispatcher.pending[1]
            dispatcher.dispatch([job(slot) for slot in range(1, 8)])
            self.assertIs(dispatcher.pending[1], first_future)
            self.assertEqual(calls.count(1), 1)
        finally:
            release.set()
            dispatcher.close()

    def test_invalid_batches_do_not_dispatch_any_work(self):
        executor = Mock()
        dispatcher = worker.JobDispatcher(Mock(), executor=executor)
        for batch in ([job(1), job(1)], [job(slot) for slot in range(1, 14)], 'not-a-list', [job(13)]):
            with self.subTest(batch_type=type(batch).__name__), self.assertRaises(worker.Rejected):
                dispatcher.dispatch(batch)
        executor.submit.assert_not_called()

    def test_server_rejection_disables_entries_and_skips_telemetry(self):
        runtime = Mock()
        runtime.process.return_value = {'action': 'worker-report', 'status': 'active'}
        api = Mock()
        api.call.return_value = {'accepted': False}
        current = job()
        worker.execute_job(runtime, api, current)
        runtime.command.assert_called_once_with(current, False)
        runtime.publish_analytics.assert_not_called()

    def test_telemetry_failure_cannot_turn_off_a_verified_running_account(self):
        runtime = Mock()
        runtime.process.return_value = {'action': 'worker-report', 'status': 'active', 'heartbeat': {'entryEnabled': True}}
        runtime.publish_analytics.side_effect = RuntimeError('synthetic telemetry failure')
        api = Mock()
        api.call.return_value = {'accepted': True}
        worker.execute_job(runtime, api, job())
        runtime.command.assert_not_called()
        self.assertEqual(api.call.call_count, 1)

    def test_native_analytics_continue_while_waiting_for_a_flat_binary_update(self):
        runtime=Mock()
        proof={'entryEnabled':False,'positions':1}
        runtime.process.return_value={'action':'worker-report','status':'provisioning','messageCode':'UPDATING_BOT','heartbeat':proof}
        api=Mock();api.call.return_value={'accepted':True}
        current=job()
        worker.execute_job(runtime,api,current)
        runtime.publish_analytics.assert_called_once_with(current,proof)
        runtime.command.assert_not_called()

    def test_unverified_or_removed_reports_never_publish_new_telemetry(self):
        for report in ({'status':'provisioning'}, {'status':'error'}, {'status':'disconnected','heartbeat':{'entryEnabled':False}}):
            runtime=Mock();runtime.process.return_value=report
            api=Mock();api.call.return_value={'accepted':True}
            worker.execute_job(runtime,api,job())
            runtime.publish_analytics.assert_not_called()


if __name__ == '__main__':
    unittest.main()
