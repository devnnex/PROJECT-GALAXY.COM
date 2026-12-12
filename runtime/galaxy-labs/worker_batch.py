"""Coalesce concurrent worker telemetry without changing the control cadence."""
import json
import threading


class BatchingAPI:
    ACTIONS = frozenset(('worker-report', 'worker-analytics', 'worker-strategy-samples'))
    MAX_BYTES = 131072
    MAX_OPERATIONS = 12

    def __init__(self, transport, delay=0.05):
        self.transport = transport
        self.delay = delay
        self.lock = threading.Lock()
        self.pending = []
        self.timer = None

    def call(self, payload):
        if payload.get('action') not in self.ACTIONS:
            return self.transport.call(payload)
        item = {'payload': payload, 'done': threading.Event()}
        with self.lock:
            self.pending.append(item)
            if self.timer is None:
                self.timer = threading.Timer(self.delay, self.flush)
                self.timer.daemon = True
                self.timer.start()
        if not item['done'].wait(20) or item.get('error'):
            raise RuntimeError('WORKER_TRANSPORT_UNAVAILABLE')
        return item['result']

    def flush(self):
        with self.lock:
            pending, self.pending, self.timer = self.pending, [], None
        # Split by both count and UTF-8 bytes, using the transport's JSON encoder.
        while pending:
            batch = []
            while pending and len(batch) < self.MAX_OPERATIONS:
                candidate = batch + [pending[0]]
                payload = {'action': 'worker-batch', 'operations': [item['payload'] for item in candidate]}
                if len(json.dumps(payload).encode('utf-8')) > self.MAX_BYTES:
                    if not batch:
                        item = pending.pop(0)
                        item['error'] = True
                        item['done'].set()
                        continue
                    break
                batch.append(pending.pop(0))
            if not batch:
                continue
            try:
                if len(batch) == 1:
                    results = [{'ok': True, 'data': self.transport.call(batch[0]['payload'])}]
                else:
                    response = self.transport.call({'action': 'worker-batch', 'operations': [item['payload'] for item in batch]})
                    results = response.get('results') if isinstance(response, dict) else None
                    if not isinstance(results, list) or len(results) != len(batch):
                        raise ValueError()
                for item, result in zip(batch, results):
                    if not isinstance(result, dict) or result.get('ok') is not True or 'data' not in result:
                        item['error'] = True
                    else:
                        item['result'] = result['data']
            except Exception:
                # A lost response is not proof that the server didn't commit.
                # Existing fenced reconciliation owns retries, never this layer.
                for item in batch:
                    item['error'] = True
            finally:
                for item in batch:
                    item['done'].set()
