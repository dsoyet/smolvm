# SmolVM WHPX Stability M0–M2

This is the authoritative specification for both forks. Keep existing CLI, configuration,
disk and state compatibility. Establish repeatable measurements, isolate the causes of
Windows hangs and load-related exits, and make failures diagnosable. A code suspicion
or an uneventful run cannot close a defect.

## Boundary and baseline

Windows x86_64 host (CS64), x86_64 Linux guest. CLI/API → machine manager and
process supervisor → guest agent/VSock and libkrun (krun.dll) → vCPUs, memory,
interrupts and VirtIO → Windows Hypervisor Platform → Hyper-V → CPU.
SmolVM owns supervision, guest control and evidence. libkrun owns WHP, mappings,
devices and the Windows I/O compatibility layer. Only change shared code for a
demonstrated cause, explaining any scope change here and testing affected platforms.

Verified clean starting points on 2026-12-30, both fork main tips and pinned gitlinks:

* dsoyet/smolvm b3955ce1174e48e7008a3e6585d47ca00cb44366 (Cargo 1.40.12, 183 commits after tag)
* dsoyet/libkrun a5cd9c9d61ee729e91895cb29eda3129902c0a47
* smol-machines/libkrunfw 0183e7ed19c0da6c6814ff293ec257611fdb45d9
* Installed Scoop 1.45.5 is a separate cohort. Inventory the actual host, toolchains,
  installed release, running VMs, modules and artifact identities in ACCEPTANCE.md.

Keep smol-machines remotes as upstream, change the libkrun URL to the user fork,
never push upstream, force push, overwrite local work or change firmware source.
Use only immutable, remotely verified gitlinks. Follow Makefile.toml,
.github/workflows/build-libkrun.yml, scripts/build-dist-windows.sh and the safe
boot checks from scripts/check-windows-boot.ps1. No global process kills or boot
retries. Use matching prebuilt DLLs only for the matching source. After a libkrun
change rebuild, stage and verify the loaded modules in a live VMM. Record SHA256 of
exe, both DLLs, agent and rootfs, all three commits, build profile, toolchain and
fixed guest image digest for every cohort. Record CPUs, memory, disks, network,
mounts, workload, time and power conditions.

## Execution and safety

Lead owns specification, review, attribution, integration and exclusive hardware
stress scheduling. Parallelize independent review and isolated implementation by
A (WHP exits, timers, interrupts), B (memory), C (IOCP, events, devices), D
(lifecycle, agent), E (tests and injection), F (upstream history and verification).
Coordinate file ownership or use worktrees. Each fix needs a reviewable patch and
results. Never run competing saturation tests. Keep changes minimal. No automatic
restart, swallowed errors, infinite retry, reduced loads, shortened acceptance,
relaxed timeouts or tuning after failure.

Read-only preflight covers Windows build/UBR, WHP state, CPU topology and P/E
distribution, physical/available memory, committed bytes/limit, page files, free
space, processes and installed VMs. Use a fresh directory on a roomy data drive,
verified SMOLVM_DATA_DIR or --state-dir, unique machines, no secrets. Reserve host
CPU, RAM, commit and disk headroom throughout. Abort safely before exhaustion.
Never reboot Windows, change BIOS, power policy, page files or security, replace
the installation, clean user data, or stop unrelated processes/VMs. Scope cleanup
to verified run resources. No unattended access to unrelated guest contents.

## M0 — baseline and evidence

Run unmodified binaries corresponding to the fork, separately testing the installed
release when relevant. Add automated Windows PowerShell tooling in tests/whpx using
existing scripts and guest tools first. Create, exercise, monitor, detect, preserve,
report structured results and clean up owned machines without guest login. Prefer
representative CPU/memory pairs and boundaries from 1/2/4/8/16 CPUs and
512/1024/2048/4096/8192 MiB, expanding around anomalies.

Isolate idle/wakeup, single and parallel CPU (prefer compilation), memory allocate,
touch, read/write and free, sequential/random disk reads and writes with fsync,
small files, traversal and metadata, TCP transfer and connection concurrency,
continuous and concurrent VSock control including output pressure. Then exercise
mixed CPU/memory/disk/network, repeated lifecycle and concurrent machines.

