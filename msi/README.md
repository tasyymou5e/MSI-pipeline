# ungoogled-chromium MSI (per-machine)

A per-machine Windows Installer package for [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium-windows),
built from the official portable release, with privacy defaults and options for MSP / RMM / GPO deployment.

- Installs to `C:\Program Files\ungoogled-chromium` for all users. Needs admin rights.
- Start menu and desktop shortcuts, registration in *Settings > Apps > Default apps* (it is not forced as the default browser).
- Machine policies under `HKLM\Software\Policies\Chromium`. The browser shows *"Managed by your organization"*; check them at `chrome://policy`.
- **No automatic updates.** See [Keeping it up to date](#keeping-it-up-to-date).

## Install

```powershell
# Interactive install with the defaults
msiexec /i ungoogled-chromium_158.0.8127.107-1.1_x64.msi

# Silent install with options, plus a log
msiexec /i ungoogled-chromium_158.0.8127.107-1.1_x64.msi /qn /l*v "%TEMP%\ugc-install.log" UBO_LITE=1 APP_ICON=6

# Uninstall (or use Settings > Apps)
msiexec /x ungoogled-chromium_158.0.8127.107-1.1_x64.msi /qn
```

Exit code `0` means success; `3010` means success but a restart is needed.

## Options

Pass these on the `msiexec` command line as `NAME=value`.

| Option | Default | Values | Remembered |
|---|---|---|---|
| `CLEAR_ON_EXIT` | `1` | Deletes browsing data each time the browser fully closes. `1` = history, download history and cache. `2` = also cookies and site data (signs users out of sites). `0` = off. | Yes |
| `FP_MASK` | `1` | Loads the bundled *Fingerprint mask* extension. Page scripts see a common GPU (Intel UHD 620), screen (1920×1080, 24-bit), 8 CPU cores and 8 GB of memory instead of the real values. Rendering and speed are unchanged. `0` = off. | Yes |
| `UBO_LITE` | off | `1` = install and load **uBlock Origin Lite**, pinned to the toolbar. | Yes |
| `UBO_LITE_MODE` | uBOL's own | uBOL's starting filter level: `none`, `basic`, `optimal` or `complete`. Only applies with `UBO_LITE=1`. | No |
| `APP_ICON` | Chromium icon | `1`–`9` picks a bundled icon for shortcuts, Add/Remove Programs and file associations. `0` = Chromium's icon. See [icons/README.txt](icons/README.txt). | Yes |
| `DEFAULT_SEARCH` | `1` | Makes DuckDuckGo the default search engine; users can change it. `0` = leave Chromium's default (none, so words typed in the address bar are treated as web addresses). | No |
| `PRIVACY_POLICIES` | `1` | Blocks third-party cookies, stops WebRTC leaking local/real IP addresses outside the proxy, turns off Cast (media router) and running in the background. `0` = skip. | No |
| `DISABLE_WEBGL` | `0` | `1` = turn off WebGL completely. This breaks web maps, 3D content and some video sites; `FP_MASK` is usually enough. | No |
| `DESKTOP_SHORTCUT` | `1` | `0` = no desktop shortcut. | No |
| `REGISTER_BROWSER` | `1` | `0` = don't register under Default apps. | No |
| `UGC_FLAGS` | canvas/text/client-rects noise switches | Command-line switches added to every shortcut and link-open command. `UGC_FLAGS=""` turns them off. | No |
| `INSTALLFOLDER` | `C:\Program Files\ungoogled-chromium\` | Install location. uBOL's toolbar pin only works in the default location. | No |

**Remembered** options are saved in `HKLM\Software\ungoogled-chromium\Installer`. Repairs and upgrades keep them, so later
installs don't need to repeat them. Options that aren't remembered go back to their default unless they are passed again
on each install or upgrade.

### Changing options on a PC that already has it installed

- **Remembered options:** run the same MSI again with the new value, e.g.
  `msiexec /i <msi> /qn CLEAR_ON_EXIT=2`. The installer switches to a reinstall by itself and applies the change.
- **Other options:** install a newer build (every build counts as an upgrade, even one of the same version) with the
  new values, or uninstall and reinstall.

### What users can and can't change

- `CLEAR_ON_EXIT`, `PRIVACY_POLICIES` and `DISABLE_WEBGL` are mandatory policies; users can't override them.
- The search engine, the Fingerprint mask extension and uBOL's filter level can be changed by users
  (Settings, `chrome://extensions` and the uBOL button). uBOL's toolbar pin can't be removed.
- Shortcut switches and extensions only load when the browser is started from the installer's shortcuts or from
  links and files. A taskbar pin made from a running window, or `chrome.exe` run directly, starts without them.
  Pin from the Start menu shortcut instead.

## Deploying

Every build has its own ProductCode, listed in `out\build-info_x64.json`; uninstall with `msiexec /x {ProductCode} /qn`.

### Group Policy (Software Installation)

Assign the MSI under *Computer Configuration > Policies > Software Settings > Software Installation*. GPO can't pass
command-line options, so it installs with the defaults. To use other options, either:

- create a transform (`.mst`) that sets the properties (for example with Orca), and add it on the package's
  *Modifications* tab, or
- run `msiexec /i \\server\share\<msi> /qn NAME=value ...` from a computer startup script.

### RMM / scripts

Use the silent command under [Install](#install). Each install is per-machine and runs as SYSTEM or an admin.

## Keeping it up to date

ungoogled-chromium has **no built-in updater**. Every PC stays on the version in the MSI until a new MSI is deployed,
so security fixes depend on rebuilding and deploying regularly. Chromium security releases come out about weekly.

[update.ps1](update.ps1) checks GitHub for a newer ungoogled-chromium or uBlock Origin Lite release and rebuilds the MSI:

```powershell
.\update.ps1              # check, and build a new MSI if there's a newer release
.\update.ps1 -CheckOnly   # only report
.\update.ps1 -PinUBOLite  # update Chromium only; keep the uBOL version last built
.\update.ps1 -Force       # rebuild with the latest releases anyway
.\update.ps1 -Install     # also install the newest MSI on this PC if it isn't installed yet (elevated)
```

| Exit code | Meaning |
|---|---|
| `0` | Up to date (with `-Install`: and already installed) |
| `2` | A newer release was found (`-CheckOnly`), a new MSI was built, or (`-Install`) it was installed |
| `1` | Error (network, GitHub or build failure; with `-Install` also not elevated, hash mismatch or msiexec failure) |

Each run writes `out\update-status_x64.json` (current and latest versions, whether it built, the MSI path and
SHA-256), which an RMM monitor can read. Set the `GITHUB_TOKEN` environment variable if you run it often enough to
reach GitHub's limit of 60 API requests per hour.

To check every morning on a build machine:

```powershell
$action  = New-ScheduledTaskAction -Execute 'pwsh.exe' -Argument "-NoProfile -File `"$PWD\update.ps1`""
$trigger = New-ScheduledTaskTrigger -Daily -At 7am
Register-ScheduledTask -TaskName 'ungoogled-chromium MSI update' -Action $action -Trigger $trigger
```

Then deploy the new MSI from `out\` as described under [Deploying](#deploying).

To keep the build machine itself up to date, add `-Install` and run the task elevated.
`-Install` compares the installed copy's ProductCode with the last build's, so it also installs a rebuild of the
same version. The upgrade keeps the options the first install was given. If the browser is open at the time,
Windows replaces the files in use at the next restart (`RebootRequired` in `out\update-status_x64.json`).
Each install writes a verbose log to `out\install_x64.log`.

```powershell
# In an elevated PowerShell, in this folder. Runs only while you're signed in.
$action    = New-ScheduledTaskAction -Execute 'pwsh.exe' -WorkingDirectory $PWD -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$PWD\update.ps1`" -Install"
$trigger   = New-ScheduledTaskTrigger -Daily -At 7:30am
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
$settings  = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Hours 2)
Register-ScheduledTask -TaskName 'ungoogled-chromium update and install' -Action $action -Trigger $trigger -Principal $principal -Settings $settings
```

## Building

```powershell
.\build.ps1                                   # the release pinned in build.ps1, x64
.\build.ps1 -ReleaseTag 159.0.1234.56-1.1     # a specific release
.\build.ps1 -Arch arm64
```

- Needs Windows and PowerShell 7. It downloads the release zip and checks it against the SHA-256 that GitHub
  publishes for it, and downloads WiX Toolset 3.14.1 on first use (checked against a pinned SHA-256).
- Output: `out\ungoogled-chromium_<release>_<arch>.msi` and `out\build-info_<arch>.json` describing the build.
- Every build gets a new ProductCode, so any build upgrades any earlier one, including rebuilds of the same version.

### Files

| Path | What it is |
|---|---|
| `Product.wxs` | The installer definition (WiX 3): options, shortcuts, policies |
| `build.ps1` | Downloads, verifies and builds the MSI |
| `update.ps1` | Checks for new releases and rebuilds |
| `fpmask\` | The Fingerprint mask extension (`FP_MASK`) |
| `icons\`, `cyber-icons\` | Icon choices for `APP_ICON` ([icons/README.txt](icons/README.txt)) |
| `initial_preferences` | Seeds DuckDuckGo into new profiles (`DEFAULT_SEARCH`), because Chromium ignores search policies on PCs that aren't domain-joined or MDM-enrolled |
| `license.rtf` | The license shown by the installer |

## Notes

- Uninstalling removes the program, shortcuts, policies and registry entries. User profiles in
  `%LOCALAPPDATA%\Chromium\User Data` are left in place.
- `CLEAR_ON_EXIT` only runs when the browser **fully** exits (all windows closed). It does not run after a crash or
  if the browser is killed.
- Even with these defaults, sites like [Cover Your Tracks](https://coveryourtracks.eff.org) can still rate the
  fingerprint as unique. Language, timezone, fonts and browser version still identify a PC. Trackers and
  ads are blocked when `UBO_LITE=1`.

## Need help with this in production?

The MSI packaging and update pipeline in this folder is built and maintained by **Eric Orr** at [WCC Group](https://wccgroup.net), an independent consultancy for VDI (Omnissa Horizon, Citrix, Azure Virtual Desktop), endpoint management, hybrid cloud and Zero Trust security.

Want help standardizing browsers across a managed fleet or a VDI image, or rolling this out with Intune or Group Policy? Get in touch at [wccgroup.net](https://wccgroup.net) or follow [WCC Group on LinkedIn](https://www.linkedin.com/company/wcc-group-llc/).

WCC Group is not affiliated with the ungoogled-chromium project or Google.
