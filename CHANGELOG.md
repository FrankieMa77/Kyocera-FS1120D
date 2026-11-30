# Changelog

## [1.0.0] - 2026-11-30

First public release.

- Set up printer: creates or converts the printer `Kyocera_FS_1120D` to print straight to the printer over the
  network with raster data rendered by the Mac, installs the job watcher, optionally makes it the default printer,
  with a full undo.
- Status over SNMP: state, errors, toner percent, trays, page counter and display text.
- Errors while printing reported by the job watcher until the page is out.
- Jobs of this Mac with cancel for your own jobs; printing by dropping PDF, image and text files.
- Printer settings: EcoPrint, power save and sleep timer, sent only when the printer is idle and read back.
- English and Russian.
- Requires Apple silicon and macOS 26 or later; tested on macOS 27 with an FS-1120D and its network interface.
