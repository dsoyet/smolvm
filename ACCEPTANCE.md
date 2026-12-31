# CS64 WHP stability acceptance

**FAIL — one mixed run lost guest progress and control.** Keep the integrated
build experimental. On December 31 the matched baseline, integrated build and
instrumented integrated build each ran another hour without reproducing the
stall. No unexpected VMM exit was observed during normal workloads. The
injection results below do not establish the cause of the original incident.

Scope is Windows x86_64. Unreproduced field incidents remain open. All times
below refer to local time (UTC+8). See [procedure](tests/whpx/README.md) and
[build and diagnosis](docs/whpx-stability.md). Evidence stays on CS64 under
D:\whpx-m02. Raw logs, mock state, test images and dumps are excluded from Git.

## Environment and identity

2026-12-30 through 2026-12-31 on CS64, Windows 11 Enterprise 26H2 build 26300.9457. Core i9-13980HX,
8 P cores with SMT and 16 E cores, 32 logical CPUs. Balanced power, AC.
96 GiB installed. Idle preflight recorded 72,885,686,272 bytes available,
79,920,013,312 committed of 117,706,047,488. Automatic C: page file 14,336 MiB.
Free bytes C: 104,179,638,272, D: 460,810,178,560, E: 374,088,568,832.
One existing machine directory and no running VMM in preflight-idle.json.
Hyper-V management namespace unavailable. HypervisorPlatform InstallState 2
conflicts with WHvGetCapability returning S_OK and present=1. WHP execution was
verified directly. No feature, power, page file or global installation changes.
At resumption, the Windows build and last boot were unchanged. Available RAM
was 75,019,546,624 bytes, host commit 52,616,122,368 of 117,706,047,488
bytes and free D: space 431,515,246,592 bytes. No other VMM was detected.
All 73 retained lock files and disks tested free before the new runs.
Evidence for the resumed work is under D:\whpx-m02\next-a245cf.

| Cohort | SmolVM commit | libkrun commit | Profile |
| --- | --- | --- | --- |
| Installed 1.45.5 | bd63f292547ea19a0d0bd870b11a03a5b3c10bdb | 64dbcf1401927e2863995593b453e930db5bdaf4 | upstream release, tag pins |
| Fork B | b3955ce1174e48e7008a3e6585d47ca00cb44366 | a5cd9c9d61ee729e91895cb29eda3129902c0a47 | MSVC release CLI, bundled GNU DLL |
| Matched C | same as B | same as B | MSVC release CLI and rebuilt MSVC DLL |
| DLL diagnostic | d4e5587871817dd0c59db7391dd40b404e187c9d | 347a24b8698ea794d27f36dd2cab115b5a0e3ad6 | 1.46.5 upstream release CLI, fixed MSVC DLL |
| Integrated D | 4d7f72151777e5fb30323152dbe3071c398d7ba3 | 347a24b8698ea794d27f36dd2cab115b5a0e3ad6 | MSVC release CLI and DLL |

Firmware 0183e7ed19c0da6c6814ff293ec257611fdb45d9 in every cohort.
Local CLI builds report Cargo version 1.40.12. Rust 1.101.0 MSVC release
LTO for the CLI, Rust 1.100.1 MSVC release blk,net for DLLs with static
musl init via rust-lld. VC 14.44.35207, Windows SDK 10.0.22621.0, runtime
14.52.37029.0. Original lockfile required adding two missing test dependency
edges, no version or runtime source changes in C. Bare Alpine Linux 3.24.4,
kernel 6.18.67. B/C/D reuse rootfs and ext4 templates from the 1.46.5 Windows
archive (SHA256 eb50b221782ce68597582ad12fee8e2ee6145309617668e507113974bad6e185).
Agent Rust source matches B, release package version differs. Hashes from
live module paths and the extracted agent are checked against each run's
boots.jsonl and result.json. No registry pull.

### SHA256

