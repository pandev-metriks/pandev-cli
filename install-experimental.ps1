<#
.SYNOPSIS
    PanDev CLI - install bootstrap (PowerShell-native).

.DESCRIPTION
    Single-command install entry point for Windows users who don't have
    Git Bash / WSL / Cygwin available. Mirrors the macOS/Linux
    `curl ... | bash` UX but speaks native PowerShell so users can
    copy-paste:

      beta:   iwr -useb https://raw.githubusercontent.com/pandev-metriks/pandev-cli/main/install-experimental.ps1 | iex
      stable: iwr -useb https://raw.githubusercontent.com/pandev-metriks/pandev-cli/main/install.ps1 | iex

    Steps:
      1. Download the Windows .zip release asset for the templated VERSION.
      2. Verify SHA256 against the value baked in at publish time.
      3. Extract into a temp directory.
      4. Invoke install-pandev.ps1 from the extracted bundle. That script
         checks the signature, carries an install signed by the old test
         certificate over to the new package, and runs Add-AppxPackage.
         No administrator for prod: it is signed by PanDev's SSL.com
         certificate (PDM-5088). A beta is signed by the PanDev beta
         certificate: an administrator trusts it once per computer, and
         install-pandev.ps1 prints the command when it is not trusted yet.

    Source-of-truth lives in release/install-experimental.ps1 of the GitLab
    repository pandev-metrics-cli. Both release CI workflows render it on
    every release into the public GitHub repository pandev-metriks/pandev-cli:
    the beta workflow as install-experimental.ps1, the prod workflow as
    install.ps1. Only the @-tokens below differ between the rendered
    copies - the install logic itself is channel-agnostic.

    Tokens replaced by the publish step (do NOT pre-fill them here):
      3.0.0               - semantic version, e.g. 2.5.0
      v3.0.0-beta                   - release tag hosting the assets, e.g. v2.5.0-beta
        - checksum of the Windows .zip asset
      pandev-metriks/pandev-cli                  - repo whose GitHub release hosts the .zip
      Beta               - display label: Beta or Stable

    EXECUTION MODEL:
    Designed to be safe under `iwr | iex` - i.e., when iex runs the
    downloaded text in the user's CURRENT PowerShell session. That means:
      - DON'T set $ErrorActionPreference at the top level (would leak to
        the user's session and turn every later command-not-found into a
        session-killing terminating error).
      - DON'T use `exit` for error paths (would close the user's terminal).
    Everything runs inside a scriptblock `& { ... }` so $ErrorActionPreference
    is scoped to that block, and error paths use `return` instead of `exit`.

    UNINSTALL (PDM-4862): the same script removes PanDev of any version, with
    or without the package still installed:
      & ([scriptblock]::Create((iwr -useb <url>))) -Uninstall

    FROM A CHECKED ARCHIVE (PDM-5483): the automatic update runs this script
    as a file, outside the MSIX package (a one-off Task Scheduler task), with
    -From <folder>: the unpacked release zip that `pandev update` has already
    checked against the signed update manifest. Nothing is downloaded; the
    package, the PATH and the watcher are handled as in a normal install. Only
    in this mode the script ends with an exit code: 0 - installed, 1 - not.
#>
param(
    [switch] $Uninstall,
    # Called -From; the variable has a name of its own: under iex the parameters land in the
    # user's session, and a $From of theirs must not be reset.
    [Alias('From')] [string] $PandevFrom = ''
)

# Exit code for -From (the automatic update reads it); under iex nothing exits.
$PandevInstallOutcome = @{ Code = 1 }

