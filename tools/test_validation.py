"""Offline regressions for the validation tools; run normally and with python -O."""
import base64
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import external_roundtrip
import upstream_compat
import z3_interop
from dimacs_export import parse_export


class ExportTests(unittest.TestCase):
    def test_signed_literals_comments_and_empty_clause(self):
        text = 'c--------\r\np cnf 2 2\r\n-1 0\r\nc example\r\n\r\n2 0\r\n'
        self.assertEqual(external_roundtrip.solve_export(text), ((False, True), 2))
        self.assertEqual(parse_export('p cnf 0 1\n0', max_variables=20), (0, [[]]))
        with self.assertRaisesRegex(ValueError, 'no assignment'):
            external_roundtrip.solve_export('p cnf 0 1\n0')

    def test_only_lf_ends_a_comment(self):
        for separator in ('\r', '\v', '\f', '\x85', '\u2028', '\u2029'):
            text = 'p cnf 1 1\nc note' + separator + '-1 0\n'
            with self.subTest(separator=separator), self.assertRaisesRegex(ValueError, 'clauses'):
                parse_export(text, max_variables=20)
        self.assertEqual(parse_export('p cnf 1 1\nc note\r\n-1 0\r\n', max_variables=20),
                         (1, [[-1]]))

    def test_bad_exports_are_not_solved(self):
        for text in ('', 'p sat 1 0', 'p cnf 1 0 extra', 'p cnf -1 0', 'p cnf 1 -1',
                     'p cnf 1 1', 'p cnf 1 0\n1 0', 'p cnf 1 1\n1', 'p cnf 1 1\n1 -1',
                     'p cnf 1 1\n0 1 0', 'p cnf 1 1\n-2 0', 'p cnf 1 1\n2 0',
                     'p cnf 1 1\n-0 0', 'p cnf 1 1\n1 0 c---', 'p cnf 10 1\n1_0 0'):
            with self.subTest(text=text), self.assertRaises(ValueError):
                external_roundtrip.solve_export(text)

    def test_variable_limit_precedes_enumeration(self):
        self.assertEqual(len(external_roundtrip.solve_export('p cnf 20 0')[0]), 20)
        with patch.object(external_roundtrip, 'product') as enumerate_bits:
            with self.assertRaisesRegex(ValueError, 'limit is 20'):
                external_roundtrip.solve_export('p cnf 21 0')
            enumerate_bits.assert_not_called()


class Z3Tests(unittest.TestCase):
    def test_disagreement_stops_oracle(self):
        with patch.object(z3_interop, 'zvalue', return_value=-1), patch('subprocess.run') as run:
            with self.assertRaisesRegex(RuntimeError, 'Z3=-1, expected='):
                z3_interop.main()
            run.assert_not_called()

    def test_bad_or_unsatisfiable_export_never_reaches_decoder(self):
        for cnf, error, reason in ((b'p cnf 1 2\n1 0', ValueError, 'clauses'),
                                   (b'p cnf 1 2\n1 0\n-1 0', RuntimeError, 'unsat')):
            with self.subTest(cnf=cnf), patch.object(z3_interop, 'OPS', []):
                result = subprocess.CompletedProcess([], 0, stdout=cnf)
                with patch('subprocess.run', return_value=result) as run:
                    with self.assertRaisesRegex(error, reason):
                        z3_interop.main()
                    run.assert_called_once()


class UpstreamTests(unittest.TestCase):
    def check_report(self, samples, codes, statuses, error=None):
        tree = [{'path': f'examples/btorsim/{i}.btor2', 'sha': str(i)} for i in range(len(samples))]
        blobs = [{'content': base64.b64encode(sample)} for sample in samples]
        results = [subprocess.CompletedProcess([], code, b'', b'') for code in codes]
        with tempfile.TemporaryDirectory() as out, patch.object(sys, 'argv', ['compat', out]), \
                patch.object(upstream_compat, 'api', side_effect=[{'tree': tree}, *blobs, {'content': ''}]), \
                patch('subprocess.run', side_effect=results), patch('builtins.print'):
            if error:
                with self.assertRaisesRegex(SystemExit, error):
                    upstream_compat.main()
            else:
                upstream_compat.main()
            report = json.loads((Path(out) / 'upstream-compat.json').read_text(encoding='utf-8'))
            self.assertEqual([r['status'] for r in report['fixtures']], statuses)

    def test_any_failure_is_fatal_even_after_success(self):
        self.check_report([b'good', b'bad'], [0, 1], ['pass', 'fail'], '1 upstream parser')

    def test_no_executed_samples_is_not_success(self):
        self.check_report([], [], [], 'No upstream parser checks ran')
        self.check_report([b'x' * 24001], [], ['not-run'], 'No upstream parser checks ran')

    def test_skipped_samples_remain_distinct_from_failures(self):
        self.check_report([b'x' * 24001, b'good'], [0], ['not-run', 'pass'])


if __name__ == '__main__':
    unittest.main()
