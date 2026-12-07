import { lazy, Suspense, useEffect, useMemo, useRef, useState } from 'react';
import MobileNavigation from './components/MobileNavigation';
import { initialSection, isTelegramReturn } from './services/route-intent';
import {
  Activity, ArrowRight, Bell, Bookmark, Boxes, CalendarDays, Check, ChevronDown, CircleDollarSign,
  Clock3, Compass, Copy, CreditCard, Eye, EyeOff, Flag, Heart, Home, KeyRound, Languages, LayoutGrid, LockKeyhole,
  ImagePlus, LogOut, Menu, MessageCircle, Mic2, MoreHorizontal, Orbit, Package, Plus, Radio,
  Search, Send, Settings, ShieldCheck, ShoppingBag, Sparkles, Star, TrendingUp, User,
  Users, Video, Volume2, WalletCards, X, Zap, Trash2, FlaskConical, GitBranch,
} from 'lucide-react';
import { CONFIG } from './config';
import { api } from './services/api';
import { boundedBootstrap } from './services/app-bootstrap';
import { onOnlineUsersChange } from './services/supabase';
import { createPushEnrollment } from './services/push-enrollment';
import { setPwaMeetingState } from './services/pwa-updates';
import { feed, products } from './data';
import { manualPayment, PAYMENT_CONTACT_EMAIL, PAYMENT_NETWORKS } from './payment-config';
import NeuralCanvas from './components/NeuralCanvas';
import AuthGate from './components/AuthGate';
import { DeleteUserDialog, InvitationForm, WalletActivity } from './components/RegistrationManagement';
import ConstellationAvatar from './components/ConstellationAvatar';
import ProfilePhotoCropper from './components/ProfilePhotoCropper';
import AdminUserEditor from './components/AdminUserEditor';
import NotificationCenter from './components/NotificationCenter';
import { useNotificationInbox } from './services/use-notification-inbox';
import { watchVisibleResource } from './services/visible-refresh';
import { lockAppScroll } from './services/lock-app-scroll';
import { latestScannerBanner, scannerNoticeBatch } from './services/scanner-notices';
import { playScannerSound, resumeScannerSound } from './services/scanner-audio';
import { parseScannerNotice, selectScannerNoticeStrategy } from './services/scanner-presentation';
import { MembershipCheckoutModal, MembershipOrdersPage, MembershipProfileCard, ScannerCheckoutModal } from './components/MembershipExperience';
import { membershipForAvatar } from './membership-badges';
import lotajesImage from '../LOTAJES.jpeg';
import vipMembershipImage from '../Membresia-VIP.jpeg';

const GalaxyAssistant = lazy(() => import('./components/GalaxyAssistant'));
const GalaxyLabs = lazy(() => import('./components/GalaxyLabs'));
const ReferralSimulator = lazy(() => import('./components/ReferralSimulator'));
const MeetingStudio = lazy(() => import('./components/MeetingStudio'));
const CalendarPage = lazy(() => import('./components/CalendarPage'));
const ProfitCalendarPage = lazy(() => import('./components/ProfitCalendarPage'));
const GalaxyStore = lazy(() => import('./components/GalaxyStore'));
const ReportsPage = lazy(() => import('./components/ReportsPage'));
const DirectMessagesPage = lazy(() => import('./components/DirectMessagesPage'));
const BlackGalaxyTrade = lazy(() => import('./components/BlackGalaxyTrade'));
const ScannerNotice = lazy(() => import('./components/BlackGalaxyTrade').then(module => ({ default: module.ScannerNotice })));

function SectionLoading() { return <p className="section-loading" role="status">Cargando sección…</p>; }

const SCANNER_OWNER_EMAIL = 'elkin56ty@gmail.com';
const isScannerOwner = (user) => String(user?.email || '').trim().toLowerCase() === SCANNER_OWNER_EMAIL;
const isMeetingOwner = (user) => String(user?.email || '').trim().toLowerCase() === 'elkin56ty@gmail.com';
const catalogFor = () => products;

const navigation = [
  ['dashboard', 'Inicio', Home], ['black-trade', 'Black Galaxy Trade', TrendingUp], ['galaxy-labs', 'Galaxy Labs', FlaskConical], ['referral-tree', 'Árbol Binario', GitBranch], ['reports', 'Reportes', Flag], ['marketplace', 'Marketplace', ShoppingBag],
  ['store', 'Galaxy Store', ShoppingBag], ['meetings', 'Reuniones', Video], ['calendar', 'Calendario', CalendarDays], ['pnl', 'PNL / Profit', CircleDollarSign], ['messages', 'Mensajes', MessageCircle],
  ['wallet', 'Wallet', WalletCards], ['orders', 'Órdenes', Package], ['users', 'Usuarios', Users], ['profile', 'Perfil', User],
];
const memberNavigation = navigation.filter(([id]) => ['black-trade', 'galaxy-labs', 'referral-tree', 'reports', 'marketplace', 'store', 'meetings', 'calendar', 'pnl', 'messages', 'wallet', 'orders', 'profile'].includes(id));

const navigationEnglish = {
  dashboard: 'Home', 'galaxy-labs': 'Galaxy Labs', 'referral-tree': 'Referral Tree', reports: 'Reports', marketplace: 'Marketplace', store: 'Galaxy Store', meetings: 'Meetings',
  calendar: 'Calendar', pnl: 'PNL / Profit', messages: 'Messages', wallet: 'Wallet', orders: 'Orders', users: 'Users', profile: 'Profile',
};
const languageFor = (user) => user?.language === 'en' ? 'en' : 'es';

const membershipMarketplacePlans = [
  { code: 'MONTHLY', name: 'Órbita mensual', duration: '1 mes', price: 80, tone: 'violet', note: 'Acceso flexible' },
  { code: 'QUARTERLY', name: 'Nexo trimestral', duration: '3 meses', price: 250, tone: 'cyan', note: 'Ritmo continuo' },
  { code: 'SEMESTER', name: 'Horizonte semestral', duration: '6 meses', price: 499, tone: 'amber', note: 'Mayor continuidad' },
  { code: 'ANNUAL', name: 'Constelación anual', duration: '12 meses', price: 999, tone: 'platinum', note: 'Acceso anual' },
  { code: 'VIP_ANNUAL', name: 'Membresía VIP anual · 2 accesos', duration: 'Plan anual · 12 meses · 2 personas', price: 1500, tone: 'platinum', note: 'Acceso anual para ambos' },
];

function PromotionImageModal({ image, alt, onClose, className = '' }) {
  return <div className={`promotion-image-backdrop ${className}`} role="dialog" aria-modal="true" aria-label={alt}>
    <div className="promotion-image-modal">
      <img src={image} alt={alt} />
      <button className="promotion-image-close" type="button" onClick={onClose} aria-label="Cerrar"><X /></button>
    </div>
  </div>;
}

function Brand() { return <div className="brand"><span className="brand-mark"><Orbit /></span><span>{CONFIG.APP_NAME}</span></div>; }

function Toast({ item }) { return item && <div className={`toast ${item.kind || ''}`} role="status"><span className="toast-orbit"><Check /></span><div><strong>{item.kind === 'error' ? 'Revisa esta acción' : 'Sistema actualizado'}</strong><p>{item.message}</p></div></div>; }

function Landing({ onEnter }) {
  return <main className="landing">
    <NeuralCanvas />
    <nav className="landing-nav"><Brand /><div className="landing-links"><a href="#ecosystem">Metodología</a><a href="#principles">Disciplina</a><button className="nav-enter" onClick={onEnter}>Entrar <ArrowRight /></button></div></nav>
    <section className="hero">
      <div className="hero-kicker"><span /> XAUUSD · LIQUIDITY INTELLIGENCE</div>
      <h1>READ LIQUIDITY.<br /><em>TRADE THE KILL ZONE.</em></h1>
      <p>Operativas en vivo de lunes a viernes para estudiar el oro digital (XAUUSD), leer liquidez y preparar cada sesión con contexto profesional.</p>
      <div className="hero-actions"><button className="primary-button" onClick={onEnter}>Entrar al trading desk <ArrowRight /></button><a className="secondary-button" href="#ecosystem">Explorar metodología</a></div>
      <div className="hero-orbit" aria-hidden="true"><div className="orbit-ring ring-one" /><div className="orbit-ring ring-two" /><span className="orbit-core"><Orbit /></span><span className="satellite s1" /><span className="satellite s2" /></div>
      <div className="hero-proof"><span>01</span><p>Un plan.<br />Una ejecución consciente.</p><span className="proof-line" /><div><b>XAU</b><small>LIQUIDEZ<br />Y SESIONES</small></div></div>
    </section>
    <section className="ecosystem-section" id="ecosystem"><p className="eyebrow">THE XAUUSD WORKFLOW</p><h2>Operativa acompañada, lectura y disciplina en una misma sala.</h2><div className="ecosystem-grid">{[['SCAN', Users, 'Observa estructura, sesiones y contexto de XAUUSD de lunes a viernes.'], ['MAP', Sparkles, 'Marca pools de liquidez, rangos y niveles de interés con explicación.'], ['REPLAY', Radio, 'Revisa la narrativa del precio antes y después de cada operativa.'], ['MEET', Video, 'Participa en acompañamientos de London y New York en tiempo real.'], ['JOURNAL', TrendingUp, 'Documenta hipótesis, ejecución y aprendizaje operativo.'], ['EXECUTE', CircleDollarSign, 'Decisiones con gestión de riesgo; nunca promesas de rentabilidad.']].map(([name, Icon, text], i) => <article key={name}><span>0{i + 1}</span><Icon /><h3>{name}</h3><p>{text}</p></article>)}</div></section>
    <section className="principles" id="principles"><div><p className="eyebrow">BUILT FOR DISCIPLINE</p><h2>Liquidez primero.<br />Ejecución después.</h2></div><p>PROJECT GALAXY es un entorno educativo y colaborativo para análisis de XAUUSD. No ofrece asesoría financiera ni garantiza resultados; cada operación exige criterio y gestión de riesgo.</p></section>
    <footer><Brand /><p>Inteligencia de liquidez para XAUUSD.</p><span>© 2026 · XAUUSD EDITION</span></footer>
  </main>;
}