# Wrap the whole installer in a scriptblock so any preference changes
# (especially $ErrorActionPreference = 'Stop') stay scoped to the block.
# When invoked as `iwr | iex`, the script's top level runs in the caller's
# session - leaking 'Stop' into that session would kill the terminal on
# the next command-not-found.
& {
    $ErrorActionPreference = 'Stop'

    # Force UTF-8 on the console so user-facing messages don't get mangled
    # on hosts with non-UTF-8 OEM code pages. Best-effort.
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
    } catch {
        # Pre-PS 5.0 / locked-down hosts. Not fatal.
    }

    # -----------------------------------------------------------------------
    # What the closed npx pandev and its cost report left behind (PDM-5805):
    # the sign-in entry that started the dashboard daemon at every sign-in, the
    # program copy it ran from, its restart loop, and the report data -
    # pandev-cost.html holds prompt texts. All of it is outside the MSIX package,
    # and AppData is out of the package's reach (writes from inside it go to the
    # package's private copy), so the program cannot remove the entry and the
    # copy itself: this script does, at every install (an update runs it with
    # -From) and at -Uninstall. Only the names npx pandev and the report wrote
    # (the same list as NpxLeftovers in the program) - not whole folders.
    # autostart.off stays, and is written if npx pandev was here: by it older
    # versions (npm i -g pandev, npx pandev@<old>) never set the entry up again.
    # -----------------------------------------------------------------------
    function Remove-NpxLeftovers {
        $out = New-Object System.Collections.ArrayList
        # user.home of Java and of npx pandev = USERPROFILE, as in WindowsPaths.currentUserHome():
        # Windows PowerShell's $HOME is HOMEDRIVE+HOMEPATH, elsewhere on a machine with an AD home folder.
        $userHome = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
        $startup = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'
        $copies = Join-Path $env:LOCALAPPDATA 'pandev\app'
        $entries = @((Join-Path $startup 'pandev-dashboard-open.vbs'), (Join-Path $startup 'pandev-dashboard.vbs'))
        $hadEntry = @($entries | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0
        foreach ($entry in $entries) {
            Remove-Item -LiteralPath $entry -Force -ErrorAction SilentlyContinue
        }
        # Its processes: the cmd.exe restart loop on b2c-dashboard.cmd first (it brings the daemon
        # back in 5 s), then the daemon - pandev.exe from the copy or with 'dashboard --serve'.
        # WMI gives the command lines; without it the path tells the daemon: the copy, or the npm
        # package in the npx cache (the npx cache alone is no sign: agents' MCP servers run from it).
        $lines = @{}
        # A broken WMI must not hold the update task: without command lines the path still tells the daemon.
        foreach ($row in @(Get-CimInstance Win32_Process -OperationTimeoutSec 30 -ErrorAction SilentlyContinue)) {
            $lines[[int]$row.ProcessId] = [string]$row.CommandLine
        }
        $npx = @(Get-Process -Name 'cmd', 'pandev' -ErrorAction SilentlyContinue | Where-Object {
            $line = $lines[[int]$_.Id]
            $path = try { [string]$_.Path } catch { '' }
            ($line -and ($line -match 'b2c-dashboard' -or $line -match 'dashboard\s+--serve')) -or
                ($path -and ($path.StartsWith($copies, [StringComparison]::OrdinalIgnoreCase) -or
                    $path -match '\\node_modules\\@pandev_metrics\\'))
        } | Sort-Object { if ($_.ProcessName -eq 'cmd') { 0 } else { 1 } })
        foreach ($proc in $npx) {
            $null = cmd.exe /c "taskkill /F /T /PID $($proc.Id) >nul 2>&1"
        }
        if ($npx.Count -gt 0) {
            Start-Sleep -Seconds 2
        }
        if ($hadEntry) {
            if (@($entries | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0) {
                [void]$out.Add(@{ Ok = $false; Text = "Sign-in entry of the closed npx pandev is still in $startup"; Fix = 'Delete pandev-dashboard*.vbs there.' })
            } else {
                [void]$out.Add(@{ Ok = $true; Text = 'Sign-in entry of the closed npx pandev removed' })
            }
        }
        $config = Join-Path $userHome '.config\pandev'
        $dot = Join-Path $userHome '.pandev'
        $channelNames = @('b2c-dashboard.sh', 'b2c-dashboard-open.sh', 'b2c-dashboard.cmd', 'b2c-dashboard-open.cmd',
            'b2c-dashboard.vbs', 'b2c-dashboard-open.vbs', 'b2c-dashboard.log', 'b2c.firstrun', 'b2c.present',
            'autostart.unavailable')
        # A sign-in entry that could not go (a lock, an antivirus) still calls the shim at every login:
        # a missing shim is a wscript error window then, a silenced one is not - as NpxLeftovers does.
        if (@($entries | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0) {
            $shims = @('b2c-dashboard.cmd', 'b2c-dashboard-open.cmd', 'b2c-dashboard.vbs', 'b2c-dashboard-open.vbs')
            $channelNames = @($channelNames | Where-Object { $shims -notcontains $_ })
            foreach ($shim in @('b2c-dashboard.cmd', 'b2c-dashboard-open.cmd')) {
                $shimPath = Join-Path $config $shim
                if (Test-Path -LiteralPath $shimPath) {
                    try {
                        [IO.File]::WriteAllText($shimPath, "@exit /b 127`r`n", [Text.Encoding]::ASCII)
                    } catch {
                        [void]$out.Add(@{ Ok = $false; Text = "Could not silence $shimPath"; Fix = 'Delete pandev-dashboard*.vbs in Startup, then this file.' })
                    }
                }
            }
        }
        $dataNames = @('dashboard.token', 'budget.json', 'budget.state.json', 'cache', 'claude-workspace',
            'codex-catalog.json', 'codex-workspace', 'gemini-no-tools.toml', 'gemini-workspace', 'opencode-workspace',
            'zcode-workspace')
        $channelFiles = @($channelNames | ForEach-Object { Join-Path $config $_ }) + @((Join-Path $userHome 'pandev-open.html'))
        $dataFiles = @($dataNames | ForEach-Object { Join-Path $config $_ }) +
            @('profile-cache.json', 'profile-domains.json', 'profile-portrait.json', 'profile.html' | ForEach-Object { Join-Path $dot $_ }) +
            @((Join-Path $userHome 'pandev-cost.html'))
        $hadChannel = $hadEntry -or (Test-Path -LiteralPath $copies) -or
            (@($channelFiles | Where-Object { Test-Path -LiteralPath $_ }).Count -gt 0)
        $groups = [ordered]@{}
        $groups['Program copy of the closed npx pandev removed'] = @($copies)
        $groups['Files of the closed npx pandev removed'] = $channelFiles
        $groups['Data of the closed cost report removed (caches, budgets, pandev-cost.html)'] = $dataFiles
        foreach ($what in @($groups.Keys)) {
            $found = @($groups[$what] | Where-Object { Test-Path -LiteralPath $_ })
            if ($found.Count -eq 0) {
                continue
            }
            foreach ($path in $found) {
                Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
            }
            $left = @($found | Where-Object { Test-Path -LiteralPath $_ })
            if ($left.Count -gt 0) {
                [void]$out.Add(@{ Ok = $false; Text = "$what - could not remove $($left -join ', ')"; Fix = 'Delete it by hand.' })
            } else {
                [void]$out.Add(@{ Ok = $true; Text = $what })
            }
        }
        if ($hadChannel -and -not (Test-Path -LiteralPath (Join-Path $config 'autostart.off'))) {
            New-Item -ItemType Directory -Force -Path $config | Out-Null
            Set-Content -LiteralPath (Join-Path $config 'autostart.off') -Value ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
        }
        foreach ($dir in @($dot)) {
            if ((Test-Path -LiteralPath $dir) -and @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue).Count -eq 0) {
                Remove-Item -LiteralPath $dir -Force -ErrorAction SilentlyContinue
            }
        }
        # LOCALAPPDATA\pandev itself, once the copies are gone and nothing else is there
        $root = Split-Path $copies -Parent
        if ((Test-Path -LiteralPath $root) -and @(Get-ChildItem -LiteralPath $root -Force -ErrorAction SilentlyContinue).Count -eq 0) {
            Remove-Item -LiteralPath $root -Force -ErrorAction SilentlyContinue
        }
        return ,$out
    }

    # -----------------------------------------------------------------------
    # Uninstall. MSIX never runs our code on removal, and old versions' own
    # `pandev uninstall-hooks` stripped only the hooks, leaving the watcher
    # running. This script is always the current one, so it removes PanDev of
    # any version, whether or not the package is still installed. No
    # administrator rights needed.
    # -----------------------------------------------------------------------
    if ($Uninstall) {
        $state = @{ Clean = $true; Reported = $false }
        function Write-Removed([string]$what) {
            $state.Reported = $true
            Write-Host "  [OK] $what" -ForegroundColor Green
        }
        function Write-Note([string]$what) {
            $state.Reported = $true
            Write-Host "  $what" -ForegroundColor Gray
        }
        function Write-Left([string]$what, [string]$fix) {
            $state.Clean = $false
            $state.Reported = $true
            Write-Host "  [X] $what" -ForegroundColor Red
            if ($fix) {
                Write-Host "      $fix" -ForegroundColor Yellow
            }
        }
        function Remove-OurPath([string]$path, [string]$what) {
            if (-not (Test-Path -LiteralPath $path)) {
                return
            }
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $path) {
                Write-Left "$what - could not remove $path" 'Delete it by hand.'
            } else {
                Write-Removed $what
            }
        }

        Write-Host ""
        Write-Host "Removing PanDev from this Windows account..." -ForegroundColor Cyan
        Write-Host ""

        # 0. An update being installed right now (PDM-5483): its Task Scheduler task would put the
        #    package back and start the watcher after this. Waited for, up to 3 minutes - it holds
        #    update-apply.lock in the package's LocalState while it installs. Then the task itself, if
        #    it is still there: it removes itself when it starts, so one left is one that never ran.
        function Test-ApplyLocked([string]$path) {
            $fs = $null
            try {
                $fs = [System.IO.File]::Open($path, 'Open', 'ReadWrite', 'ReadWrite')
            } catch {
                return $false
            }
            try {
                $fs.Lock(0, 1)
                $fs.Unlock(0, 1)
                return $false
            } catch {
                return $true
            } finally {
                $fs.Dispose()
            }
        }
        $packagesDir = Join-Path $env:LOCALAPPDATA 'Packages'
        $applyLocks = @(Get-ChildItem -LiteralPath $packagesDir -Directory -Filter 'PandevInc.PandevCLIPlugin_*' -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName 'LocalState\update-apply.lock' } |
            Where-Object { Test-Path -LiteralPath $_ })
        $deadline = (Get-Date).AddMinutes(3)
        $announced = $false
        while (@($applyLocks | Where-Object { Test-ApplyLocked $_ }).Count -gt 0 -and (Get-Date) -lt $deadline) {
            if (-not $announced) {
                Write-Note 'A PanDev update is being installed: waiting for it to finish (up to 3 min)...'
                $announced = $true
            }
            Start-Sleep -Seconds 2
        }
        if (@($applyLocks | Where-Object { Test-ApplyLocked $_ }).Count -gt 0) {
            Write-Left 'A PanDev update was still being installed after 3 minutes' 'Run this command again once it is done.'
        } elseif ($announced) {
            Write-Removed 'The running PanDev update finished first'
        }
        function Invoke-Schtasks([string[]]$arguments) {
            # Windows PowerShell turns a native program's stderr into an error under 'Stop'
            $saved = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            try {
                $null = & (Join-Path $env:SystemRoot 'System32\schtasks.exe') $arguments 2>&1
                return $LASTEXITCODE
            } catch {
                return -1
            } finally {
                $ErrorActionPreference = $saved
            }
        }
        $sid = $null
        try { $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value } catch { }
        if ($sid) {
            $updateTask = "PanDev update $sid"
            if ((Invoke-Schtasks @('/Query', '/TN', $updateTask)) -eq 0) {
                $null = Invoke-Schtasks @('/Delete', '/TN', $updateTask, '/F')
                if ((Invoke-Schtasks @('/Query', '/TN', $updateTask)) -eq 0) {
                    Write-Left "The PanDev update task is still in Task Scheduler ($updateTask)" 'Delete it in Task Scheduler (taskschd.msc).'
                } else {
                    Write-Removed 'Update task removed from Task Scheduler'
                }
            }
        }

        # The closed npx pandev first: its restart loop would bring its daemon back while ours stop.
        try {
            foreach ($result in (Remove-NpxLeftovers)) {
                if ($result.Ok) { Write-Removed $result.Text } else { Write-Left $result.Text $result.Fix }
            }
        } catch {
            Write-Left "The leftovers of the closed npx pandev were not removed: $($_.Exception.Message)" 'Run this again.'
        }
        $npxHome = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
        if (Test-Path -LiteralPath (Join-Path $npxHome '.config\pandev\autostart.off')) {
            Write-Note 'Kept .config\pandev\autostart.off: older npx pandev versions read it and do not set up their sign-in entry again.'
        }

        # 1. Everything that runs. taskkill through cmd: its "not found" on stderr must not turn
        #    into an error here.
        $images = @('pandev-watcher', 'pandev', 'pandev-mcp')
        $teamProcesses = {
            @(Get-Process -Name $images -ErrorAction SilentlyContinue)
        }
        $found = $false
        for ($round = 0; $round -lt 3; $round++) {
            $running = & $teamProcesses
            if ($running.Count -eq 0) {
                break
            }
            $found = $true
            foreach ($proc in $running) {
                $null = cmd.exe /c "taskkill /F /T /PID $($proc.Id) >nul 2>&1"
            }
            Start-Sleep -Seconds 2
        }
        $left = & $teamProcesses
        if ($left.Count -gt 0) {
            $pids = ($left | ForEach-Object { $_.Id }) -join ', '
            Write-Left "PanDev processes are still running (PID $pids)" 'End them in Task Manager, then run this command again.'
        } elseif ($found) {
            Write-Removed 'PanDev processes stopped'
        }

        # 2. Hooks: each "# --- PANDEV <X> START ---" block goes with its own END; a START without
        #    an END leaves the file untouched. The encoding is kept - a BOM matters to PowerShell 5.1.
        # MyDocuments can come back empty - a roaming or locked-down profile, a wiped
        # shell-folder value in the registry. Join-Path then throws and the uninstall stops
        # at the hooks, never reaching the data or the package. So the profiles are only
        # looked at when there is a path to look at.
        $docs = [Environment]::GetFolderPath('MyDocuments')
        $hookFiles = @()
        if ($docs) {
            $hookFiles += @(
                (Join-Path $docs 'WindowsPowerShell\Microsoft.PowerShell_profile.ps1'),
                (Join-Path $docs 'WindowsPowerShell\profile.ps1'),
                (Join-Path $docs 'PowerShell\Microsoft.PowerShell_profile.ps1'),
                (Join-Path $docs 'PowerShell\profile.ps1')
            )
        } else {
            Write-Note 'Documents folder is unknown - PowerShell profiles were not checked for hooks'
        }
        # USERPROFILE, as in WindowsPaths.currentUserHome(): Windows PowerShell's
        # $HOME is HOMEDRIVE+HOMEPATH, elsewhere on a machine with an AD home folder.
        $userHome = if ($env:USERPROFILE) { $env:USERPROFILE } else { $HOME }
        $hookFiles += @(
            (Join-Path $userHome '.bashrc'),
            (Join-Path $userHome '.bash_profile')
        )
        foreach ($file in $hookFiles) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
                continue
            }
            $text = [IO.File]::ReadAllText($file)
            if ($text -notmatch '# --- PANDEV [A-Z ]+ START ---') {
                continue
            }
            $stripped = [regex]::Replace($text,
                '(?s)(\r?\n)?# --- PANDEV (?<n>[A-Z ]+) START ---.*?# --- PANDEV \k<n> END ---(\r?\n)?', '')
            if ($stripped -ne $text) {
                $newline = "`n"
                if ($text.Contains("`r`n")) {
                    $newline = "`r`n"
                }
                $stripped = ([regex]::Replace($stripped, '(\r?\n){3,}', $newline + $newline)).Trim()
                $bytes = [IO.File]::ReadAllBytes($file)
                $encoding = New-Object System.Text.UTF8Encoding($false)
                if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
                    $encoding = New-Object System.Text.UTF8Encoding($true)
                } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
                    $encoding = [System.Text.Encoding]::Unicode
                }
                if ([string]::IsNullOrWhiteSpace($stripped)) {
                    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
                } else {
                    [IO.File]::WriteAllText($file, $stripped + $newline, $encoding)
                }
            }
            if ((Test-Path -LiteralPath $file) -and ([IO.File]::ReadAllText($file) -match '# --- PANDEV [A-Z ]+ START ---')) {
                Write-Left "A PanDev hook is still in $file" "Delete the lines from '# --- PANDEV ... START ---' to its END."
            } else {
                Write-Removed "Hook removed from $file"
            }
        }

        # 3. The package last: Windows deletes its LocalState (token, queue, logs) with it.
        if (@(Get-AppxPackage -Name 'PandevInc.PandevCLIPlugin' -ErrorAction SilentlyContinue).Count -gt 0) {
            try {
                Get-AppxPackage -Name 'PandevInc.PandevCLIPlugin' | Remove-AppxPackage -ErrorAction Stop
            } catch {
                # checked right below
            }
            if (@(Get-AppxPackage -Name 'PandevInc.PandevCLIPlugin' -ErrorAction SilentlyContinue).Count -gt 0) {
                Write-Left 'The PanDev package is still installed' 'Settings > Apps > Installed apps > PanDev CLI Plugin > Uninstall'
            } else {
                Write-Removed 'Package removed (PanDev CLI Plugin)'
            }
        }
        # A move to the new package that did not finish leaves the old LocalState here
        # (install-pandev.ps1, PDM-5088): the token and queue go with the package.
        Remove-OurPath (Join-Path $env:LOCALAPPDATA 'PandevMigration') 'Copy left by an unfinished update removed'
        # The CLI's "yields to the desktop tracker" mark lives outside the package (PDM-6089); the
        # tracker's own folder (.pandev\tracker) stays. An emptied .pandev goes.
        $dotPandev = Join-Path $env:USERPROFILE '.pandev'
        Remove-OurPath (Join-Path $dotPandev 'cli') 'Desktop tracker hand-over mark removed (~\.pandev\cli)'
        if ((Test-Path -LiteralPath $dotPandev) -and @(Get-ChildItem -LiteralPath $dotPandev -Force -ErrorAction SilentlyContinue).Count -eq 0) {
            Remove-Item -LiteralPath $dotPandev -Force -ErrorAction SilentlyContinue
        }

        # Skeletons of other tools' folders that older watchers created where there were none
        # (PDM-5182): gone only when the whole folder is such a skeleton - a live Claude Code or
        # Codex always has something of its own there, and then nothing is touched.
        function Remove-Skeleton {
            param([string]$Root, [string[]]$EmptyDirs, [string]$EmptyFile)
            if (-not (Test-Path -LiteralPath $Root -PathType Container)) { return }
            foreach ($e in @(Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue)) {
                $emptyDir = ($EmptyDirs -contains $e.Name) -and $e.PSIsContainer -and
                    (@(Get-ChildItem -LiteralPath $e.FullName -Force -ErrorAction SilentlyContinue).Count -eq 0)
                $emptyLog = $EmptyFile -and ($e.Name -eq $EmptyFile) -and (-not $e.PSIsContainer) -and ($e.Length -eq 0)
                if (-not ($emptyDir -or $emptyLog)) { return }
            }
            if ($EmptyFile) {
                $log = Join-Path $Root $EmptyFile
                $aside = "$log.pandev-removing"
                if (Test-Path -LiteralPath $log) {
                    # renamed first: a write that starts now goes to a new file, one that came in time is kept
                    try { Move-Item -LiteralPath $log -Destination $aside -ErrorAction Stop } catch { return }
                    if ((Get-Item -LiteralPath $aside).Length -gt 0) {
                        Move-Item -LiteralPath $aside -Destination $log -ErrorAction SilentlyContinue
                        return
                    }
                    Remove-Item -LiteralPath $aside -Force -ErrorAction SilentlyContinue
                }
            }
            foreach ($d in $EmptyDirs) {
                $p = Join-Path $Root $d
                if ((Test-Path -LiteralPath $p -PathType Container) -and
                        (@(Get-ChildItem -LiteralPath $p -Force -ErrorAction SilentlyContinue).Count -eq 0)) {
                    Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
                }
            }
            if (@(Get-ChildItem -LiteralPath $Root -Force -ErrorAction SilentlyContinue).Count -eq 0) {
                Remove-Item -LiteralPath $Root -Force -ErrorAction SilentlyContinue
            }
        }
        # the old watcher made them in user.home (USERPROFILE), not in Windows PowerShell's $HOME
        Remove-Skeleton -Root (Join-Path $userHome '.claude') -EmptyDirs @('debug', 'projects') -EmptyFile 'history.jsonl'
        Remove-Skeleton -Root (Join-Path $userHome '.codex') -EmptyDirs @('sessions') -EmptyFile ''

        # The closed npx edition installed globally (npm i -g pandev) answers `pandev` after all this:
        # only npm removes it, and calling PanDev fully removed then would be untrue.
        $npmPandev = @(Get-Command pandev -All -ErrorAction SilentlyContinue | Where-Object {
            $_.Source -match '\\npm\\|node_modules' })
        if ($npmPandev.Count -gt 0) {
            Write-Left "The closed npx pandev is still installed globally: ``pandev`` here is $($npmPandev[0].Source)" 'npm installed it - remove it with  npm uninstall -g pandev'
        }
        if (-not $state.Reported) {
            Write-Host '  Nothing of PanDev was found for this account.'
        }
        $certs = @(Get-ChildItem -Path 'Cert:\LocalMachine\TrustedPeople' -ErrorAction SilentlyContinue |
            Where-Object { $_.Subject -match 'PanDev' })
        if ($certs.Count -gt 0) {
            Write-Host ""
            Write-Host "  The PanDev publisher certificate stays trusted on this computer: other accounts" -ForegroundColor Gray
            Write-Host "  may still use PanDev. To remove it, in PowerShell as administrator:" -ForegroundColor Gray
            Write-Host "    Get-ChildItem Cert:\LocalMachine\TrustedPeople | Where-Object Subject -match 'PanDev' | Remove-Item" -ForegroundColor Gray
        }
        Write-Host ""
        if ($state.Clean) {
            Write-Host 'PanDev is fully removed.' -ForegroundColor Green
        } else {
            Write-Host 'Some parts of PanDev are still here - see [X] above.' -ForegroundColor Red
        }
        Write-Host ""
        return
    }

    # Templated by CI. Publish step rewrites these literals on every release.
    $VERSION = '3.0.0'
    $TAG = 'v3.0.0-beta'
    $WINDOWS_AMD64_SHA256 = ''

    $REPO = 'pandev-metriks/pandev-cli'
    $ASSET_NAME = "pandev-cli-plugin_${VERSION}_Windows_amd64.zip"
    $DOWNLOAD_URL = "https://github.com/$REPO/releases/download/${TAG}/$ASSET_NAME"

    Write-Host ""
    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "  PanDev CLI Plugin - Beta install (Windows)" -ForegroundColor Cyan
    Write-Host "==========================================================" -ForegroundColor Cyan
    Write-Host "  Version: $VERSION"
    Write-Host ""

    # -----------------------------------------------------------------------
    # Sanity checks. Use `return` (exits the scriptblock) instead of `exit`
    # (would close the iex-invoking session). The caller sees a no-op return,
    # not a dead terminal.
    # -----------------------------------------------------------------------
    if ($PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) {
        Write-Host "ERROR: This installer is Windows-only." -ForegroundColor Red
        Write-Host "       For macOS/Linux use the Homebrew tap or the .sh installer." -ForegroundColor Red
        return
    }

    # Detect un-templated state by SHA *shape* (64 lowercase hex chars),
    # NOT by literal token equality. Earlier we compared against
    # '', but the publish step's str.replace runs
    # over THE WHOLE FILE - including the literal token inside this check
    # - so after templating the comparison became
    # "$WINDOWS_AMD64_SHA256 -eq <the actual hash>", which is always true,
    # so the script always reported "installer not available" even on
    # successful builds. Length+regex check is immune to this self-replace.
    if ($PandevFrom) {
        $PandevFrom = $PandevFrom.TrimEnd('\')
        if (-not (Test-Path -LiteralPath (Join-Path $PandevFrom 'install-pandev.ps1'))) {
            Write-Host "ERROR: $PandevFrom has no install-pandev.ps1: -From takes the unpacked release archive." -ForegroundColor Red
            return
        }
    } elseif ($WINDOWS_AMD64_SHA256 -notmatch '^[a-f0-9]{64}$') {
        Write-Host "ERROR: Windows installer is not available for v$VERSION." -ForegroundColor Red
        Write-Host "       The CI build for Windows failed for this release." -ForegroundColor Red
        Write-Host "       Try a newer version once it lands, or contact the team." -ForegroundColor Red
        return
    }

    # -----------------------------------------------------------------------
    # Download + verify + extract + hand off
    # -----------------------------------------------------------------------
    # -From: the archive is unpacked and checked already, and the folder is not ours to delete.
    $tmpRoot = $null
    if (-not $PandevFrom) {
        $tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("pandev-install-" + [System.Guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null
    }

    # Track success so the catch block can report cleanly without bubbling
    # an exception up into the user's session.
    $installSucceeded = $false

    try {
        if ($PandevFrom) {
            Write-Host "Installing from $PandevFrom (checked against the signed update manifest by pandev update)."
            $installer = Join-Path $PandevFrom 'install-pandev.ps1'
        } else {
            $zipPath = Join-Path $tmpRoot $ASSET_NAME
            Write-Host "Downloading $ASSET_NAME..."
            Invoke-WebRequest -UseBasicParsing -Uri $DOWNLOAD_URL -OutFile $zipPath

            Write-Host "Verifying checksum..."
            $actualSha = (Get-FileHash -Path $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
            $expectedSha = $WINDOWS_AMD64_SHA256.ToLowerInvariant()
            if ($actualSha -ne $expectedSha) {
                throw "SHA256 mismatch for $ASSET_NAME. expected=$expectedSha actual=$actualSha"
            }

            Write-Host "Extracting..."
            Expand-Archive -Path $zipPath -DestinationPath $tmpRoot -Force

            $installer = Join-Path $tmpRoot 'install-pandev.ps1'
        }
        if (-not (Test-Path -LiteralPath $installer)) {
            throw "install-pandev.ps1 missing from $ASSET_NAME after extract."
        }

        # Hand off to a SEPARATE powershell.exe process (not this scope):
        # install-pandev.ps1 calls `exit` on finish, and a separate process
        # keeps that exit from terminating our scriptblock or the user's
        # session. Nothing asks for elevation any more (PDM-5088), so the
        # child shares this window: its log is the install log, read in
        # place, and -NonInteractive drops its own "press any key".
        #
        # The call operator, not Start-Process -Wait: -Wait waits for every
        # process the child starts, and moving an install off the test
        # publisher runs `pandev activate`, which starts the watcher - the
        # install would never return.
        Write-Host ""
        Write-Host "Installing the package..." -ForegroundColor Cyan

        # The channel this copy was published for goes into the install receipt
        # (PDM-5479). A typed array, not a splatted string: a string is passed
        # to a native command character by character (beta 2.5.21).
        [string[]] $installerArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $installer, '-NonInteractive')
        $channelId = switch ('Beta') { 'Stable' { 'prod' } 'Beta' { 'beta' } default { '' } }
        if ($channelId) {
            $installerArgs += @('-Channel', $channelId)
        }
        # Releases are PanDev's: a test certificate trusted on this computer is no pass (PDM-5483).
        $installerArgs += @('-RequirePanDevPublisher')
        & powershell.exe $installerArgs
        $installerCode = $LASTEXITCODE
        if ($installerCode -ne 0) {
            # Don't throw - that would propagate via iex back to the user
            # session and (with their EAP) could close the terminal.
            # Print and return instead.
            Write-Host ""
            Write-Host "ERROR: install-pandev.ps1 exited with code $installerCode." -ForegroundColor Red
            Write-Host "       The reason is printed above." -ForegroundColor Red
            return
        }

        $installSucceeded = $true
    } catch {
        Write-Host ""
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
        # Swallow the exception - don't propagate to caller's session.
    } finally {
        if ($tmpRoot) {
            try {
                Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction Stop
            } catch {
                Write-Host "(temp directory $tmpRoot was left behind; delete manually if you care)" -ForegroundColor DarkGray
            }
        }
    }

    if (-not $installSucceeded) {
        # Already printed the failure reason above; just return so the
        # caller's session continues unharmed.
        return
    }
    # The package is in: everything below (leftovers, PATH, the watcher) only warns.
    $PandevInstallOutcome.Code = 0

    # What the closed npx pandev left (PDM-5805): an update runs this script, so it goes at the next one.
    # Only a warning, whatever goes wrong: the package is in, and under -From an error here would count
    # the update as failed.
    try {
        foreach ($result in (Remove-NpxLeftovers)) {
            if ($result.Ok) {
                Write-Host "  [OK] $($result.Text)" -ForegroundColor Green
            } else {
                Write-Host "WARNING: $($result.Text). $($result.Fix)" -ForegroundColor Yellow
            }
        }
    } catch {
        Write-Host "WARNING: the leftovers of the closed npx pandev were not removed: $($_.Exception.Message). The next update tries again." -ForegroundColor Yellow
    }

    # -----------------------------------------------------------------------
    # Make the `pandev` command actually resolvable.
    #
    # `pandev` ships as an MSIX appExecutionAlias: a 0-byte launcher stub that
    # Add-AppxPackage drops into %LOCALAPPDATA%\Microsoft\WindowsApps. The
    # command only resolves when BOTH are true:
    #   (a) %LOCALAPPDATA%\Microsoft\WindowsApps is on the user's PATH, and
    #   (b) "App execution aliases" is enabled for pandev in Windows Settings.
    # Windows normally seeds (a) out of the box, but locked-down / re-imaged /
    # hand-edited profiles sometimes lose it - which is exactly the "installs
    # fine but the terminal can't find pandev" report. We can repair (a) here
    # so a freshly opened terminal works; we can't flip (b) for the user, so we
    # detect the failure and tell them precisely what to do.
    # -----------------------------------------------------------------------
    $windowsApps = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'

    if ($env:LOCALAPPDATA) {
        # Read the *persisted* user PATH (not $env:Path, which is the merged
        # process view) so we edit the real registry value.
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')

        $alreadyOnPath = $false
        if ($userPath) {
            foreach ($p in ($userPath -split ';')) {
                if ($p -and ($p.TrimEnd('\') -ieq $windowsApps.TrimEnd('\'))) {
                    $alreadyOnPath = $true
                    break
                }
            }
        }

        if (-not $alreadyOnPath) {
            try {
                $newUserPath = if ([string]::IsNullOrWhiteSpace($userPath)) {
                    $windowsApps
                } else {
                    ($userPath.TrimEnd(';') + ';' + $windowsApps)
                }
                # 'User' scope writes HKCU\Environment (no admin needed) and
                # broadcasts WM_SETTINGCHANGE, so terminals opened *after* this
                # inherit it. Already-open shells won't - hence the refresh below.
                [Environment]::SetEnvironmentVariable('Path', $newUserPath, 'User')
                Write-Host "Added '$windowsApps' to your user PATH (required for the 'pandev' command)." -ForegroundColor Yellow
            } catch {
                Write-Host "WARNING: could not add '$windowsApps' to your PATH automatically: $($_.Exception.Message)" -ForegroundColor Yellow
            }
        }

        # Refresh PATH in THIS session (Machine + User) so the verify below can
        # succeed without a terminal restart. Best-effort; other shells unaffected.
        $machinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $freshUser   = [Environment]::GetEnvironmentVariable('Path', 'User')
        $env:Path = (@($machinePath, $freshUser) | Where-Object { $_ }) -join ';'
    }

    Write-Host ""
    Write-Host "==========================================================" -ForegroundColor Green
    Write-Host "  PanDev CLI installed successfully" -ForegroundColor Green
    Write-Host "==========================================================" -ForegroundColor Green

    # -----------------------------------------------------------------------
    # If the user is ALREADY logged in, start the watcher live right now.
    #
    # The watcher only auto-starts via the MSIX windows.startupTask, which
    # fires at the NEXT user logon. On a reinstall/upgrade over an existing
    # login that means the watcher stays dead - and coding time goes
    # untracked - until the user happens to sign out and back in. When we can
    # see an existing login (token persisted in this package's LocalState), we
    # start it now so tracking resumes immediately. A brand-new
    # (not-yet-logged-in) install needs nothing here: `pandev login` starts the
    # watcher itself.
    #
    # Through `pandev --start-watcher`, not `pandev --watcher` (PDM-5115): it
    # starts pandev-watcher.exe exactly as `pandev login` does, with the
    # watcher's own 320 MB heap ceiling - `pandev --watcher` ran the watcher
    # inside pandev.exe with the commands' ceiling, a quarter of RAM, until the
    # next sign-in. And only the watcher: a reinstall leaves the shell hooks and
    # the execution policy alone, so a profile it cannot rewrite never keeps the
    # watcher from starting. The call operator, not Start-Process: we wait for
    # the answer (pandev.exe returns once the watcher runs) and say what
    # happened - the watcher is its own process and is not waited for.
    # -----------------------------------------------------------------------
    $loggedIn = $false
    $pkg = $null
    try {
        $pkg = Get-AppxPackage -Name 'PandevInc.PandevCLIPlugin' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($pkg) {
            $tokenFile = Join-Path $env:LOCALAPPDATA "Packages\$($pkg.PackageFamilyName)\LocalState\token"
            $loggedIn = (Test-Path -LiteralPath $tokenFile) -and ((Get-Item -LiteralPath $tokenFile).Length -gt 0)
        }
    } catch {
    }

    $pandevReady = [bool](Get-Command pandev -ErrorAction SilentlyContinue)

    if ($loggedIn -and $pandevReady) {
        $watcherUp = $false
        try {
            # No pipe: a captured stdout is a pipe the watcher would inherit, and
            # this script would wait on it for as long as the watcher lives.
            & pandev --start-watcher
            $watcherUp = ($LASTEXITCODE -eq 0)
        } catch {
        }
        if ($watcherUp) {
            Write-Host "Watcher started - your coding activity is being tracked now." -ForegroundColor Green
        } else {
            Write-Host "NOTE: could not start the watcher now." -ForegroundColor Yellow
            Write-Host "      It will start automatically at your next sign-in." -ForegroundColor Yellow
        }
    }

    if ($pandevReady) {
        Write-Host "The 'pandev' command is ready in this window." -ForegroundColor Green
        if (-not $loggedIn) {
            Write-Host "Run: pandev login"
        }
    } elseif (-not $pkg) {
        # The installer said "installed" and this session cannot see the
        # package at all: it was registered for a DIFFERENT account. Nothing
        # elevates any more (PDM-5088), so that takes an installer started
        # from somebody else's administrator console (PDM-4888) - MSIX
        # packages are per-user, and the person at the keyboard gets nothing.
        # Advising the alias toggle here sends people looking for a switch
        # that is not there, so say the real thing instead.
        Write-Host "The package is NOT registered for this account ($env:USERNAME)." -ForegroundColor Red
        Write-Host ""
        Write-Host "  Windows installs MSIX packages per user. If this PowerShell runs as an"
        Write-Host "  administrator account rather than yours, the package went to that"
        Write-Host "  account, not to yours."
        Write-Host ""
        Write-Host "  Run this same command again from an ordinary PowerShell, as yourself -"
        Write-Host "  it needs no administrator rights."
    } else {
        # PATH is now fixed for future shells, but this one may still be stale,
        # or the appExecutionAlias didn't register / is toggled off.
        Write-Host "'pandev' does not resolve in THIS window yet." -ForegroundColor Yellow
        Write-Host ""
        if ($loggedIn) {
            Write-Host "  You're already logged in. Open a NEW PowerShell window to use 'pandev';"
            Write-Host "  the watcher will start at your next sign-in either way."
        } else {
            Write-Host "  1. Open a NEW PowerShell window, then run:  pandev login"
        }
        Write-Host ""
        Write-Host "If a brand-new window still can't find 'pandev':" -ForegroundColor Yellow
        if (Test-Path -LiteralPath (Join-Path $windowsApps 'pandev.exe')) {
            Write-Host "  - Open Windows Settings -> Apps -> Advanced app settings ->"
            Write-Host "    'App execution aliases' and make sure the alias for PanDev is ON."
        } else {
            Write-Host "  - The app-execution alias was not created. Open Windows Settings ->"
            Write-Host "    Apps -> Advanced app settings -> 'App execution aliases' and turn the"
            Write-Host "    PanDev alias ON, then reopen your terminal."
        }
    }
    Write-Host ""
}

if ($PandevFrom) {
    exit $PandevInstallOutcome.Code
}
# under iex: nothing of this script stays in the user's session
Remove-Variable -Name PandevInstallOutcome, PandevFrom -ErrorAction SilentlyContinue