Cross-check VMM identity, liveness and exit code, independent monotonic guest
heartbeat, real work progress, agent response and vCPU/device thread activity.
Status alone is insufficient. Agent silence cannot prove guest death. Start with
one lightweight probe per second. Measure heartbeat gaps, agent latency p50/p95/p99,
stalls and longest lack of progress, thread CPU, exit rate and I/O latency. Freeze
consecutive timeout and progress thresholds here from M0 before formal acceptance.
Use low-overhead sampling. Keep high-frequency synchronous tracing out of normal
runs. In separate diagnostics use SMOLVM_WHP_STATS where supported, documenting
coverage of totals, reason distribution, MMIO/PIO/MSR/MemoryAccess/Cancel and
per-vCPU anomalies.

### Frozen acceptance thresholds (CS64, before integration testing)

The 600 s M0 mixed pilot on 4 vCPUs and 2048 MiB had 600/600 successful
responses, p99 327.4 ms, maximum observed heartbeat gap 2.024 s and maximum
worker gap 3.011 s. Keep the pilot settings. Sample every second, allow each
exec 4 s (the existing state probe budget), and enter capture after three
consecutive failed rounds or 10 s without change on any required counter,
including initial progress. An unexpected VMM or workload CLI exit triggers
capture immediately. A single failed request still fails the case. These are
diagnostic triggers, not proof of a particular failure class. Keep at least
8 GiB each available RAM and commit, and 16 GiB free on the experiment drive.
Guard trips invalidate the run. Do not adjust any limits after failure.

Collect host and process CPU, threads, handles, working set, private bytes, commit
and limit, available memory, faults, disk I/O and latency, exit codes, WHP errors
and HRESULTs, Application/System/WER/Hyper-V events. Collect guest CPU, memory,
pressure, load, process state, OOM and kernel messages, sequence and progress.
At failure timestamp and retain surrounding samples, VMM and last guest logs,
exit vs hang evidence and exact available codes before scoped termination. Capture
stacks/dumps when feasible only on nonsensitive test VMs. Dumps stay local.
Preserve failure disks and evidence. Never commit logs, dumps or VM images.

| ID | Evidence to distinguish |
| --- | --- |
| F01 | abnormal VMM exit |
| F02 | live VMM, whole guest execution stopped |
| F03 | guest progressing, agent or VSock unavailable |
| F04 | guest kernel panic |
| F05 | guest OOM kills application |
| F06 | Windows commit or mapping failure |
| F07 | management incorrectly stops healthy VM |
| F08 | CLI or log sink blocked while VM runs |
| F09 | vCPU or I/O thread busy loop |
| F10 | corruption or unexpected shutdown persistence failure |

Use Unknown when attribution lacks evidence. M0 requires a working unmodified
baseline, automated stress, reproducible steps, classification and baseline report,
with a reported failure reproduced or explicit non-reproduction coverage and time.

## M1 — unexpected termination

Inspect WHvRunVirtualProcessor, HLT, UnrecoverableException, InvalidVpRegisterValue,
UnsupportedFeature, registers, CPUID/MSR, MMIO emulation, APIC injection and
cancel/pause/resume/exit in whp, windows/vstate, arch/x86_64/windows,
device_manager/whp and ioapic_whp. Respect WHP recovery semantics. Stop safely
with a precise cause on fatal errors.

Trace VirtualAlloc reserve/commit, WHvMapGpaRange, DAX and lazy memory, balloon,
working set reclaim and concurrent maps in lazy_mem, vstate, snapshot_memory and
vm-memory Windows mmap. Locally inject allocation failure via a test seam, mock
or limited reservation without consuming host commit. Test whether a matched
failure is misrouted to MMIO. If confirmed, distinguish misses, preserve Win32
error immediately, prevent emulation and corruption, and stop on fatal failure.
Injection alone cannot attribute a field incident.

Review process, vm_exit, internal_boot, agent manager and launchers for handles,
PID reuse, parent death, CLI detachment and output inheritance, agent timeouts,
state synchronization and cleanup. Reuse vmm-exit.json or equivalent. Distinguish
User Requested Stop, Guest Shutdown, Guest Kernel Panic, Host Resource Exhaustion,
WHPX Fatal Error, VMM Crash, Unexpected Process Exit and Unknown using evidence.
Gate each reproduced cause on a failing before and passing after test under
identical conditions, normal shutdown and no new corruption. Keep unconfirmed
causes open.

