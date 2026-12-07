import { parseScannerNotice, scannerNoticeTitle } from '../services/scanner-presentation';
import { eventTone } from '../services/scanner-analytics';
import '../scanner-notification-label.css';

export function ScannerNotificationLabel({ notice }) {
  const { event } = parseScannerNotice(notice);
  if (!event) return scannerNoticeTitle(notice);
  return <><span className={`bgt-badge ${eventTone(event)}`}>{event}</span> {String(scannerNoticeTitle(notice)).replace(/^(?:🔵|🔴|✅)?\s*(?:BUY|SELL|TP[123]|SL)\s*(?:·\s*)?/u, '')}</>;
}
