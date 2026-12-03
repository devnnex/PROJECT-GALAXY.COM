// Simulation only: COP are integer ledger amounts; no account or payment is touched.
export const ROOT_ID = 'root';
export const MAX_NODES = 127;
export const CYCLE_LEVELS = 4;
export const COMMISSION_COP = 600_000;
export const MIN_COMMISSION_COP = 75_000;
export const DEFAULT_COP_PER_USD = 4_000;
export const PAYMENTS = Object.freeze({
  1: Object.freeze([600_000]),
  2: Object.freeze([300_000, 300_000]),
  3: Object.freeze([300_000, 150_000, 150_000]),
  4: Object.freeze([300_000, 150_000, 75_000, 75_000]),
});

const validId = id => typeof id === 'string' && /^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$/.test(id);

function directLimit(value) {
  if (value === Infinity || value === 'unlimited') return Infinity;
  if (!Number.isSafeInteger(value) || value < 1) throw new Error('El límite de referidos directos debe ser un entero positivo o unlimited.');
  return value;
}

// Resolve unordered input stably: sponsors always enter before their referrals.
function orderedNodes(input, maxDirect) {
  if (!Array.isArray(input) || input.length === 0) throw new Error('La red debe incluir al participante raíz.');
  if (input.length > MAX_NODES) throw new Error(`El simulador admite hasta ${MAX_NODES} participantes.`);
  const limit = directLimit(maxDirect);
  const byId = new Map();
  const children = new Map();
  const nodes = input.map(node => {
    if (!node || typeof node !== 'object' || !validId(node.id)) throw new Error('Cada participante debe tener un identificador válido.');
    if (byId.has(node.id)) throw new Error('Los identificadores de participantes no se pueden repetir.');
    if (typeof node.name !== 'string' || !node.name.trim() || node.name.trim().length > 80) throw new Error('Cada participante necesita un nombre de 1 a 80 caracteres.');
    const copy = { id: node.id, parentId: node.parentId, name: node.name.trim() };
    byId.set(node.id, copy);
    children.set(node.id, []);
    return copy;
  });
  if (!byId.has(ROOT_ID) || byId.get(ROOT_ID).parentId !== null) throw new Error('La raíz debe tener id root y parentId null.');
  for (const node of nodes) {
    if (node.id === ROOT_ID) continue;
    if (node.parentId === node.id) throw new Error('Un participante no puede referirse a sí mismo.');
    if (!validId(node.parentId) || !byId.has(node.parentId)) throw new Error('Todos los referidos deben tener un patrocinador existente.');
    children.get(node.parentId).push(node.id);
    if (children.get(node.parentId).length > limit) throw new Error(`Un participante supera el límite de ${limit} referidos directos.`);
  }
  const ordered = [];
  const seen = new Set();
  while (ordered.length < nodes.length) {
    let progressed = false;
    for (const node of nodes) {
      if (!seen.has(node.id) && (node.id === ROOT_ID || seen.has(node.parentId))) {
        seen.add(node.id);
        ordered.push(node);
        progressed = true;
      }
    }
    if (!progressed) throw new Error('La red contiene un ciclo y no se puede simular.');
  }
  return ordered;
}

/** Replay a chronological enrollment prefix, including the initial root. */
export function simulateReferrals(input, { visibleCount = input?.length, maxDirect = 'unlimited' } = {}) {
  const ordered = orderedNodes(input, maxDirect);
  if (!Number.isSafeInteger(visibleCount) || visibleCount < 1 || visibleCount > ordered.length) throw new Error('El paso de reproducción debe incluir entre 1 y todos los participantes.');
  const nodes = ordered.slice(0, visibleCount).map(node => ({
    ...node, earnedCop: 0, depth: 0, directs: 0, totalDescendants: 0,
    eligibleDescendants: 0, cycleStage: 0, remainingLevels: CYCLE_LEVELS, cycleComplete: false,
  }));
  const byId = new Map(nodes.map(node => [node.id, node]));
  const events = [];
  const rootEventTotals = [];
  const branches = new Map();
  const branchFor = new Map();

  for (const node of nodes) {
    if (node.id === ROOT_ID) continue;
    const sponsor = byId.get(node.parentId);
    sponsor.directs += 1;
    node.depth = sponsor.depth + 1;
    const branchId = sponsor.id === ROOT_ID ? node.id : branchFor.get(sponsor.id);
    branchFor.set(node.id, branchId);
    if (!branches.has(branchId)) branches.set(branchId, {
      id: node.id, name: node.name, earnedCop: 0, totalPeople: 0,
      depthReached: 0, cycleStage: 0, remainingLevels: CYCLE_LEVELS, cycleComplete: false,
    });
    const branch = branches.get(branchId);
    branch.totalPeople += 1;
    branch.depthReached = Math.max(branch.depthReached, node.depth);
    // A stage is a reached generation along a path, not a count of people.
    branch.cycleStage = Math.min(CYCLE_LEVELS, branch.depthReached);
    branch.remainingLevels = CYCLE_LEVELS - branch.cycleStage;
    branch.cycleComplete = branch.cycleStage === CYCLE_LEVELS;

    const ancestors = [];
    let ancestor = sponsor;
    let distance = 1;
    while (ancestor) {
      ancestor.totalDescendants += 1;
      // Every participant has their own four generations, relative to themselves.
      ancestor.cycleStage = Math.min(CYCLE_LEVELS, Math.max(ancestor.cycleStage, distance));
      ancestor.remainingLevels = CYCLE_LEVELS - ancestor.cycleStage;
      ancestor.cycleComplete = ancestor.cycleStage === CYCLE_LEVELS;
      if (distance <= CYCLE_LEVELS) {
        ancestors.push(ancestor);
        ancestor.eligibleDescendants += 1;
      }
      ancestor = byId.get(ancestor.parentId);
      distance += 1;
    }
    const payments = PAYMENTS[ancestors.length];
    const allocations = ancestors.map((recipient, index) => {
      const amountCop = payments[index];
      recipient.earnedCop += amountCop;
      return { userId: recipient.id, amountCop, distance: index + 1 };
    });
    const event = { id: `join-${node.id}`, nodeId: node.id, sponsorId: sponsor.id, allocations, totalCop: COMMISSION_COP };
    events.push(event);
    const rootAllocation = allocations.find(allocation => allocation.userId === ROOT_ID);
    if (rootAllocation) {
      branch.earnedCop += rootAllocation.amountCop;
      rootEventTotals.push({ eventId: event.id, nodeId: node.id, amountCop: rootAllocation.amountCop, distance: rootAllocation.distance });
    }
  }
  return {
    nodes, events, rootEventTotals, branchSummaries: [...branches.values()],
    totalCop: events.length * COMMISSION_COP,
    rootEarnedCop: byId.get(ROOT_ID).earnedCop,
    totalPeople: nodes.length,
  };
}