The isolated Windows live-PID fixture reproduced a shared exec recovery error:
an unreachable agent produced a stopped-machine message and a start instruction.
Limit the shared change to the Unreachable diagnostic. Preserve storage semantics,
the error code, other states and launch policy. Verify first and repeated probes.

## M2 — hangs and control

Measure before changing Windows epoll/eventfd, IOCP wait completion packets,
re-arm, duplicate registration/removal, edge/level semantics, missed/duplicate
wakes, close races, spinning, backlog, contention and cancellation. Trace VirtIO
block, Windows fs, net, vsock and console for synchronous loop stalls, queue
progress, interrupt delivery, blocked workers, starvation, buffer growth, long
locks and deadlocks. Exercise scheduling, large stdout/stderr, concurrent exec,
socket events, temporary unreachability and workload exit without conflating
them with machine stop. Require fixes for reproduced hangs and lost control,
continued observable progress, no permanently stuck queues or false stops,
explicit errors or designed reclamation under resource shortage and before/after
latency, stall counts and maximum gaps. No unproven permanent threads or services.

## Integration gates

When already usable, compare native Windows, WINQ/QEMU WHPX Linux, baseline
and fixed SmolVM with aligned CPU, memory, program, optimization, load, duration,
data drive and power. Record kernel, filesystem, device and backend differences.
QEMU success cannot exonerate WHP. No QEMU changes or full WINQ revalidation.
Skip optional comparisons requiring substantial new development.

Use one final integrated binary set. Reuse equivalent evidence only. Run 100
start/stop/restart cycles, each isolated load at least 10 minutes, concurrent
agent requests 10 minutes, 3 × 60 minutes single-VM mixed, 60 minutes multi-VM
mixed (start with two, expand to four or more when safe), continuous soak at
least four hours, all defect regressions and persistent integrity after clean
stop/restart. Require zero unexpected VMM exits, unrecoverable guest hangs,
false stops and detectable corruption within budget and period. All confirmed
regressions must pass. Separate intended shutdown, injected fatal errors and
expected guest OOM, checking handling and cleanup independently. Compare CPU,
disk and network throughput, idle CPU, commit and agent latency. Investigate
sustained throughput losses over 5% and justify correctness costs with evidence.

Commit specification separately first, then M0 tools, verified libkrun fixes
and fork push before updating the pin, SmolVM fixes, integrated release and
acceptance report. Push and verify each fork branch after commits. Deliver
tests/whpx, docs/whpx-stability.md, changelog per repository convention,
reproducible build and local dist Windows x86_64 release layout with exe, DLLs,
rootfs, templates and README. No gratuitous libkrun changes. ACCEPTANCE.md lists
environment, baselines, reproductions, causes/evidence, files and rationale,
before/after results, performance, binary hashes, all gates, open issues and
rollback. Use PASS, FAIL, BLOCKED, NOT RUN or NOT APPLICABLE. Never pass an
unexecuted or unreproduced fix.

## Deferred

No CUDA, Vulkan/Venus, GPU passthrough, Windows guest, snapshot/branch expansion,
KVM/HVF optimization, GUI, cluster scheduler, feature removal, Rust redesign,
network stack or VirtIO replacement, or boot speed work. Future only: M3 vCPU
and exit performance, M4 commit/working set/reclaim, M5 block/fs/network/VSock
performance, M6 VM density, M7 snapshot/branch/restore, M8 24–72 hour reliability.

## Stage checkpoint — 2026-12-31, paused

M0 evidence collection is complete. M1 has verified targeted fixes but no
attribution for the reported load-related exits. M2 failed its uninterrupted
progress gate in f/mix3. Later successful runs cannot close that incident.
This is an experimental checkpoint. The original scope, safety limits and
frozen thresholds remain in force. No automatic continuation or installation.

Only after explicit resumption, follow RESUME.md. Prioritize a register-backed
stall reproduction and actual exit evidence, then resolve the mixed throughput
comparison under comparable host load. Retest failed or affected cases only.
Keep fixture-only changes separate from the integrated runtime.
