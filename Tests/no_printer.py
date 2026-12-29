"""Run a test program that cannot reach a printer.

AppKit turns a print whose folder is gone into a job for the default printer, so a test that
prints to files only may still print on paper. The sandbox keeps the program from the printing
system and from its error dialogs, and the program is not started unless it does."""
import subprocess, sys

PROFILE = '''(version 1)
(allow default)
(deny network-outbound (literal "/private/var/run/cupsd") (remote tcp "*:631"))
(deny mach-lookup (global-name-regex #"(?i)(print|cups|UNCUserNotification|UserNotificationCenter)"))
'''
CONNECT = '''import errno, socket, sys
def denied(family, address):
    try: socket.socket(family).connect(address)
    except OSError as error: return error.errno == errno.EPERM
    return False
sys.exit(0 if denied(socket.AF_UNIX, '/private/var/run/cupsd') and denied(socket.AF_INET, ('127.0.0.1', 631)) else 1)
'''


def run_without_printer(arguments, **options):
    sandbox = ['/usr/bin/sandbox-exec', '-p', PROFILE]
    if subprocess.run([*sandbox, sys.executable, '-c', CONNECT]).returncode:
        raise SystemExit('FAIL: the printing system is within reach; nothing was run')
    return subprocess.run([*sandbox, *arguments], **options)
