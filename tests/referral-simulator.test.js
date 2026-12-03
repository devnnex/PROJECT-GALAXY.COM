import { describe, expect, it } from 'vitest';
import {
  ROOT_ID, MAX_NODES, PAYMENTS, COMMISSION_COP, MIN_COMMISSION_COP,
  DEFAULT_COP_PER_USD, createScenario, simulateReferrals, addReferral,
  removeBranch, copToUsd,
} from '../src/services/referral-simulator';

const root = () => ({ id: ROOT_ID, parentId: null, name: 'A' });
const chain = length => {
  const nodes = [root()];
  for (let index = 1; index <= length; index += 1) nodes.push({ id: `p${index}`, parentId: nodes.at(-1).id, name: `Persona ${index}` });
  return nodes;
};
const amounts = event => event.allocations.map(allocation => allocation.amountCop);

describe('confirmed integer COP commission ledger', () => {
  it('allocates the confirmed A→B→C→D→E sequence exactly', () => {
    const result = simulateReferrals(createScenario('chain'));
    expect(result.events.map(amounts)).toEqual([
      [600_000], [300_000, 300_000], [300_000, 150_000, 150_000], [300_000, 150_000, 75_000, 75_000],
    ]);
    expect(result.events.map(event => event.allocations.map(item => item.userId))).toEqual([
      ['root'], ['b', 'root'], ['c', 'b', 'root'], ['d', 'c', 'b', 'root'],
    ]);
    expect(result.rootEventTotals.map(item => item.amountCop)).toEqual([600_000, 300_000, 150_000, 75_000]);
    expect(result.rootEarnedCop).toBe(1_125_000);
    expect(result.totalCop).toBe(2_400_000);
    expect(result.nodes.map(node => node.earnedCop)).toEqual([1_125_000, 525_000, 450_000, 300_000, 0]);
  });

  it('slides the four ancestors for F and G without smaller commissions or a global depth cutoff', () => {
    const result = simulateReferrals(chain(6));
    expect(result.events[4].allocations).toEqual([
      { userId: 'p4', amountCop: 300_000, distance: 1 },
      { userId: 'p3', amountCop: 150_000, distance: 2 },
      { userId: 'p2', amountCop: 75_000, distance: 3 },
      { userId: 'p1', amountCop: 75_000, distance: 4 },
    ]);
    expect(result.events[5].allocations.map(item => item.userId)).toEqual(['p5', 'p4', 'p3', 'p2']);
    expect(result.rootEarnedCop).toBe(1_125_000);
    expect(result.rootEventTotals).toHaveLength(4);
    expect(result.nodes.find(node => node.id === 'p1')).toMatchObject({ earnedCop: 600_000, totalDescendants: 5, eligibleDescendants: 4, cycleStage: 4 });
    expect(result.nodes.find(node => node.id === 'p2')).toMatchObject({ earnedCop: 600_000, cycleStage: 4 });
    expect(result.nodes.find(node => node.id === 'p3')).toMatchObject({ cycleStage: 3, remainingLevels: 1, cycleComplete: false });
  });

  it('has no commission event for the initial participant', () => {
    expect(simulateReferrals(createScenario('empty'))).toMatchObject({
      totalPeople: 1, totalCop: 0, rootEarnedCop: 0, events: [], rootEventTotals: [], branchSummaries: [],
      nodes: [{ earnedCop: 0, directs: 0, totalDescendants: 0, eligibleDescendants: 0, cycleStage: 0, remainingLevels: 4, cycleComplete: false }],
    });
  });

  it('keeps immutable payout rules and manual USD conversion outside all COP calculations', () => {
    expect(PAYMENTS).toEqual({ 1: [600_000], 2: [300_000, 300_000], 3: [300_000, 150_000, 150_000], 4: [300_000, 150_000, 75_000, 75_000] });
    expect(Object.isFrozen(PAYMENTS)).toBe(true);
    expect(Object.isFrozen(PAYMENTS[4])).toBe(true);
    expect(DEFAULT_COP_PER_USD).toBe(4_000);
    expect(copToUsd(600_000)).toBe(150);
    expect(copToUsd(75_000)).toBe(18.75);
    expect(copToUsd(1_125_000, 4_500)).toBe(250);
    for (const rate of [0, -1, Infinity, NaN, '4000']) expect(() => copToUsd(600_000, rate)).toThrow();
    for (const amount of [-1, 1.5, Infinity, '600000']) expect(() => copToUsd(amount)).toThrow();
    expect(simulateReferrals(chain(4)).rootEarnedCop).toBe(1_125_000);
  });
});

