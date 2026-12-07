import { ShieldCheck } from 'lucide-react';
import '../galaxy-labs-real-risk.css';

export default function LabsRealRiskRules({ connection, preview = false, fresh = false }) {
  if (!preview && connection?.accountType !== 'real') return null;
  const currency = connection?.accountCurrency;
  const confirmed = !preview && fresh && connection?.riskPolicyVersion === 2 && connection.realUsdRiskPolicy === true && currency === 'USD';
  const otherCurrency = !preview && currency && currency !== 'USD';
  const minimum = confirmed && Number.isFinite(connection.realMinimumCapital) && connection.realMinimumCapital > 0 ? connection.realMinimumCapital : null;
  const minimumText = minimum === null ? 'Dinámico' : `US$${minimum.toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2})}`;
  return <aside className="gl-real-risk-rules" aria-label="Reglas de riesgo de la cuenta real">
    <div className="gl-real-risk-heading"><ShieldCheck size={15} /><strong>Cuenta real · {currency || 'USD'}</strong></div>
    {otherCurrency ? <p>La política adaptativa USD es exclusiva de cuentas USD. Esta cuenta conserva la gestión de riesgo original en su moneda.</p> : <>
      <div className="gl-real-risk-values"><span><b>{minimumText}</b><small>Referencia para el volumen mínimo</small></span><span><b>1.10 ×</b><small>Pérdida estimada hasta el stop</small></span></div>
      <p>El capital requerido se calcula con el contrato real de MT5. Ejemplo: si 0.01 lotes y 10 USD de movimiento implican US$10 de pérdida al stop, se requieren US$11. Con una pérdida estimada de US$20, se requieren US$22.</p>
      <p>El bot puede reducir el lotaje hasta el mínimo válido del bróker. La apertura requiere señal, mercado disponible y margen suficiente, además de la comprobación final del bróker. Comisiones, deslizamiento o Stop Out pueden afectar el resultado.</p>
      {!preview && <span className={`gl-real-risk-state ${confirmed && connection.realCapitalReady ? 'ready' : ''}`} role="status">{!confirmed ? 'Reglas adaptativas pendientes de confirmación de MT5' : minimum === null ? 'Referencia de capital pendiente de cálculo' : connection.realCapitalReady ? 'Reglas adaptativas confirmadas por MT5' : 'Nuevas entradas en espera: capital o margen insuficiente para el mínimo'}</span>}
    </>}
  </aside>;
}
