# PanDev Metrics CLI

The terminal plugin of [PanDev Metrics](https://pandev-metrics.com). A background watcher on
the developer's machine records activity in the shell and the work of AI coding agents run
from the terminal — Claude Code, Codex CLI, opencode and others — and sends it to your
company's PanDev Metrics server.

What it sends:

- **From the shell** — the base command name and when it ran, the working directory, the git
  remote and branch of the repository you are in, the shell and the terminal. Never command
  arguments, flags, output or environment variables.
- **From AI coding agents** — the text of your prompts, with personal data and secrets masked
  on your machine before anything is sent; the model and token counts; the files the agent
  edited, with lines added and removed. The agents' replies are not sent.
- **Commits** in the repositories you work in from the terminal, made by you or by an agent —
  hash, branch, repository address, message, author name and email.
- **The folder structure** of those repositories — folder paths only, no files and no file
  contents.

How it shows up in PanDev Metrics:
[CLI plugin overview](https://pandev-metrics.com/docs/setup/cli/overview).

This repository is where the plugin is published: release archives, the Homebrew formula, the
installers and the signed update manifests. The source code is not published.

## Before you install

You need a PanDev Metrics account and a CLI token. In the web app open
**Settings → Plugins → CLI** and copy the token from the **Enter your token** step. Tokens
start with `pandev_` and already carry your server address and workspace.

## Install

### macOS and Linux

```bash
curl -fsSL https://raw.githubusercontent.com/pandev-metriks/pandev-cli/main/install.sh | bash
pandev login
pandev status
```

On macOS the installer uses Homebrew when it is there; on Linux, and on a Mac without
Homebrew, it installs into `~/.pandev`. Then it starts the background watcher.
`pandev login` asks for the token.

### Homebrew, by hand

```bash
brew tap pandev-metriks/pandev-cli https://github.com/pandev-metriks/pandev-cli
brew install pandev-metriks/pandev-cli/pandev-cli-plugin
pandev --install
pandev login
```

Give `brew tap` the address and `brew install` the full formula name: without the address
Homebrew taps an old repository that is being retired, and Homebrew 6 and later refuses a
short formula name from a tap it does not trust. `pandev --install` starts the background
watcher.

### Windows

In a regular PowerShell window — as yourself, not as administrator:

```powershell
iwr -useb https://raw.githubusercontent.com/pandev-metriks/pandev-cli/main/install.ps1 | iex
pandev login -t <YOUR_TOKEN>
pandev status
```

Windows installs the package for the account that runs the installer: from an administrator
console opened with another account, PanDev ends up in that account, not in yours. No
administrator rights are needed.

Step-by-step guides, with uninstall and troubleshooting:
[macOS](https://pandev-metrics.com/docs/setup/cli/macos) ·
[Linux](https://pandev-metrics.com/docs/setup/cli/linux) ·
[Windows](https://pandev-metrics.com/docs/setup/cli/windows).

## Updates

From version 2.5.25 the plugin updates itself a few hours after a release, the same way it was
installed and from the same channel. It installs only what PanDev has signed; if any step
fails, the installed version keeps working. To install a new version right away:

```bash
pandev update
```

Modes, administrator policy, firewall addresses and closed networks:
[CLI plugin updates](https://pandev-metrics.com/docs/setup/cli/updates).

> [!CAUTION]
> PanDev never asks for a password and never sends you a file to install an update. If a
> message from PanDev names a command, it is only `pandev update` or the install command from
> the documentation. Anything else is fake — do not run it, and tell your administrator.

## Check that a file is PanDev's

```bash
pandev verify <file>
```

checks a release archive, an installer or a Homebrew formula against PanDev's signed update
manifests. How the signing works and how to check a file without PanDev installed:
[docs/VERIFY.md](docs/VERIFY.md).

## Security

Report vulnerabilities privately to **admin@pandev.io** — see [SECURITY.md](SECURITY.md).

## License

Proprietary — see [LICENSE](LICENSE).
