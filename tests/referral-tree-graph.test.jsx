import { expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import ReferralTreeGraph, { layoutReferralTree } from '../src/components/ReferralTreeGraph';

const nodes = [{ id: 'a', parentId: null, name: 'Principal', earnedCop: 600000 }, { id: 'b', parentId: 'a', name: 'Persona B', earnedCop: 0 }, { id: 'c', parentId: 'a', name: 'Persona C', earnedCop: 0 }];
it('positions direct referrals below their sponsor without overlapping siblings', () => {
  const graph = layoutReferralTree(nodes);
  const find = (id) => graph.nodes.find((node) => node.id === id);
  expect(find('b').y).toBeGreaterThan(find('a').y);
  expect(find('c').x - find('b').x).toBeGreaterThan(188);
  expect(find('a').x).toBe((find('b').x + find('c').x) / 2);
  expect(graph.links).toHaveLength(2);
});
it('keeps a single node centered and renders selectable money labels', () => {
  const graph = layoutReferralTree(nodes.slice(0, 1));
  expect(graph.nodes[0].x).toBe(graph.width / 2);
  const html = renderToStaticMarkup(<ReferralTreeGraph nodes={nodes} selectedId="a" onSelect={() => {}} formatMoney={(value) => `${value} COP`} />);
  expect(html).toContain('600000 COP');
  expect(html).toContain('aria-pressed="true"');
  expect(html).toContain('tabindex="0"');
  expect(html).toContain('Persona B');
});
