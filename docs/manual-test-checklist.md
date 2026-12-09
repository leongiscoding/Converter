# Manual test checklist

Hand checks to run before a release, on the app itself (the automated tests can't look at the
screen or listen). Tick each box as you go. A full pass takes about 40 minutes.

## Before you start

1. Install the build you're testing: open the DMG and drag Converter to Applications (or run
   `make install`), then open it.
2. Make the sample files:

   ```bash
   make samples
   ```

   This makes a new folder, **Converter samples**, on your Desktop. Every file in it has
   content that shows at a glance whether a conversion is right:

   | Sample | What it shows |
   |---|---|
   | `pattern.*` (7 image formats) | Red top left, green top right, blue bottom left, yellow bottom right. 400 × 200 pixels. |
   | `document.*` (RTF, DOCX, ODT, HTML, TXT) | A heading; plain, **bold**, *italic* and red words; a link; a date at the right edge; 3 bullets; café 写字 Ελληνικά ✓; "Line 1 of 60" to "Line 60 of 60". |
   | `notes.md` | A heading; bold, italic and code words; a link; bullets, one inside another; a numbered list; a code block. |
   | `subtitles.srt`, `subtitles.vtt` | 3 lines of dialogue at 0:01, 0:04.5 and 1:00:00; the second in italics over two lines; an "&". |
   | `table.csv`, `table.tsv` | A small table whose cells hold a comma, quotes, a line break and accents. |
   | `pages.pdf` | 3 pages, each saying "Page N of 3". |
   | `tone.*` (WAV, AIFF, CAF, M4A, FLAC) | 2 seconds of a beep in the **left ear only**. |
   | `countdown.mov` | 3 seconds, red left half, blue right half, a big 1, 2, 3. No sound. |
   | `countdown-with-sound.mp4` | The same, with the beep for the first 2 seconds. |

3. Wear headphones for the audio checks, to hear left and right.
4. Open a sample by selecting it in Finder and pressing **Space** (Quick Look). Quick Look is
   enough for almost every check here.

Converted files appear next to the originals. If a name is taken, the new file gets a number,
like Finder does: converting `pattern.png` to JPEG makes **pattern 2.jpg**, because
`pattern.jpg` already exists. The originals must never change.

## 1. Images

Convert `pattern.png` to each format in the window: drag it in, pick the format, click
**Convert**. Then open each result.

