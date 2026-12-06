import unittest
from replay import replay

class ReplayTests(unittest.TestCase):
    def setUp(self):
        # Entirely synthetic fixtures, NOT evidence of historical returns.
        self.event=dict(event_id='fixture',event_type='US_NFP',trading_allowed=True,
            scheduled_at_utc='2027-01-08T13:30:00Z',known_at_utc='2027-01-07T13:00:00Z',
            source_url='https://www.bls.gov/schedule/',historical_snapshot=True)
        self.policy=dict(lots=1,tickSize=.25,profitPerPriceUnitPerLot=1,stopLossUSD=10,
            takeProfitUSD=20,expirySeconds=120,maxSpreadUSD=2,commissionRoundTripPerLot=1,
            latencySeconds=0,entrySlippageUSD=.5,exitSlippageUSD=.5,executionToleranceSeconds=2)
        self.ticks=[dict(at_utc='2027-01-08T13:29:00Z',bid=4249,ask=4250),
                    dict(at_utc='2027-01-08T13:30:00Z',bid=4270,ask=4271),
                    dict(at_utc='2027-01-08T13:30:01Z',bid=4280,ask=4281)]
    def test_gap_costs_and_same_window_grouping(self):
        result=replay([self.event,{**self.event,'event_id':'other-component'}],self.ticks,self.policy)
        self.assertEqual(result['placed'],1)
        self.assertEqual(result['results'][0]['entryFilled'],4271.5)
        self.assertEqual(result['netProfit'],7)
        self.assertEqual(result['closedTrades'],1)
    def test_lookahead_and_incomplete_risk_rejected(self):
        with self.assertRaisesRegex(ValueError,'LOOKAHEAD'):
            replay([{**self.event,'known_at_utc':'2027-01-08T13:31:00Z'}],self.ticks,self.policy)
        with self.assertRaises(ValueError):replay([self.event],self.ticks,{})
    def test_fomc_spread_expiry_and_missing_window(self):
        self.assertEqual(replay([{**self.event,'event_type':'US_FOMC'}],self.ticks,self.policy)['placed'],0)
        result=replay([self.event],[{**self.ticks[0],'bid':4200}],self.policy)
        self.assertEqual(result['results'][0]['state'],'BLOCKED')
        result=replay([self.event],self.ticks[1:],self.policy)
        self.assertEqual(result['results'][0]['state'],'SKIPPED')
        result=replay([self.event],[self.ticks[0],dict(at_utc='2027-01-08T13:32:00Z',bid=4249,ask=4250)],self.policy)
        self.assertEqual(result['results'][0]['state'],'EXPIRED')
        self.assertIsNone(result['netProfit'])
    def test_pre_news_trigger_is_identified(self):
        ticks=[self.ticks[0],{**self.ticks[1],'at_utc':'2027-01-08T13:29:30Z'}]
        result=replay([self.event],ticks,self.policy)
        self.assertEqual(result['preNewsTriggers'],1)
        self.assertIsNone(result['netProfit'])

if __name__=='__main__':unittest.main()
