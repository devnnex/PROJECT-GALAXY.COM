import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import ReferralSimulator, { formatSimulationMoney, parseSimulationRate } from '../src/components/ReferralSimulator';

describe('referral simulator display', () => {
  it('renders the exact A to E example, controls, and independent cycle semantics', () => {
    const html = renderToStaticMarkup(<ReferralSimulator />);
    expect(html).toContain('1.125.000');
    expect(html).toContain('Árbol <span>Binario</span>');
    expect(html).toContain('Simulación · no representa ingresos garantizados');
    expect(html).toContain('Directos múltiples');
    expect(html).toContain('Tramo de 4 niveles alcanzado');
    expect(html).toContain('Ramas del principal');
    expect(html).toContain('Reproducir simulación');
    expect(html).toContain('Paso anterior');
    expect(html).toContain('Paso siguiente');
    expect(html).not.toContain('Quitar persona y su rama');
    expect(html).not.toContain('NaN');
  });

  it('rewinds the visible state without leaking future earnings or members', () => {
    const html = renderToStaticMarkup(<ReferralSimulator initialStep={1} />);
    expect(html).not.toContain('1.125.000');
    expect(html).not.toContain('Persona E');
    expect(html).toContain('Tu red comienza aquí');
    expect(html).toContain('Aún no tiene personas en su red.');
    expect(html).toContain('Ve al último paso para editar la red.');
  });

  it('can start with an empty network that has no commission payout', () => {
    const html = renderToStaticMarkup(<ReferralSimulator initialPreset="empty" />);
    expect(html).toContain('Tu red comienza aquí');
    expect(html).toContain('Agregar persona');
    expect(html).not.toContain('rt-allocations');
    expect(html).not.toContain('class="rt-branches"');
    expect(html).toContain('aria-label="Reproducir simulación" disabled');
    expect(html).not.toContain('NaN');
  });

  it('shows reached and partial branch stages together in a mixed network', () => {
    const html = renderToStaticMarkup(<ReferralSimulator initialPreset="mixed" />);
    expect(html).toContain('Tramo de 4 niveles alcanzado');
    expect(html).toContain('Tramo parcial');
    expect(html).toContain('1.575.000');
    expect(html).toContain('1.200.000');
  });
});

describe('illustrative currency display', () => {
  it('accepts plain positive rates with decimal separators', () => {
    expect(parseSimulationRate('4000')).toBe(4000);
    expect(parseSimulationRate(' 4100,50 ')).toBe(4100.5);
    expect(parseSimulationRate('4100.50')).toBe(4100.5);
  });

  it('rejects empty, nonfinite, ambiguous or excessive conversion rates', () => {
    for (const value of ['', ' ', '0', '-100', 'Infinity', 'NaN', '1e8', '4.000,50', '1000001', null, undefined]) {
      expect(parseSimulationRate(value)).toBeNull();
    }
  });

  it('preserves integer COP and clearly identifies illustrative USD', () => {
    expect(formatSimulationMoney(1125000)).toContain('1.125.000');
    expect(formatSimulationMoney(1125000, 'USD', 4000)).toBe('$281.25 USD');
    expect(formatSimulationMoney(75000, 'USD', 5000)).toBe('$15.00 USD');
    expect(formatSimulationMoney(Number.NaN)).not.toContain('NaN');
  });
});
