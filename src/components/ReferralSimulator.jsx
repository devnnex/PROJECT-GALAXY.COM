import { useEffect, useMemo, useState } from 'react';
import { ArrowDown, ArrowRight, Check, ChevronLeft, ChevronRight, GitBranch, Pause, Play, Plus, RotateCcw, SkipBack, SkipForward, Sparkles, Trash2, Users, ZoomIn, ZoomOut } from 'lucide-react';
import ReferralTreeGraph from './ReferralTreeGraph';
import { createScenario, simulateReferrals, addReferral, removeBranch, MAX_NODES, DEFAULT_COP_PER_USD, COMMISSION_COP, PAYMENTS, copToUsd } from '../services/referral-simulator';
import '../referral-simulator.css';

const PRESETS = [
  { id: 'chain', name: 'Una rama', detail: 'Sigue cada nivel' },
  { id: 'balanced', name: 'Dos ramas', detail: 'Explora 4 niveles' },
  { id: 'mixed', name: 'Red mixta', detail: 'Ramas y avances distintos' },
  { id: 'empty', name: 'Desde cero', detail: 'Construye tu escenario' },
];
const copFormatter = new Intl.NumberFormat('es-CO', { style: 'currency', currency: 'COP', maximumFractionDigits: 0 });
const usdFormatter = new Intl.NumberFormat('en-US', { style: 'currency', currency: 'USD', minimumFractionDigits: 2, maximumFractionDigits: 2 });

export function parseSimulationRate(value) {
  if (typeof value !== 'string' && typeof value !== 'number') return null;
  const normalized = String(value).trim();
  if (!/^\d+(?:[.,]\d+)?$/.test(normalized)) return null;
  const rate = Number(normalized.replace(',', '.'));
  return Number.isFinite(rate) && rate >= 1 && rate <= 1000000 ? rate : null;
}

export function formatSimulationMoney(amount, currency = 'COP', rate = DEFAULT_COP_PER_USD) {
  const safeAmount = Number.isFinite(amount) ? amount : 0;
  return currency === 'USD' ? `${usdFormatter.format(copToUsd(safeAmount, rate))} USD` : `${copFormatter.format(safeAmount)} COP`;
}

function Money({ amount, currency, rate, className = '' }) {
  return <span className={`rt-money ${className}`}><strong>{formatSimulationMoney(amount, currency === 'USD' ? 'USD' : 'COP', rate)}</strong>{currency === 'both' && <small>{formatSimulationMoney(amount, 'USD', rate)}</small>}</span>;
}

