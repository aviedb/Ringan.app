# Ringan

**Drop files in, get lighter files out.** A free, offline media app for macOS.

> **Ringan** (REE-ngahn) is Indonesian for *light*: light on your disk, light on your Mac, and light work for you. Formerly MagickUI.

Drop in images, videos or PDFs, pick an action, then copy or save the result. Everything runs on your Mac and works in batch. Ringan can also live in your menu bar and optimize new files as they land in folders you choose.

<p align="center">
  <img src="docs/main-screen.png" alt="Main screen" width="49%">
  <img src="docs/action-screen.png" alt="Action screen" width="49%">
</p>

<!-- Tip: add screenshots of the Settings window and the floating preview in docs/ and link them here. -->

## Why

There are plenty of online image tools (shout-out to my fav [ihateimg.cv](https://ihateimg.cv)), but I wanted one that works offline and in batch. Mac App alternatives exist, but many of them are a \~$20 license which is a little bit too steep. [ImageMagick](https://imagemagick.org) is free and open source, but it is mainly a command-line tool, so I built a GUI on top of it. I named it Ringan, Indonesian for “light”, because that's the whole idea: lighter files, and a lightweight app.

## Features

### Images

| Action | What it does |
|---|---|
| **Smart optimize** | Makes files smaller **without resizing them**, using `jpegoptim` (JPEG) and `pngquant` (PNG). Balanced, Aggressive, or a custom strength. A result that isn't smaller is never kept |
| **Compress to size** | Gets each image under a size you choose (200 KB, 1 MB…). Tries quality first, then shrinks the dimensions only as much as needed |
| **Convert format** | JPG, PNG, WebP, HEIC, AVIF, TIFF, GIF, BMP, ICO, JP2, JXL, or any format your ImageMagick can write |
| **Crop** | Drag a crop box on a preview, with aspect-ratio presets, a landscape/portrait swap, a transparency grid and a live preview of the result. Each image keeps its own crop, or copy one to all |
| **Resize** | Exact pixels or a percentage, keeping the aspect ratio and never enlarging |
| **Rotate & flip** | Turn and mirror a live preview with the buttons, then **Apply** it to every image |
| **Remove metadata** | Strips EXIF, GPS and camera data before you share a photo |
| **Remove background** | Cuts out the subject and saves a transparent PNG with an on-device AI model (an optional download, [see below](#remove-background)) |

### Video

These appear when you drop a video. Videos are processed by `ffmpeg`, with a live progress bar and a **Cancel** button. **Trim** and **Export frame** work on the selected video, and the rest run on all of them.

| Action | What it does |
|---|---|
| **Smart optimize** | Re-encodes with H.264 or HEVC at a quality and speed you pick. The resolution never changes, and audio is copied untouched |
| **Compress to size** | Gets each video under a size you choose (such as 25 MB) with two-pass encoding, optionally lowering the resolution when it has to |
| **Downscale** | Reduces the resolution (4K down to 240p, or a custom height) and/or caps the frame rate |
| **Convert format** | MP4 (H.264 or HEVC), MOV, MKV, WebM, AVI, GIF, animated WebP, or audio only (MP3, M4A, WAV, FLAC, Opus). MP4, MOV and MKV can be copied without re-encoding |
| **Trim** | Two-handle slider with a frame preview. **Precise** cuts exactly, **Fast** copies the streams instantly but cuts on keyframes |
| **Export frame** | Saves any moment, or several evenly spaced frames, as an image in any image format |

### PDF

These appear when you drop a PDF. They use [Ghostscript](https://ghostscript.com) and [qpdf](https://qpdf.sourceforge.io).

| Action | What it does |
|---|---|
| **Smart optimize** | Makes a PDF smaller **without changing its pages**: a lossless cleanup first, then the pictures inside are re-compressed (Balanced or Aggressive). Text stays sharp |
| **Compress to size** | Gets each PDF under a size you choose (such as 2 MB). The best quality that fits is tried first, and picture resolution drops only as far as needed |
| **PDF to images** | Saves **the pages you pick** as PNG, JPG, WebP or any format ImageMagick can write, at 72 to 300 dpi. Pick pages from a grid of thumbnails, with All, None, Odd, Even and Shift-click ranges |
| **Organize** | Builds a new PDF from one or several. Drag files and pages into the order you want, even from one file into another, and remove or duplicate any page. A placeholder shows where each one will land, and every file opens next to its card, then wraps to the next line when the row is full |

> Preview on your Mac already organizes pages, edits, rotates, signs and more, so Ringan won't copy any of that. It only covers what Preview doesn't do well: smaller files with a say in the quality, an exact target size, batch and automatic processing, and converting between PDFs and images.

### Beyond the window

| Feature | What it does |
|---|---|
| **Watched folders** | Optimizes new images, videos and PDFs automatically in folders you choose, with separate lists for each. [Details below](#watched-folders) |
| **Menu bar app** | Runs with no Dock icon. Pause watching or open Settings from the menu bar |
| **Floating preview** | A small card in the corner shows **Optimizing…**, then the result (for example **2.4 MB → 780 KB (−68%)**), with the file name and a short note under it. It never steals focus, and clicking it reveals the file |
| **Finder integration** | **Open With ▸ Ringan**, Dock drops, and **Services** actions, including one-click quick compress and remove metadata |
| **Resizable window** | Shrinks small enough to tile into any corner of the screen |

### Remove background

Uses the [withoutBG Open Weights](https://withoutbg.com/open-weights-model) model, which runs on your Mac through Core ML, so your images are never uploaded.

- **Optional download:** the model is not part of the app. The first time you choose Remove background, the panel offers a one-time **Download model** button (about 353 MB). Ringan checks it, installs it by itself and works offline afterwards.
- **Result:** always a PNG, saved as `name_nobg.png`, with a preview on a transparency grid. Copying it keeps the transparency.
- **Manage it** in **Settings ▸ Models**: size, download again, show in Finder, remove. Using it builds up a cache that is safe to delete with **Clear cache**.

## Requirements and install

You need macOS 15 or later, [Homebrew](https://brew.sh) and Xcode. There is no prebuilt release yet, so you build the app yourself. Remove background also needs about 1.5 GB of free space while it installs.

```bash
brew install imagemagick jpegoptim pngquant ffmpeg ghostscript qpdf
# The folder name at the end keeps Finder from showing the folder as an app
git clone https://github.com/aviedb/Ringan.app.git Ringan
cd Ringan
open Ringan.xcodeproj
```

In Xcode, check the project settings:

- **Signing & Capabilities:** choose **Sign to Run Locally**, or select your own team.
- **App Sandbox:** keep it off, because a sandboxed app cannot run Homebrew's tools.
- **Destination:** My Mac.
- **Info.plist File** is `Ringan-Info.plist` and **Generate Info.plist File** is **Yes**. This plist (next to the `.xcodeproj`) makes Ringan a background app and adds the Open With, Dock drop and Services entries. Do not add it to the target's files.

Press **⌘R** to try it. To install it, choose **Product ▸ Archive**, then in the Organizer right-click the archive ▸ **Show in Finder**, right-click the `.xcarchive` ▸ **Show Package Contents**, and drag the app from `Products/Applications` into **Applications**. Repeat this after code changes, and open the app from Applications once so macOS registers the Finder Services.

## How to use

1. **Add files** by dropping them (or a folder) onto the window, with **Choose files…**, or with **⌘V** (copied files, or a picture such as a screenshot). Images, videos and PDFs use different tools, so it works on one kind at a time and asks which if you mix them.
2. **Pick an action** from the tabs and adjust its options.
3. Press **Run** (for example **Crop 3 images**). Nothing is written yet.
4. **Copy to clipboard**, or **Save** next to the originals (**Choose…** picks another folder). **Discard** lets you change a setting and run again.
5. After saving, use **Reveal in Finder**, remove a file with **×**, or **Continue with results** to edit them further, for example convert and then crop.

**Show command** displays the exact `magick` command that will run. Closing the window clears the list. On a narrow window the list becomes a thumbnail strip.

## Watched folders

Open **Settings** (menu bar icon ▸ **Settings…**, or ⌘,) and use **Image Folders**, **Video Folders** or **PDF Folders**. Click **+**, choose a folder (Downloads, your screenshots, your screen recordings, your scans…), then pick what happens to each new file and to the original: **moved to the Trash** (default) or **overwritten**.

- **Images:** Smart optimize (default), compress to an exact size, convert, shrink to a maximum size, or remove metadata.
- **Videos:** Smart optimize, compress to an exact size, downscale, or convert.
- **PDFs:** Smart optimize, or compress to an exact size.
- Only files that arrive **after** you add the folder are processed. **Process existing images now** includes the ones already there. Subfolders are not watched.
- A file is processed only once it has finished being written (a video must stop changing for a few seconds), so downloads and recordings in progress are left alone.
- Smart optimize, compress and remove metadata replace the original only if the result is smaller. Files Ringan writes are marked, so they are never processed twice.
- Images go one at a time, and videos in their own queue, so a long video never holds up your photos. **Cancel the video being processed** and **Pause folder watching** are in the menu bar.

**Dock and menu bar:** Ringan starts without a Dock icon, and watching continues when you close every window. In **Settings ▸ General** you can show the icon only while a window is open (default), always, or never, and turn on **Launch Ringan at login**. The floating preview can be turned off there too.

**Finder:** right-click a file ▸ **Open With ▸ Ringan**, or **Services** (at the bottom of the menu) for **Open in Ringan**, **Compress / Convert / Crop / Resize with Ringan…**, **Quick compress** (runs Smart optimize right away) and **Remove metadata**. Quick actions save next to the original.

## Where files are saved

- Results are written when you click **Save**. Originals are never overwritten, except by watched folders when you choose that. Pasted pictures save to Downloads unless you pick a folder.
- Name clashes get a number: `photo 2.jpg`.
- Images get a suffix by action: `_optimized`, `_compressed`, `_cropped`, `_resized`, `_rotated`, `_clean`, `_nobg`. Videos get `_optimized`, `_compressed`, `_720p` or `_30fps`, `_trimmed` and `_frame_12-50s`. PDFs get `_optimized`, `_compressed`, and `_merged` or `_organized`, and PDF pages saved as images are named `name_page-001.png` after their real page number. **Convert** keeps the name with a new extension.

**Supported input:** images in JPG, PNG, HEIC/HEIF, WebP, TIFF and BMP, videos in anything ffmpeg can read (MP4, MOV, MKV, WebM, AVI and more), and PDFs.

## Good to know

- Crop coordinates are applied after the photo is turned upright, so the crop matches what you see.
- HEIC, and TIFF and BMP in Compress, are saved as JPG, because HEIC encoding depends on your ImageMagick build. Smart optimize also converts them to JPG, and leaves WebP alone.
- JPEG edits re-encode the file, with a small quality loss. A JPEG already at or below the Smart optimize cap is only optimized losslessly.
- Remove metadata also removes the color profile, so wide-gamut colors can shift slightly.
- Only the first frame of an animated or multi-page file is used, and GIF input is not accepted yet.
- GIFs and animated WebP of long clips are large and have no sound.
- Dropping files on the Dock icon only works while the icon is showing.

## Troubleshooting

- **"ImageMagick (magick) wasn't found."** Run `brew install imagemagick`. If it lives somewhere unusual, click **Choose magick…** (usually `/opt/homebrew/bin/magick` on Apple Silicon, `/usr/local/bin/magick` on Intel).
- **"jpegoptim", "pngquant" or "ffmpeg" isn't installed.** Run `brew install jpegoptim pngquant ffmpeg`. **Settings ▸ General ▸ Tools** shows which one is missing.
- **"Ghostscript" or "qpdf" isn't installed.** Run `brew install ghostscript qpdf`. PDF to images needs only Ghostscript, and Organize needs only qpdf. The PDF panels have a **Copy command** button for this.
- **A format is missing from Convert.** Only formats your ImageMagick (`magick -list format`) or ffmpeg can write are shown. For video, try `brew reinstall ffmpeg`.
- **Remove background says the model isn't installed, or the download fails.** Open **Settings ▸ Models** and click **Download model** (or **Download again**). It needs an internet connection. If it says the file is damaged, try again.
- **The Services entries don't appear in Finder.** Run the app once from **Applications**, then tick the Ringan items in **System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services**. As a last resort, log out and back in.
- **There's no Dock icon, or no floating preview.** Both are settings: see **Settings ▸ General**.
- **macOS asks for access to Pictures, Desktop or Downloads.** Click **Allow**, so the app can read your images and write the results.
- **Build errors.** Check that App Sandbox is off, the destination is My Mac, and **Info.plist File** is `Ringan-Info.plist`. Otherwise open an issue with the full error text.

## Roadmap

**Video:**

- [x] Smart optimize, compress to size, downscale, convert, trim and export frame
- [x] Watched folders and the floating preview for video
- [ ] An optional hardware-encoder mode (VideoToolbox) for much faster encoding
- [ ] Tone mapping, so HDR videos can become SDR without looking flat
- [ ] Remove or replace the audio track
- [ ] Join several clips into one

**PDF:**

- [x] Drop PDFs into the window, as a third kind of file next to images and videos
- [x] Smart optimize, compress to size, PDF to images (with a page picker) and Organize (reorder, remove, duplicate and merge pages)
- [x] Watched folders: a **PDF Folders** tab in Settings, with the floating preview and the menu bar pause switch covering PDFs too
- [ ] **Images to PDF:** the images in your list as one PDF (or one each), on A4, Letter or pages that fit each image

**Everything else:**

- [ ] GIF support for images (including animated GIFs)
- [ ] Switching format when it saves a lot, such as a flat JPEG to PNG
- [ ] A Finder extension for a top-level right-click menu
- [ ] A prebuilt, downloadable release

## Credits and license

Ringan is released under the [MIT License](LICENSE).

It is built on [ImageMagick](https://imagemagick.org), [jpegoptim](https://github.com/tjko/jpegoptim), [pngquant](https://pngquant.org), [ffmpeg](https://ffmpeg.org), [Ghostscript](https://ghostscript.com) and [qpdf](https://qpdf.sourceforge.io), which are separate open-source projects under their own licenses and are not bundled (Ghostscript is AGPL-licensed). Inspired by [ihateimg.cv](https://ihateimg.cv).

Remove background uses [withoutBG Open Weights](https://withoutbg.com/open-weights-model), built with DINOv3 (Copyright Meta Platforms, Inc. and affiliates) and incorporating Depth Anything V2 and IS-Net. It is a separate, optional download with its full license notices, under the [withoutBG Open Weights license](https://withoutbg.com/open-weights-model/license) and the [DINOv3 License](https://ai.meta.com/resources/models-and-libraries/dinov3-license/), and is not covered by the MIT License.