describe('independent branches and each participant’s four levels', () => {
  it('supports unlimited direct referrals by default, even when a participant has more than two', () => {
    let nodes = createScenario('empty');
    for (let index = 0; index < 8; index += 1) nodes = addReferral(nodes, ROOT_ID, { name: `Directo ${index}` });
    const result = simulateReferrals(nodes);
    expect(result.rootEarnedCop).toBe(8 * COMMISSION_COP);
    expect(result.nodes[0]).toMatchObject({ directs: 8, totalDescendants: 8, cycleStage: 1, remainingLevels: 3, cycleComplete: false });
    expect(result.branchSummaries).toHaveLength(8);
    expect(result.branchSummaries.every(branch => branch.cycleStage === 1 && branch.earnedCop === 600_000)).toBe(true);
    expect(() => simulateReferrals(nodes, { maxDirect: 2 })).toThrow(/límite/);
    expect(simulateReferrals(nodes, { maxDirect: Infinity })).toEqual(result);
  });

  it('reports partial and complete paths per direct branch without counting side branches as levels', () => {
    const result = simulateReferrals(createScenario('mixed'));
    expect(result.branchSummaries).toEqual([
      { id: 'b', name: 'B', earnedCop: 1_575_000, totalPeople: 7, depthReached: 5, cycleStage: 4, remainingLevels: 0, cycleComplete: true },
      { id: 'g', name: 'G', earnedCop: 1_200_000, totalPeople: 3, depthReached: 2, cycleStage: 2, remainingLevels: 2, cycleComplete: false },
    ]);
    expect(result.rootEarnedCop).toBe(2_775_000);
    expect(result.branchSummaries.reduce((total, branch) => total + branch.earnedCop, 0)).toBe(result.rootEarnedCop);
    expect(result.nodes.find(node => node.id === 'g')).toMatchObject({ directs: 2, totalDescendants: 2, cycleStage: 1, cycleComplete: false });
  });

  it('keeps five direct branches at different stages independent of each other', () => {
    const input = [root()];
    for (let length = 1; length <= 5; length += 1) {
      let sponsorId = ROOT_ID;
      for (let depth = 1; depth <= length; depth += 1) {
        const id = `branch${length}-${depth}`;
        input.push({ id, parentId: sponsorId, name: id });
        sponsorId = id;
      }
    }
    const result = simulateReferrals(input);
    expect(result.nodes[0].directs).toBe(5);
    expect(result.branchSummaries.map(branch => branch.earnedCop)).toEqual([600_000, 900_000, 1_050_000, 1_125_000, 1_125_000]);
    expect(result.branchSummaries.map(branch => branch.depthReached)).toEqual([1, 2, 3, 4, 5]);
    expect(result.branchSummaries.map(branch => branch.cycleStage)).toEqual([1, 2, 3, 4, 4]);
    expect(result.branchSummaries.map(branch => branch.remainingLevels)).toEqual([3, 2, 1, 0, 0]);
    expect(result.branchSummaries.map(branch => branch.cycleComplete)).toEqual([false, false, false, true, true]);
    expect(result.rootEarnedCop).toBe(4_800_000);
  });

  it('handles a full four-level binary example as one possible shape of the unlimited network', () => {
    const result = simulateReferrals(createScenario('balanced'));
    expect(result.totalPeople).toBe(31);
    expect(result.nodes[0]).toMatchObject({ directs: 2, totalDescendants: 30, eligibleDescendants: 30, cycleStage: 4 });
    expect(result.branchSummaries.map(branch => [branch.totalPeople, branch.cycleStage, branch.earnedCop])).toEqual([[15, 4, 2_400_000], [15, 4, 2_400_000]]);
    expect(result.rootEarnedCop).toBe(4_800_000);
    expect(result.totalCop).toBe(18_000_000);
    expect(simulateReferrals(createScenario('balanced'), { maxDirect: 2 })).toEqual(result);
  });
});