export default function ReferralSimulator({ initialPreset = 'chain', initialStep } = {}) {
  const [scenario, setScenario] = useState(() => createScenario(initialPreset));
  const [preset, setPreset] = useState(initialPreset);
  const [visibleCount, setVisibleCount] = useState(() => Math.max(1, Math.min(initialStep ?? scenario.length, scenario.length)));
  const [selectedId, setSelectedId] = useState(() => scenario[0].id);
  const [playing, setPlaying] = useState(false);
  const [currency, setCurrency] = useState('COP');
  const [rateInput, setRateInput] = useState(String(DEFAULT_COP_PER_USD));
  const [zoom, setZoom] = useState(0.9);
  const [newName, setNewName] = useState('');
  const [error, setError] = useState('');
  const [tableExpanded, setTableExpanded] = useState(false);
  const parsedRate = parseSimulationRate(rateInput);
  const rate = parsedRate ?? DEFAULT_COP_PER_USD;
  const snapshot = useMemo(() => simulateReferrals(scenario, { visibleCount }), [scenario, visibleCount]);
  const selected = snapshot.nodes.find((node) => node.id === selectedId) || snapshot.nodes[0];
  const root = snapshot.nodes[0];
  const currentEvent = snapshot.events.at(-1);
  const eventPerson = snapshot.nodes.find((node) => node.id === currentEvent?.nodeId);
  const selectedSponsor = snapshot.nodes.find((node) => node.id === selected.parentId);
  const selectedEvents = snapshot.events.filter((event) => event.allocations.some((allocation) => allocation.userId === selected.id));
  const finalStep = visibleCount === scenario.length;
  const highlightedIds = currentEvent ? [currentEvent.nodeId, ...currentEvent.allocations.map((allocation) => allocation.userId)] : [];
  const graphMoney = (amount) => formatSimulationMoney(amount, currency === 'USD' ? 'USD' : 'COP', rate);

  useEffect(() => {
    if (!playing) return undefined;
    if (visibleCount >= scenario.length) { setPlaying(false); return undefined; }
    const timer = setTimeout(() => setVisibleCount((value) => Math.min(value + 1, scenario.length)), 1400);
    return () => clearTimeout(timer);
  }, [playing, visibleCount, scenario.length]);

  useEffect(() => {
    if (!snapshot.nodes.some((node) => node.id === selectedId)) setSelectedId(snapshot.nodes[0].id);
  }, [snapshot.nodes, selectedId]);

  const changeStep = (count) => { setPlaying(false); setVisibleCount(count); setError(''); };
  const loadPreset = (id) => {
    const next = createScenario(id);
    setPlaying(false); setScenario(next); setPreset(id); setVisibleCount(next.length);
    setSelectedId(next[0].id); setError(''); setNewName('');
  };
  const addPerson = (event) => {
    event.preventDefault();
    try {
      const next = addReferral(scenario, selected.id, { name: newName.trim() || undefined });
      setPlaying(false); setScenario(next); setVisibleCount(next.length); setPreset('custom'); setNewName(''); setError('');
    } catch (cause) { setError(cause.message || 'No se pudo agregar la persona.'); }
  };
  const deleteBranch = () => {
    try {
      const next = removeBranch(scenario, selected.id);
      setPlaying(false); setScenario(next); setVisibleCount(next.length); setSelectedId(selected.parentId || next[0].id); setPreset('custom'); setError('');
    } catch (cause) { setError(cause.message || 'No se pudo quitar la rama.'); }
  };

  return <section className="rt-page" aria-labelledby="rt-title">
    <header className="rt-page-header">
      <div><p className="rt-eyebrow"><GitBranch size={14} /> EXPLORA TU RED</p><h1 id="rt-title">Árbol <span>Binario</span></h1><p className="rt-intro">Visualiza cómo crece cada rama y cómo se distribuye cada comisión.</p></div>
      <span className="rt-simulation-badge"><span /> Simulación · no representa ingresos garantizados</span>
    </header>

    <div className="rt-topline">
      <article className="rt-hero-card"><div className="rt-hero-orbit" aria-hidden="true"><GitBranch /></div><p><span className="rt-live-dot" /> COMISIÓN DEL PRINCIPAL</p><Money amount={snapshot.rootEarnedCop} currency={currency} rate={rate} className="rt-hero-amount" /><span className="rt-hero-caption">Cada persona tiene su propio recorrido de 4 niveles.</span></article>
      <article className="rt-stat"><span><Users size={16} /> Personas en la red</span><strong>{snapshot.totalPeople}<small> / {scenario.length}</small></strong><p>{Math.max(0, snapshot.totalPeople - 1)} incorporaciones visibles</p></article>
      <article className="rt-stat"><span><Sparkles size={16} /> Total distribuido</span><Money amount={snapshot.totalCop} currency={currency} rate={rate} /><p>Entre todos los participantes</p></article>
    </div>

    <div className="rt-config-row"><div className="rt-presets" role="group" aria-label="Escenarios de simulación">{PRESETS.map((item) => <button key={item.id} type="button" aria-pressed={preset === item.id} className={preset === item.id ? 'active' : ''} onClick={() => loadPreset(item.id)}><GitBranch size={15} /><span>{item.name}<small>{item.detail}</small></span></button>)}</div>
      <div className="rt-currency"><div className="rt-segment" role="group" aria-label="Moneda de visualización">{[['COP', 'COP'], ['USD', 'USD'], ['both', 'Ambas']].map(([value, label]) => <button key={value} type="button" aria-pressed={currency === value} className={currency === value ? 'active' : ''} onClick={() => setCurrency(value)}>{label}</button>)}</div>{currency !== 'COP' && <label className="rt-rate">Tasa de simulación · COP por USD<input aria-label="Tasa de simulación, COP por USD" type="text" inputMode="decimal" value={rateInput} aria-invalid={!parsedRate} aria-describedby={!parsedRate ? 'rt-rate-error' : undefined} onChange={(event) => setRateInput(event.target.value)} /></label>}{currency !== 'COP' && <small className="rt-rate-note">Tasa manual ilustrativa; sin cotización en vivo.</small>}{currency !== 'COP' && !parsedRate && <small id="rt-rate-error" className="rt-form-error">Ingresa una tasa entre 1 y 1.000.000. Se muestra la tasa base de 4.000.</small>}</div>
    </div>

    <div className="rt-workspace">
      <article className="rt-network-card">
        <div className="rt-card-heading"><div><h2>Tu red, paso a paso</h2><p>Directos múltiples · reparto hasta 4 niveles</p></div><div className="rt-zoom"><button type="button" aria-label="Alejar árbol" disabled={zoom <= 0.65} onClick={() => setZoom((value) => Math.max(0.65, +(value - 0.1).toFixed(2)))}><ZoomOut size={16} /></button><span>{Math.round(zoom * 100)}%</span><button type="button" aria-label="Acercar árbol" disabled={zoom >= 1.25} onClick={() => setZoom((value) => Math.min(1.25, +(value + 0.1).toFixed(2)))}><ZoomIn size={16} /></button></div></div>
        <div className="rt-graph-key"><span><i /> Selecciona una persona para explorar</span><span className="rt-key-payout"><i /> Reparto del último ingreso</span></div>
        <ReferralTreeGraph nodes={snapshot.nodes} selectedId={selected.id} onSelect={setSelectedId} formatMoney={graphMoney} highlightedIds={highlightedIds} zoom={zoom} />
        {currency === 'both' && <p className="rt-graph-unit">Árbol en COP · equivalencia en USD en los detalles</p>}
        <div className="rt-playback"><div className="rt-playback-top"><span><span className="rt-live-dot" /> LÍNEA DE TIEMPO</span><strong>Paso {visibleCount - 1} <small>de {scenario.length - 1}</small></strong></div><input className="rt-timeline" type="range" aria-label="Paso de la simulación" min="1" max={Math.max(2, scenario.length)} value={visibleCount} disabled={scenario.length === 1} onChange={(event) => changeStep(Math.min(Number(event.target.value), scenario.length))} style={{ '--rt-progress': `${scenario.length > 1 ? ((visibleCount - 1) / (scenario.length - 1)) * 100 : 0}%` }} /><div className="rt-playback-controls"><div><button type="button" aria-label="Ir al inicio" disabled={visibleCount === 1} onClick={() => changeStep(1)}><SkipBack size={16} /></button><button type="button" aria-label="Paso anterior" disabled={visibleCount === 1} onClick={() => changeStep(Math.max(1, visibleCount - 1))}><ChevronLeft size={18} /></button><button type="button" className="rt-play-button" aria-label={playing ? 'Pausar simulación' : 'Reproducir simulación'} disabled={finalStep && !playing} onClick={() => setPlaying((value) => !value)}>{playing ? <Pause size={16} /> : <Play size={16} />}{playing ? 'Pausar' : 'Reproducir'}</button><button type="button" aria-label="Paso siguiente" disabled={finalStep} onClick={() => changeStep(Math.min(scenario.length, visibleCount + 1))}><ChevronRight size={18} /></button><button type="button" aria-label="Ir al final" disabled={finalStep} onClick={() => changeStep(scenario.length)}><SkipForward size={16} /></button></div><button type="button" className="rt-restart" disabled={scenario.length === 1} onClick={() => changeStep(1)}><RotateCcw size={13} /> Reiniciar pasos</button></div></div>
        <div className="rt-event" aria-live="polite"><div className="rt-event-title"><span className="rt-step-icon"><Plus size={15} /></span><div><small>ÚLTIMA INCORPORACIÓN</small><strong>{eventPerson ? eventPerson.name : 'Tu red comienza aquí'}</strong></div>{currentEvent && <Money amount={currentEvent.totalCop} currency={currency} rate={rate} />}</div>{currentEvent ? <div className="rt-allocations">{currentEvent.allocations.map((allocation) => <div key={allocation.userId}><span><ArrowRight size={13} />{snapshot.nodes.find((node) => node.id === allocation.userId)?.name}<small>Nivel {allocation.distance}</small></span><Money amount={allocation.amountCop} currency={currency} rate={rate} /></div>)}</div> : <p>Agrega la primera persona o elige un escenario para ver el reparto.</p>}</div>
        {snapshot.branchSummaries.length > 0 && <section className="rt-branches" aria-label="Ramas del principal"><div className="rt-branches-heading"><h3>Ramas del principal</h3><span>Comisión y niveles desde el principal</span></div><div className="rt-branches-list">{snapshot.branchSummaries.map((branch) => <button key={branch.id} type="button" className={selected.id === branch.id ? 'selected' : ''} onClick={() => setSelectedId(branch.id)}><span><GitBranch size={13} /><strong>{branch.name}</strong><small>{branch.cycleStage}/4 niveles</small></span><Money amount={branch.earnedCop} currency={currency} rate={rate} /><span className={`rt-branch-status ${branch.cycleStage === 4 ? 'reached' : ''}`}>{branch.cycleStage === 4 ? <Check size={11} /> : <span className="rt-branch-dot" />}{branch.cycleStage === 4 ? 'Tramo de 4 niveles alcanzado' : 'Tramo parcial'}</span></button>)}</div></section>}
      </article>

      <aside className="rt-inspector" aria-label="Detalle de la persona seleccionada"><div className="rt-selected-heading"><span className="rt-avatar">{selected.name.slice(0, 1)}</span><div><small>PERSONA SELECCIONADA</small><h2>{selected.name}</h2><p>{selectedSponsor ? `Invitada por ${selectedSponsor.name}` : 'Principal de la simulación'}</p></div></div><div className="rt-selected-earnings"><span>Comisión acumulada</span><Money amount={selected.earnedCop} currency={currency} rate={rate} /></div><div className="rt-person-stats"><span><strong>{selected.directs}</strong>Directos</span><span><strong>{selected.totalDescendants}</strong>En su red</span><span><strong>{selected.cycleStage}/4</strong>Niveles</span></div><div className="rt-cycle"><div><strong>Su recorrido</strong><span>{selected.cycleStage}/4 niveles</span></div><div className="rt-cycle-steps">{[1, 2, 3, 4].map((level) => <span key={level} className={level <= selected.cycleStage ? 'reached' : ''}>{level <= selected.cycleStage ? <Check size={13} /> : level}</span>)}</div><p>{selected.cycleStage === 4 ? 'Tramo de 4 niveles alcanzado' : selected.cycleStage === 0 ? 'Aún no tiene personas en su red.' : `Su rama más profunda ha alcanzado ${selected.cycleStage} ${selected.cycleStage === 1 ? 'nivel' : 'niveles'}.`}</p></div>
        <form className="rt-add-form" onSubmit={addPerson}><h3>Haz crecer esta rama</h3><p>Agrega un directo de {selected.name}.</p><label>Nombre de la persona <small>opcional</small><input type="text" maxLength={32} placeholder="Nombre automático" value={newName} onChange={(event) => setNewName(event.target.value)} disabled={!finalStep || scenario.length >= MAX_NODES} /></label><button className="rt-add-button" type="submit" disabled={!finalStep || scenario.length >= MAX_NODES}><Plus size={16} /> Agregar persona</button>{!finalStep && <div className="rt-edit-note">Ve al último paso para editar la red.<button type="button" onClick={() => changeStep(scenario.length)}>Ir al final <ArrowRight size={12} /></button></div>}{scenario.length >= MAX_NODES && <p className="rt-edit-note">Escenario de {MAX_NODES} personas alcanzado.</p>}{error && <p className="rt-form-error" role="alert">{error}</p>}{selected.id !== root.id && <button className="rt-remove-button" type="button" disabled={!finalStep} onClick={deleteBranch}><Trash2 size={13} /> Quitar persona y su rama</button>}</form>
        <div className="rt-received"><h3>Comisiones recibidas <span>{selectedEvents.length}</span></h3>{selectedEvents.length ? <div className="rt-received-list">{selectedEvents.slice().reverse().map((event) => { const allocation = event.allocations.find((item) => item.userId === selected.id); return <div key={event.id}><span>{snapshot.nodes.find((node) => node.id === event.nodeId)?.name}<small>Nivel {allocation.distance}</small></span><Money amount={allocation.amountCop} currency={currency} rate={rate} /></div>; })}</div> : <p>Las incorporaciones de su red aparecerán aquí.</p>}</div>
      </aside>
    </div>

    <section className="rt-rules" aria-labelledby="rt-rules-title"><div><p className="rt-eyebrow">EL REPARTO, CON CLARIDAD</p><h2 id="rt-rules-title">Cada ingreso distribuye <span>{graphMoney(COMMISSION_COP)}</span></h2><p>Del invitador directo hacia arriba. Después del cuarto nivel, la persona más lejana deja de participar en ese ingreso.</p></div><div className="rt-rule-grid">{Object.values(PAYMENTS).map((amounts, index) => <article key={index}><span>{index + 1}{index === 3 ? '+' : ''} {index === 0 ? 'ancestro' : 'ancestros'}</span><div>{amounts.map((amount, level) => <span key={level}><small>N{level + 1}</small><strong>{graphMoney(amount)}</strong></span>)}</div></article>)}</div></section>

    <section className="rt-table-card"><button type="button" className="rt-table-toggle" aria-expanded={tableExpanded} onClick={() => setTableExpanded((value) => !value)}><span><Users size={18} /><span><strong>Resumen por persona</strong><small>{snapshot.totalPeople} personas · comisiones del paso actual</small></span></span><span>{tableExpanded ? 'Ocultar' : 'Ver detalle'}<ArrowDown size={16} className={tableExpanded ? 'expanded' : ''} /></span></button>{tableExpanded && <div className="rt-table-scroll"><table><thead><tr><th>Persona</th><th>Invitada por</th><th>Directos</th><th>Niveles</th><th>Comisión acumulada</th></tr></thead><tbody>{snapshot.nodes.map((person) => <tr key={person.id} className={selected.id === person.id ? 'selected' : ''}><td><button type="button" onClick={() => setSelectedId(person.id)}>{person.name}</button></td><td>{snapshot.nodes.find((node) => node.id === person.parentId)?.name || 'Principal'}</td><td>{person.directs}</td><td>{person.cycleStage}/4</td><td><Money amount={person.earnedCop} currency={currency} rate={rate} /></td></tr>)}</tbody></table></div>}</section>
    <footer className="rt-footer"><span><GitBranch size={13} /> Un escenario para explorar, a tu ritmo.</span><button type="button" onClick={() => loadPreset('empty')}><RotateCcw size={13} /> Limpiar simulación</button></footer>
  </section>;
}
