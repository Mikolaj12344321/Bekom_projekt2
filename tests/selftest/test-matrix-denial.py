#!/usr/bin/env python3
"""Unit tests: mock CLI/socket replies; not evidence of live network operation."""
import csv
import pathlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
import run_matrix as m

with m.DEFAULT_CASES.open() as f:
    CASES = {r['id']: r for r in csv.DictReader(f)}

GOOD = subprocess.CompletedProcess([], 0, '10.10.10.20 dev wg0', '')
BAD = subprocess.CompletedProcess([], 2, '', 'RTNETLINK answers: Network is unreachable')
ERR = ('OSERROR', 'OSERROR:errno=101:[Errno 101] Network unreachable')
OK = ('ALLOW', 'ALLOW:tcp_connected')

class DenialTests(unittest.TestCase):
    def run_route(self, tid, replies, probes):
        with patch.object(m, 'container_running', return_value=True), \
             patch.object(m, 'check_port_listening', return_value=(True,'listening')), \
             patch.object(m, 'run_cmd', side_effect=replies) as cli, \
             patch.object(m, 'probe_socket', side_effect=probes):
            record = m.execute_case(CASES[tid], '', False, 1.8)
        return record, cli

    def test_all_four_route_denials(self):
        for tid, spec in m.ROUTE_DENIAL_CASES.items():
            with self.subTest(tid=tid):
                result, cli = self.run_route(tid, [GOOD,BAD], [OK,ERR])
                self.assertEqual((result['status'],result['actual']), ('PASS','NO_ROUTE'))
                self.assertEqual(result['nft_counter_after'], '')
                args = cli.call_args_list[1].args[0]
                self.assertIn(spec[3], args)
                if spec[5]: self.assertEqual(args[-2:], ['iif','lan0'])
                else: self.assertNotIn('iif', args)

    def test_route_present_is_fail(self):
        result,_ = self.run_route('T-F03-NEG1', [GOOD,GOOD], [])
        self.assertEqual(result['status'],'FAIL')

    def test_unrelated_ip_error_is_fail(self):
        other = subprocess.CompletedProcess([], 1, '', 'Permission denied')
        result,_ = self.run_route('T-F03-NEG1', [GOOD,other], [])
        self.assertEqual(result['status'],'FAIL')

    def test_bad_control_route_is_fail(self):
        result,_ = self.run_route('T-F03-NEG1', [BAD,BAD], [])
        self.assertEqual(result['status'],'FAIL')

    def test_control_connection_down_is_fail(self):
        result,_ = self.run_route('T-F03-NEG1', [GOOD,BAD], [('DROP','TIMEOUT'),ERR])
        self.assertEqual(result['status'],'FAIL')

    def test_socket_unexpected_errors_or_connections_fail(self):
        for response in [('OSERROR','OSERROR:errno=13:Permission denied'),('DROP','TIMEOUT'),OK]:
            with self.subTest(response=response):
                result,_ = self.run_route('T-F99-NEG4',[GOOD,BAD],[OK,response])
                self.assertEqual(result['status'],'FAIL')

    def test_generic_socket_error_still_fails(self):
        with patch.object(m,'container_running',return_value=True), \
             patch.object(m,'check_port_listening',return_value=(True,'listening')), \
             patch.object(m,'read_nft_ruleset',return_value=None), \
             patch.object(m,'probe_socket',return_value=ERR):
            result = m.execute_case(CASES['T-F11-NEG1'],'',False,1.8)
        self.assertEqual((result['status'],result['actual']),('FAIL','OSERROR'))

    def test_port_fixture_created_and_cleaned(self):
        with patch.object(m,'container_running',return_value=True), \
             patch.object(m,'check_port_listening',side_effect=[(False,'port_tcp_9999_not_listening'),(True,'listening')]), \
             patch.object(m,'start_ephemeral_listener',return_value='/tmp/fixture.pid') as start, \
             patch.object(m,'stop_ephemeral_listener') as stop, \
             patch.object(m,'read_nft_ruleset',return_value=None), \
             patch.object(m,'probe_socket',return_value=('DROP','TIMEOUT')):
            result = m.execute_case(CASES['T-F99-NEG1'],'',False,1.8)
        self.assertEqual(result['status'],'PASS')
        self.assertIn('listener=ephemeral',result['details'])
        start.assert_called_once_with('web01','TCP',9999)
        stop.assert_called_once_with('web01','/tmp/fixture.pid')

    def test_missing_real_service_is_fail_without_fixture(self):
        with patch.object(m,'container_running',return_value=True), \
             patch.object(m,'check_port_listening',return_value=(False,'port_tcp_5432_not_listening')), \
             patch.object(m,'start_ephemeral_listener') as start:
            result=m.execute_case(CASES['T-F11-NEG1'],'',False,1.8)
        self.assertEqual((result['status'],result['actual']),('FAIL','PRECHECK_SERVICE_DOWN'))
        start.assert_not_called()

    def test_route_report_uses_route_proof_not_nft(self):
        result,_=self.run_route('T-F03-NEG1',[GOOD,BAD],[OK,ERR])
        with tempfile.TemporaryDirectory() as d, patch.object(m,'container_running',return_value=False):
            m.write_reports(pathlib.Path(d),[result],'full','')
            path=pathlib.Path(d)/result['evidence_path']
            self.assertTrue(path.is_file())
            self.assertIn('NO_ROUTE',path.read_text())
            self.assertIn('proxy_tcp=ALLOW',path.read_text())

if __name__ == '__main__':
    unittest.main(verbosity=2)
