# WHPX M0–M2 recovery checkpoint

Paused by request on 2026-12-31 at 08:02 UTC+8. **Wait for explicit user
authorization to resume.** This supersedes the older 04:15 local handoff.
Read all of AGENTS.md, then SPEC.md, ACCEPTANCE.md and TODO.md.

## Source and artifacts

- CS64 working tree C:\Users\Share\AppData\Local\Temp\Share\smolvm.
  dsoyet/smolvm branch whpx-m02-paused. The commit containing this document
  is the checkpoint. Its parent dc1965f639fb901d38e808720e9502f2863a1572
  was already pushed to main. No previous history was reset or rewritten.
- Integrated CLI 4d7f72151777e5fb30323152dbe3071c398d7ba3. Baseline
  b3955ce1174e48e7008a3e6585d47ca00cb44366. Later changes are harness/docs.
- dsoyet/libkrun whpx-stability at 347a24b8698ea794d27f36dd2cab115b5a0e3ad6
  is the pinned, remotely verified runtime. Original a5cd9c9d61ee729e91895cb29eda3129902c0a47.
  The separate whpx-device-tests branch at 05ecb2fc64f5838b96673d2337a6075910ed8039
  changes only tests. Do not silently repin. libkrunfw remains
  0183e7ed19c0da6c6814ff293ec257611fdb45d9 from smol-machines.
- CS64 Windows 11 Enterprise 26300.9457, i9-13980HX, 96 GiB, WHP functional.
  C is D:\whpx-m02\native. D is dist\smolvm-1.40.12-windows-x86_64.
  ZIP D:\whpx-m02\smolvm-1.40.12-windows-x86_64.zip. Verify against
  ACCEPTANCE.md. Preserve build worktrees and PDBs under D:\whpx-m02\build.
  Keep installed Scoop 1.45.5 separate. No automatic restart or upgrade.

## Evidence and handoff

Under D:\whpx-m02 preserve f\mix3 including both original disks. The live
VMM lost all progress at about 2993 s. No registers were available then.
No attribution to the injected defects is justified. See ACCEPTANCE.md for
the timeline and completed gates. The 100 cycles, isolated tests, two and
four VM runs, four-hour continuous run and paired isolated retests are done.

Under D:\whpx-m02\next-a245cf keep host.json, C, D, traceD, evaluation2.txt,
intervals.txt, losttick, shutdown, filter.log, ud2, inject, devtest, offline
and remount logs and disk copies. Both 60-minute replays and a separate
60-minute WHP diagnostic completed. The old interrupted run is superseded.
Only losttick has the injected heartbeat-loss stacks and registers. Protect
all dumps, RAM, logs and symbols locally. Never upload them. The real stall
did not recur. No agent or test process should be resumed from an old PID.

All agents finished and were instructed to stay stopped. Diagnosis reviewed
WHP and the separate RAW API abort. Guest verified recovery counters.
Review prepared test-only Windows fixtures. The lead ran the outstanding
checks and published the test branch. Prior build and manager work is
recorded in ACCEPTANCE.md. No active queue, automatic resume or device lease.
The desktop was not acquired by this session. Lab handles were released.

## Next authorized work

1. Check worktrees, remote tips, module hashes, the host and available lab
   locks before any new work. No competing stress runs. Never act on stale
   PID files or delete evidence. Use new isolated D: paths, the exclusive
   D:\whpx-m02\cs64-whpx.lock handle and the unchanged SPEC limits.
2. Do not repeat passed tests or rebuild unchanged binaries. Seek a targeted
   reproduction of the unresolved stall with -DumpOnFailure. Use -WhpStats
   only separately. Decode new captures with D:\whpx-m02\decode\decode.py
   against that run's probe\kallsyms. Require controlled before/after evidence.
3. Keep reported unexpected exits, controlled performance attribution and
   the external RAW API issue distinct. See TODO.md. No acceptance or global
   replacement until the failed gates are resolved.
