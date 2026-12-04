import { useEffect, useRef, useState } from 'react';
import { KeyRound, RefreshCw, ShieldCheck } from 'lucide-react';
import '../labs-credential-correction.css';

export default function LabsCredentialCorrection({ connection, busy, stale, onSubmit }) {
  const password = useRef(null);
  const [consent, setConsent] = useState(false), [realConsent, setRealConsent] = useState(false);
  useEffect(() => {
    setConsent(false); setRealConsent(false);
    const input = password.current; if (input) input.value = '';
    return () => { if (input) input.value = ''; };
  }, [connection.id, connection.login, connection.accountType]);
  const real = connection.accountType === 'real';
  const eligible = connection.status === 'error' && !connection.lastHeartbeatAt && connection.desiredState !== 'disconnected'
    && ['AUTH_FAILED', 'INITIALIZATION_FAILED'].includes(connection.messageCode);
  if (!eligible) return null;
  const submit = (event) => {
    event.preventDefault();
    if (busy || stale || !consent || real && !realConsent || !password.current.value) return;
    const secret = password.current.value; password.current.value = '';
    setConsent(false); setRealConsent(false);
    onSubmit({ password: secret, consent: true, realConsent: real && realConsent });
  };
  return <form className="gl-credential-correction" onSubmit={submit} autoComplete="off" aria-label="Corregir acceso de MT5">
    <div className="gl-credential-title"><KeyRound size={16} /><h3>Verifica tu acceso de MT5</h3></div>
    <p>Comprueba la cuenta <strong>{connection.login}</strong> y el servidor <strong>{real ? 'DerivSVG-Server' : 'Deriv-Demo'}</strong>. Puedes volver a introducir su contraseña de trading.</p>
    <label>Contraseña de trading correcta<input ref={password} name="newTradingPassword" type="password" maxLength={256} required autoComplete="off" disabled={busy || stale} placeholder="Introduce la contraseña de esta cuenta MT5" /></label>
    <label className="gl-consent"><input type="checkbox" checked={consent} onChange={(event) => setConsent(event.target.checked)} required disabled={busy || stale} /><span>Autorizo revalidar el acceso y ejecutar el bot cuando se confirme la conexión.</span></label>
    {real && <label className="gl-consent gl-real-consent"><input type="checkbox" checked={realConsent} onChange={(event) => setRealConsent(event.target.checked)} required disabled={busy || stale} /><span>Confirmo que autorizo operaciones con <strong>dinero real</strong> en esta cuenta, con riesgo de pérdida.</span></label>}
    <button type="submit" className="gl-primary-action" disabled={busy || stale || !consent || real && !realConsent}><RefreshCw size={15} />{busy ? 'Enviando corrección…' : 'Revalidar acceso'}</button>
    <small><ShieldCheck size={13} />El bot seguirá sin mostrarse activo hasta la confirmación de MT5. Si el número o el tipo de cuenta son incorrectos, desconecta esta conexión y registra los datos correctos.</small>
  </form>;
}
