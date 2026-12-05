"""What became of a mutation run in a child process of a test.

A mutation is detected only when it was made and a check of the test then failed: the child
exits with 1 and prints a FAIL line, without a Python traceback. A child that cannot make the
mutation (its text is not in exactly one place) exits with NOT_MADE; one that stops with an
error, or passes, has not detected it either. A child whose probe could not be built or stopped
without a failed check exits with BROKEN, and so does one in which a program it ran did not end in time.
"""
import os
import subprocess
import sys

# The exit status of a mutation that cannot be made.
NOT_MADE = 2
# The exit status of a test whose probe could not be built, or stopped without a failed check.
BROKEN = 3


def not_made(name, why):
    """Ends a child that cannot make the mutation `name`."""
    print(f'mutation {name} cannot be made: {why}', file=sys.stderr)
    sys.exit(NOT_MADE)


def _timeout_is_broken(kind, value, traceback):
    """A program that did not end in time has not failed a check: the test ends as BROKEN, whatever it
    printed before."""
    if issubclass(kind, subprocess.TimeoutExpired):
        sys.stdout.flush()
        print(f'ERROR: {value}', file=sys.stderr)
        sys.stderr.flush()
        os._exit(BROKEN)
    _excepthook(kind, value, traceback)


_excepthook = sys.excepthook
sys.excepthook = _timeout_is_broken


def broken(why):
    """Ends a test whose checks could not run: a failed build is not a failed check."""
    print(f'ERROR: {why}', file=sys.stderr)
    sys.exit(BROKEN)


def probe_check_failed(result):
    """Whether a probe ended because one of its checks failed: a status above 0 and a FAIL line.
    A probe killed by a signal, or ending with another status and no FAIL line, did not."""
    output = (result.stdout or '') + (result.stderr or '')
    return result.returncode > 0 and any(line.lstrip().startswith('FAIL') for line in output.splitlines())


def require_failed_check(name, result):
    """In a run with the mutation `name`: ends the test with BROKEN when the probe stopped without a
    failed check; True when a check failed."""
    if result.returncode == 0:
        return False
    if not probe_check_failed(result):
        lines = [line for line in ((result.stdout or '') + (result.stderr or '')).splitlines() if line.strip()]
        broken(f'with the mutation {name} the probe stopped without a failed check (status {result.returncode}): '
               f'{lines[-1] if lines else "no output"}')
    return True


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
    if result.returncode == BROKEN:
        return 'could not run its checks'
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


def replace_counted(text, old, new, name, count=1):
    """`text` with the `count` places of `old` replaced by `new`; ends the run as not made when `old`
    is in another number of places."""
    found = text.count(old)
    if found != count:
        not_made(name, f'{found} places, not {count}, for {old[:80]!r}')
    return text.replace(old, new)
