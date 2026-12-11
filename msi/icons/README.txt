Bundled app icon choices (MSI property APP_ICON)
================================================

  msiexec /i ungoogled-chromium_..._x64.msi APP_ICON=7

  0 / not set   Chromium's own icon (default)
  1  Cyber ninja duck             6  Cyber detective ghost
  2  Incognito globe detective    7  Cyber vault
  3  Armored padlock              8  Stealth fighter shield
  4  Cyber knight                 9  Cyber guard dog
  5  Cyber raccoon

  An unknown number falls back to Chromium's icon. The choice is saved
  (HKLM\Software\ungoogled-chromium\Installer\AppIcon) and kept on repair/upgrade.
  To change it, run the MSI again with a different APP_ICON; the installer switches to a reinstall
  by itself. Shortcuts, Default-apps and Add/Remove Programs icons all change at once.

It sets the Start menu and desktop shortcuts, the Add/Remove Programs icon, and the
"Default apps" / file-association icons. The browser window's own title-bar and taskbar icon
come from chrome.exe, so they can still show the Chromium icon.

Where the icons come from
-------------------------
The source set lives in ..\cyber-icons (ico\, png\, svg\, preview.png). make-icons.ps1 copies
cyber-icons\ico\NN-name.ico here as icon1.ico .. iconN.ico in NN order. build.ps1 bundles
icon1.ico, icon2.ico, ... counting up until a number is missing.

To add or change an icon: put a multi-size .ico (16-256 px) in cyber-icons\ico with the next
NN- prefix, run make-icons.ps1, rebuild the MSI.