| Artifact | Digest |
| --- | --- |
| Installed CLI | `a64f50a5baa1a0d0f6b3fa497876a63e97d7651fb2bafc872da28cbf96531bbd` |
| Installed krun.dll | `390c2262a4ae99740b0dc1836a63c70c3f666eb4699d24ef54b2a314af849cb7` |
| Installed rootfs | `97f5a9276340365b4584f81633b374fc076020cea61dcd114a866d5c17a51001` |
| Installed agent | `b2adb2f6b2bb7f285ed59b5139b17ed1d6d011ffd3f6de042ace4575226f2981` |
| All libkrunfw.dll | `5e5e45d2219e242933c1c34f0bcfef3935911eb6e042f35fb19223d9bef9aa65` |
| B/C CLI | `ba66f870e6ae17033680f9ac45ff66928541d4d99f5f919746219d29fb7f0ace` |
| B krun.dll | `edb024f46c12664f74f39ce1b57e0a2ea78e8a6955571b19da933e447169b1a3` |
| C krun.dll | `e7db3a142d8c52011b34dda2c595cfea999c1703afbb5fffd304923f74636fac` |
| Diagnostic CLI | `80d8fc5e53f7fcdc74fe7a7bfdf9aca6b114050aacf787578a624ca35adb05d8` |
| B/C/diagnostic/D rootfs | `06eecbe58cbdbad1ccb3062a1e56e5d341b659f22cbf68a2e7153950d292a9f6` |
| B/C/diagnostic/D agent | `0364a8c23b9404fb97e62a3b4ac598917b2c2423ac394e1f8ec12ece807495e9` |
| D CLI | `fd92093297f9931090b7d81c6f297033a757b11af438ec358839d549b8326622` |
| Diagnostic/D krun.dll | `2b5d83a856de6ed8dca132e130587a21f9509e41c7719ef1caa333fa59c74267` |
| D Windows zip | `ee62f775c64a566d17ecda9af278e129c04496a06d36676911111347902ef661` |

## Reproductions and changes

* **FAIL → PASS**, F06 injection. In libkrun run the Windows tests described in
  the build notes. Map a reserved 4 KiB page and request a 64 KiB commit.
  Before, failed_lazy_commit_does_not_emulate_mmio returned Ok(true), RIP
  4096 → 4098. The old bool returned false on both failure and miss.
  347a24b8 changes windows/lazy_mem.rs and vstate.rs to preserve Win32 error
  487 and GPA and prevent emulation. RIP stays at 4096. Boundary, retry and
  content preservation checks passed. No exhaustion of host commit. This is
  a device window, not general guest RAM.
* **FAIL → PASS**, fatal-exit notification. fatal_exit_wakes_vmm executes UD2
  with empty IDT. Exited(1) was queued but exit_evt.read returned WouldBlock.
  e1379462 signals the loop after publishing the fatal result. The test now
  reads 1. The injected test checks event delivery, not full VMM teardown.
  Compare build/libkrun-tests/before* and after* (MSVC debug test executables).
* **FAIL → PASS**, exec diagnostic. Run unreachable.ps1 against B and D.
  With an isolated live PID and creation time but no socket, both first and
  repeated failures reported stopped and suggested start. 902797c4 changes
  src/cli/vm_common.rs to report the unreachable agent. Exit 1 and SMOLVM_ERROR
  remain, and a genuinely dead mock still gets the start hint. This verifies
  classification only. No actual F07 stop was induced.
* 4d7f7215 scopes default boot-child logging in src/agent/manager.rs to WHP
  vCPU errors, preserving explicit settings. Global error logging during
  installed startup emitted repeated VSock queue messages. No added monitor.
  375908d2 pins the fork and updates Windows LFS DLL and provenance.
  f87de3c4 switches .gitmodules and adds the PowerShell and BusyBox harness.
  The specification, changelog and diagnosis guide document thresholds and use.
* bc71f4ee, 0bae2b98 and dc1965f6 add local stack and register capture,
  guest interrupts, all stalled counter names and time series of WHP exits
  under tests/whpx. SAVE now reserves space for the root device window as
  well as RAM and reports register decoding separately. No production code
  changed after the D build. The diagnostic runner enables WHP and IOAPIC
  error logs when either diagnostic option is requested.

## Baseline

**PASS** for M0 evidence collection. The installed cohort ran a 35 s mixed
smoke and 15 s concurrent-control smoke. B and C both completed 20 s files
smokes with restart validation. C ran a 600.018 s mixed pilot with 600/600
successful controls (P50/P95/P99 68.24/254.36/327.39 ms), no stalls, maximum
heartbeat gap 2.023 s and TCP progress gap 3.011 s. The pilot overlapped a
limited parallel CLI build and is excluded from throughput comparison.
No field incident was reproduced in these runs. A requested stop can return
VMM status 1 even when the CLI succeeds and the disk verifies.