/** Returns a new chronological network; existing ids and input stay untouched. */
export function addReferral(input, sponsorId, { name, maxDirect = 'unlimited' } = {}) {
  const nodes = orderedNodes(input, maxDirect);
  if (!nodes.some(node => node.id === sponsorId)) throw new Error('Selecciona un patrocinador existente.');
  if (nodes.length >= MAX_NODES) throw new Error(`El simulador admite hasta ${MAX_NODES} participantes.`);
  const limit = directLimit(maxDirect);
  if (nodes.filter(node => node.parentId === sponsorId).length >= limit) throw new Error(`Este participante ya tiene ${limit} referidos directos.`);
  const usedIds = new Set(nodes.map(node => node.id));
  let number = 1;
  while (usedIds.has(`member-${number}`)) number += 1;
  const node = { id: `member-${number}`, parentId: sponsorId, name: name ?? `Persona ${number}` };
  return orderedNodes([...nodes, node], maxDirect);
}

export function removeBranch(input, nodeId, { maxDirect = 'unlimited' } = {}) {
  const nodes = orderedNodes(input, maxDirect);
  if (nodeId === ROOT_ID) throw new Error('La raíz no se puede eliminar.');
  if (!nodes.some(node => node.id === nodeId)) throw new Error('Selecciona un participante existente.');
  const removed = new Set([nodeId]);
  for (const node of nodes) if (removed.has(node.parentId)) removed.add(node.id);
  return nodes.filter(node => !removed.has(node.id));
}

/** Manual illustrative conversion, never fetched or used in COP calculations. */
export function copToUsd(amountCop, copPerUsd = DEFAULT_COP_PER_USD) {
  if (!Number.isSafeInteger(amountCop) || amountCop < 0) throw new Error('El importe COP debe ser un entero no negativo.');
  if (!Number.isFinite(copPerUsd) || copPerUsd <= 0) throw new Error('La tasa manual debe ser mayor que cero.');
  return amountCop / copPerUsd;
}

export function createScenario(preset = 'chain') {
  const root = { id: ROOT_ID, parentId: null, name: 'Tú (A)' };
  if (preset === 'empty') return [root];
  if (preset === 'chain') {
    const nodes = [root];
    for (const letter of ['B', 'C', 'D', 'E']) nodes.push({ id: letter.toLowerCase(), parentId: nodes.at(-1).id, name: letter });
    return nodes;
  }
  if (preset === 'balanced') {
    const nodes = [root];
    for (let index = 0; index < 15; index += 1) {
      for (let child = 0; child < 2; child += 1) {
        const number = nodes.length;
        nodes.push({ id: `person-${number}`, parentId: nodes[index].id, name: `Persona ${number}` });
      }
    }
    return nodes;
  }
  if (preset === 'mixed') return [root,
    { id: 'b', parentId: ROOT_ID, name: 'B' },
    { id: 'c', parentId: 'b', name: 'C' },
    { id: 'd', parentId: 'c', name: 'D' },
    { id: 'e', parentId: 'd', name: 'E' },
    { id: 'f', parentId: 'e', name: 'F' },
    { id: 'g', parentId: ROOT_ID, name: 'G' },
    { id: 'h', parentId: 'g', name: 'H' },
    { id: 'i', parentId: 'g', name: 'I' },
    { id: 'j', parentId: 'b', name: 'J' },
    { id: 'k', parentId: 'j', name: 'K' },
  ];
  throw new Error('Selecciona un escenario existente.');
}
