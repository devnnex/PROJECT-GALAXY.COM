import { expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import LabsLotSize, { parseLabsLotSize } from '../src/components/LabsLotSize';
import { prepareLabsStrategy, prepareOwnerStrategy } from '../runtime/galaxy-labs/prepare-build.mjs';

it('routes the private instrument guard through the exact configured gold symbol policy',()=>{
 const source='input double LoteDeseado=0.01;\nvoid Example(){double lot=LoteDeseado;double other=LoteDeseado;bool valid=LoteAceptable(tipo,lot,precio,sl);if(lot<=0.0)return;if(StringFind(s,"XAUUSD")<0)return;}';
 expect(prepareLabsStrategy(source)).toContain('if(!GalaxyTradingSymbolAllowed())return;');
});
import { createLabsHandler } from '../supabase/functions/galaxy-labs/handler';
import { validateMemberInput, validateWorkerInput } from '../supabase/functions/galaxy-labs/protocol';

it('parses an empty field as original strategy and accepts Colombian decimal notation without accepting injected or imprecise values', () => {
  expect(parseLabsLotSize('')).toEqual({ valid: true, value: null });
  expect(parseLabsLotSize(' 0,05 ')).toEqual({ valid: true, value: .05 });
  for (const value of ['-1', '0', 'NaN', 'Infinity', '1e2', '0.123456789', '1,2,3', '1\n2']) expect(parseLabsLotSize(value).valid).toBe(false);
});

it('shows requested volume, actual bot confirmation, limits and original-strategy restoration without claiming pending settings applied', () => {
  const connection = { id: 'own', lotSize: .05, lotSizeSupported: true, lotSizeApplied: true, volumeMin: .01, volumeMax: 50, volumeStep: .01 };
  const render = (updates = {}, enabled = true) => renderToStaticMarkup(<LabsLotSize connection={{ ...connection, ...updates }} enabled={enabled} busy={false} onSubmit={() => {}} />);
  expect(render()).toContain('Lotaje 0.05 confirmado por el bot');
  expect(render()).toContain('Usar estrategia');
  expect(render()).toContain('no cambia operaciones abiertas');
  expect(render({ lotSizeApplied: false })).not.toContain('Lotaje 0.05 confirmado');
  expect(render({}, false)).toContain('Esperando confirmación');
  expect(render({ lotSize: null })).toContain('Vacío: estrategia actual');
});

it('adapts only private sizing references while preserving the original input and risk calculation', () => {
  const fixture = 'input double LoteDeseado=0.10;\nvoid LoteAceptable() {}\ndouble Choose() { if(LoteAceptable(tipo,lot,precio,sl)) return MathMin(LoteDeseado,1); }\nbool Init() { return LoteDeseado>0; }\nvoid Open() { if(lot<=0.0) return; }';
  const adapted = prepareLabsStrategy(fixture);
  expect(adapted).toContain('input double LoteDeseado=0.10;');
  expect(adapted).toContain('MathMin(LabsRequestedLot,1)');
  expect(adapted).toContain('return LabsRequestedLot>0');
  expect(adapted).toContain('if(LabsAcceptLot(tipo,lot,precio,sl))');
  expect(adapted).toContain('void LoteAceptable() {}');
  expect(adapted).toContain('if(lot<=0.0 || !LabsFinalEntryCheck(tipo,lot,precio,sl))');
  expect(fixture).not.toContain('LabsRequestedLot');
  expect(() => prepareLabsStrategy(adapted)).toThrow();
  expect(() => prepareLabsStrategy('input double Other=1;')).toThrow();
  const owner=prepareOwnerStrategy(fixture);
  expect(owner).toContain('MathMin(OwnerRequestedLot,1)');
  expect(owner).toContain('if(OwnerAcceptLot(tipo,lot,precio,sl))');
  expect(owner).toContain('!OwnerFinalEntryCheck(tipo,lot,precio,sl)');
  expect(owner).not.toContain('LabsRequestedLot');
  expect(owner).toContain('void LoteAceptable() {}');
});

it('sends the lot RPC through the requesting user JWT and strips forged ownership', async () => {
  const connectionId = '11111111-1111-4111-8111-111111111111';
  const userRpc = vi.fn(async () => ({ connection: { lotSize: .05 } })), adminRpc = vi.fn();
  const handler = createLabsHandler({ authenticate: async () => ({ id: 'member', status: 'ACTIVE' }), userRpc, adminRpc });
  const response = await handler(new Request('https://fixture.invalid', { method: 'POST', headers: { Authorization: 'Bearer own-jwt', 'Content-Type': 'application/json' }, body: JSON.stringify({ action: 'set-lot-size', connectionId, lotSize: .05, userId: 'other' }) }));
  expect(response.status).toBe(202);
  expect(userRpc).toHaveBeenCalledWith('Bearer own-jwt', 'set_galaxy_lab_lot', { p_connection_id: connectionId, p_lot_size: .05 });
  expect(adminRpc).not.toHaveBeenCalled();
  for (const lotSize of [undefined, '', 0, -1, true, .123456789, Infinity]) expect(() => validateMemberInput({ action: 'set-lot-size', connectionId, lotSize })).toThrow('INVALID_LOT_SIZE');
  expect(validateMemberInput({ action: 'set-lot-size', connectionId, lotSize: null }).lotSize).toBeNull();
});

it('retains only bounded broker lot proof and rejects malformed capability reports', () => {
  const id = '11111111-1111-4111-8111-111111111111';
  const heartbeat = { login: '123456', server: 'Deriv-Demo', symbol: 'XAUUSD', mode: 0, period: 5, commandVersion: 1, positions: 0, orders: 0,
    initialized: true, connected: true, terminalTradeAllowed: true, mqlTradeAllowed: true, accountTradeAllowed: true, accountExpertAllowed: true, entryEnabled: true,
    lotControlVersion: 1, lotSize: .05, lotSizeValid: true, volumeMin: .01, volumeMax: 50, volumeStep: .01, password: 'discard' };
  const input = { action: 'worker-report', id, leaseToken: id, version: 1, status: 'active', messageCode: 'ACTIVE', heartbeat };
  expect(validateWorkerInput(input).heartbeat).toMatchObject({ lotSize: .05, lotControlVersion: 1, volumeStep: .01 });
  expect(validateWorkerInput(input).heartbeat).not.toHaveProperty('password');
  for (const changes of [{ lotControlVersion: true }, { lotSize: NaN }, { lotSize: '0.05' }, { volumeStep: -1 }, { lotSizeValid: 'yes' }]) {
    expect(() => validateWorkerInput({ ...input, heartbeat: { ...heartbeat, ...changes } })).toThrow('INVALID_REQUEST');
  }
});
