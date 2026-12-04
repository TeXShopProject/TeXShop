#!/usr/bin/env python3
"""taskdone of a script's typeset request waits for the task the run started (Issue #92), with
production code and nothing on screen.

Compiles the production request methods of TSDocument-AnnotationGuard.m, typesetRunHasTask, the end
of completeSaveFinished (after the tasks are started) and the part of
checkATaskStatusFromTerminationRoutine: that ends BibTeX, MakeIndex and MetaFont tasks, from
TSDocument-Jobs.m, in a stand-in document. The tasks are NSTask objects that are never launched.
Checked:
- a run that started BibTeX or MakeIndex (directly, or from a chapter at its root file) is waited
  for until that task ends; then taskdone is true;
- the end of a task the run did not start (an older one) does not end the request;
- a TeX run is waited for at the end of completeSaveFinished;
- a run that started nothing ends at once;
- a missing root file ends the chapter's request (TSDocument-RootFile.m).

--mutations breaks each rule in turn; every mutation must make the test fail.
"""
from pathlib import Path
import subprocess, sys, tempfile
from production_fragments import method, verify_embedded

root = Path(__file__).resolve().parents[1]
category = (root / 'Sources/Document/TSDocument-AnnotationGuard.m').read_text(encoding='utf-8')
jobs = (root / 'Sources/Typesetting/TSDocument-Jobs.m').read_text(encoding='utf-8')
rootfile = (root / 'Sources/Document/TSDocument-RootFile.m').read_text(encoding='utf-8')

request_class = category[category.index('@interface TSScriptTypesetRequest : NSObject'):]
request_class = request_class[:request_class.index('@implementation TSScriptTypesetRequest\n@end\n') + len('@implementation TSScriptTypesetRequest\n@end\n')]
names = ['- (void)takeTypesetRequestOptionsFrom:', '- (id)answerTaskDoneCommand:', '- (TSScriptTypesetRequest *)takeNextScriptTypesetRequest',
         '- (void)endScriptTypesetRequest:', '- (void)beginScriptTypesetRun:', '- (void)endScriptTypesetRunRefusedForAnnotations:']
methods = [method(category, n) for n in names] + [method(jobs, '- (BOOL)typesetRunHasTask')]
start = jobs.index('\tuseTempEngine = NO;\n\t// No job started: the PDF may be edited again.\n')
tail = jobs[start:jobs.index('\n}\n', start) + 1]
start = jobs.index('    if ((theTask == self.bibTask) || (theTask == self.indexTask) || (theTask == self.metaFontTask)) {')
aux = jobs[start:jobs.index('    if (theTask == self.backwardSyncTask)', start)]
start = rootfile.index('\t\t[self reportMissingRootFile: nameString forTask: task];\n')
missing = rootfile[start:rootfile.index('\n\t}\n', start) + 1]
fragments = ([(n, category, m) for n, m in zip(names, methods[:6])] + [('typesetRunHasTask', jobs, methods[6]),
             ('TSScriptTypesetRequest', category, request_class), ('completeSaveFinished: the end', jobs, tail),
             ('termination: BibTeX, MakeIndex, MetaFont', jobs, aux), ('checkRootFile_forTask: missing root', rootfile, missing)])

PROGRAM = r'''
#import <Cocoa/Cocoa.h>
static int failures;
#define CHECK(c, m) do { if (!(c)) { fprintf(stderr, "FAIL %d: %s\n", __LINE__, m); failures++; } } while (0)
enum { RootForTexing = 1, RootForTrashAUX = 6 };
@@REQUESTCLASS@@
@interface Command : NSObject
@property NSInteger scriptErrorNumber;
@property (copy) NSString *scriptErrorString;
@end
@implementation Command
@end
@interface TSDocument : NSObject {
@public
    BOOL taskDone, useTempEngine, _trashAUXForNextRequest, _trashAUXNextPDF, _trashAUXPDF, _typesetMayAskNext, _typesetMayAsk;
    NSUInteger _trashAUXRequest;
    TSScriptTypesetRequest *_scriptRequest, *_scriptRequestNext, *_scriptRequestRun;
}
@property NSTask *texTask, *bibTask, *indexTask, *metaFontTask;
@property id inputPipe, writeHandle;
@property NSUInteger locksEnded;
- (BOOL)typesetRunHasTask;
- (void)endScriptTypesetRunRefusedForAnnotations:(BOOL)refused;
- (void)takeTypesetRequestOptionsFrom:(TSDocument *)document;
- (TSScriptTypesetRequest *)takeNextScriptTypesetRequest;
- (void)beginScriptTypesetRun:(TSScriptTypesetRequest *)request;
- (id)answerTaskDoneCommand:(id)command;
@end
@implementation TSDocument
- (NSString *)annotationShownName { return @"main.pdf"; }
- (void)endTypesetAnnotationLock { self.locksEnded++; }
- (void)reportMissingRootFile:(NSString *)name forTask:(NSInteger)task {}
- (void)completeSaveFinishedTail
{
@@TAIL@@}
- (void)taskEnded:(NSTask *)theTask
{
@@AUX@@}
- (void)rootMissingForTask:(NSInteger)task
{
    NSString *nameString = @"book.tex";
@@MISSING@@}
@@METHODS@@
@end

static void ScriptAsks(TSDocument *d)
{
    d->taskDone = NO;
    d->_scriptRequest = [TSScriptTypesetRequest new];
    d->_scriptRequestNext = d->_scriptRequest;
    [d beginScriptTypesetRun:[d takeNextScriptTypesetRequest]];
}
static BOOL Done(TSDocument *d) { return [[d answerTaskDoneCommand:(id)[Command new]] boolValue]; }

int main(void) { @autoreleasepool {
    for (int viaRoot = 0; viaRoot < 2; viaRoot++)
        for (int kind = 0; kind < 3; kind++) {
            TSDocument *asked = [TSDocument new], *runs = viaRoot ? [TSDocument new] : asked;
            ScriptAsks(asked);
            if (viaRoot) {
                [runs takeTypesetRequestOptionsFrom:asked];
                [runs beginScriptTypesetRun:[runs takeNextScriptTypesetRequest]];
            }
            NSTask *task = [NSTask new];
            if (kind == 0) runs.bibTask = task; else if (kind == 1) runs.indexTask = task; else runs.metaFontTask = task;
            [runs completeSaveFinishedTail];
            CHECK(!Done(asked), "a BibTeX, MakeIndex or MetaFont run is waited for");
            [runs taskEnded:[NSTask new]];
            CHECK(!Done(asked), "the end of a task the run did not start changes nothing");
            [runs taskEnded:task];
            CHECK(Done(asked), "the end of the task ends the request");
            CHECK(runs.bibTask == nil && runs.indexTask == nil && runs.metaFontTask == nil, "the task is let go");
        }
    // A TeX run is waited for; its end is the end of the termination routine (run-annotation-guard.py).
    TSDocument *d = [TSDocument new];
    ScriptAsks(d);
    d.texTask = [NSTask new];
    [d completeSaveFinishedTail];
    CHECK(!Done(d) && d.locksEnded == 0, "a TeX run is waited for, and keeps its lock");
    // BibTeX ending while TeX runs: the request waits for TeX.
    d.bibTask = [NSTask new];
    NSTask *bib = d.bibTask;
    [d taskEnded:bib];
    CHECK(!Done(d), "a task ending while TeX runs does not end the request");
    // A run that started nothing ends at once, and its lock with it.
    d = [TSDocument new];
    ScriptAsks(d);
    [d completeSaveFinishedTail];
    CHECK(Done(d) && d.locksEnded == 1, "a run that started nothing ends at once");
    // A missing root file ends the chapter's request; other tasks for a root leave it.
    d = [TSDocument new];
    ScriptAsks(d);
    [d rootMissingForTask:RootForTrashAUX];
    CHECK(!Done(d), "a missing root for another task changes nothing");
    [d rootMissingForTask:RootForTexing];
    CHECK(Done(d) && d->taskDone, "a missing root file ends the request");
    if (failures) return 1;
    puts("PASS: taskdone waits for the BibTeX, MakeIndex, MetaFont or TeX task the run started");
} return 0; }
'''