function Metric({ icon: Icon, label, value, note, tone }) { return <article className={`metric-card ${tone || ''}`}><div className="metric-head"><span>{label}</span><Icon /></div><strong>{value}</strong><small>{note}</small></article>; }

function Dashboard({ user, navigate, openProduct }) {
  const wallet = user.wallet || {}; const currency = wallet.currency || 'USDT'; const level = Number(user.level || 1); const xp = Number(user.xp || 0);
  const catalog = catalogFor(user); const vip = catalog.find((product) => product.id === 'membership_vip');
  const dashboardProducts = [vip, ...catalog.filter((product) => product.id !== 'membership_vip' && product.id !== 'membership_sessions')].filter(Boolean).slice(0, 3);
  return <div className="page-stack">
    <header className="page-header"><div><p className="eyebrow">XAUUSD COMMAND CENTER</p><h1>Bienvenido de vuelta, {user.name.split(' ')[0]}.</h1><p>Prepárate para las operativas en vivo y la próxima Kill Zone.</p></div><button className="primary-button compact" onClick={() => navigate('reports')}><Plus /> Crear reporte</button></header>
    <div className="metrics"><Metric icon={WalletCards} label="Balance disponible" value={`${Number(wallet.availableBalance || 0).toFixed(2)} ${currency}`} note="Disponible en tu cuenta" /><Metric icon={Activity} label="Nivel actual" value={level} note="Progreso verificado" tone="blue" /><Metric icon={Sparkles} label="XP acumulados" value={xp} note="Sin estimaciones locales" tone="rose" /></div>
    <div className="dashboard-grid"><section className="surface activity-panel"><div className="section-title"><div><p className="eyebrow">MARKET CONTEXT</p><h2>Bitácora de sesión</h2></div></div><EmptyState icon={Activity} title="Sin análisis registrados" text="Aquí aparecerán tus lecturas de estructura, liquidez y operativas de XAUUSD." /></section><section className="surface next-meeting"><div className="section-title"><div><p className="eyebrow">KILL ZONE</p><h2>Sala de análisis</h2></div><Video /></div><div className="meeting-art"><span className="pulse-ring" /><Orbit /></div><h3>Operativas en vivo</h3><p>Acompañamiento de lunes a viernes para estudiar XAUUSD antes de London o New York.</p><button className="primary-button" onClick={() => navigate('meetings')}>Abrir sesiones <ArrowRight /></button></section></div>
    <section><div className="section-title"><div><p className="eyebrow">TRADING TOOLKIT</p><h2>Herramientas para XAUUSD</h2></div><button className="text-button" onClick={() => navigate('marketplace')}>Marketplace <ArrowRight /></button></div><ProductGrid items={dashboardProducts} onOpen={openProduct} /></section>
  </div>;
}

function FeedPage({ toast }) {
  const [items, setItems] = useState(feed.map((item) => ({ ...item, liked: false, saved: false, reply: false })));
  const toggle = (id, key) => setItems(items.map((item) => item.id === id ? { ...item, [key]: !item[key], ...(key === 'liked' ? { likes: item.likes + (item.liked ? -1 : 1) } : {}) } : item));
  return <div className="feed-layout"><section><header className="page-header"><div><p className="eyebrow">XAUUSD MARKET PULSE</p><h1>Descubrir</h1><p>Contexto, sesiones y lecturas de liquidez compartidas por el desk.</p></div></header><div className="composer surface"><div className="avatar">XAU</div><button onClick={() => toast('El editor completo se habilitará con el módulo de almacenamiento configurado.', 'info')}>Comparte tu lectura de liquidez…</button><button className="icon-button" onClick={() => toast('El editor completo se habilitará con el módulo de almacenamiento configurado.', 'info')}><Plus /></button></div>{items.map((post) => <article className="post surface" key={post.id}><div className="post-head"><div className="avatar">{post.initials}</div><div><strong>{post.author}</strong><p>{post.handle} · {post.time}</p></div><button className="icon-button" onClick={() => toast('Las acciones de moderación se habilitan al conectar el backend.', 'info')}><MoreHorizontal /></button></div><span className="post-tag">{post.tag}</span><p className="post-copy">{post.text}</p><div className="post-visual"><div className="visual-grid" /><div className="visual-orbit"><Orbit /></div><span>{post.id === 1 ? 'XAUUSD / LIQUIDITY' : 'KILL ZONE / LONDON'}</span></div><div className="post-actions"><button className={post.liked ? 'liked' : ''} onClick={() => toggle(post.id, 'liked')}><Heart /> {post.likes}</button><button onClick={() => toggle(post.id, 'reply')}><MessageCircle /> {post.comments}</button><button onClick={() => navigator.clipboard?.writeText(location.href).then(() => toast('Enlace copiado.'))}><Send /> Compartir</button><button className={post.saved ? 'saved' : ''} onClick={() => toggle(post.id, 'saved')}><Bookmark /></button></div>{post.reply && <form className="reply-box" onSubmit={(event) => { event.preventDefault(); event.currentTarget.reset(); toast('Comentario guardado en esta sesión local.'); }}><input required placeholder="Responde con contexto de mercado…" /><button className="icon-button"><Send /></button></form>}</article>)}</section><aside className="discover-side"><div className="surface"><p className="eyebrow">MARKET SIGNALS</p>{['#XAUUSD', '#LiquiditySweep', '#LondonKillZone', '#NewYorkSession'].map((tag, i) => <button key={tag} onClick={() => toast(`Filtro ${tag} preparado para esta vista.`, 'info')}><span>0{i + 1}</span><div><strong>{tag}</strong><small>{4.8 - i}.k señales</small></div></button>)}</div><div className="surface people-card"><p className="eyebrow">TRADING DESKS</p>{['London Desk', 'New York Desk', 'Liquidity Lab'].map((name) => <div className="person" key={name}><div className="avatar avatar-sm">{name.slice(0, 2)}</div><span>{name}</span><button onClick={(e) => { e.currentTarget.textContent = e.currentTarget.textContent === 'Seguir' ? 'Siguiendo' : 'Seguir'; }}>Seguir</button></div>)}</div></aside></div>;
}

const PROMOTION_CYCLE_MS = 24 * 60 * 60 * 1000;
function PromotionCountdown({ compact = false }) {
  const remainingNow = () => PROMOTION_CYCLE_MS - (Date.now() % PROMOTION_CYCLE_MS);
  const [remaining, setRemaining] = useState(remainingNow);
  useEffect(() => { const timer = setInterval(() => setRemaining(remainingNow()), 1000); return () => clearInterval(timer); }, []);
  const totalSeconds = Math.max(0, Math.floor(remaining / 1000));
  const pad = (value) => String(value).padStart(2, '0');
  const time = `${pad(Math.floor(totalSeconds / 3600))}:${pad(Math.floor((totalSeconds % 3600) / 60))}:${pad(totalSeconds % 60)}`;
  return <div className={`promotion-countdown ${compact ? 'compact' : ''}`}><Clock3 /><span><strong>{time}</strong><small>Se renueva cada 24 horas</small></span></div>;
}

