#!/usr/bin/env python3
"""Preview › Combine Spreads (#81): the run of pdfTeX, the folders and the names.

Builds Tests/SpreadCombineJobProbe.m with Sources/Preview/TSSpreadCombineJob.m and TSSpreadCombine.m
(the code the app runs) and runs it in a private TMPDIR: stand-ins for pdftex that fail in each way
(an error with its log line, no output, a page too few, a page of another size or turned, a link,
killed, not there), one that writes a lot to both pipes and splits a progress line, one that ignores
TERM (cancelled, killed after two seconds), the environment and arguments pdfTeX gets, and the real
pdftex when it is on PATH; the names (255 bytes, whole characters), the folders (0700, removed with
their PDF, stale ones of gone processes only, links not followed) and the reading of TeX's errors.
Also another input.pdf when pdfTeX fails (asked for once), the copy of a PDF (its bytes, no lock), a PDF
put in its place (permissions and tags kept; read-only files and links not replaced) and a PDF turned by
the real pdftex, whose pages must look the same. Mutations of the job must fail it.
"""
import os, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PREVIEW = ROOT / 'Sources/Preview'

MUTATIONS = [
    ('the turn of a page not checked', 'CGPDFPageGetRotationAngle(page) == sheets[i].turn &&', ''),
    ('TEXINPUTS passed on', 'environment[@"LANG"] = @"C";', 'environment[@"LANG"] = @"C"; if (inherited[@"TEXINPUTS"]) environment[@"TEXINPUTS"] = inherited[@"TEXINPUTS"];'),
    ('a cancel never kills', 'kill(pid, SIGKILL);', '(void)pid;'),
    ('a wrapped error line not joined', 'lines[j].length >= 79', 'NO'),
    ('the folders followed through a link', 'int folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);\n    struct stat info;\n    if (folder >= 0 && (fstat',
     'int folder = openat(parent, name, O_RDONLY | O_DIRECTORY);\n    struct stat info;\n    if (folder >= 0 && (fstat'),
    ('a folder taken by its name alone', '(expected && (info.st_dev != expected->st_dev || info.st_ino != expected->st_ino))', 'NO'),
    ('a file with other links taken', ' || info.st_nlink != 1', ''),
    ('a later word of the first end taken for the second', 'if (self.finished || task == nil || task != _task)\n        return;\n    _task = nil;', 'if (self.finished || task == nil)\n        return;\n    _task = nil;'),
    ('another input asked for again and again', '    self.otherInput = nil;\n    NSArray', '    NSArray'),
    ('a lock copied', 'lchflags(to, 0) == 0 && ', ''),
    ('the attributes of a file lost', '[files replaceItemAtURL:url withItemAtURL:copy backupItemName:nil options:0 resultingItemURL:NULL error:NULL]', 'rename(ready, place) == 0'),
    ('a file that appeared replaced', 'renamex_np(ready, place, RENAME_EXCL)', 'rename(ready, place)'),
    ('a refused file replaced', 'access(place, W_OK) == 0 && mayReplace(url) &&', 'access(place, W_OK) == 0 &&'),
    ('an access list taken over', 'file = openx_np(path, how, security);', 'file = open(path, how, mode);'),
    ('another file under the name removed', ' && now.st_dev == made.st_dev && now.st_ino == made.st_ino', ''),
    ('a file beside others may read', 'mode_t mode = 0600;', 'mode_t mode = 0644;'),
    ('the permissions set by name', 'fchmod(file, 0666 & ~mask);', 'chmod(place, 0666 & ~mask);'),
    ('new files kept to the user', 'fchmod(file, 0666 & ~mask);', ';'),
    ('late output of an ended run taken', 'if (self.finished || task == nil || task != _task)\n        return;\n    [_pending', 'if (self.finished)\n        return;\n    [_pending'),
    ('the folder of a turned PDF left on failure', 'TSSpreadCombineRemoveWorkFolderOfURL(input);\n    return nil;', 'return nil;'),
    ('an end by a signal taken for success', 'task.terminationReason != NSTaskTerminationReasonExit || task.terminationStatus != 0', 'task.terminationReason == NSTaskTerminationReasonExit && task.terminationStatus != 0'),
]


def build(temp, job_source, name):
    out = temp / name
    r = subprocess.run(['clang', '-fobjc-arc', '-Wall', '-Werror', '-I', str(PREVIEW), str(ROOT / 'Tests/SpreadCombineJobProbe.m'),
                        str(job_source), str(PREVIEW / 'TSSpreadCombine.m'), '-framework', 'Cocoa', '-framework', 'Quartz', '-o', str(out)],
                       capture_output=True, text=True)
    return out if r.returncode == 0 else None, r.stderr


def run(probe, temp, pdftex):
    tmp = Path(tempfile.mkdtemp(dir=temp))
    env = dict(os.environ, TMPDIR=str(tmp) + '/', CFFIXED_USER_HOME=str(tmp))
    r = subprocess.run([str(probe), pdftex or '-'], capture_output=True, text=True, env=env, timeout=300)
    return r.returncode, r.stdout


def main():
    pdftex = shutil.which('pdftex')
    failures = 0
    with tempfile.TemporaryDirectory(prefix='combine-job-') as temp:
        temp = Path(temp)
        probe, errors = build(temp, PREVIEW / 'TSSpreadCombineJob.m', 'probe')
        if not probe:
            print('FAIL: the probe did not build\n' + errors[-3000:])
            return 1
        code, out = run(probe, temp, pdftex)
        print(out.strip())
        if code:
            failures += 1
        source = (PREVIEW / 'TSSpreadCombineJob.m').read_text()
        def check(entry):
            number, (name, old, new) = entry
            if source.count(old) != 1:
                return f'FAIL: mutation does not apply: {name}'
            own = temp / f'mutation{number}'
            own.mkdir()
            mutated = own / 'mutated.m'
            mutated.write_text(source.replace(old, new))
            shutil.copy(PREVIEW / 'TSSpreadCombineJob.h', own / 'TSSpreadCombineJob.h')
            mprobe, errors = build(own, mutated, 'mprobe')
            if not mprobe:
                return f'FAIL: mutation did not build: {name}\n{errors[-1500:]}'
            code, out = run(mprobe, own, None)
            # Caught by a check of the probe, not stopped before the checks.
            if code == 0 or 'FAIL ' not in out:
                return f'FAIL: mutation not detected: {name}'
            return f'mutation detected: {name}'

        # Mostly waiting: each run has stand-ins for pdftex that sleep.
        with ThreadPoolExecutor(max_workers=8) as pool:
            for line in pool.map(check, enumerate(MUTATIONS)):
                print(line)
                failures += line.startswith('FAIL')
    if not pdftex:
        print('note: pdftex is not on PATH; the run with the real pdftex was left out')
    print('PASS: the run of pdfTeX, the folders and the names' if not failures else f'FAIL: {failures} problems')
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(main())
