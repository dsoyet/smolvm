# Windows WHP stability

See [SPEC.md](../SPEC.md) for the design and [the runner](../tests/whpx/README.md)
for unattended experiments. Never start an existing machine as a liveness test.
A control timeout can coexist with a running Linux workload. Starting an
unreachable machine can replace the execution under investigation.

## Triage

1. Save the timestamp, machine directory, agent.pid (PID and creation FILETIME),
   agent-console.log, agent-startup-error.log and any vmm-exit.json before a
   restart or delete. Verify both process identity fields. Hold its handle
   while observing. Windows cannot reliably reacquire a dead process by PID.
   A detached CLI does not retain the exit status after it leaves.
2. Cross-check uptime, completed operations, exec, VMM and device threads in
   samples.jsonl. Increasing work with no exec response points to F03 or F08.
   Check the CLI process, its output sink and independent concurrent requests.
   No heartbeat or work over a single mount can also mean VirtIO-FS stalled.
   Check a separate TCP echo, vCPU counters and thread CPU before declaring F02.
   A busy thread alone cannot establish F09. Compare rates with the same load.
3. Match requests to stop timestamps and creation times. A nonzero Windows
   process status following a successful stop command is insufficient to prove
   a crash. Compare unexpected exits (F01) with WER, Application, System and
   Hyper-V, kernel panic (F04), OOM kill counts and victim names (F05), and
   VirtualAlloc or WHP mapping errors (F06). Preserve the exact HRESULT or
   Win32 error. For F07 trace the management action and workload at that time.
   Check persistence independently for F10. Keep ambiguous causes Unknown.
4. Inspect failure.jsonl, the saved logs and events.json before touching disks.
   Keep dumps local and restricted to empty test guests. The runner does not
   upload evidence or automatically remove failed machines.

The Windows boot child defaults to error logging for the WHP vCPU module only
when neither RUST_LOG nor SMOLVM_KRUN_LOG_LEVEL is set. Full libkrun error
logging can produce substantial VSock traffic. SMOLVM_WHP_STATS points at a
directory, where each vCPU overwrites a text file every 500 exits and at normal
loop termination. Sample successive totals for rates. Counts can be incomplete
at teardown. The mmio keys group MemoryAccess by page, including lazy commits.
No Cancel line means no observed Cancel in that sample. Keep this mode separate
from throughput and latency measurements.

## Rebuild and check

Use the pinned fork and firmware gitlinks. The Windows CI recipe is in
[build-libkrun.yml](../.github/workflows/build-libkrun.yml). For a native MSVC
build use an x64 developer shell, Rust 1.100.1 with the Linux musl target for
libkrun, and separate target directories. The following commands start in the
SmolVM root. Keep the existing Cargo and rustup caches or assign temporary
directories. Run the real WHP tests only on a capable machine.

```powershell
$env:CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_LINKER = 'rust-lld'
$env:CARGO_TARGET_DIR = 'D:\lab\krun'
cargo +1.100.1 build --manifest-path libkrun/Cargo.toml --release --locked --target x86_64-unknown-linux-musl -p krun-init
$env:KRUN_INIT_BINARY_PATH = "$env:CARGO_TARGET_DIR\x86_64-unknown-linux-musl\release\krun-init"
cargo +1.100.1 build --manifest-path libkrun/Cargo.toml --release --locked --target x86_64-pc-windows-msvc -p libkrun --features blk,net
cargo test --manifest-path libkrun/Cargo.toml --locked -p krun-vmm --features blk,net --lib windows:: -- --include-ignored --test-threads=1
$env:CARGO_TARGET_DIR = 'D:\lab\cli'
cargo build --locked --release --bin smolvm
```

The original libkrun lockfile lacks the existing sha2 and tempfile dev-dependency
edges in krun-vmm. To rebuild the original DLL, use a disposable checkout and
verify only these two lines change before the locked build. For the baseline CLI
use b3955ce1. The Windows release v1.46.5 provides the rootfs and two 512 MiB
ext4 templates used in these experiments. Verify the archive digest against
the release and compare the agent source and firmware pin. Keep the same rootfs
throughout the comparison. Use the layout and checksums from
[build-dist-windows.sh](../scripts/build-dist-windows.sh), replacing the CLI
and DLL with the intended release outputs before hashing. Never stamp an old
DLL as a new build. Native MSVC builds require the x64 Visual C++ runtime.

The Windows-only fork changes leave other hosts' binary provenance at the
original commit. The repository-wide provenance guard requires a separate
rebuild of those platforms before a cross-platform release.