function ProductCard({ product, onOpen }) { const [saved, setSaved] = useState(false); const membershipProduct = product.kind === 'membership' || product.kind === 'membership-vip'; return <article className="product-card surface" onClick={() => onOpen(product)}><div className={`product-art ${product.tone} ${product.image ? 'has-product-image' : ''}`}>{product.image ? <img className="product-image" src={product.image} alt={product.title} /> : <><span className="product-mark">{product.mark}</span><div className="orb-art" /></>}{membershipProduct && <span className="vip-card-label">VIP</span>}{!membershipProduct && <button className={`icon-button ${saved ? 'saved' : ''}`} aria-label={saved ? 'Quitar de guardados' : 'Guardar'} onClick={(e) => { e.stopPropagation(); setSaved(!saved); }}><Bookmark fill={saved ? 'currentColor' : 'none'} /></button>}{product.originalPrice && <span className="promotion-ribbon">PROMOCIÓN</span>}{product.kind === 'automation-service' && <span className="automation-disclaimer">Resultados no garantizados</span>}</div><div className="product-info"><span>{product.category}</span><h3>{product.title}</h3><p>por {product.seller}</p><div className="product-price-row"><span className="promotional-price">{product.originalPrice && <s>{product.originalPrice} USDT</s>}<strong>{membershipProduct ? `Desde ${product.price}` : product.price} USDT</strong></span><small>{membershipProduct ? <><ShieldCheck /> Confirmación manual</> : <><Star /> {product.rating} ({product.reviews})</>}</small></div>{product.promotionCycleHours && <PromotionCountdown compact />}</div></article>; }
function ProductGrid({ items, onOpen }) { return <div className="product-grid">{items.map((p) => <ProductCard key={p.id} product={p} onOpen={onOpen} />)}</div>; }

function MembershipMarketplaceCards({ product, onOpen }) {
  return <section className="membership-marketplace surface">
    <header><div><p className="eyebrow">PROJECT GALAXY XAUUSD</p><h2>Accede a una experiencia de trading de alto valor.</h2><p>Elige el plan que mejor se adapte a tu operativa. El pago se realiza directamente y se confirma manualmente.</p></div><span><ShieldCheck /> USDT · TRC20 / ERC20</span></header>
    <div className="membership-marketplace-grid">{membershipMarketplacePlans.map((plan) => <button key={plan.code} className={`membership-marketplace-card tone-${plan.tone}`} onClick={() => onOpen({ ...product, planCode: plan.code })}>
      <div><span>{plan.duration}</span><ShieldCheck /></div><strong>{plan.name}</strong><b><span>US$</span> {plan.price}</b><small>{plan.note}</small><em>Elegir plan <ArrowRight /></em>
    </button>)}</div>
  </section>;
}

function Marketplace({ onOpen, user }) {
  const [query, setQuery] = useState(''); const [category, setCategory] = useState('Todos'); const [sort, setSort] = useState('rating');
  const catalog = catalogFor(user);
  const visible = catalog.filter((p) => (category === 'Todos' || p.category === category) && `${p.title} ${p.seller}`.toLowerCase().includes(query.toLowerCase())).sort((a, b) => sort === 'rating' ? b.rating - a.rating : a.price - b.price);
  const membershipProduct = visible.find((product) => product.kind === 'membership'); const regularProducts = visible.filter((product) => product.kind !== 'membership');
  const visibleCount = regularProducts.length + (membershipProduct ? membershipMarketplacePlans.length : 0);
  return <div className="page-stack"><header className="market-hero"><div><p className="eyebrow">XAUUSD TRADING DESK</p><h1>Herramientas para<br /><em>leer la liquidez.</em></h1><p>Recursos educativos para preparar Kill Zones, estructura y contexto de XAUUSD.</p></div><div className="market-orbit"><Orbit /></div></header><div className="market-controls"><label className="search-field"><Search /><input value={query} onChange={(e) => setQuery(e.target.value)} placeholder="Buscar análisis, herramientas o sesiones…" /></label><button className="secondary-button" onClick={() => setSort(sort === 'rating' ? 'price' : 'rating')}>{sort === 'rating' ? 'Más relevantes' : 'Menor precio'} <ChevronDown /></button></div><div className="category-row">{['Todos', ...new Set(catalog.map((p) => p.category))].map((item) => <button className={category === item ? 'active' : ''} onClick={() => setCategory(item)} key={item}>{item}</button>)}</div><div className="section-title"><div><p className="eyebrow">SELECTED FOR XAUUSD</p><h2>{visibleCount} recursos seleccionados</h2></div></div>{membershipProduct && <MembershipMarketplaceCards product={membershipProduct} onOpen={onOpen} />}{regularProducts.length ? <ProductGrid items={regularProducts} onOpen={onOpen} /> : !membershipProduct && <EmptyState icon={Search} title="Sin coincidencias" text="Prueba con otra palabra o categoría." />}</div>;
}

function ProductModal({ product, onClose, toast, membershipCenter, user }) {
  const [checkout, setCheckout] = useState(false); const [network, setNetwork] = useState(''); const [payment, setPayment] = useState(null);
  if (!product) return null;
  if (product.kind === 'membership' || product.kind === 'membership-vip') return <MembershipCheckoutModal plans={membershipCenter?.plans || []} membership={membershipCenter?.membership} initialPlanCode={product.planCode || (product.kind === 'membership-vip' ? 'VIP_ANNUAL' : '')} onClose={onClose} toast={toast} />;
  if (product.kind === 'scanner' && isScannerOwner(user)) return <ScannerCheckoutModal product={product} onClose={onClose} toast={toast} />;
  const createPayment = () => {
    if (!network) return toast('Selecciona una red antes de continuar.', 'error');
    setPayment(manualPayment({ network, amount: product.price, item: product.title }));
  };
  return <div className="modal-backdrop"><div className="product-modal glass" role="dialog" aria-modal="true"><button className="icon-button modal-close" onClick={onClose}><X /></button><div className={`product-modal-art ${product.tone} ${product.image ? 'has-product-image' : ''}`}>{product.image ? <img className="product-modal-image" src={product.image} alt={product.title} /> : <><div className="orb-art large" /><span>{product.mark}</span></>}{product.kind === 'automation-service' && <span className="automation-disclaimer modal">Resultados no garantizados</span>}</div><div className="product-modal-copy"><p className="eyebrow">{product.category}</p><h1>{product.title}</h1><p className="seller-line">Creado por <strong>{product.seller}</strong> · <Star /> {product.rating}</p><p>{product.description}</p>{product.promotionCycleHours && <div className="promotion-panel"><div><span>PRECIO PROMOCIONAL</span><s>{product.originalPrice} USDT</s><strong>{product.price} USDT</strong></div><PromotionCountdown /></div>}<ul><li><Check /> Confirmación manual</li><li><Check /> Pago directo en USDT</li><li><Check /> Soporte del creador</li></ul>{!checkout ? <div className="purchase-row"><div>{product.originalPrice && <s>{product.originalPrice} USDT</s>}<strong>{product.price} USDT</strong><span>Pago único</span></div><button className="primary-button" onClick={() => setCheckout(true)}>Adquirir <ArrowRight /></button></div> : !payment ? <div className="checkout-box"><div className="checkout-head"><div><p className="eyebrow">PAGO MANUAL</p><h3>Selecciona la red</h3></div><LockKeyhole /></div><div className="network-options">{Object.entries(PAYMENT_NETWORKS).map(([key, item]) => <button className={network === key ? 'selected' : ''} onClick={() => setNetwork(key)} key={key}><span>{item.label}</span><small>{item.note}</small></button>)}</div><div className="network-warning">Enviar USDT utilizando una red diferente puede provocar pérdida de fondos.</div><div className="checkout-total"><span>Total promocional</span><strong>{product.price} USDT</strong></div><button className="primary-button" onClick={createPayment}>Mostrar wallet y QR</button></div> : <div className="checkout-box"><div className="checkout-head"><div><p className="eyebrow">{payment.label}</p><h3>Datos para transferencia</h3></div><LockKeyhole /></div><img className="payment-wallet-qr" src={payment.qr} alt={`QR USDT ${payment.network}`} /><div className="payment-address"><span>WALLET · {payment.network}</span><code>{payment.payAddress}</code><button onClick={() => navigator.clipboard.writeText(payment.payAddress).then(() => toast('Dirección copiada.'))}><Copy /> Copiar dirección</button></div><div className="checkout-total"><span>Importe promocional</span><strong>{payment.payAmount} USDT</strong></div><div className="network-warning">Envía el comprobante y hash a {PAYMENT_CONTACT_EMAIL}. La confirmación no es automática.</div><button className="text-button" onClick={() => setPayment(null)}>Elegir otra red</button></div>}</div></div></div>;
}

function MessagesPage({ toast }) { const [active, setActive] = useState(0); const chats = ['London Desk', 'New York Desk', 'Liquidity Lab']; return <div className="messages-shell surface"><aside className="conversation-list"><div className="panel-heading"><h2>Mensajes</h2><button className="icon-button" onClick={() => toast('Selecciona un contacto para abrir una conversación existente.')}><Plus /></button></div><label className="search-field"><Search /><input placeholder="Buscar" /></label>{chats.map((name, i) => <button className={active === i ? 'active' : ''} onClick={() => setActive(i)} key={name}><div className="avatar">{name.slice(0, 2)}</div><div><strong>{name}</strong><span>{i ? 'Compartió una lectura de mercado' : 'Nos vemos en la Kill Zone ✦'}</span></div><time>{i + 2}m</time></button>)}</aside><section className="conversation"><div className="conversation-head"><div className="avatar">{chats[active].slice(0, 2)}</div><div><strong>{chats[active]}</strong><span>Presencia no conectada</span></div></div><div className="message-space"><span className="date-chip">HOY</span><div className="bubble incoming">¿Listo para revisar la liquidez de XAUUSD?<time>10:34</time></div><div className="bubble outgoing">Sí. Llevo el contexto de Asia para la sesión.<time>10:36</time></div><p className="realtime-note"><Zap /> Los mensajes remotos requieren el servicio realtime configurado.</p></div><form className="message-input" onSubmit={(e) => { e.preventDefault(); e.currentTarget.reset(); toast('Mensaje conservado solo en esta vista; el transporte realtime no está configurado.', 'info'); }}><button type="button" className="icon-button" onClick={() => toast('Los adjuntos requieren configurar el almacenamiento de archivos.', 'info')}><Plus /></button><input required placeholder="Comparte tu lectura de mercado…" /><button className="icon-button"><Send /></button></form></section></div>; }

