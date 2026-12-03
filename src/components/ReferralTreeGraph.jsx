import { useEffect, useMemo, useRef } from 'react';

export function layoutReferralTree(nodes) {
  if (!Array.isArray(nodes) || !nodes.length) return { nodes: [], links: [], width: 640, height: 280 };
  const byId = new Map(nodes.map((node) => [node.id, { ...node, children: [] }]));
  const roots = [];
  for (const node of byId.values()) {
    const parent = byId.get(node.parentId);
    if (parent && parent !== node) parent.children.push(node);
    else roots.push(node);
  }
  const placed = [], links = [], seen = new Set();
  let leaf = 0, maximumDepth = 0;
  const visit = (node, depth) => {
    if (seen.has(node.id) || depth > 100) return null;
    seen.add(node.id);
    const children = node.children.map((child) => visit(child, depth + 1)).filter(Boolean);
    const x = children.length ? (children[0].x + children[children.length - 1].x) / 2 : 112 + leaf++ * 220;
    const point = { ...node, x, y: 64 + depth * 148 };
    maximumDepth = Math.max(maximumDepth, depth);
    placed.push(point);
    for (const child of children) links.push({ from: point, to: child });
    return point;
  };
  roots.forEach((node) => visit(node, 0));
  const width = Math.max(640, leaf * 220 + 4), shift = (width - (leaf * 220 + 4)) / 2;
  placed.forEach((node) => { node.x += shift; });
  return { nodes: placed, links, width, height: Math.max(280, maximumDepth * 148 + 160) };
}

export default function ReferralTreeGraph({ nodes, selectedId, onSelect, formatMoney, highlightedIds = [], zoom = 1 }) {
  const graph = useMemo(() => layoutReferralTree(nodes), [nodes]);
  const viewport = useRef(null);
  useEffect(() => {
    const node = graph.nodes.find((person) => person.id === selectedId);
    if (!node || !viewport.current) return;
    const element = viewport.current;
    const center = () => element.scrollTo({ left: Math.max(0, node.x * zoom - element.clientWidth / 2), top: Math.max(0, node.y * zoom - element.clientHeight / 2), behavior: 'auto' });
    center();
    if (typeof ResizeObserver !== 'undefined') {
      const observer = new ResizeObserver(center);
      observer.observe(element);
      return () => observer.disconnect();
    }
    window.addEventListener('resize', center);
    return () => window.removeEventListener('resize', center);
  }, [selectedId, zoom, graph.width, graph.height]);
  const highlighted = new Set(highlightedIds);
  return <div ref={viewport} className="rt-graph-scroll" tabIndex={0} role="region" aria-label="Árbol de referidos de la simulación. Desplázate para explorar la red.">
    <svg className="rt-tree-svg" width={graph.width * zoom} height={graph.height * zoom} viewBox={`0 0 ${graph.width} ${graph.height}`} aria-label="Red de personas simuladas">
      <g className="rt-tree-links" aria-hidden="true">{graph.links.map(({ from, to }) => <path key={`${from.id}-${to.id}`} className={highlighted.has(to.id) ? 'rt-link-highlight' : ''} d={`M${from.x} ${from.y + 42} C${from.x} ${from.y + 96},${to.x} ${to.y - 76},${to.x} ${to.y - 40}`} />)}</g>
      {graph.nodes.map((node) => <g key={node.id} data-node-id={node.id} className={`rt-person ${selectedId === node.id ? 'rt-person-selected' : ''} ${highlighted.has(node.id) ? 'rt-person-highlight' : ''}`} transform={`translate(${node.x - 94},${node.y - 40})`} role="button" tabIndex={0} aria-label={`${node.name}. Comisión acumulada: ${formatMoney(node.earnedCop || 0)}`} aria-pressed={selectedId === node.id} onClick={() => onSelect(node.id)} onKeyDown={(event) => { if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); onSelect(node.id); } }}>
        <title>{node.name} · {formatMoney(node.earnedCop || 0)}</title>
        <rect className="rt-person-surface" width="188" height="84" rx="16" />
        <circle className="rt-person-avatar" cx="29" cy="28" r="13" />
        <text className="rt-person-initial" x="29" y="32" textAnchor="middle">{String(node.name).slice(0, 1).toUpperCase()}</text>
        <text className="rt-person-name" x="51" y="31">{String(node.name).slice(0, 17)}</text>
        <text className="rt-person-earned" x="17" y="62">{formatMoney(node.earnedCop || 0)}</text>
        <circle className="rt-person-status" cx="170" cy="18" r="3" />
      </g>)}
    </svg>
  </div>;
}