def run(parts, label):
    program = (PROGRAM.replace('@@METHODS@@', '\n'.join(parts['methods'])).replace('@@REQUESTCLASS@@', request_class)
               .replace('@@TAIL@@', parts['tail']).replace('@@AUX@@', parts['aux']).replace('@@MISSING@@', parts['missing']))
    with tempfile.TemporaryDirectory(prefix='texshop-script-taskdone-') as tmp:
        tmp = Path(tmp)
        (tmp / 'test.m').write_text(program, encoding='utf-8')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-w', '-framework', 'Cocoa', str(tmp / 'test.m'), '-o', str(tmp / 'test')], check=True)
        if label == 'production':
            verify_embedded(program, fragments)
        return subprocess.run([str(tmp / 'test')], capture_output=True, text=True, timeout=60)


parts = {'methods': methods, 'tail': tail, 'aux': aux, 'missing': missing}
result = run(parts, 'production')
print(result.stdout, end='')
if result.returncode:
    print(result.stderr, end='')
    raise SystemExit('FAIL: taskdone of a script\'s typeset request')
if '--mutations' in sys.argv:
    mutations = {
        'TeX alone is waited for': ('methods', 'return self.texTask != nil || self.bibTask != nil || self.indexTask != nil || self.metaFontTask != nil;',
                                    'return self.texTask != nil;'),
        'the end of a task does not end the request': ('aux', '            if (! [self typesetRunHasTask])\n                [self endScriptTypesetRunRefusedForAnnotations:NO];\n', ''),
        'the end of a task ends the request while TeX runs': ('aux', '            if (! [self typesetRunHasTask])\n                [self endScriptTypesetRunRefusedForAnnotations:NO];\n',
                                                              '            [self endScriptTypesetRunRefusedForAnnotations:NO];\n'),
        'a run that started nothing waits': ('tail', '\tif (! [self typesetRunHasTask])\n\t\t[self endScriptTypesetRunRefusedForAnnotations:NO];\n', ''),
        'a run ends with its tasks started': ('tail', '\tif (! [self typesetRunHasTask])\n\t\t[self endScriptTypesetRunRefusedForAnnotations:NO];\n',
                                              '\t[self endScriptTypesetRunRefusedForAnnotations:NO];\n'),
        'a missing root file waits': ('missing', '\t\t\t[self endScriptTypesetRunRefusedForAnnotations:NO];\n', ''),
        'the request stays with the chapter': ('methods', '    _scriptRequestNext = document->_scriptRequestRun;\n', ''),
    }
    for name, (where, before, after) in mutations.items():
        changed = dict(parts)
        if where == 'methods':
            hits = [i for i, m in enumerate(changed['methods']) if before in m]
            assert len(hits) == 1, name
            ms = list(changed['methods']); ms[hits[0]] = ms[hits[0]].replace(before, after); changed['methods'] = ms
        else:
            assert changed[where].count(before) == 1, name
            changed[where] = changed[where].replace(before, after)
        r = run(changed, name)
        assert r.returncode and 'FAIL' in r.stderr, (name, r.stdout, r.stderr)
        print('DETECTED', name, '-', r.stderr.strip().splitlines()[0])
print('PASS: run-script-taskdone-tasks')