function WalletPage({ user }) { const wallet = user.wallet || {}; const currency = wallet.currency || 'USDT'; const amount = (value) => Number(value || 0).toFixed(2); return <div className="page-stack"><header className="page-header"><div><p className="eyebrow">VALUE LAYER</p><h1>Wallet</h1><p>Una vista auditable de tu actividad económica.</p></div></header><section className="wallet-hero"><div><p>BALANCE DISPONIBLE</p><h2>{amount(wallet.availableBalance)} <span>{currency}</span></h2><small>Saldo verificado en tu cuenta</small></div><div className="wallet-mark"><WalletCards /></div></section><div className="metrics wallet-metrics"><Metric icon={Clock3} label="Pendiente" value={amount(wallet.pendingBalance)} note={currency} /><Metric icon={TrendingUp} label="Total ganado" value={amount(wallet.totalEarned)} note={currency} /><Metric icon={ShoppingBag} label="Total gastado" value={amount(wallet.totalSpent)} note={currency} /></div><section className="surface transactions"><div className="section-title"><div><p className="eyebrow">LEDGER</p><h2>Transacciones</h2></div></div><EmptyState icon={CreditCard} title="Aún no hay movimientos" text="Los pagos aparecerán después de ser verificados por el backend." /></section></div>; }
function OrdersPage() { return <div className="page-stack"><header className="page-header"><div><p className="eyebrow">PURCHASES</p><h1>Mis órdenes</h1><p>Estado verificable de cada compra.</p></div></header><section className="surface"><div className="table-head"><span>ORDEN</span><span>PRODUCTO</span><span>RED</span><span>IMPORTE</span><span>ESTADO</span></div><EmptyState icon={Package} title="No hay órdenes" text="Una orden aparecerá aquí después de crear una solicitud real de compra." /></section></div>; }
function ProfileEditor({ user, onClose, onSaved }) {
  const [form, setForm] = useState({ name: user.name || '', username: user.username || '', bio: user.bio || '', language: languageFor(user) });
  const [busy, setBusy] = useState(false); const [error, setError] = useState(''); const [avatarFile, setAvatarFile] = useState(null); const [avatarPreview, setAvatarPreview] = useState(''); const [removeAvatar, setRemoveAvatar] = useState(false); const [cropFile, setCropFile] = useState(null);
  useEffect(() => () => { if (avatarPreview) URL.revokeObjectURL(avatarPreview); }, [avatarPreview]);
  const update = (event) => setForm((current) => ({ ...current, [event.target.name]: event.target.name === 'username' ? event.target.value.toLowerCase() : event.target.value }));
  const selectAvatar = (event) => {
    const file = event.target.files?.[0]; if (!file) return;
    if (!['image/jpeg', 'image/png', 'image/webp'].includes(file.type)) { setError('Selecciona una imagen JPG, PNG o WebP.'); event.target.value = ''; return; }
    if (file.size > 5 * 1024 * 1024) { setError('La foto de perfil debe pesar como máximo 5 MB.'); event.target.value = ''; return; }
    setError(''); setCropFile(file); event.target.value = '';
  };
  const applyAvatarCrop = (file) => { setAvatarFile(file); setRemoveAvatar(false); setAvatarPreview(URL.createObjectURL(file)); setCropFile(null); };
  const submit = async (event) => {
    event.preventDefault(); setBusy(true); setError('');
    try { await onSaved(form, { file: avatarFile, remove: removeAvatar }); onClose(); } catch (cause) { setError(cause.message); } finally { setBusy(false); }
  };
  return <div className="modal-backdrop" onMouseDown={onClose}><section className="profile-editor glass" role="dialog" aria-modal="true" aria-labelledby="profile-editor-title" onMouseDown={(event) => event.stopPropagation()}>
    <div className="modal-title"><div><p className="eyebrow">IDENTIDAD</p><h2 id="profile-editor-title">Editar información</h2></div><button className="icon-button" type="button" onClick={onClose} aria-label="Cerrar"><X /></button></div>
    <div className="profile-editor-avatar"><ConstellationAvatar seed={user.id} name={form.name || user.name} src={avatarPreview || (removeAvatar ? '' : user.avatar)} membership={user.membership} /><div className="profile-avatar-choice"><p>Elige una foto que te represente. Si la eliminas, volverá a mostrarse tu constelación.</p><div><label className="secondary-button avatar-upload-button"><ImagePlus /> Elegir imagen<input type="file" accept="image/jpeg,image/png,image/webp" onChange={selectAvatar} /></label>{(user.avatar || avatarFile) && !removeAvatar && <button className="secondary-button avatar-remove-button" type="button" onClick={() => { setAvatarFile(null); setAvatarPreview(''); setRemoveAvatar(true); }}><Trash2 /> Eliminar</button>}</div><small>JPG, PNG o WebP · máximo 5 MB</small></div></div>
    <form onSubmit={submit}>
      <label>Nombre<input required minLength="2" maxLength="100" name="name" value={form.name} onChange={update} autoComplete="name" /></label>
      <label>Usuario<div className="username-field"><span>@</span><input required minLength="3" maxLength="32" pattern="[a-z0-9_]+" name="username" value={form.username} onChange={update} autoCapitalize="none" spellCheck="false" /></div></label>
      <label>Biografía<textarea maxLength="500" name="bio" value={form.bio} onChange={update} rows="5" placeholder="Cuéntale a la comunidad quién eres." /><small>{form.bio.length}/500</small></label>
      <label className="profile-language-field"><span><Languages /> Idioma de la plataforma</span><select name="language" value={form.language} onChange={update}><option value="es">Español</option><option value="en">English</option></select><small>La navegación, tu wallet y las notificaciones usarán este idioma.</small></label>
      {error && <div className="inline-error" role="alert">{error}</div>}
      <div className="modal-actions"><button className="secondary-button" type="button" onClick={onClose}>Cancelar</button><button className="primary-button" disabled={busy}>{busy ? 'Guardando…' : 'Guardar cambios'}</button></div>
    </form>
  </section>{cropFile && <ProfilePhotoCropper file={cropFile} onCancel={() => setCropFile(null)} onApply={applyAvatarCrop} />}</div>;
}

