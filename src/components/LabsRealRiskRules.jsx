import { ShieldCheck } from 'lucide-react';
import '../galaxy-labs-real-risk.css';

export default function LabsRealRiskRules({ connection, preview = false, fresh = false }) {
  if (!preview && connection?.accountType !== 'real') return null;
  const currency = connection?.accountCurrency;
  const confirmed = !preview && fresh && connection?.riskPolicyVersion === 1 && connection.realUsdRiskPolicy === true && currency === 'USD';
  const otherCurrency = !preview && currency && currency !== 'USD';
  return <aside className="gl-real-risk-rules" aria-label="Reglas de riesgo de la cuenta real">
    <div className="gl-real-risk-heading"><ShieldCheck size={15} /><strong>Cuenta real · {currency || 'USD'}</strong></div>
    {otherCurrency ? <p>El modo de US$40 / US$10 es exclusivo de cuentas USD. Esta cuenta conserva la gestión de riesgo original en su moneda.</p> : <>
      <div className="gl-real-risk-values"><span><b>US$40</b><small>Patrimonio mínimo por entrada</small></span><span><b>US$10</b><small>Pérdida estimada máxima al SL</small></span></div>
      <p>Una posición de XAUUSD a la vez. En US$40, un stop de US$10 equivale al 25% del capital. El cálculo no garantiza la pérdida final: costes y deslizamiento pueden aumentarla. La apertura requiere señal, mercado disponible y margen suficiente.</p>
      {!preview && <span className={`gl-real-risk-state ${confirmed && connection.realCapitalReady ? 'ready' : ''}`} role="status">{!confirmed ? 'Reglas pendientes de confirmación de MT5' : connection.realCapitalReady ? 'Reglas confirmadas por MT5' : 'Nuevas entradas en espera: patrimonio menor de US$40'}</span>}
    </>}
  </aside>;
}
