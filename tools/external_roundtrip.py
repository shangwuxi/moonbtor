#!/usr/bin/env python3
"""Run a real DIMACS roundtrip through an independent Python exhaustive SAT solver.
The tiny fixture has <=20 variables; this is a correctness oracle, not a scalable solver.
"""
from itertools import product
from pathlib import Path
import os
import subprocess
import sys

from dimacs_export import parse_export

ROOT = Path(__file__).resolve().parents[1]


def solve_export(text):
    n, clauses = parse_export(text, max_variables=20)
    for bits in product([False, True], repeat=n):
        if all(any(bits[abs(lit) - 1] == (lit > 0) for lit in clause) for clause in clauses):
            return bits, len(clauses)
    raise ValueError('Expected a satisfiable DIMACS example, found no assignment')


def main():
    target = sys.argv[1] if len(sys.argv) > 1 else 'js'
    cmd = ['moon', 'run', 'examples/export', '--target', target, '--quiet']
    result = subprocess.run(cmd, cwd=ROOT, check=True, stdout=subprocess.PIPE)
    bits, count = solve_export(result.stdout.decode('utf-8'))
    values = ' '.join(str(i if bit else -i) for i, bit in enumerate(bits, 1))
    env = os.environ.copy()
    env['MOONBTOR_ASSIGNMENT'] = f's SATISFIABLE\nv {values} 0'
    subprocess.run(['moon', 'run', 'examples/external', '--target', target, '--quiet'],
                   cwd=ROOT, env=env, check=True)
    print(f'independent external roundtrip: {len(bits)} variables, {count} clauses')


if __name__ == '__main__':
    main()