function ProfilePage({ user, toast, onUserChange, navigate, membership }) {
  const [editing, setEditing] = useState(false);
  const language = languageFor(user); const english = language === 'en';
  const level = Number(user.level || 1); const xp = Number(user.xp || 0);
  const memberSince = user.createdAt ? new Intl.DateTimeFormat(english ? 'en-US' : 'es-CO', { month: 'short', year: 'numeric' }).format(new Date(user.createdAt)) : english ? 'No date' : 'Sin fecha';
  const save = async (values, avatarChange) => { const { language: nextLanguage, ...profile } = values; let updated = await api.updateProfile(profile); if (nextLanguage !== languageFor(user)) updated = await api.setInterfaceLanguage(nextLanguage); if (avatarChange.file) updated = await api.uploadProfileAvatar(avatarChange.file); else if (avatarChange.remove && user.avatar) updated = await api.removeProfileAvatar(); onUserChange(updated); toast(nextLanguage === 'en' ? 'Your profile was updated.' : 'Tu perfil se actualizó correctamente.'); };
  return <div className="page-stack"><div className="profile-cover"><NeuralCanvas compact /><ConstellationAvatar className="profile-avatar" seed={user.id} name={user.name} src={user.avatar} membership={user.membership} /></div><header className="profile-head"><div><h1>{user.name}</h1><p>@{user.username} · {english ? 'Level' : 'Nivel'} {level}</p><p className={`profile-bio ${user.bio ? '' : 'muted'}`}>{user.bio || (english ? 'You have not added a bio yet.' : 'Aún no has agregado una biografía.')}</p></div><button className="secondary-button" onClick={() => setEditing(true)}><Settings /> {english ? 'Edit profile' : 'Editar perfil'}</button></header><MembershipProfileCard membership={membership || user.membership} onRenew={() => navigate('marketplace')} /><div className="profile-stats"><div><strong>{level}</strong><span>{english ? 'Current level' : 'Nivel real'}</span></div><div><strong>{xp}</strong><span>{english ? 'Total XP' : 'XP acumulados'}</span></div><div><strong>{memberSince}</strong><span>{english ? 'Member since' : 'Miembro desde'}</span></div><div><strong>{user.status === 'ACTIVE' ? (english ? 'Active' : 'Activa') : user.status}</strong><span>{english ? 'Account status' : 'Estado de cuenta'}</span></div></div><div className="dashboard-grid profile-data-grid"><section className="surface"><div className="section-title"><div><p className="eyebrow">{english ? 'REAL PROGRESS' : 'PROGRESO REAL'}</p><h2>{english ? 'Journey' : 'Trayectoria'}</h2></div></div><div className="profile-level-value"><span>{english ? 'LEVEL' : 'NIVEL'}</span><strong>{level}</strong></div><p>{xp} {english ? 'XP registered in your account.' : 'XP registrados en tu cuenta.'}</p>{xp === 0 && <p className="muted">{english ? 'Your journey starts here. Progress will appear when verified actions award XP.' : 'Tu trayectoria comienza aquí. El progreso aparecerá cuando existan acciones verificadas que otorguen XP.'}</p>}</section><section className="surface constellation-card"><div className="section-title"><div><p className="eyebrow">{english ? 'VISUAL IDENTITY' : 'IDENTIDAD VISUAL'}</p><h2>{user.avatar ? (english ? 'Your profile photo' : 'Tu foto de perfil') : (english ? 'Your constellation' : 'Tu constelación')}</h2></div></div><ConstellationAvatar seed={user.id} name={user.name} src={user.avatar} membership={user.membership} /><p>{user.avatar ? (english ? 'Your chosen image identifies your account in the community.' : 'Tu imagen elegida identifica tu cuenta dentro de la comunidad.') : (english ? 'Your constellation is your visual identity until you choose a profile photo.' : 'Tu constelación se muestra como identidad visual hasta que elijas una foto de perfil.')}</p></section></div>{editing && <ProfileEditor user={user} onClose={() => setEditing(false)} onSaved={save} />}</div>;
}

function AdminUsersPage({ toast }) {
  const [editing, setEditing] = useState(null);
  const [inviting, setInviting] = useState(false);
  const [deleting, setDeleting] = useState(null);
  const [onlineUserIds, setOnlineUserIds] = useState(() => new Set());
  const [users, setUsers] = useState([]); const [loading, setLoading] = useState(true); const [busyId, setBusyId] = useState('');
  const load = async (showLoading = true) => { if (showLoading) setLoading(true); try { setUsers(await api.getAdminUsers()); } catch (error) { toast(error.message, 'error'); } finally { if (showLoading) setLoading(false); } };
  useEffect(() => {
    let refreshTimer;
    const unsubscribeRegistrations = api.onAdminUserCreated(() => {
      clearTimeout(refreshTimer);
      refreshTimer = setTimeout(() => load(false), 80);
    });
    const unsubscribePresence = onOnlineUsersChange(setOnlineUserIds);
    load();
    return () => { clearTimeout(refreshTimer); unsubscribeRegistrations(); unsubscribePresence(); };
  }, []);
  const toggle = async (account) => {
    const active = account.status !== 'ACTIVE'; setBusyId(account.id);
    try {
      const result = await api.setUserAccess({ userId: account.id, active });
      setUsers((items) => items.map((item) => item.id === account.id ? { ...item, status: result.status } : item));
      toast(active ? `${account.name} ya puede acceder.` : `Acceso suspendido para ${account.name}.`);
    } catch (error) { toast(error.message, 'error'); } finally { setBusyId(''); }
  };
  return <div className="page-stack admin-users-page"><header className="page-header"><div><p className="eyebrow">CONTROL DE ACCESO</p><h1>Usuarios</h1><p>Activa o suspende cuentas y revisa si mantienen una sesión vigente.</p></div><div className="admin-users-actions"><button className="secondary-button" onClick={load} disabled={loading}>Actualizar</button><button className="primary-button" onClick={() => setInviting(true)}><Plus size={17} /> Crear invitación</button></div></header>
    {editing && <AdminUserEditor account={editing} onClose={() => setEditing(null)} onSaved={(updated) => { setUsers((items) => items.map((item) => item.id === updated.id ? { ...item, ...updated } : item)); toast('Nombre y foto actualizados.'); }} />}
    {deleting && <DeleteUserDialog account={deleting} onClose={() => setDeleting(null)} onDeleted={account => { setUsers(items => items.filter(item => item.id !== account.id)); setDeleting(null); toast('Usuario eliminado.'); }} />}
    {inviting && <InvitationForm users={users} toast={toast} onClose={() => setInviting(false)} />}
    <section className="surface admin-users-table"><div className="table-head"><span>USUARIO</span><span>ROL</span><span>SESIÓN</span><span>ACCESO</span><span>CONTROL</span></div>
      {users.map((account) => {
        const online = onlineUserIds.has(account.id);
        return <div className={`admin-user-row ${account.status !== 'ACTIVE' ? 'suspended' : ''}`} key={account.id}><span className="admin-user-identity"><span className="admin-user-avatar-shell" title={online ? 'Conectado ahora' : 'Desconectado'}><ConstellationAvatar className="avatar avatar-sm" seed={account.id} name={account.name} src={account.avatar} membership={membershipForAvatar(account)} /><i className={`admin-user-presence-dot ${online ? 'online' : ''}`} role="status" aria-label={online ? `${account.name} está conectado` : `${account.name} está desconectado`} /></span><span><strong>{account.name}</strong><small>{account.email}</small></span></span><span>{account.role === 'ADMIN' ? 'Administrador' : 'Miembro'}</span><span>{account.role === 'ADMIN' ? 'Sin límite' : account.sessionActive ? 'Activa' : 'Cerrada'}</span><span className={`account-state ${account.status.toLowerCase()}`}>{account.status === 'ACTIVE' ? 'Permitido' : 'Suspendido'}</span><div className="admin-profile-control"><button className="text-button" disabled={busyId === account.id} onClick={() => setEditing(account)}><Settings size={14} /> Editar</button><label className="access-toggle"><input type="checkbox" checked={account.status === 'ACTIVE'} disabled={account.role === 'ADMIN' || busyId === account.id} onChange={() => toggle(account)} /><span /><em>{account.role === 'ADMIN' ? 'Protegido' : account.status === 'ACTIVE' ? 'Quitar acceso' : 'Dar acceso'}</em></label></div>{account.role !== 'ADMIN' && <button className="text-button delete-account" disabled={busyId === account.id} onClick={() => setDeleting(account)}><Trash2 size={14} /> Eliminar</button>}</div>;
      })}
      {!loading && !users.length && <EmptyState icon={Users} title="No hay usuarios" text="Las cuentas registradas aparecerán aquí." />}
    </section></div>;
}

function BlockedAccess({ user, onLogout }) {
  return <main className="blocked-access"><div className="blocked-interface" aria-hidden="true"><aside><Brand /><span /><span /><span /></aside><section><header /><div /><div /><div /></section></div><section className="blocked-card glass" role="alert"><span className="blocked-icon"><LockKeyhole /></span><p className="eyebrow">ACCESO SUSPENDIDO</p><h1>No puedes acceder a PROJECT GALAXY.</h1><p>Tu cuenta <strong>{user.email}</strong> está temporalmente bloqueada. Por favor, comunícate con nosotros en la comunidad para revisar tu acceso.</p><button className="secondary-button" onClick={onLogout}><LogOut /> Cerrar sesión</button></section></main>;
}
function EmptyState({ icon: Icon, title, text }) { return <div className="empty-state"><span><Icon /></span><h3>{title}</h3><p>{text}</p></div>; }

function CommandPalette({ onClose, navigate, items }) { const [query, setQuery] = useState(''); const options = items.filter(([, label]) => label.toLowerCase().includes(query.toLowerCase())); return <div className="modal-backdrop command-backdrop" onMouseDown={onClose}><div className="command-palette glass" onMouseDown={(e) => e.stopPropagation()}><label><Search /><input autoFocus value={query} onChange={(e) => setQuery(e.target.value)} placeholder="¿A dónde quieres ir?" /><kbd>ESC</kbd></label><p className="eyebrow">NAVEGACIÓN</p>{options.map(([id, label, Icon]) => <button key={id} onClick={() => { navigate(id); onClose(); }}><Icon /><span>{label}</span><ArrowRight /></button>)}</div></div>; }