**PASS** for separate SMOLVM_WHP_STATS collection using the diagnostic CLI
and D DLL. The last per-vCPU snapshots for PID 35132 show 31500, 10000,
3500 and 1500 exits, with 46389 MemoryAccess, 99 PIO and 12 MSR, no observed
Cancel. Synchronous sampling, 500-exit rounding and inclusion of lazy commits
preclude a precise MMIO rate. No throughput claims use these data.

## Integrated evidence and open incident

**FAIL** in f/mix3. Reproduce with the D bundle on D: state, 4 cores,
2048 MiB RAM, 2 GiB storage, 1 GiB overlay, the private /probe mount and
eight TCP echo clients to a forwarded loopback port. Run three sequential
cases using separate fresh directories. Each includes SHA256 on four workers,
memory churn, synchronous writes and direct reads, and independent exec probes.
The initial suite used the command below without -DumpOnFailure. Add the flag
for future investigation to retain guest symbols, stacks and registers locally.

```powershell
pwsh -NoProfile -File tests/whpx/run.ps1 -Bundle .\dist\smolvm-1.40.12-windows-x86_64 -Root D:\lab\mix3 -Mode mixed -Seconds 3600 -DumpOnFailure
```

* At 21:31:36 on Dec 30 the last exec succeeded. At elapsed 2993 and 2998 s
  two probes expired at 4005 and 4004 ms. The 3003 s sample crossed the fixed
  progress threshold. The three recorded stall signals belong to one incident.
  Guest uptime stopped at 2992.93, TCP at 21,832,466,432 bytes and disk at
  29,515 loops. Follow-up samples confirmed unchanged counters and a live PID
  36120. Two vCPU threads ran at about 99% each while the other two waited.
  Host flow metadata still updated at 21:31:47 with eight inbound connections.
* Last guest MemAvailable was 1,207,408 KiB and oom_kill was zero. No panic,
  fatal WHP message or matching Windows event was captured. Host commit was
  about 74 GB of 117.7 GB. Stop was requested at 21:31:50 after capture.
  The CLI explicitly found a live, unreachable VM and cleaned it up at 21:31:58.
  Exit code 1 followed the request. This excludes F01 as the observed trigger.
* **Unknown** root cause. F02 and F09 are candidates. Both file counters use
  VirtIO-FS but TCP and Agent progress stopped too. No guest register capture
  or exit-rate trace exists for this failure, so execution inside the guest
  cannot be distinguished from a vCPU exit loop. Recovery without intervention
  is unknown. No restart, threshold change or successful rerun supersedes it.
  Retained f/mix3 includes samples.jsonl, requests.jsonl, failure.jsonl,
  events.json, agent logs, stops.jsonl, s and probe. The later capture tools
  were introduced after this failure.

### Gates

All listed integrated tests use the D executable, agent and DLLs above. Run
directories under f use one vCPU and 512 MiB for single, otherwise 4 and
2048 MiB per VM. Each successful load case checks a random 4 MiB SHA256
sentinel across a requested stop and restart. Rates and gaps cover samples,
not every instant of guest time.

