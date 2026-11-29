# Security Policy

## Hardware and system safety

- **Verified controls.** Blade reads the current value, applies the requested change, then reads it back
  and compares. A mismatch or failed read is surfaced as a failure. Restoration uses the same path, and
  fans can fall back to tachometer readings when the controller cannot confirm the manual flag.
- **Per-user execution.** Blade installs and runs under the current account. The Guardian uses a single
  scheduled task with `InteractiveToken` and `LeastPrivilege`. Saving the global NVIDIA power mode can
  require elevation under the driver's rules.
- **Local operation.** Blade has zero telemetry and makes zero network calls. Configuration, state, and
  diagnostic logs stay on the machine.
- **Installer scope.** `install.ps1` copies files to the user's local application directory and places
  `blade.cmd` in an existing user directory on `PATH`. It leaves the registry and `PATH` untouched.
  Device settings are applied through local OS and vendor APIs. Windows can persist the selected display
  mode through its display API.
- **USB HID scope.** The Razer protocol addresses the embedded controller for runtime controls on the
  supported Blade 14. It leaves firmware, BIOS, Synapse files, and Synapse services untouched.
  **Cerrar Synapse** only stops the current user's `RazerAppEngine` processes after confirmation.

Use `-simular` to preview an operation. If actual hardware behaviour looks unsafe, stop the operation and
avoid repeating real writes to collect evidence.

## Reporting a security or hardware-safety issue

Send your report to a repository maintainer through a private channel. Keep sensitive details out of
repository issues and pull requests while the report is being investigated.

Include the Blade version, PowerShell version, model, affected command or control, expected and observed
behaviour, and whether the issue reproduces in simulation. Attach only the relevant excerpts from
`blade -doctor` or the local log after removing credentials, personal identifiers, and machine-specific paths.
