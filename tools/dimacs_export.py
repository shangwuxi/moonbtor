"""Check MoonBTOR's one-clause-per-line DIMACS output before solving it."""
import re


def parse_export(text, *, max_variables):
    # Match MoonBit: only LF ends a comment. CR is whitespace, including in CRLF.
    lines = (line.strip(' \t\r') for line in text.split('\n'))
    rows = (re.split(r'[ \t\r]+', line) for line in lines if line and not line.startswith('c'))
    header = next(rows, [])
    if (len(header) != 4 or header[:2] != ['p', 'cnf'] or
            not all(re.fullmatch(r'[0-9]+', word) for word in header[2:])):
        raise ValueError('Expected DIMACS header: p cnf <variables> <clauses>')
    variables, count = map(int, header[2:])
    if variables > max_variables:
        raise ValueError(f'DIMACS declares {variables} variables; limit is {max_variables}')

    clauses = []
    for index, row in enumerate(rows, 1):
        if row[-1] != '0':
            raise ValueError(f'DIMACS clause {index} is missing its final zero')
        clause = []
        for word in row[:-1]:
            if not re.fullmatch(r'-?[0-9]+', word):
                raise ValueError(f'Invalid literal {word!r} in DIMACS clause {index}')
            literal = int(word)
            if not 1 <= abs(literal) <= variables:
                raise ValueError(f'Literal {literal} out of range in DIMACS clause {index}')
            clause.append(literal)
        clauses.append(clause)  # A bare zero denotes an empty (unsatisfiable) clause.
    if len(clauses) != count:
        raise ValueError(f'DIMACS declares {count} clauses, found {len(clauses)}')
    return variables, clauses