function NotificationActionModal({ notice, busy, onAccept, onDecline, onClose }) {
  if (!notice) return null;
  const joinRequest = notice.type === 'MEETING_JOIN_REQUEST';
  return <div className="modal-backdrop" onMouseDown={onClose}><section className="notification-action-modal glass" role="dialog" aria-modal="true" aria-labelledby="notification-action-title" onMouseDown={(event) => event.stopPropagation()}>
    <button className="icon-button modal-close" type="button" onClick={onClose} aria-label="Cerrar"><X /></button>
    <span className="notification-action-icon"><Video /></span>
    <p className="eyebrow">{joinRequest ? 'SALA DE ESPERA' : 'INVITACIÓN A REUNIÓN'}</p>
    <h2 id="notification-action-title">{notice.title}</h2>
    <p>{notice.body || notice.meetingTitle}</p>
    {notice.roomCode && <strong className="notification-room-code">{notice.roomCode}</strong>}
    <div className="modal-actions">
      <button className="secondary-button" type="button" disabled={busy} onClick={onDecline}>{joinRequest ? 'Rechazar' : 'Declinar'}</button>
      <button className="primary-button" type="button" disabled={busy} onClick={onAccept}><Check /> {busy ? 'Procesando…' : joinRequest ? 'Aceptar ingreso' : 'Aceptar y entrar'}</button>
    </div>
  </section></div>;
}

