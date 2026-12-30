# Changelog

## Unreleased

### Windows WHP

- Stop the VMM on a fatal WHP vCPU error and retain vCPU errors in the boot
  log by default. Explicit log settings still take precedence.
- Distinguish a failed lazy memory commit from an unmapped device access.
  The failure preserves the guest physical address and Win32 error.
- Report an unreachable guest agent without recommending a restart when the
  last probe found the VM process alive.
- Add an [isolated stability runner](tests/whpx/README.md) for Windows hosts.
