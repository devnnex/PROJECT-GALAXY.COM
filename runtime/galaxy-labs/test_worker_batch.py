import concurrent.futures
import json
import threading
import unittest
from unittest.mock import Mock
from worker_batch import BatchingAPI


class BatchTests(unittest.TestCase):
    def exchange(self, api, count=4, padding=''):
        start = threading.Barrier(count)
        def send(index):
            start.wait(timeout=5)
            return api.call(dict(action='worker-report', id=str(index), padding=padding))
        with concurrent.futures.ThreadPoolExecutor(max_workers=count) as pool:
            return list(pool.map(send, range(count)))

    @staticmethod
    def reply(payload):
        if payload['action'] == 'worker-batch':
            return {'results': [{'ok': True, 'data': {'id': item['id']}} for item in payload['operations']]}
        return {'id': payload.get('id')}

    def test_concurrent_reports_share_one_request_and_receive_their_own_result(self):
        transport = Mock();transport.call.side_effect = self.reply
        self.assertEqual(self.exchange(BatchingAPI(transport)), [{'id': str(i)} for i in range(4)])
        self.assertEqual(transport.call.call_count, 1)

    def test_poll_and_commands_are_not_delayed_or_cached(self):
        transport = Mock();api = BatchingAPI(transport)
        payload = {'action': 'worker-poll'}
        api.call(payload);api.call(payload)
        self.assertEqual(transport.call.call_count, 2)
        transport.call.assert_called_with(payload)

    def test_oversize_groups_are_split_at_the_existing_byte_boundary(self):
        transport = Mock();transport.call.side_effect = self.reply
        self.exchange(BatchingAPI(transport), padding='x' * 60000)
        self.assertEqual(transport.call.call_count, 2)
        for call in transport.call.call_args_list:
            self.assertLessEqual(len(json.dumps(call.args[0]).encode()), 131072)

    def test_lost_responses_and_invalid_envelopes_are_never_replayed(self):
        for reply in [None, {}, {'results': []}]:
            transport = Mock();transport.call.return_value = reply
            with self.assertRaisesRegex(RuntimeError, '^WORKER_TRANSPORT_UNAVAILABLE$'):
                self.exchange(BatchingAPI(transport))
            self.assertEqual(transport.call.call_count, 1)
        transport = Mock();transport.call.side_effect = ValueError('private token')
        with self.assertRaisesRegex(RuntimeError, '^WORKER_TRANSPORT_UNAVAILABLE$'):
            self.exchange(BatchingAPI(transport))
        self.assertEqual(transport.call.call_count, 1)

    def test_rejected_operation_does_not_turn_into_an_acceptance(self):
        transport = Mock();transport.call.return_value = {'results': [{'ok': False}, {'ok': False}, {'ok': False}, {'ok': False}]}
        with self.assertRaisesRegex(RuntimeError, '^WORKER_TRANSPORT_UNAVAILABLE$'):
            self.exchange(BatchingAPI(transport))


if __name__ == '__main__':
    unittest.main()