- [ ] JPEG, HEIC, AVIF, TIFF, GIF, BMP: same four colours in the same corners, nothing
      flipped, stretched or cropped (Finder's Get Info shows 400 × 200).
- [ ] PDF: one page showing the same picture.
- [ ] Convert `pattern.heic`, `pattern.avif`, `pattern.gif` and `pattern.bmp` to PNG: same
      check.
- [ ] JPEG 2000, PSD, TGA (under **More** on the wheel): same check. PSD opens in Preview.
- [ ] ICO and ICNS: a square icon with the picture across its middle and clear bands above and
      below. In Preview, the sidebar lists several sizes (ICO: 16, 32, 48 and 256; ICNS: 16 to 256, some at double resolution).
- [ ] Several images to one PDF: select all 7 `pattern.*` files, drag them in together, choose
      **Combined PDF**: one PDF with 7 pages, in the order shown in the window.
- [ ] Settings › Images › Quality: set it low, convert to JPEG, then high and convert again. The
      high one is a bigger file.
- [ ] A photo from your iPhone with location: with **Keep details such as date, camera and
      location** off, the JPEG's Get Info › More Info shows no location; turned on, it does.

## 2. Documents

Convert `document.rtf` to each format and open the results.

- [ ] TXT: every word and all 60 lines are there (styles are dropped, as expected).
- [ ] HTML (opens in Safari), DOCX (opens in Pages or Word), ODT (opens in TextEdit): heading
      bigger, bold, italic and red words styled, bullets with the wrapped line indented under
      the text, date at the right edge, café 写字 Ελληνικά ✓ shown correctly.
- [ ] PDF: all of the above, the link is clickable, "Line 60 of 60" is on page 2, and nothing
      is cut off at the page edges.
- [ ] Convert `document.docx`, `document.odt`, `document.html` and `document.txt` to PDF: the
      same words; the DOCX and ODT keep their styles too.
- [ ] Settings › Paper size **A4**, convert `document.rtf` to PDF: Preview's Tools › Show
      Inspector shows 21.0 × 29.7 cm. **US Letter**: 21.59 × 27.94 cm. **Automatic**: the
      document's own paper.
- [ ] Drop a DOCX or ODT in the window: the note about complex layouts appears.
- [ ] `document.rtf` to **Markdown**, opened in a text editor: `# ` before the heading, `**bold**`,
      `*italic*`, `- ` before each bullet, the link as `[text](https://…)`.
- [ ] `notes.md` to PDF, RTF and Word: the heading is big and bold, the styles are right, bullets
      and numbers are there with the inner bullet further in, the code is in a fixed-width font.
      The link is clickable in the PDF and RTF. (Word files lose links: Apple's Word writer
      doesn't save them.)
- [ ] A real Word file of yours (such as your résumé) to PDF, side by side with Word's own
      view: same page count, same line breaks within a word or two, bullets, indents, dates at
      the right, lines under headings, the link clickable.

## 3. PDF

- [ ] `pages.pdf` to text: "Page 1 of 3" to "Page 3 of 3", in order.
- [ ] `pages.pdf` to PNG, JPEG, HEIC and TIFF: each makes 3 images, one per page, in order,
      upright and readable.
- [ ] `pages.pdf` to **Word (DOCX)**, **RTF** and **Markdown**: for each page, "Page N of 3" in
      big letters and the sentence under it as its own paragraph, pages 1 to 3 in order, as
      editable text.
- [ ] A real PDF of yours with long paragraphs to Word: each paragraph is one paragraph again,
      not one line per line, and headings are bigger. Columns aren't kept.
- [ ] A signed PDF (sign one in Preview: Tools › Annotate › Signature, then save) to Word: the
      signature shows in Word as a picture, at its size, between the lines it sat between. Table
      borders and lines under headings don't turn into pictures.
- [ ] Settings › PDF page images at **72 dpi** and then **300 dpi**: a Letter page comes out
      612 × 792 pixels, then 2550 × 3300 (Get Info).

## 4. Audio

Convert `tone.wav` to each format and play the results.

- [ ] M4A (AAC), M4A (Lossless), AIFF, FLAC, CAF, WAV: a 2-second beep, **left ear only**, no
      clicks, no extra silence.
- [ ] Convert `tone.flac`, `tone.m4a`, `tone.aiff` and `tone.caf` to WAV: same check.
      (`tone.wav` isn't offered WAV, since it already is one.)
- [ ] **Ogg (Opus)**: makes `tone.opus`, the beep, left ear only. Play it with Quick Look, or in
      VLC or Chrome if Quick Look can't. Converting `tone.opus` back to WAV gives the same beep.
- [ ] Settings › AAC bit rate low, then high: the high one is a bigger file. The same holds for
      Ogg (Opus).
- [ ] An MP3 of your own to M4A: plays the same.

## 5. Video

Convert `countdown-with-sound.mp4` to each format and play the results.

- [ ] MP4 (H.264), MP4 (HEVC), MOV, M4V: 3 seconds, red on the **left**, blue on the
      **right**, counts 1, 2, 3 in order, not squashed (Get Info: 640 × 360), beep for the first
      2 seconds. QuickTime Player's Window › Show Movie Inspector names the codec in the format's
      name.
- [ ] GIF (animated) in the window: a sheet asks for the part, with the video and yellow trim
      handles. Drag the left handle to just before the 2, click Trim: the GIF counts 2, 3 and
      loops. Convert again and click **Use Whole Video**: it counts 1, 2, 3. Convert again and
      click Cancel: no GIF, and the file shows Cancelled.
- [ ] Two videos to GIF at once: the sheet asks about each in turn ("video 1 of 2").
- [ ] Dropping a video on GIF (animated) on the wheel: Converter's window opens (even if it was
      closed) on top, with the trim sheet. Use Whole Video makes the GIF next to the video.
- [ ] A video longer than 6 seconds to GIF, with Use Whole Video: the GIF lasts 6 seconds, the
      video's first 6.
- [ ] Still Frame (JPEG) and Still Frame (PNG): a picture of the red and blue frame.
- [ ] Sound alone, M4A (AAC): the 2-second beep, left ear only, no picture.
- [ ] `countdown.mov` to MP4: plays the same, silent.

## 6. Subtitles and tables

- [ ] `subtitles.srt` to **WebVTT**, opened in a text editor: starts with `WEBVTT`, the same three
      times with a full stop before the milliseconds (`00:00:04.500`), the italics kept, and
      `&amp;` for the "&".
- [ ] `subtitles.vtt` to **SRT**: numbered 1 to 3, times with a comma (`00:00:04,500`), the
      `align:start` gone, the "&" back to a plain "&".
- [ ] Either to **Plain Text**: only the three lines of dialogue, one per line, no times or tags.
- [ ] `table.csv` to **TSV**, then open the TSV in Numbers: 3 rows and 3 columns, "Coffee,
      large" in one cell, "Said "hot"" with its quotes, "Two lines" on two lines in one cell.
- [ ] `table.tsv` to **CSV**, opened in Numbers: the same table as the TSV.

## 7. The convert wheel

- [ ] Start dragging `pattern.png` in Finder, tap **Shift**: the wheel opens under the pointer.
- [ ] Drop on **JPEG**: `pattern 2.jpg` (or the next number) appears next to the original.
- [ ] Drag several images, tap Shift, drop on a format: one result per image.
- [ ] Drag without tapping Shift: no wheel. Drag a window or click: no wheel.
- [ ] Open the wheel, then let go away from it: it closes, nothing is converted.
- [ ] Drag `pattern.png`: the first ring shows JPEG, HEIC, AVIF, TIFF, GIF, BMP and PDF;
      **More** shows JPEG 2000, PSD, TGA, ICO and ICNS.
- [ ] Drag `subtitles.srt` and `table.csv`: their slices have a captions icon and a table icon.
- [ ] Settings › change the key to tap: the new key opens the wheel and Shift no longer does.
      Turn the wheel off: no key opens it.

## 8. The app itself

- [ ] Originals: after all of the above, every sample file still has its original date
      modified, and nothing was overwritten.
- [ ] Convert a file twice: the second result gets the next number.
- [ ] Convert a long video and click **Cancel**: it stops, and no half-made file is left.
- [ ] A file nothing can convert (such as a .zip): the window says it can't be converted.
- [ ] Menu bar icon: shows progress while converting.
- [ ] Press **⌘Q**: the window closes, the menu bar icon stays, and the wheel still works.
      **Quit Converter** in the menu bar menu (or **Quit Converter Completely** in the app
      menu) stops it completely.
- [ ] Settings › **Launch Converter at login**, then log out and in: the menu bar icon is back.
- [ ] Turn off Wi-Fi and repeat a few conversions: everything still works (nothing goes online).
- [ ] A USB stick or SD card: copy `pattern.png` and `pages.pdf` onto it and convert them there.
      The results appear on the stick, and nothing else does.
- [ ] A file in iCloud Drive that shows a cloud icon (not downloaded): the window explains it
      must be downloaded first. After Download Now, it converts.

## When you're done

Delete the **Converter samples** folder. Note anything that failed, with the file and the
format, so it can be fixed and covered by an automated test.
