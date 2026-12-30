# CS64 Windows WHP runner

Use PowerShell 7.4+ in fresh processes on Windows x64 with WHP, an extracted
SmolVM Windows bundle and a short, new local directory on a data drive. No
administrator changes are made. The mock control-path regression needs sqlite3.exe
with JSON functions. Do not dot-source run.ps1 or unreachable.ps1 in your shell.

```powershell
pwsh -NoProfile -File tests/whpx/preflight.ps1
pwsh -NoProfile -File tests/whpx/run.ps1 -Bundle D:\lab\baseline -Root D:\lab\b1 -Mode mixed -Seconds 600
pwsh -NoProfile -File tests/whpx/unreachable.ps1 -Bundle D:\lab\fixed -Root D:\lab\repro
pwsh -NoProfile -File tests/whpx/suite.ps1 -Bundle D:\lab\fixed -Root D:\lab\full
```

Run the suite once on an otherwise quiet host. It serializes cases except the
intentional multi-VM case. It exits on failure. Use a new root for each run.
Optional -Machines 4 needs additional memory and CPU headroom. The runner
requires at least 8 GiB each available RAM and commit beyond the requested
guest memory on entry, 8 GiB free during the run, and 16 GiB free disk.
Check aggregate headroom before starting multiple guests. The suite runs for
over nine hours and can write terabytes. Plan storage endurance accordingly.
Use -WhpStats only in a separate diagnostic run.
It samples per-vCPU exit totals in samples.jsonl and copies the counter files
after a failure. Compare successive totals to identify exit loops. Missing
counts are unknown. Both diagnostic switches enable WHP and IOAPIC errors.
For nonsensitive lab machines only, -DumpOnFailure saves guest symbols and
timer details, captures a local Windows minidump with thread stacks on a live
failure and keeps sampling for 30 seconds after a stall has failed the run.
It then checks the VMM control port and requests SAVE to inspect vCPU registers
before stopping. SAVE captures guest RAM and leaves the VM paused on success.
The runner budgets guest RAM plus 1 GiB for the root DAX window and metadata
on top of the free space reserve. Check captured and registersDecoded separately.
Treat the entire output as sensitive. Never upload it.

Each case creates a unique bare machine with no outbound network. Only network
and mixed publish a local TCP port. A private writable VirtIO-FS mount carries
the script and telemetry. A standalone guest loop publishes /proc/uptime while
worker loops count completed operations. Guest metrics and kernel tail are
sampled separately every five seconds. Stall detection observes all required
counters. The heartbeat and progress share the mount, so losing both requires
corroboration. The controller records the VMM handle, PID and creation time,
checks module hashes, and probes exec once per second. Four concurrent probes in
agent mode include a 256 KiB stream on each of stdout and stderr. Each mode
checks a random 4 MiB file across a clean stop and restart.

* idle counts periodic wakeups. single and cpu hash 16 MiB per iteration.
* memory allocates, touches and checks roughly a quarter of guest RAM per loop.
* disk writes and syncs 8 MiB, reads directly, then writes and syncs a random
  4 KiB block and reads it back. files creates, stats and removes 512 files.
* network verifies 64 KiB echoes with eight concurrent clients through the
  host forwarder. Clients reset each completed connection after verification
  to avoid depleting Windows ephemeral ports. The runner also monitors TIME_WAIT
  for that port. mixed combines network, cpu, disk and memory.
* lifecycle performs 100 cycles unless -Cycles is given. Use -Cpus and -Memory
  (MiB) to reproduce a specific boundary.

Read result.json alongside boots, stops, requests and samples JSONL. Probe
percentiles are nearest-rank successful CLI durations. Gaps include sampling
granularity. See SPEC.md for the gates. Preserve the bundle and record its
commits, build profile and hashes in the report. Successful cases delete only
their own machine. Failure retains state under s, logs and available events,
attempting a scoped stop after capture for an identified live VMM. If startup
itself fails, check agent.pid, process creation time, modules and console before
any cleanup. Never use a process-name kill. Artifacts may contain sensitive
host data and must stay local.
