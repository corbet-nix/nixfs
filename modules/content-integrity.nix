# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/content-integrity.nix
#
# Content-level integrity tooling, NixOS only. A filesystem check verifies the CONTAINER (does the
# filesystem check out?); these verify the CONTENT (does the file itself actually decode?). Import it
# on the machine that ingests external archives.
#
# WHY. A filesystem checksum only proves that the stored bytes are the ones that were written, and a
# hash-based dedup cannot tell a corrupt copy from a clean one. file(1) and exiftool read headers
# only: they pass a PDF whose content was overwritten in place. pdfinfo and pdftoppm flag it.
# Detecting that class needs a real decoder.
#
# Redundant engines are deliberate: Ghostscript alone misses damaged PDFs that poppler catches.
# Independent implementations fail differently, so there is more than one decoder per format on
# purpose. Do not tidy up the apparent duplication.
#
# Not listed here, and expected beside it: ffmpeg (decode test for audio and video), imagemagick
# (pixel-level comparison), exiftool, mediainfo, file, p7zip, unzip, sqlite.
{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    # ── PDF: three independent engines (see DESIGN NOTE above) ──
    poppler-utils
    # pdfinfo (parse object graph) · pdftoppm (RENDER — catches dead content
    # streams that still parse) · pdftotext · pdfimages · pdfsig
    ghostscript # gs -sDEVICE=nullpage -o /dev/null FILE — full interpreter, per-page errors
    qpdf # qpdf --check — structural/xref/stream validation without a render pass
    mupdf # mutool clean/draw — third engine; disagrees with the other two often enough to matter

    # ── Raster images: format-specific validators (identify is tolerant; these are strict) ──
    jpeginfo # jpeginfo -c — THE dedicated JPEG integrity checker (missing EOI, premature end)
    pngcheck # pngcheck -v — per-chunk PNG/APNG validation incl. CRC per chunk
    jhead # JPEG header/EXIF sanity; -de repairs broken EXIF without touching pixels
    libtiff # tiffinfo — TIFF/scan validation (scanner output lands in these archives)
    libraw
    # raw-identify / dcraw_emu — camera RAW decode test for formats identify handles
    # poorly. NOT dcraw: nixpkgs marks it insecure (unmaintained, open CVEs) and
    # refuses to evaluate it; libraw is the maintained successor and ships the same
    # decode path. Do not "restore" dcraw via permittedInsecurePackages.
    exiv2
    # exiv2 -pS — image metadata structure dump; catches truncated/garbled EXIF-IFD
    # chains that jhead reports only as a generic failure

    # Single-file audio and archive validators (mp3val, flac, unar, par2cmdline, ...) are catalogued in
    # nixsh's `archive` and `integrity` groups, not here.

    # ── Duplicate detection (content-addressed, not name/size heuristics) ──
    jdupes # jdupes -r — fast hash-based exact-duplicate finder over large trees
    rdfind # rdfind — ranks originals vs copies; can hardlink/report rather than delete
  ];
}