| Gate | Status | Observation |
| --- | --- | --- |
| M0 baseline, automation and evidence | PASS | B and C verified, installed release separate |
| M1 unexpected high-load exit as reported | NOT RUN | No reproducible field exit to test a fix against |
| M1 targeted regressions | PASS | 6 Windows VMM tests, including both real WHP injections, and live-PID CLI fixture |
| Windows I/O compatibility and event manager | PASS | 21 krun-utils and 6 krun-polly tests |
| Device tests on the release gitlink | BLOCKED | Windows test compilation errors in serial, block, fs and VSock fixtures |
| Targeted device tests with test-only changes | PASS | 53 cases across two stages, detailed below |
| Lifecycle | PASS | 100 verified stop/start cycles in life, 101 boots and 101 requested stops |
| Single loads | PASS | single, idle, cpu, memory, disk, files and network each 600 s, 600 responses each |
| Concurrent Agent | PASS | 2,400 responses in 600 s including 256 KiB each stdout and stderr on one channel |
| Guest-initiated shutdown | PASS | Agent stop-on-exit recorded, no host stop marker, VMM exit 0 |
| Default error filter and fatal exit | PASS | Child environment checked independently of DLL fatal logging |
| Single VM mixed | FAIL | mix1 and mix2 completed 3,600 s each, mix3 stalled at 3,003 s |
| Two VM mixed | PASS | multi1/2 each 3,600 s and 3,600 responses |
| Four VM mixed | PASS | four1–4 concurrent for the first hour, three shorter workers completed 3,600 s each |
| Continuous 4 h | PASS | four1, PID 2208, 14,400.03 s, 14,400 responses, maximum heartbeat gap 2.026 s, maximum progress gap 3.019 s |
| Separate idle soak in suite.ps1 | NOT RUN | Suite stopped on mix3. Multi-VM and continuous cases ran separately with mixed load |
| Unexpected VMM exits | PASS | Zero in monitored acceptance runs, separate from injected failures |
| M2 uninterrupted progress and control | FAIL | One unresolved multi-channel stall, no proof of permanent queue failure |
| False management stops | PASS | None observed, failing VM stopped by the runner after capture |
| Detectable corruption | PASS | No mismatches in completed restart checks or verified TCP echoes |
| Failed machine recovery on copies | PASS | Both disks checked clean after ordinary mount and unmount. Sentinel digest matched before and after recovery |
| Boot of original failed machine | NOT RUN | Preserved untouched |
| High-load exit and hang root-cause closure | BLOCKED | Missing register and stack evidence for the intermittent stall |
| Windows provenance | PASS | check-libkrun-provenance.sh accepted lib/windows-x86_64 |
| Repository-wide provenance | FAIL | Non-Windows binaries still reference a5cd9c9d. Unix symlink placeholders also failed banner checks on this checkout |
| Other OS performance, snapshot and GPU extensions | NOT APPLICABLE | Excluded by scope |

### Third-round investigation after resumption

The two matched cases used the same 4 vCPU, 2048 MiB mixed configuration,
new state directories, -Seconds 3600 and -DumpOnFailure. C and D ran
sequentially with an exclusive lab lock. Both reverified loaded DLLs and
the post-restart sentinel. The diagnostic run also used -WhpStats. The
runner schedules the next whole second after a probe finishes, so a long
successful request can reduce the total number sent. No scheduled attempt
failed in these cases.

| Case | Status | Elapsed s | Replies | P50 / P95 / P99 ms | Max heartbeat gap s | Max worker gap s |
| --- | --- | ---: | ---: | --- | ---: | ---: |
| C, 04:51 | PASS | 3600.04 | 3592 | 66 / 337 / 487 | 2.04 | 4.01 |
| D, 05:52 | PASS | 3600.04 | 3587 | 79 / 265 / 693 | 4.00 | 8.98 |
| traceD, 06:57 | PASS | 3600.02 | 3591 | 66 / 126 / 433 | 4.00 | 8.00 |

During D's longest CPU worker gap, samples from elapsed 2653–2665 s showed
100% host CPU. TCP bytes and guest uptime kept increasing. That differs from
mix3, which lost all three channels and had no host samples above 90%.
The busy-host observation cannot explain the original failure.

In traceD the last per-vCPU files for PID 45416 showed 11,313,000, 31,178,000,
6,665,000 and 4,566,500 exits, including 53,722,387 MemoryAccess, 101 PIO
and 12 MSR in aggregate, no observed Cancel. The mmio key 0xd0003000 alone
accounted for 42,147,169 accesses. These are rounded samples spanning
boot and load. A high count in a healthy run does not establish a busy loop.
The load CLI logged Windows 10054 at host-requested teardown. All 3,591
control requests had already completed. Minimum observed commit headroom
in this diagnostic was 9.02 GiB, above the 8 GiB guard.

### Diagnostic and recovery checks

* **PASS** for deliberate heartbeat loss (losttick). The case correctly
  returned **FAIL** after a test-only directory prevented tick.next writes.
  At 10.001 s without a change it had 11 successful replies. The independent
  idle count continued from 10 to 40. The runner saved a 402,967-byte
  minidump, 120 counter files and a local SAVE with 2,722,533,376 bytes.
  All four RIPs resolved to pv_native_safe_halt+0xb with interrupts enabled.
  This verifies collection and shows why a lost heartbeat alone is insufficient.
  No such dump exists for the original mix3. SAVE paused this test VM before
  its requested cleanup.