function AppShell({ user, onUserChange, onLogout }) {
  useEffect(() => {
    document.documentElement.classList.add('galaxy-app-viewport');
    document.body.classList.add('galaxy-app-viewport');
    return () => { document.documentElement.classList.remove('galaxy-app-viewport'); document.body.classList.remove('galaxy-app-viewport'); };
  }, []);
  const isAdmin = user.role === 'ADMIN'; const language = languageFor(user); const english = language === 'en';
  const availableNavigation = (user.isGuest ? navigation.filter(([id]) => id === 'meetings') : isAdmin ? navigation : memberNavigation).map(([id, label, Icon]) => [id, english ? navigationEnglish[id] : label, Icon]);
  const inviteToken = new URLSearchParams(location.search).get('invite') || '';
  const [page, setPage] = useState(() => initialSection(location.search, availableNavigation.map(([id]) => id), inviteToken || new URLSearchParams(location.search).has('meeting') || localStorage.getItem(`galaxy_active_meeting_${user.id}`) ? 'meetings' : isAdmin ? 'dashboard' : 'meetings')); const [menu, setMenu] = useState(false); const [command, setCommand] = useState(false); const [selectedProduct, setSelectedProduct] = useState(null); const [toastItem, setToastItem] = useState(null); const [lotajesOpen, setLotajesOpen] = useState(!user.isGuest && !isTelegramReturn(location.search)); const [vipPromoOpen, setVipPromoOpen] = useState(false);
  const [meetingSession, setMeetingSession] = useState({ active: false, joined: false, title: '', audioBlocked: false });
  const [activeNotice, setActiveNotice] = useState(null); const [noticeBusy, setNoticeBusy] = useState(false); const [dismissedNotices, setDismissedNotices] = useState(() => new Set()); const [joinRequest, setJoinRequest] = useState(null);
  const [meetingLoaded,setMeetingLoaded] = useState(() => Boolean(localStorage.getItem(`galaxy_active_meeting_${user.id}`)));
  const needsMeeting = page === 'meetings' || Boolean(joinRequest) || meetingSession.active;
  useEffect(() => { if (needsMeeting) setMeetingLoaded(true); }, [needsMeeting]);
  const [directUnread, setDirectUnread] = useState(0);
  useEffect(() => {
    if (!menu) return undefined;
    if (!window.matchMedia('(max-width: 1000px)').matches) { setMenu(false); return undefined; }
    const previous = document.activeElement, sidebar = document.querySelector('.sidebar');
    const release = lockAppScroll();
    const nodes = () => [...sidebar.querySelectorAll('button:not(:disabled)')];
    (sidebar.querySelector('nav button.active') || nodes()[0])?.focus();
    const keydown = (event) => {
      if (event.key === 'Escape') { event.preventDefault(); setMenu(false); }
      if (event.key === 'Tab') {
        const list = nodes(), first = list[0], last = list[list.length - 1];
        if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
        else if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
      }
    };
    const resize = () => { if (!window.matchMedia('(max-width: 1000px)').matches) setMenu(false); };
    window.addEventListener('keydown', keydown); window.addEventListener('resize', resize);
    return () => { release(); window.removeEventListener('keydown', keydown); window.removeEventListener('resize', resize); previous?.focus(); };
  }, [menu]);
  const [noticeOwner, setNoticeOwner] = useState(''); const [scannerQueue, setScannerQueue] = useState([]);
  const scannerCursor = useRef(null);
  const [messagePeer, setMessagePeer] = useState('');
  const [calendarFocus, setCalendarFocus] = useState(null);
  const [membershipCenter, setMembershipCenter] = useState({ membership: user.membership || { isActive: false }, plans: [], orders: [] });
  const toast = (message, kind = '') => { setToastItem({ message, kind, id: Date.now() }); setTimeout(() => setToastItem(null), 4200); };
  const inbox = useNotificationInbox(user.id, api.markAllNotificationsRead);
  const { items: notificationItems, setItems: setNotificationItems, open: notices } = inbox;
  useEffect(() => { const key = (event) => { if ((event.ctrlKey || event.metaKey) && event.key.toLowerCase() === 'k') { event.preventDefault(); setCommand(true); } if (event.key === 'Escape') { setCommand(false); setSelectedProduct(null); } }; addEventListener('keydown', key); return () => removeEventListener('keydown', key); }, []);
  const navigate = (id) => { const target = availableNavigation.some(([allowed]) => allowed === id) ? id : isAdmin ? 'dashboard' : 'meetings'; setPage(target); setMenu(false); document.querySelector('.page-content')?.scrollTo({ top: 0 }); scrollTo({ top: 0, behavior: 'smooth' }); };
  const handleAssistantAction = (action) => {
    if (!availableNavigation.some(([id]) => id === action.section)) return;
    if (action.type === 'calendar_event' && action.section === 'calendar' && typeof action.eventId === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(action.date || '')) {
      setCalendarFocus({ eventId: action.eventId, date: action.date, id: `assistant-${Date.now()}` });
    } else if (action.type === 'navigate') setCalendarFocus(null);
    else return;
    navigate(action.section);
    toast(action.type === 'calendar_event' ? (english ? 'Opening your scheduled session.' : 'Aquí tienes tu sesión programada.') : (english ? 'You’re in the right section.' : 'Te llevé a la sección que necesitas.'));
  };
  useEffect(() => {
    if (user.isGuest || !import.meta.env.PROD) return undefined;
    return createPushEnrollment({ userId: user.id, adapter: api });
  }, [user.id, user.isGuest]);
  useEffect(() => {
    setPwaMeetingState(meetingSession);
    return () => setPwaMeetingState({});
  }, [meetingSession.busy, meetingSession.joined, meetingSession.waiting]);
  useEffect(() => {
    if (user.isGuest) return undefined;
    const open = (notice) => {
      if (!notice || notice.userId !== user.id) return;
      if (notice.type === 'DIRECT_MESSAGE') { setMessagePeer(notice.actorId || ''); navigate('messages'); }
      else if (notice.type === 'SCANNER_SIGNAL') { selectScannerNoticeStrategy(notice); navigate('black-trade'); }
      else if (notice.type === 'GALAXY_LABS_CONNECTED') navigate('galaxy-labs');
      else {
        navigate('meetings');
        if (/^[A-F0-9]{4}-[A-F0-9]{4}$/.test(notice.roomCode || '')) setJoinRequest({ roomCode: notice.roomCode, id: Date.now() });
      }
    };
    const params = new URLSearchParams(location.search);
    if (params.has('recipient')) {
      open({ userId: params.get('recipient'), type: params.get('section') === 'messages' ? 'DIRECT_MESSAGE' : params.get('section') === 'black-trade' ? 'SCANNER_SIGNAL' : params.get('section') === 'galaxy-labs' ? 'GALAXY_LABS_CONNECTED' : 'MEETING_AVAILABLE', actorId: params.get('peer'), roomCode: params.get('room') });
      const clean = new URL(location.href);
      for (const key of ['recipient', 'section', 'peer', 'room']) clean.searchParams.delete(key);
      history.replaceState({}, '', clean.href);
    }
    const receive = (event) => { if (event.data?.type === 'GALAXY_NOTIFICATION_OPEN') open(event.data.notice); };
    navigator.serviceWorker?.addEventListener('message', receive);
    return () => navigator.serviceWorker?.removeEventListener('message', receive);
  }, [user.id, user.isGuest]);
  useEffect(() => { if (page === 'marketplace') setVipPromoOpen(true); }, [page]);
  const reloadMembership = async () => { const center = await api.getMembershipCenter(); setMembershipCenter(center); if (center.membership) onUserChange((current) => current ? { ...current, membership: center.membership } : current); return center; };
  useEffect(() => { if (!user.isGuest) reloadMembership().catch(() => {}); }, [user.id, user.isGuest]);
  useEffect(() => { document.documentElement.lang = language; }, [language]);
  const membership = membershipForAvatar({ ...user, membership: membershipCenter.membership || user.membership });
  const representedUser = membership === user.membership ? user : { ...user, membership };
  useEffect(() => {
    if (!inviteToken) return;
    let active = true;
    api.redeemMeetingShareLink(inviteToken).then((access) => {
      if (!active) return;
      setJoinRequest({ roomCode: access.roomCode, id: `invite-${Date.now()}` }); setPage('meetings');
      const clean = new URL(location.href); clean.searchParams.delete('invite'); history.replaceState({}, '', clean.href);
      toast('Invitación validada. Entrando a la reunión…');
    }).catch((error) => { if (active) toast(error.message, 'error'); });
    return () => { active = false; };
  }, [inviteToken]);
  const actionableNotice = (notice) => notice?.meetingStatus === 'ACTIVE' && ((notice.type === 'MEETING_JOIN_REQUEST' && notice.participantId) || (notice.type === 'MEETING_INVITE' && notice.invitationId && notice.invitationStatus === 'PENDING'));
  const reloadNotifications = async () => { const version = inbox.getVersion(); try { setNotificationItems(await api.getMyNotifications(), version); } catch {} };
  useEffect(() => {
    const watcher = watchVisibleResource({ load: async () => { const version = inbox.getVersion(); return { items: await api.getMyNotifications(), version }; }, onData: ({ items, version }) => { setNotificationItems(items, version); setNoticeOwner(user.id); } });
    const receive = (notice) => {
      if (notice.userId !== user.id || notice.type !== 'SCANNER_SIGNAL') return;
      setNotificationItems((items) => {
        const previous = items.find((item) => item.id === notice.id);
        const merged = { ...previous, ...notice, readAt: notice.readAt || previous?.readAt };
        return [merged, ...items.filter((item) => item.id !== notice.id)].sort((a, b) => Date.parse(b.createdAt) - Date.parse(a.createdAt)).slice(0, 100);
      });
      setNoticeOwner(user.id);
      window.dispatchEvent(new Event('galaxy:scanner-update'));
    };
    const unsubscribe = api.onNotificationChange(user.id, (payload) => {
      const row = payload?.new;
      if (row?.type === 'SCANNER_SIGNAL' && row.user_id === user.id) receive({ id: row.id, userId: row.user_id, type: row.type, title: row.title, body: row.body, createdAt: row.created_at, readAt: row.read_at });
      else watcher.refresh();
    });
    const push = (event) => { if (event.data?.type === 'GALAXY_SCANNER_PUSH') receive(event.data.notice); };
    navigator.serviceWorker?.addEventListener('message', push);
    return () => { watcher.stop(); unsubscribe(); navigator.serviceWorker?.removeEventListener('message', push); };
  }, [user.id]);
  useEffect(() => {
    if (user.isGuest || noticeOwner !== user.id) return;
    const batch = scannerNoticeBatch(scannerCursor.current, notificationItems, user.id);
    scannerCursor.current = batch.cursor;
    if (batch.fresh.length) {
      setScannerQueue((current) => latestScannerBanner(batch.fresh, current));
      const type = batch.fresh.some((notice) => parseScannerNotice(notice).event === 'SL') ? 'SL' : batch.fresh.some((notice) => parseScannerNotice(notice).event?.startsWith('TP')) ? 'TP' : 'SIGNAL';
      if (!document.hidden) playScannerSound(type);
    }
  }, [notificationItems, noticeOwner, user.id, user.isGuest]);
  useEffect(() => {
    if (!scannerQueue.length) return undefined;
    const timer = setTimeout(() => setScannerQueue((current) => current.slice(1)), 9000);
    return () => clearTimeout(timer);
  }, [scannerQueue[0]?.id]);
  useEffect(() => {
    if (user.isGuest) return undefined;
    const resume = (event) => { if (!event?.target?.closest?.('.bgt-audio-controls')) resumeScannerSound(); };
    const visible = () => { if (!document.hidden) resume(); };
    window.addEventListener('pointerdown', resume); window.addEventListener('keydown', resume);
    document.addEventListener('visibilitychange', visible);
    return () => { window.removeEventListener('pointerdown', resume); window.removeEventListener('keydown', resume); document.removeEventListener('visibilitychange', visible); };
  }, [user.id, user.isGuest]);
  useEffect(() => {
    if (user.isGuest) return undefined;
    let active = true;
    const refresh = async () => {
      try {
        const contacts = await api.getDirectMessageContacts();
        if (active) setDirectUnread(contacts.reduce((sum, contact) => sum + Number(contact.unreadCount || 0), 0));
      } catch {}
    };
    refresh(); const unsubscribe = api.onDirectMessageChange(user.id, refresh); const timer = setInterval(refresh, 15_000);
    return () => { active = false; unsubscribe(); clearInterval(timer); };
  }, [user.id, user.isGuest]);
  useEffect(() => {
    if (activeNotice) return;
    const pending = notificationItems.find((notice) => !notice.readAt && actionableNotice(notice) && !dismissedNotices.has(notice.id));
    if (pending) setActiveNotice(pending);
  }, [notificationItems, activeNotice, dismissedNotices]);
  useEffect(() => {
    if (activeNotice?.type !== 'MEETING_INVITE' || activeNotice.invitationStatus !== 'PENDING' || !activeNotice.invitationId) return;
    api.markMeetingInvitationSeen(activeNotice.invitationId).catch(() => {});
  }, [activeNotice?.id, activeNotice?.type, activeNotice?.invitationId, activeNotice?.invitationStatus]);
  const unread = inbox.unread;
  const openNotice = async (notice) => {
    setScannerQueue([]);
    if (unread) inbox.readAll();
    inbox.close();
    if (actionableNotice(notice)) { setActiveNotice(notice); return; }
    if (notice.type === 'MEETING_ADMITTED' && notice.roomCode) setJoinRequest({ roomCode: notice.roomCode, id: Date.now() });
    if (notice.type === 'DIRECT_MESSAGE') { setMessagePeer(notice.actorId || ''); navigate('messages'); }
    else if (notice.type === 'SCANNER_SIGNAL') { selectScannerNoticeStrategy(notice); navigate('black-trade'); }
    else if (notice.type === 'GALAXY_LABS_CONNECTED') navigate('galaxy-labs');
    else if (notice.meetingId) { if (notice.type === 'MEETING_AVAILABLE' && notice.roomCode) setJoinRequest({ roomCode: notice.roomCode, id: Date.now() }); navigate('meetings'); }
    else toast(notice.title, 'info');
  };
  const closeNotice = () => { if (activeNotice) setDismissedNotices((items) => new Set(items).add(activeNotice.id)); setActiveNotice(null); };
  const resolveNotice = async (accepted) => {
    if (!activeNotice || noticeBusy) return;
    const notice = activeNotice; const resolvedAt = new Date().toISOString();
    setNoticeBusy(true);
    setActiveNotice(null);
    setDismissedNotices((items) => new Set(items).add(notice.id));
    setNotificationItems((items) => items.map((item) => item.id === notice.id ? {
      ...item, readAt: item.readAt || resolvedAt,
      ...(item.type === 'MEETING_INVITE' ? { invitationStatus: accepted ? 'ACCEPTED' : 'DECLINED' } : {}),
    } : item));
    try {
      if (notice.type === 'MEETING_JOIN_REQUEST') {
        await api[accepted ? 'admitMeetingParticipant' : 'denyMeetingParticipant']({ meetingId: notice.meetingId, participantId: notice.participantId });
        toast(accepted ? 'Participante admitido en la reunión.' : 'Solicitud de ingreso rechazada.');
      } else {
        const result = await api.respondToMeetingInvitation({ invitationId: notice.invitationId, status: accepted ? 'ACCEPTED' : 'DECLINED' });
        if (accepted) { setJoinRequest({ roomCode: result.roomCode, id: Date.now() }); navigate('meetings'); }
        toast(accepted ? 'Invitación aceptada. Entrando a la reunión…' : 'Invitación declinada.');
      }
      await reloadNotifications();
    } catch (error) { toast(error.message, 'error'); await reloadNotifications(); } finally { setNoticeBusy(false); }
  };
  const markAllRead = () => { setScannerQueue([]); return inbox.readAll(); };
  const activeLabel = availableNavigation.find(([id]) => id === page)?.[1] || 'Reuniones';
  let content;
  if (page === 'dashboard') content = <Dashboard user={representedUser} navigate={navigate} openProduct={setSelectedProduct} />;
  else if (page === 'black-trade') content = <BlackGalaxyTrade toast={toast} user={user} />;
  else if (page === 'galaxy-labs') content = <Suspense fallback={<p role="status">Preparando Galaxy Labs…</p>}><GalaxyLabs key={user.id} user={user} /></Suspense>;
  else if (page === 'referral-tree') content = <Suspense fallback={<p role="status">Preparando simulador…</p>}><ReferralSimulator key={user.id} /></Suspense>;
  else if (page === 'reports') content = <ReportsPage user={representedUser} toast={toast} />;
  else if (page === 'marketplace') content = <Marketplace onOpen={setSelectedProduct} user={representedUser} />;
  else if (page === 'store') content = <GalaxyStore isAdmin={isAdmin} toast={toast} />;
  else if (page === 'meetings') content = null;
  else if (page === 'calendar') content = <CalendarPage toast={toast} focusRequest={calendarFocus} onJoin={(request) => { setJoinRequest(request); navigate('meetings'); }} />;
  else if (page === 'pnl') content = <ProfitCalendarPage user={representedUser} toast={toast} />;
  else if (page === 'messages') content = <DirectMessagesPage user={representedUser} toast={toast} onUnreadChange={setDirectUnread} peerId={messagePeer} />;
  else if (page === 'wallet') content = <WalletActivity user={representedUser} />;
  else if (page === 'orders') content = <MembershipOrdersPage orders={membershipCenter.orders} onRefresh={() => reloadMembership().catch((error) => toast(error.message, 'error'))} />;
  else if (page === 'users' && isAdmin) content = <AdminUsersPage toast={toast} />;
  else content = <ProfilePage user={representedUser} toast={toast} onUserChange={onUserChange} navigate={navigate} membership={membership} />;
  return <div className="app-shell">
    <aside id="galaxy-sidebar" className={`sidebar ${menu ? 'open' : ''}`} role={menu ? 'dialog' : undefined} aria-modal={menu ? true : undefined} aria-label={english ? 'Main menu' : 'Menú principal'}><div className="sidebar-top"><Brand /><button className="mobile-close icon-button" aria-label={english ? 'Close menu' : 'Cerrar menú'} onClick={() => setMenu(false)}><X /></button></div><nav>{availableNavigation.map(([id, label, Icon]) => <button className={page === id ? 'active' : ''} onClick={() => navigate(id)} key={id}><Icon /><span>{label}</span>{id === 'messages' && directUnread > 0 && <i>{Math.min(directUnread, 99)}</i>}</button>)}</nav><div className="sidebar-bottom"><button onClick={() => navigate('profile')}><ConstellationAvatar className="avatar" seed={representedUser.id} name={representedUser.name} src={representedUser.avatar} membership={representedUser.membership} /><div><strong>{representedUser.name}</strong><span>{isAdmin ? 'ADMIN' : english ? 'COMMUNITY' : 'COMUNIDAD'} · LVL {representedUser.level}</span></div><MoreHorizontal /></button><button className="logout-button" onClick={onLogout}><LogOut /> {english ? 'Sign out' : 'Cerrar sesión'}</button></div></aside>
    {menu && <button className="sidebar-scrim" aria-label="Cerrar menú" onClick={() => setMenu(false)} />}
    <main className="app-main"><header className="topbar"><button className="mobile-menu icon-button" aria-label={english ? 'Open menu' : 'Abrir menú'} aria-expanded={menu} aria-controls="galaxy-sidebar" onClick={() => setMenu(true)}><Menu /></button><span className="mobile-title">{activeLabel}</span><button className="command-trigger" onClick={() => setCommand(true)}><Search /><span>{english ? 'Search Galaxy' : 'Buscar en Galaxy'}</span><kbd>Ctrl K</kbd></button><div className="top-actions"><button className="icon-button notification-button" onClick={() => { if (!notices) setScannerQueue([]); inbox.toggle(); }} aria-expanded={notices} aria-controls="galaxy-notification-center" aria-label={english ? 'Notifications' : 'Notificaciones'}><Bell />{unread > 0 && <i>{Math.min(unread, 99)}</i>}</button><button className="avatar-button" onClick={() => navigate('profile')}><ConstellationAvatar className="avatar" seed={representedUser.id} name={representedUser.name} src={representedUser.avatar} membership={representedUser.membership} /><ChevronDown /></button></div></header><div className="page-content"><div className={`meeting-route ${page === 'meetings' ? 'active' : 'background'}`}>{(needsMeeting || meetingLoaded) && <Suspense fallback={<SectionLoading />}><MeetingStudio toast={toast} user={representedUser} joinRequest={joinRequest} onSessionChange={setMeetingSession} canCreate={isMeetingOwner(user)} /></Suspense>}</div>{page !== 'meetings' && <div className="standard-route"><Suspense fallback={<SectionLoading />}>{content}</Suspense></div>}</div></main>
    {meetingSession.active && page !== 'meetings' && <div className="background-meeting-bar glass"><button className="background-meeting-main" onClick={() => navigate('meetings')}><span className="meeting-live-dot" /><span><strong>{meetingSession.title || 'Reunión en curso'}</strong><small>{meetingSession.waiting ? 'Esperando admisión' : 'Audio y conexión activos en segundo plano'}</small></span></button>{meetingSession.audioBlocked && <button className="background-audio-button" title="Activar sonido" onClick={() => window.dispatchEvent(new Event('galaxy:resume-meeting-audio'))}><Volume2 /></button>}<button className="secondary-button" onClick={() => navigate('meetings')}>Volver</button></div>}
    <MobileNavigation items={availableNavigation} page={page} navigate={navigate} />
    {!user.isGuest && <Suspense fallback={null}><GalaxyAssistant key={user.id} user={user} section={page} navigate={navigate} onAction={handleAssistantAction} availableIds={availableNavigation.map(([id]) => id)} meetingActive={meetingSession.active} /></Suspense>}
    {command && <CommandPalette onClose={() => setCommand(false)} navigate={navigate} items={availableNavigation} />}
    <ProductModal product={selectedProduct} onClose={() => setSelectedProduct(null)} toast={toast} membershipCenter={membershipCenter} user={user} />
    {lotajesOpen && <PromotionImageModal image={lotajesImage} alt="Gestión del riesgo según el capital" onClose={() => setLotajesOpen(false)} className="lotajes-promotion" />}
    {!lotajesOpen && vipPromoOpen && page === 'marketplace' && <PromotionImageModal image={vipMembershipImage} alt="Membresía VIP anual" onClose={() => setVipPromoOpen(false)} className="vip-promotion" />}
    <NotificationActionModal notice={activeNotice} busy={noticeBusy} onAccept={() => resolveNotice(true)} onDecline={() => resolveNotice(false)} onClose={closeNotice} />
    {notices && <NotificationCenter items={inbox.visible} unread={unread} busy={inbox.busy} error={inbox.error} cleared={inbox.cleared} english={english} onClose={inbox.close} onOpen={openNotice} onReadAll={markAllRead} />}
    {scannerQueue[0] && <Suspense fallback={null}><ScannerNotice notice={scannerQueue[0]} onClose={() => setScannerQueue((current) => current.slice(1))} onOpen={() => { inbox.readAll(); selectScannerNoticeStrategy(scannerQueue[0]); navigate('black-trade'); setScannerQueue((current) => current.slice(1)); }} /></Suspense>}
    <Toast item={toastItem} />
  </div>;
}