describe('replay, editing, determinism and conservation', () => {
  it('replays every exact prefix without future people, earnings or branches', () => {
    const input = createScenario('mixed');
    const complete = simulateReferrals(input);
    for (let visibleCount = 1; visibleCount <= input.length; visibleCount += 1) {
      const snapshot = simulateReferrals(input, { visibleCount });
      expect(snapshot).toEqual(simulateReferrals(input.slice(0, visibleCount)));
      expect(snapshot.events).toEqual(complete.events.slice(0, visibleCount - 1));
      expect(snapshot.totalPeople).toBe(visibleCount);
      expect(snapshot.totalCop).toBe((visibleCount - 1) * 600_000);
    }
  });

  it('does not mutate or retain mutable references to inputs and is deterministic', () => {
    const input = createScenario('mixed');
    const original = structuredClone(input);
    input.forEach(Object.freeze);
    Object.freeze(input);
    const first = simulateReferrals(input);
    expect(simulateReferrals(input)).toEqual(first);
    expect(input).toEqual(original);
    first.nodes[0].name = 'Changed';
    first.events[0].allocations[0].amountCop = 0;
    expect(input).toEqual(original);
    expect(simulateReferrals(input).rootEarnedCop).toBe(2_775_000);
    const added = addReferral(input, 'i', { name: 'Nuevo' });
    expect(added).toHaveLength(input.length + 1);
    expect(input).toEqual(original);
    expect(new Set(added.map(node => node.id)).size).toBe(added.length);
    expect(added.slice(0, input.length)).toEqual(original);
  });

  it('accepts unordered valid graphs and resolves sponsors before children for stable replay', () => {
    const input = chain(4).reverse();
    const result = simulateReferrals(input);
    expect(result).toEqual(simulateReferrals(chain(4)));
    for (let visibleCount = 1; visibleCount <= input.length; visibleCount += 1) {
      expect(simulateReferrals(input, { visibleCount })).toEqual(simulateReferrals(chain(4).slice(0, visibleCount)));
    }
  });

  it('removes the selected branch and descendants, preserving the other branch’s stable ids', () => {
    const original = createScenario('mixed');
    const remaining = removeBranch(original, 'b');
    expect(remaining.map(node => node.id)).toEqual(['root', 'g', 'h', 'i']);
    expect(original).toHaveLength(11);
    expect(simulateReferrals(remaining).rootEarnedCop).toBe(1_200_000);
    expect(removeBranch(original, 'f')).toHaveLength(10);
    expect(() => removeBranch(original, ROOT_ID)).toThrow(/raíz/);
    expect(() => removeBranch(original, 'missing')).toThrow(/existente/);
  });

  it('conserves exactly 600000 per event across many arbitrary mixed networks', () => {
    for (let seed = 1; seed <= 20; seed += 1) {
      let random = seed;
      const input = [root()];
      for (let index = 1; index < MAX_NODES; index += 1) {
        random = (random * 16_807) % 2_147_483_647;
        input.push({ id: `p${index}`, parentId: input[random % input.length].id, name: `P${index}` });
      }
      const result = simulateReferrals(input);
      expect(result.events).toHaveLength(MAX_NODES - 1);
      expect(result.nodes.reduce((sum, node) => sum + node.earnedCop, 0)).toBe(result.totalCop);
      expect(result.rootEventTotals.reduce((sum, event) => sum + event.amountCop, 0)).toBe(result.rootEarnedCop);
      expect(result.branchSummaries.reduce((sum, branch) => sum + branch.earnedCop, 0)).toBe(result.rootEarnedCop);
      for (const person of result.nodes) {
        const paidEvents = result.events.flatMap(event => event.allocations.filter(item => item.userId === person.id));
        expect(paidEvents.reduce((sum, item) => sum + item.amountCop, 0)).toBe(person.earnedCop);
        expect(paidEvents.length).toBe(person.eligibleDescendants);
      }
      for (const event of result.events) {
        expect(event.totalCop).toBe(COMMISSION_COP);
        expect(event.allocations.reduce((sum, item) => sum + item.amountCop, 0)).toBe(COMMISSION_COP);
        expect(amounts(event)).toEqual(PAYMENTS[event.allocations.length]);
        expect(event.allocations.length).toBeLessThanOrEqual(4);
        let ancestor = input.find(node => node.id === event.nodeId).parentId;
        event.allocations.forEach((allocation, index) => {
          expect(allocation.userId).toBe(ancestor);
          expect(allocation.distance).toBe(index + 1);
          expect(allocation.amountCop).toBeGreaterThanOrEqual(MIN_COMMISSION_COP);
          expect(Number.isSafeInteger(allocation.amountCop)).toBe(true);
          ancestor = input.find(node => node.id === ancestor).parentId;
        });
      }
    }
  });
});