* **PASS** for guest shutdown (shutdown.log). Extract the release BusyBox and
  musl loader to a new local rootfs and run an image workload with
  --stop-on-exit -- /bin/busybox sleep 10. The D guest agent logged the
  workload exit. PID 30380 terminated with code 0 without vmm-stop-requested.
* **PASS** for the boot contract (filter.log). In a fresh state use a local
  SMOLVM_BOOT_BINARY fixture to record only the two log variables and return
  77 before boot. C inherited neither. D set RUST_LOG to
  `off,krun_vmm::windows::vstate=error` by default, retained explicit warn
  and left RUST_LOG unset with explicit SMOLVM_KRUN_LOG_LEVEL=0. Separately,
  log-ud2.py loaded D's krun.dll with this measured filter and log level 0.
  One vCPU and 512 MiB ran a gzip ELF fixture containing UD2 at 0x100000.
  The DLL emitted UnrecoverableException with RIP, RSP and flags and exited
  on its own with status 1 (ud2/err). This was a real fatal exit in the
  DLL host, not an end-to-end CLI crash.
* **FAIL** in a separate direct RAW API experiment (inject/err). A synthetic
  4 KiB input to krun_set_kernel format 0 caused InvalidHostAddress and
  abort 0xC0000409 at libkrun/src/libkrun/src/lib.rs:5098 before vCPU startup.
  The Windows Vec buffer lacks guaranteed page alignment and map_kernel
  unwraps the rejected bundle. The SmolVM CLI uses libkrunfw, not this
  external RAW kernel path. No inference about mixed-load exits or change
  to the external kernel loader was made.
* **PASS** for the original sentinel on f/mix3 storage. Read-only extraction
  found the expected SHA256
  `14f81e22ba66b956fd21cb2b35b846a2d2bdc8a3cd56dec0c3566ab4756b7027`.
  The volume needed journal recovery. Two independent, hash-verified copy
  sets were attached as extra disks only to isolated D guests. On the first
  copies, journal-only replay followed by e2fsck -fn returned 0 but reported
  free block and inode totals differing in the superblocks. On fresh copies
  normal ext4 mount, sync and unmount followed by e2fsck -fn returned 0
  without those warnings on either disk. Both copies retained the same file
  digest. See offline.log and remount.log. No fsck repair or mount was
  performed on the originals. This check covers filesystem structure and
  the sentinel, not every in-flight write.

### Windows device tests

The release pin was kept intact. libkrun branch whpx-device-tests at
`05ecb2fc64f5838b96673d2337a6075910ed8039` adds only test changes on
top of 347a24b8. It fixes Windows descriptor imports, scratch files, handle
types, an fs import and AF_UNIX pair setup. The temporary source build
listed 250 tests. Of the 53 related cases, 50 passed. Three VSock cases
**FAIL** at the initial backlog assertion because Winsock accepted the
entire send. The final Windows fixture fills a real nonblocking socket
to WouldBlock with a bounded prefix and verifies the prefix separately.
It preserves the original 64 KiB or 4 MiB payloads, assertions and deadlines.
Only those three cases were retested, all **PASS** on the first attempt and
five repeats. No evidence ties the fixture issue to the guest stall.
See devtest/selected.txt, selected.log and backpressure.log. The remaining
197 unrelated tests were **NOT RUN**.

## Performance and controls

Windows native .NET SHA256 over a reusable 16 MiB buffer completed 81,248
iterations in 600.003 s. WINQ Buildroot M18 Linux 6.18.7 under QEMU 11.2.0
WHPX completed 4,642 in 600.04 s (123.78 MiB/s, max gap 1.21 s, exit 0).
The QEMU guest used the same BusyBox and 16 MiB pipeline, one CPU and 512 MiB,
q35 with kernel IRQ chip off, initramfs, no disk, network, agent or VirtIO-FS.
The native implementation uses different libraries and no shell pipeline.
These controls establish execution only. CLI compilation overlapped the start
of QEMU. See qemu/manifest.json and native-cpu.json. Host activity and commit
varied during the day. C: free space fell to 4.15 GiB and later recovered,
while D: retained over 400 GiB. The page file allocation did not increase
at the low-space observation. The reason for this change is unknown.

