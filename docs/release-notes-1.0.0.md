# Kyo Desk 1.0.0

Fast printing and a small control panel for the Kyocera FS-1120D on a Mac with Apple silicon, over the network.

Author: FrankieMa77 - https://github.com/FrankieMa77/Kyocera-FS1120D

## What it does

- **Set up printer** once per Mac: the Mac draws each page and sends ready-to-print raster data, so pages with
  pictures print in seconds instead of minutes. Converts an existing USB or shared printer in place, lists other
  entries for the same printer with a Remove button, can make it the default printer, and **Undo** restores
  everything.
- Printer status over SNMP: ready, sleeping, paper out, jam, cover open, toner in percent, trays, page counter.
- Errors while printing show in the print queue window until the page is out.
- Jobs of this Mac with cancel; print by dropping PDF, images or text on the app.
- EcoPrint, power save and sleep timer settings.
- English and Russian.

## Requirements

Apple silicon Mac with macOS 26 or later, Kyocera FS-1120D with its network interface on the same network, an
administrator password once per Mac.

Tested on macOS 27 with an FS-1120D and its network interface. macOS 26 is supported by the build but was not tested
with the printer.

## Install

1. Open `Kyo-Desk-1.0.0.dmg` and drag Kyo Desk to Applications.
2. Open it. When macOS says it could not verify the app, choose Done, open System Settings > Privacy & Security,
   click Open Anyway next to Kyo Desk and enter your password.
3. Allow local network access, click **Set up printer** and enter an administrator name and password.

## Verify the download

`SHA256SUMS` lists the SHA-256 of the disk image. Check with `shasum -a 256 -c SHA256SUMS`.

## License

Public domain (The Unlicense). Not affiliated with, endorsed by or supported by Kyocera; Kyocera and FS-1120D are
trademarks of their owner. There is no warranty.
