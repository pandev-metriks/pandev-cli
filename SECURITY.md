# Security

## Reporting

Email **admin@pandev.io**.

Please do not open a public issue for anything that touches tokens, user data or updates.

We aim to acknowledge within two working days.

## What we consider a security issue here

The plugin runs on developer machines, holds a PanDev token and installs its own updates.
Anything that weakens that is in scope:

- **The update chain.** The plugin installing, or `pandev verify` accepting, a file that is not
  signed in a current PanDev manifest: a way around the signature, date, version or checksum
  checks, a rollback to an older manifest, a download from a host the plugin should not use.
  How the chain works: [CLI plugin updates](https://pandev-metrics.com/docs/setup/cli/updates).
- **A published file that does not match its signed manifest** — see
  [docs/VERIFY.md](docs/VERIFY.md) for how to check.
- **The token** readable by other users of the machine, or appearing in logs, command output
  or anywhere you did not put it yourself.
- **Data beyond what the [README](README.md) lists.** Command arguments, flags, output,
  environment variables or file contents leaving the machine, or prompt text that reaches the
  server with a secret or personal data the masking should have caught.
- **Command injection** through file paths, branch names or other strings the plugin reads from
  repositories and agent logs.
- **The installers** (`install.sh`, `install.ps1` and their beta copies) running code they did
  not check, or changing files and settings that are not PanDev's own.

## Not in scope

- Vulnerabilities in Homebrew, PowerShell, your shell or your terminal emulator.
- Numbers in PanDev Metrics that look wrong. Report those as ordinary issues.

## Supported versions

The current release of each channel: prod (`install.sh`, `install.ps1`, formula
`pandev-cli-plugin`) and beta (`install-experimental.sh`, `install-experimental.ps1`, formula
`pandev-cli-plugin-beta`).

From version 2.5.25 the plugin updates itself, so with automatic updates on a fix reaches a
machine within a few hours of its release. PanDev can also withdraw a broken version from the
signed manifest so that no plugin installs it. Fixes ship as new releases on the
[Releases](https://github.com/pandev-metriks/pandev-cli/releases) page.

Versions before 2.5.25 do not update themselves: re-run the install command from the
[README](README.md#install).