Initial network harness runs b-network and b-net2 **FAIL**. Windows held
16,225 connections in TIME_WAIT in a dynamic range of 16,384. A guard
stopped the second attempt at 4,375. The verified echo client now closes the
underlying socket with zero linger after checking every byte. b-net3 **PASS**
at unchanged concurrency and duration with zero measured TIME_WAIT in 121
samples. Both compared network cohorts use this method. No global tuning.

### Isolated throughput and latency

The interrupted C mixed pilot was stopped cleanly by request after the
last successful probe at 393.015 seconds. This partial run is **BLOCKED**
and excluded from the completed pair. The earlier D CPU replay lost the harness after
522 seconds when the editor closed. The still-responsive VM was stopped,
the incomplete sample was excluded, and r-Dcpu2 completed a fresh 600 s.
Neither interruption is an unexpected VMM exit.

All eight paired isolated retests completed 600 seconds each. The initial
and paired rates below are MiB/s, baseline C followed by integrated D.
CPU counts 16 MiB per completed hash, disk counts 8 MiB sequential writes
per full read/write cycle and network counts verified echoes.

| Load | Initial C | Initial D | Paired C | Paired D | Paired change |
| --- | ---: | ---: | ---: | ---: | ---: |
| One CPU | 160.80 | 147.52 | 168.26 | 169.84 | +0.9% |
| Four CPUs | 487.90 | 460.38 | 410.12 | 498.59 | +21.6% |
| Disk | 258.95 | 230.19 | 228.83 | 220.05 | -3.8% |
| Network | 38.44 | 31.25 | 27.37 | 29.76 | +8.7% |

The initial losses crossed the 5% review line. They did not persist in the
adjacent retests. Host conditions varied and the CPU spread is large.
No speedup is claimed. Initial idle VMM CPU was 4.62% / 4.66% of one logical
processor. Mean idle private bytes were 2118.61 / 2118.70 MiB, whole-host
commit 77.29 / 62.45 GiB. Concurrent Agent p50/p95/p99 were
71.87/174.18/215.64 and 72.38/120.87/183.17 ms with 2,400 replies per cohort.

### Mixed throughput review

**BLOCKED** for a controlled regression verdict. The resumed pair had the same
guest settings but different host load. C versus D completed 328.78 versus
249.32 MiB/s of hashing, 75.25 versus 62.37 MiB/s of sequential writes and
6.57 versus 5.41 MiB/s of verified echoes. The respective decreases of 24.2%,
17.1% and 17.7% all require review. Mean host CPU rose from 21.63% to 41.65%,
with 61 versus 130 samples above 90%. Mean host commit increased from 52.77
to 64.79 GiB. VMM CPU averaged 369.18% versus 368.27% (one core is 100%).
VMM private bytes averaged 2152.76 versus 2151.38 MiB.

As a sensitivity check, grouping one-minute intervals by mean host CPU
gave 20 C and 13 D intervals in the 20–30% band. Hashing averaged 320.58
versus 303.65 MiB/s, writes 74.14 versus 72.35 and echoes 6.45 versus 6.25.
Even here host CPU averaged 23.2% versus 26.5%, and the hash difference was
still 5.3%. This observational grouping cannot separate a code regression
from competing workloads. No other tasks were stopped or throttled to
normalize the host. See evaluation2.txt and intervals.txt. Exclude traceD
from throughput comparisons because its logging is synchronous.

## Recovery

Stop using the experiment directory. Leave the Scoop installation and its
state intact. For a source rollback create a clean detached worktree at
b3955ce1174e48e7008a3e6585d47ca00cb44366, initialize the recorded submodules
and pull its LFS assets. The libkrun fallback is a5cd9c9d. Restore the matching
CLI, DLLs, templates and rootfs together from B. Keep failed state separate.
No history rewrite or upstream push is needed.

## Closeout — 2026-12-31

| Milestone | Status | Disposition |
| --- | --- | --- |
| M0 diagnostic baseline | PASS | Reproduction harness, controlled defects and coverage recorded |
| M1 field exit closure | BLOCKED | Verified fixes for injected failures. No confirmed cause for reported high-load exits |
| M2 stability | FAIL | One unresolved multi-channel stall in f/mix3 |
| Mixed regression attribution | BLOCKED | Host load differed across cohorts |
| Global replacement | NOT RUN | Existing installation retained |

Paused by request. No active VM or queue remained at closeout. The test-only
branch is separate. No release approval is implied. See RESUME.md for the
source revisions and local evidence index.