export default function App() {
  const sharedIntent = useMemo(() => { const params = new URLSearchParams(location.search); return params.has('invite') || params.has('meeting'); }, []);
  const telegramIntent = useMemo(() => isTelegramReturn(location.search), []);
  const [view, setView] = useState(sharedIntent || telegramIntent || new URLSearchParams(location.hash.slice(1)).has('registration') ? 'auth' : 'landing'); const [user, setUser] = useState(null); const [ready, setReady] = useState(false); const [sessionError, setSessionError] = useState('');
  useEffect(() => {
    let active = true;
    boundedBootstrap(async () => {
      const found = await api.me();
      if (!active) return null;
      if (found && new URLSearchParams(location.hash.slice(1)).has('registration')) { await api.logout(); return null; }
      return found;
    }).then((found) => {
      if (!active) return;
      if (!found) return;
      setUser(found); setView('app');
    }).catch((error) => { if (active) { setSessionError(error.message); setView('auth'); } }).finally(() => { if (active) setReady(true); });
    return () => { active = false; };
  }, [sharedIntent]);
  useEffect(() => {
    if (!user) return undefined;
    let active = true;
    const check = async () => {
      try {
        const state = await api.heartbeatSession();
        if (active && state?.accountStatus && state.accountStatus !== user.status) setUser((current) => current ? { ...current, status: state.accountStatus } : current);
      } catch {
        // A temporary heartbeat failure must never interrupt an active meeting.
        // Only the explicit logout action below clears the local session.
        if (!active) return;
      }
    };
    const timer = setInterval(check, 15_000); return () => { active = false; clearInterval(timer); };
  }, [user?.id, user?.status]);
  const logout = async () => { await api.logout(); setUser(null); setSessionError(''); setView(sharedIntent ? 'auth' : 'landing'); };
  if (!ready) return <div className="boot-screen"><span className="neural-loader"><i /><i /><i /></span><p>ALINEANDO SISTEMAS</p></div>;
  if (view === 'landing') return <Landing onEnter={() => setView('auth')} />;
  if (view === 'auth' && !user) return <><AuthGate onBack={() => setView(sharedIntent ? 'auth' : 'landing')} onAuthenticated={(current) => { setSessionError(''); setUser(current); setView('app'); }} />{sessionError && <div className="auth-session-alert" role="alert">{sessionError}</div>}</>;
  if (user?.status !== 'ACTIVE') return <BlockedAccess user={user} onLogout={logout} />;
  return <AppShell user={user} onUserChange={setUser} onLogout={logout} />;
}
