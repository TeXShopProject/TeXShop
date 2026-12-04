"""What became of a mutation run in a child process of a test.

A mutation is detected only when it was made and a check of the test then failed: the child
exits with 1 and prints a FAIL line, without a Python traceback. A child that cannot make the
mutation (its text is not in exactly one place) exits with NOT_MADE; one that stops with an
error, or passes, has not detected it either.
"""
import sys

# The exit status of a mutation that cannot be made.
NOT_MADE = 2


def not_made(name, why):
    """Ends a child that cannot make the mutation `name`."""
    print(f'mutation {name} cannot be made: {why}', file=sys.stderr)
    sys.exit(NOT_MADE)


def outcome(result):
    """'detected', 'missed', 'not made' or 'stopped with an error (exit N)' for a finished child."""
    output = (result.stdout or '') + (result.stderr or '')
    if result.returncode == 1 and 'Traceback' not in output and any(
            line.startswith('FAIL') for line in output.splitlines()):
        return 'detected'
    if result.returncode == 0:
        return 'missed'
    if result.returncode == NOT_MADE:
        return 'not made'
    return f'stopped with an error (exit {result.returncode})'


def report(name, result):
    """Prints the outcome of the mutation `name`; True when it was detected."""
    what = outcome(result)
    lines = [line for line in ((result.stdout or '') + (result.stderr or '')).splitlines() if line.strip()]
    if what == 'detected':
        first = next(line for line in lines if line.startswith('FAIL'))
        print(f'PASS: detected mutation {name}: {first}')
        return True
    print(f'FAIL: mutation {name} {what}: {lines[-1] if lines else ""}')
    return False
