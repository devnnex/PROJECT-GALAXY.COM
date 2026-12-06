import unittest
from datetime import datetime, timezone
from tempfile import TemporaryDirectory
from pathlib import Path
from news_calendar import ical_events, bls_schedule, local_instant, NY, BOGOTA, fed_schedule
from service import Store, feed, next_sync_delay, synchronize

UTC=timezone.utc
NOW=datetime(2026,12,6,17,tzinfo=UTC)

def calendar(title='Employment Situation',date='20270108T083000',status=''):
    return f'BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:fixture-1\nSUMMARY:{title}\nDTSTART;TZID=US-Eastern:{date}\n{status}END:VEVENT\nEND:VCALENDAR'

def table(date='Jan. 8, 2027',reference='December 2026'):
    return f'<table class="release-list"><tr><td>{reference}</td><td>{date}</td><td>08:30 AM</td></tr></table>'

class CalendarTests(unittest.TestCase):
    def test_iana_est_edt_for_each_authorized_family(self):
        for family,name in [('US_NFP','Employment Situation'),('US_CPI','Consumer Price Index'),('US_PPI','Producer Price Index')]:
            for date,ics,hour in [('Jan. 8, 2027','20270108T083000',8),('Jul. 2, 2027','20270702T083000',7)]:
                event=bls_schedule(table(date),family,NOW,ical_events(calendar(name,ics)))[0]
                self.assertEqual(datetime.fromisoformat(event['scheduled_at_bogota']).hour,hour)
                self.assertTrue(event['trading_allowed'])
                self.assertIsNone(event['actual_value'])
                self.assertIsNone(event['forecast_value'])

    def test_2027_dst_boundaries_and_november_examples(self):
        for date,hour in [('2027-03-13',8),('2027-03-14',7),('2027-11-06',7),('2027-11-07',8),('2027-11-05',7),('2027-11-10',8)]:
            instant=local_instant(datetime.fromisoformat(date+'T08:30:00'))
            self.assertEqual(instant.astimezone(BOGOTA).hour,hour)

    def test_ambiguous_and_nonexistent_clocks_rejected(self):
        for time in ('2027-03-14T02:30:00','2027-11-07T01:30:00'):
            with self.assertRaisesRegex(ValueError,'UNCERTAIN'):
                local_instant(datetime.fromisoformat(time))

    def test_ics_unfolding_cancellation_and_unknown_timezone(self):
        self.assertEqual(ical_events(calendar('Employment Situ\n ation'))[0]['name'],'Employment Situation')
        item=bls_schedule(table(),'US_NFP',NOW,ical_events(calendar(status='STATUS:CANCELLED\n')))[0]
        self.assertFalse(item['trading_allowed'])
        self.assertEqual(item['verification_status'],'CANCELLED')
        with self.assertRaises(ValueError):ical_events(calendar().replace('US-Eastern','Unknown/Zone'))

    def test_official_disagreement_is_not_tradable(self):
        source=calendar(date='20270107T083000').replace('END:VCALENDAR',calendar(date='20270109T083000').split('BEGIN:VCALENDAR')[1])
        item=bls_schedule(table(),'US_NFP',NOW,ical_events(source))[0]
        self.assertEqual(item['verification_status'],'DISPUTED')
        self.assertFalse(item['trading_allowed'])

    def test_official_release_table_beyond_ics_coverage_is_primary(self):
        event=bls_schedule(table(),'US_NFP',NOW,ical_events(calendar(date='20261204T083000')))[0]
        self.assertTrue(event['trading_allowed'])
        self.assertIsNone(event['source_uid'])

    def test_reference_identity_survives_rescheduling(self):
        a=bls_schedule(table(),'US_NFP',NOW,ical_events(calendar()))[0]
        b=bls_schedule(table('Jan. 9, 2027'),'US_NFP',NOW,ical_events(calendar(date='20270109T083000')))[0]
        self.assertEqual(a['event_id'],b['event_id'])
        with TemporaryDirectory() as directory:
            store=Store(Path(directory)/'db.sqlite')
            store.record([a],['US_NFP'],NOW)
            store.record([b],['US_NFP'],NOW)
            self.assertEqual(len(store.events()),1)
            self.assertEqual(store.events()[0]['audit_log'][-1]['action'],'RESCHEDULED')
            store.record([],['US_NFP'],NOW)
            self.assertEqual(store.events()[0]['verification_status'],'CANCELLED')

    def test_download_failure_preserves_local_evidence(self):
        with TemporaryDirectory() as directory:
            store=Store(Path(directory)/'db.sqlite')
            original=bls_schedule(table(),'US_NFP',NOW,ical_events(calendar()))[0]
            store.record([original],['US_NFP'],NOW)
            def failed(_):raise OSError('offline')
            self.assertIn('ics',synchronize(store,NOW,failed))
            self.assertEqual(store.events()[0]['last_verified_at'],original['last_verified_at'])
            self.assertTrue(store.events()[0]['trading_allowed'])

    def test_grouped_ics_components_do_not_multiply_orders(self):
        source=calendar()+calendar('Unemployment Rate')
        self.assertEqual(len(bls_schedule(table(),'US_NFP',NOW,ical_events(source))),1)

    def test_fed_explicit_time_only_and_no_trading(self):
        source='<h4 class="col-md-12">FOMC Meetings </h4><div class="panel-body"><div class="col-xs-2"><p>2:30 p.m.</p></div><div class="col-xs-7"><p>FOMC Press Conference</p></div><div class="col-xs-3"><p>9</p></div></div><h4>Statistical Releases</h4>'
        events=fed_schedule(source,2026,12,NOW)
        self.assertEqual(len(events),1)
        self.assertFalse(events[0]['trading_allowed'])
        self.assertIsNone(events[0]['execution_at_utc'])
        self.assertEqual(events[0]['scheduled_at_bogota'],'2026-12-09T14:30:00-05:00')
        self.assertEqual(fed_schedule(source.replace('2:30 p.m.',''),2026,12,NOW),[])

    def test_feed_excludes_fomc_and_includes_verified_age(self):
        event=bls_schedule(table(),'US_NFP',NOW,ical_events(calendar()))[0]
        content=feed([event,{**event,'event_type':'US_FOMC'}],NOW,True)
        self.assertEqual(len(content.splitlines()),2)
        self.assertTrue(content.startswith(f'1,{int(NOW.timestamp())},1,3600,0'))

    def test_preflight_frequency(self):
        event=bls_schedule(table(),'US_NFP',NOW,ical_events(calendar()))[0]
        self.assertEqual(next_sync_delay([event],datetime(2027,1,8,13,25,tzinfo=UTC)),120)
        self.assertEqual(next_sync_delay([event],datetime(2027,1,8,12,30,tzinfo=UTC)),300)

if __name__=='__main__':unittest.main()
