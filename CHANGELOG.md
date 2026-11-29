# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Release numbers follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.1.0] - 2026-11-29

### Added

- Seven built-in profiles ship in 1.1, including `ultra`, `gaming`, `developer`, `medio`, `daily`, `meeting`, and `eco`.
- `blade -verificar [id]` and the **Verificar perfil** screen. Controls that differ from the target
  are marked **DISTINTO**.
- Version 2 configuration with user overrides and generated `config.defaults.json`. `state.json` records
  the last requested control values as intent.
- Profile Guardian (`lib/Blade.Guardian.ps1`). One least-privilege task per user serves Guardian and
  automatic switching, with an 8-second delay after power-source changes and resume. The Guardian can
  pause and resume, counts persistent conflicts on timer runs only, and exposes drift, conflicts, and
  recent corrections in its menu screen.
- Background Synapse detection and a confirmed **Cerrar Synapse** action for the current session.
- AMD Vari-Bright read and write support through ADL (`lib/Blade.Amd.ps1`).

### Changed

- The status panel adapts its column count to terminal width. Profile hotkeys follow the configured list.
- Expanded engine, UI, and menu smoke suites cover configuration migration, drift, and simulated menu flows.

### Fixed

- Guardian timestamps handle `DateTime` values deserialized by PowerShell 7's `ConvertFrom-Json`.

## [1.0.0]

### Added

- Initial release with profiles, Razer USB HID embedded-controller control, the Windows Power API, NVAPI,
  display refresh and brightness control, an interactive TUI, and a per-user installer.
