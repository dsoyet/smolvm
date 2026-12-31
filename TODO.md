# WHPX M0–M2 remaining work

- [ ] Diagnose the multi-channel stall in f/mix3 using new thread stacks, WHP registers, guest symbols and interrupt samples when available. Require a reproducible before/after test for any further fix.
- [ ] Reproduce the reported unexpected Windows VMM exit with a retained process handle and correlate its exit status with guest and WHP evidence.
- [ ] Isolate the mixed throughput differences on a comparably quiet host without interfering with other workloads.
- [ ] Address the Windows external RAW kernel API abort on rejected host alignment and test error propagation across the C ABI.
- [ ] Integrate the Windows-only device test fixtures from whpx-device-tests at the next libkrun pin update.
- [ ] Rebuild and verify non-Windows libkrun artifacts against the new pin before a cross-platform release.
