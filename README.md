# Kyo Desk

[![Downloads](https://img.shields.io/github/downloads/FrankieMa77/Kyocera-FS1120D/total?label=downloads&cacheSeconds=3600)](https://github.com/FrankieMa77/Kyocera-FS1120D/releases)
[![Latest release](https://img.shields.io/github/v/release/FrankieMa77/Kyocera-FS1120D?label=release)](https://github.com/FrankieMa77/Kyocera-FS1120D/releases/latest)
![macOS 26 | 27](https://img.shields.io/badge/macOS-26%20%7C%2027-blue?logo=apple)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-arm64-555555)
![Printer](https://img.shields.io/badge/printer-FS--1120D%20network-informational)
[![CI](https://github.com/FrankieMa77/Kyocera-FS1120D/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/FrankieMa77/Kyocera-FS1120D/actions/workflows/ci.yml)
[![License: Unlicense](https://img.shields.io/badge/license-Unlicense-green)](LICENSE)

Fast printing and a small control panel for the Kyocera FS-1120D on a modern Mac, over the network. No vendor
driver, no Rosetta.

Author: FrankieMa77 - https://github.com/FrankieMa77/Kyocera-FS1120D

## Why

With the generic PostScript driver that macOS picks for this printer, the Mac sends PostScript and the printer draws
every page itself, photos included, on its own small processor. A page with a picture can take many minutes; a
two-page PDF with images took more than twenty.

Kyo Desk sets the printer up the other way round: the Mac draws each page and sends ready-to-print black-and-white
raster data (PCL with compression) using the converter that is already part of macOS. The printer only has to put it
on paper. The same page with a photo comes out in about ten seconds.

## What it does

- **Set up printer**, once per Mac: creates the printer `Kyocera_FS_1120D` that prints straight to the printer over
  the network, or converts an existing USB printer or a printer shared from another Mac in place. Other entries for
  the same printer, for example one added in System Settings that uses the slow PostScript path, are listed with a
  **Remove** button. It can make it the default printer. **Undo** in the same sheet puts back exactly what was there
  before.
- **Status** read from the printer over SNMP, without disturbing anybody's print job: ready, sleeping, printing,
  paper out, paper jam, cover open, toner level in percent, paper trays, page counter and the printer's display text.
- **Errors while printing**: a small watcher keeps each job "printing" until the printer reports that the page is
  out, so paper out or a jam shows in the normal print queue window, also when Kyo Desk is closed.
- **Jobs** of this Mac, with cancel for your own jobs.
- **Print by dropping** PDF, images or text files on the window or on the Dock icon.
- **Printer settings**: EcoPrint, power save and the sleep timer (5 to 240 minutes). A change is sent only when the
  printer is idle and is confirmed by reading it back.
- English and Russian.

Every Mac in the house is set up the same way and prints on its own; no Mac depends on another one being awake.

## Requirements

- A Mac with Apple silicon and macOS 26 or later.
- A Kyocera FS-1120D with its network interface connected to the same network as the Mac. The printer announces
  itself on the network (Bonjour); Kyo Desk finds it by name, so a changed address does not matter.
- An administrator name and password once per Mac for **Set up printer**. Standard accounts work: an administrator
  types the password in the dialog.

Tested with an FS-1120D and its network interface on macOS 27. Other FS models that speak PCL and PJL may work but
are not tested. A printer connected only by USB is not handled by the app.

## Install

1. Download `Kyo-Desk-<version>.dmg` from [Releases](https://github.com/FrankieMa77/Kyocera-FS1120D/releases/latest).
2. Open it and drag **Kyo Desk** onto **Applications**.
3. Open Kyo Desk from Applications. Kyo Desk is free and not signed with a paid Apple developer account, so macOS
   asks you to confirm it once: choose **Done**, open **System Settings > Privacy & Security**, click
   **Open Anyway** next to Kyo Desk and enter your password.
4. Allow Kyo Desk to find devices on your local network.
5. Click **Set up printer**, keep **Make it the default printer** on if you like, and enter an administrator name and
   password.
6. Print from any app, or drop a file on Kyo Desk.

The disk image contains the same steps in English and Russian.

## What setup changes

- The printer `Kyocera_FS_1120D` with the device `socket://<printer>.local:9100`, the bundled printer description
  (`kyfs1120.ppd`), not shared, retrying failed jobs instead of pausing.
- The watcher filter `/Library/Printers/KyoDesk/Filter/rastertokyo`.
- A backup of the previous printer settings and a receipt in `/Library/Application Support/KyoDesk`.
- If chosen: the default printer of the Mac and of the user.

Nothing else is installed: no background process, no account, no open port. **Undo** removes the filter and restores
the previous printer, or removes the printer when setup created it.

## How it works

```
 Mac                                                              Kyocera FS-1120D network interface
 app or print dialog
   -> PDF -> raster (macOS) -> rastertohp (macOS, PCL5 raster)
   -> rastertokyo (job tracking with PJL) -> TCP 9100 ------------>  PCL in, PJL status back
 Kyo Desk status ------------------------------- UDP 161 SNMP ---->  Printer MIB: state, errors, toner, trays
 Kyo Desk settings ----------------------------- TCP 9100 PJL ---->  ECOPRINT, POWERSAVE, POWERSAVETIME
```

The printer's network interface serves one connection at a time and keeps data from a second connection until the
first one ends. Kyo Desk therefore asks the printer a harmless question first and sends a setting only after the
printer has answered; when another Mac is printing it says so and sends nothing.

## Troubleshooting

- **Kyo Desk does not find the printer**: allow it in **System Settings > Privacy & Security > Local Network**, then
  reopen it. Print the printer's status page (hold **GO** for about three seconds): the network part must show a link
  and an address. You can also type the printer's network name or IPv4 address in the setup sheet.
- **The status page says "no link"**: the cable or the switch port is the problem. Try another port on the router
  or switch, or another cable. Some old 10/100 network interfaces do not get along with every gigabit port.
- **Another Mac still prints slowly**: run **Set up printer** on that Mac and remove the old entry it lists, or
  choose `Kyocera_FS_1120D` in the print dialog.

## Building from source

You need Xcode with a macOS 26 SDK.

```
cd app && swift test && cd ..
scripts/test-setup.sh
scripts/check-public.sh
scripts/make-app.sh
scripts/make-dmg.sh
```

`make-app.sh` builds `build/app/Kyo Desk.app` and `build/app/kyodesk-cli`, a command-line tool for the same functions
(`discover`, `status`, `settings`, `set`, `queues`, `jobs`, `print --hold`, `setup --dry-run`). `make-dmg.sh` builds the
disk image in `dist/`. The printer description is generated from `kyocera-fs1120d.drv` with the CUPS `ppdc` compiler.

## License

Public domain under [The Unlicense](LICENSE): free to use, copy, modify and share, for any purpose.

Not affiliated with, endorsed by or supported by Kyocera; Kyocera and FS-1120D are trademarks of their owner. There
is no warranty.