describe('invalid graph and input rejection', () => {
  it.each([
    [null, /raíz/], [[], /raíz/], [[{ id: 'other', parentId: null, name: 'A' }], /raíz/],
    [[{ ...root(), parentId: 'missing' }], /raíz/],
    [[root(), root()], /repetir/],
    [[root(), { id: 'child', parentId: 'missing', name: 'B' }], /patrocinador/],
    [[root(), { id: 'child', parentId: 'child', name: 'B' }], /sí mismo/],
    [[root(), { id: 'b', parentId: 'c', name: 'B' }, { id: 'c', parentId: 'b', name: 'C' }], /ciclo/],
    [[root(), { id: 'b', parentId: null, name: 'B' }], /patrocinador/],
    [[root(), { id: '<svg>', parentId: ROOT_ID, name: 'B' }], /identificador/],
    [[root(), { id: 1, parentId: ROOT_ID, name: 'B' }], /identificador/],
    [[root(), { id: 'b', parentId: ROOT_ID, name: '  ' }], /nombre/],
  ])('rejects malformed networks (%#)', (input, error) => {
    expect(() => simulateReferrals(input)).toThrow(error);
  });

  it('enforces the global responsive diagram cap independently of the direct-referral rule', () => {
    const input = [root(), ...Array.from({ length: MAX_NODES - 1 }, (_, index) => ({ id: `p${index}`, parentId: ROOT_ID, name: `P${index}` }))];
    expect(simulateReferrals(input).nodes[0].directs).toBe(MAX_NODES - 1);
    expect(() => addReferral(input, ROOT_ID)).toThrow(/127/);
    expect(() => simulateReferrals([...input, { id: 'over', parentId: ROOT_ID, name: 'Extra' }])).toThrow(/127/);
  });

  it('validates the complete graph even when only replaying the root', () => {
    expect(() => simulateReferrals([root(), { id: 'bad', parentId: 'missing', name: 'B' }], { visibleCount: 1 })).toThrow(/patrocinador/);
  });

  it('validates replay steps, explicit direct limits and sponsor selection', () => {
    const input = createScenario('chain');
    for (const visibleCount of [0, -1, 1.5, 6, Infinity, '2']) expect(() => simulateReferrals(input, { visibleCount })).toThrow(/reproducción/);
    for (const maxDirect of [0, -1, 1.5, NaN, '2', null]) expect(() => simulateReferrals(input, { maxDirect })).toThrow(/límite/);
    expect(() => addReferral(input, 'missing')).toThrow(/patrocinador/);
    expect(() => addReferral(input, ROOT_ID, { name: '' })).toThrow(/nombre/);
    let binary = addReferral(createScenario('empty'), ROOT_ID, { maxDirect: 2 });
    binary = addReferral(binary, ROOT_ID, { maxDirect: 2 });
    expect(() => addReferral(binary, ROOT_ID, { maxDirect: 2 })).toThrow(/directos/);
    expect(() => createScenario('invalid')).toThrow(/escenario/);
  });
});
