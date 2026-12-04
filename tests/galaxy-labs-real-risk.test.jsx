import { expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import LabsRealRiskRules from '../src/components/LabsRealRiskRules';
import { validateWorkerInput } from '../supabase/functions/galaxy-labs/protocol';

it('shows the real USD budget with its percentage and conditional execution, only claiming confirmation from fresh MT5 proof', () => {
  const connection = { accountType: 'real', accountCurrency: 'USD', riskPolicyVersion: 1, realUsdRiskPolicy: true, realCapitalReady: true };
  const view = (updates = {}, fresh = true) => renderToStaticMarkup(<LabsRealRiskRules connection={{ ...connection, ...updates }} fresh={fresh} />);
  expect(view()).toContain('US$40');expect(view()).toContain('US$10');expect(view()).toContain('25%');
  expect(view()).toContain('Reglas confirmadas por MT5');
  expect(view()).toContain('señal, mercado disponible y margen suficiente');
  expect(view({}, false)).not.toContain('Reglas confirmadas por MT5');
  expect(view({ riskPolicyVersion: null })).toContain('pendientes de confirmación');
  expect(view({ realCapitalReady: false })).toContain('patrimonio menor de US$40');
  expect(view({ accountType: 'demo' })).toBe('');
  expect(view({ accountCurrency: 'EUR', realUsdRiskPolicy: false })).toContain('conserva la gestión de riesgo original');
});

it('validates the policy identity on worker telemetry and preserves legacy evidence during rollout', () => {
  const id = '11111111-1111-4111-8111-111111111111';
  const heartbeat = { login: '123456', server: 'DerivSVG-Server', mode: 2, symbol: 'XAUUSD', period: 5, commandVersion: 1, positions: 0, orders: 0,
    initialized: true, connected: true, terminalTradeAllowed: true, mqlTradeAllowed: true, accountTradeAllowed: true, accountExpertAllowed: true, entryEnabled: true,
    riskPolicyVersion: 1, realUsdRiskPolicy: true, accountCurrency: 'USD', realCapitalReady: false };
  const base = { action: 'worker-report', id, leaseToken: id, version: 1, status: 'active', messageCode: 'ACTIVE' };
  expect(validateWorkerInput({ ...base, heartbeat }).heartbeat).toMatchObject({ realUsdRiskPolicy: true, realCapitalReady: false });
  for (const changes of [{ mode: 0 }, { accountCurrency: 'EUR' }, { riskPolicyVersion: true }, { riskPolicyVersion: 2 }, { realCapitalReady: 'yes' }]) {
    expect(() => validateWorkerInput({ ...base, heartbeat: { ...heartbeat, ...changes } })).toThrow('INVALID_REQUEST');
  }
  const { riskPolicyVersion, realUsdRiskPolicy, accountCurrency, realCapitalReady, ...legacy } = heartbeat;
  expect(validateWorkerInput({ ...base, heartbeat: legacy }).heartbeat).not.toHaveProperty('riskPolicyVersion');
});
