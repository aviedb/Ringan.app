# Ringan

**Drop files in, get lighter files out.** A free, offline media app for macOS.

> **Ringan** (REE-ngahn) is Indonesian for *light*: light on your disk, light on your Mac, and light work for you.

Drop in images, videos or PDFs, pick an action, then copy or save the result. Everything runs on your Mac and works in batch. Ringan can also live in your menu bar and optimize new files as they land in folders you choose.

<p align="center">
  <img src="docs/home.png" alt="The empty Ringan window: a Choose Files button, and the last three runs with their sizes before and after">
</p>

The empty window is the drop target. Under it you see what Ringan has done lately, in numbers: the size before and after of the last runs you kept, and the total space saved.

<p align="center">
  <img src="docs/actions.png" alt="Choosing an action for six images, grouped as Make smaller, Edit, Enhance, Privacy and Export" width="49%">
  <img src="docs/image-optimize.png" alt="Smart optimize result: a before and after slider, and six photos going from 24.1 MB to 6.7 MB" width="49%">
  <img src="docs/video-edit.png" alt="Video Edit: two clips joined on a timeline, with trim handles and export settings" width="49%">
  <img src="docs/pdf-to-images.png" alt="PDF to images: a grid of pages with the odd pages selected" width="49%">
</p>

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
| **Rotate & flip** | Turn and mirror the selected image or all of them, with a live preview. Every image keeps its own turn |
| **Remove metadata** | Lists what is stored in a photo (location, date, camera and more), strips it, and checks the new file. Photos without metadata are left alone |
| **Remove background** | Cuts out the subject and saves a transparent PNG with an on-device AI model (an optional download, [see below](#remove-background)) |
| **Beautify screenshot** | Rounds the corners, adds a soft shadow and sets the picture on a background (transparent, a solid color or a gradient), with a margin you choose. Saved as PNG, so the corners stay see-through |
| **Create icons** | Makes a folder of icons from one picture, with a live preview: a favicon set for websites (`favicon.ico`, touch and manifest icons, HTML tags), an Xcode `AppIcon.appiconset` for iPhone, iPad and Mac, an `.icns`, and Android launcher icons with a Play Store image |

### Video

These appear when you drop a video. Videos are processed by `ffmpeg`, with a live progress bar and a **Cancel** button. **Edit** joins every video in the list into one, **Export frame** saves the frames you add from any of them, and the rest run on each video.

| Action | What it does |
|---|---|
| **Smart optimize** | Re-encodes with H.264 or HEVC at a quality and speed you pick. The resolution never changes, and audio is copied untouched |
| **Compress to size** | Gets each video under a size you choose (such as 25 MB) with two-pass encoding, optionally lowering the resolution when it has to |
| **Downscale** | Reduces the resolution (4K down to 240p, or a custom height) and/or caps the frame rate |
| **Convert format** | MP4 (H.264 or HEVC), MOV, MKV, WebM, AVI, GIF, animated WebP, or audio only (MP3, M4A, WAV, FLAC, Opus). MP4, MOV and MKV can be copied without re-encoding |
| **Edit** | Trim, split, reorder, duplicate and remove clips on a timeline with a built-in player, then export them as one video. Pick the size, frame rate and codec, and whether to keep the sound. Clips of a different shape get black bars or are cropped to fill, your choice. **Precise** cuts exactly, **Fast** copies the streams instantly but cuts on keyframes |
| **Export frame** | Collect moments from your videos, one by one or evenly spaced, and save them together as images in any image format |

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

- **Optional download:** the model is not part of the app. The first time you choose Remove background, the panel offers a one-time **Download Model** button (about 353 MB). Ringan checks it, installs it by itself and works offline afterwards.
- **Result:** always a PNG, saved as `name_nobg.png`, with a preview on a transparency grid. Copying it keeps the transparency.
- **Manage it** in **Settings ▸ Tools**: size, download again, show in Finder, delete. Using it builds up a cache that is safe to delete with **Clear Cache**.

## Install

You need macOS 15 or later, on Apple silicon or Intel.

1. Download **Ringan-x.y.z.zip** from the [latest release](https://github.com/aviedb/Ringan.app/releases/latest), and double-click it.
2. Drag **Ringan** into **Applications**, and open it from there.
3. **The first time only,** macOS says it can't verify Ringan. That's because Ringan isn't notarized by Apple, which needs a paid developer account. Click **Done**, open **System Settings ▸ Privacy & Security**, scroll down to the message about Ringan and click **Open Anyway**, then confirm. (Or, in Terminal: `xattr -dr com.apple.quarantine /Applications/Ringan.app`.)
4. Ringan uses free command-line tools for the actual work. If any are missing, a setup window shows what each kind of file needs and the command that installs it with [Homebrew](https://brew.sh), including Homebrew itself. It checks as you go and ticks each one off. Open it again any time with **Help ▸ Set Up Tools…**. To install everything at once:

   ```bash
   brew install imagemagick jpegoptim pngquant ffmpeg ghostscript qpdf
   ```

Remove background also needs about 1.5 GB of free space while its model installs.

### Updates

Ringan checks for a new version once a day. When there is one, the menu bar panel shows **Ringan x.y.z is available**, with no window popping up, and **Update…** installs it. You can also use **Ringan ▸ Check for Updates…**. Updates wait until nothing is running, so a batch or a watched folder is never cut off. **Settings ▸ General ▸ Updates** turns checking off, or lets updates download and install by themselves.

The update check and the optional Remove background download are the only times Ringan goes online. The check sends only Ringan's version number; your files never leave your Mac.

To try betas, run `defaults write love.avied-tias.ringan betaUpdates -bool YES` and check for updates. (A beta keeps receiving betas by itself.)

### Build it yourself

You need Xcode 27 and the Homebrew tools above.

```bash
# The folder name at the end keeps Finder from showing the folder as an app
git clone https://github.com/aviedb/Ringan.app.git Ringan
cd Ringan
open Ringan.xcodeproj
```

Xcode fetches the one package Ringan uses ([Sparkle](https://sparkle-project.org), for updates) by itself. In the project settings, keep **Signing & Capabilities** on **Sign to Run Locally** (or select your own team), keep **App Sandbox** off (a sandboxed app cannot run Homebrew's tools), and pick **My Mac** as the destination. Press **⌘R** to run it.

## How to use

1. **Add files** by dropping them (or a folder) anywhere on the window, with **Choose Files…** (⌘O), or with **⌘V** (copied files, or a picture such as a screenshot). Images, videos and PDFs use different tools, so it works on one kind at a time and asks which if you mix them.
2. **Pick an action** from the list that appears (or press its shortcut, such as ⌘1), then adjust its options on the right. To switch later, click the action's name in the toolbar.
3. Press the button at the bottom right (for example **Optimize 6 Images**). Nothing is written yet: drag across the picture to compare before and after. **Crop**, **Rotate & flip**, **Beautify screenshot** and **Create icons** skip this step: the picture already shows the result, and the bar shows the exact size it will have.
4. **Copy** to the clipboard, or **Save** next to the originals (the arrow next to it picks another folder). After changing a setting, **Update** makes the results again and **Revert** goes back. **Discard** throws the results away.
5. **Continue** (⇧⌘K) keeps going with the results, for example convert and then crop. Remove a file with **×** or ⌫.

**Show Command…** in the **⋯** menu displays the exact `magick` command that will run. Closing the window, or **Clear All Files** (Esc twice), clears the list, and ⌘Z brings it back. On a narrow window the list becomes a thumbnail strip.

**History:** when the window is empty it shows the last three runs you saved or copied, and the total space saved. A file counts once, when you keep a smaller version made with Smart optimize, Compress to size, Resize, Downscale or Convert format. Crops, trims, frames and results you throw away don't count, and neither do watched folders and Finder quick actions. Only file names and sizes are kept, on your Mac. Turn it off or clear it in **Settings ▸ Actions ▸ History**.

## Watched folders

Open **Settings** (menu bar icon ▸ **Settings…**, or ⌘,) ▸ **Watched Folders**. Click **Image Folder…**, **Video Folder…** or **PDF Folder…** (or **+**), choose a folder (Downloads, your screenshots, your screen recordings, your scans…), then pick what happens to each new file and to the original: **moved to the Trash** (default) or **overwritten**.

- **Images:** Smart optimize (default), Compress to size, Convert format, Resize (to a maximum size) or Remove metadata.
- **Videos:** Smart optimize, Compress to size, Downscale or Convert format.
- **PDFs:** Smart optimize or Compress to size.
- Only files that arrive **after** you add the folder are processed. **Process Existing Images Now** (or Videos, or PDFs) includes the ones already there. Subfolders are not watched.
- A file is processed only once it has finished being written (a video must stop changing for a few seconds), so downloads and recordings in progress are left alone.
- Smart optimize, compress and remove metadata replace the original only if the result is smaller. Files Ringan writes are marked, so they are never processed twice.
- Images go one at a time, and videos in their own queue, so a long video never holds up your photos. You can cancel the video being processed, or pause watching, from the menu bar icon.

**Dock and menu bar:** Ringan starts without a Dock icon, and watching continues when you close every window. In **Settings ▸ General** you can show the icon only while a window is open (default), always, or never, and turn on **Launch at login**. The floating preview can be turned off there too.

**Finder:** right-click a file ▸ **Open With ▸ Ringan**, or **Services** (at the bottom of the menu) for **Open in Ringan**, **Compress / Convert / Crop / Resize with Ringan…**, **Quick compress** (runs Smart optimize right away) and **Remove metadata**. Quick actions save next to the original. The strength of Quick compress is in **Settings ▸ Actions**.

## Where files are saved

- Results are written when you click **Save**. Originals are never overwritten, except by watched folders when you choose that. Pasted pictures save to Downloads unless you pick a folder.
- Name clashes get a number: `photo 2.jpg`.
- Images get a suffix by action: `_optimized`, `_compressed`, `_cropped`, `_resized`, `_rotated`, `_clean`, `_nobg`, `_beautified`. **Create icons** saves a folder named `name_icons`. Videos get `_optimized`, `_compressed`, `_720p` or `_30fps`, `_trimmed` (one clip, only trimmed) or `_edited`, and `_frame_12-50s`. PDFs get `_optimized`, `_compressed`, and `_merged` or `_organized`, and PDF pages saved as images are named `name_page-001.png` after their real page number, in a folder named `name_pages` when there is more than one. **Convert** keeps the name with a new extension.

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

- **"Apple could not verify Ringan is free of malware", or "Ringan can't be opened".** Use **Open Anyway** in **System Settings ▸ Privacy & Security**, as in [Install](#install). You only need to do this once; updates install without asking again.
- **"An error occurred in retrieving update information."** Ringan couldn't reach GitHub. Check your connection and try **Check for Updates…** again later.
- **Some tools are missing.** Open **Help ▸ Set Up Tools…**: it lists what each kind of file needs and the command to install it.
- **"ImageMagick wasn't found."** Run `brew install imagemagick`. If it lives somewhere unusual, click **Choose magick…** (usually `/opt/homebrew/bin/magick` on Apple Silicon, `/usr/local/bin/magick` on Intel).
- **"jpegoptim", "pngquant" or "ffmpeg" isn't installed.** Run `brew install jpegoptim pngquant ffmpeg`. **Settings ▸ Tools** shows which one is missing.
- **"Ghostscript" or "qpdf" isn't installed.** Run `brew install ghostscript qpdf`. PDF to images needs only Ghostscript, and Organize needs only qpdf. The PDF panels show the command, with a button to copy it.
- **A format is missing from Convert.** Only formats your ImageMagick (`magick -list format`) or ffmpeg can write are shown. For video, try `brew reinstall ffmpeg`.
- **Remove background says the model isn't installed, or the download fails.** Open **Settings ▸ Tools** and click **Download Model** (or **Download Again**). It needs an internet connection. If it says the file is damaged, try again.
- **The Services entries don't appear in Finder.** Run the app once from **Applications**, then tick the Ringan items in **System Settings ▸ Keyboard ▸ Keyboard Shortcuts ▸ Services**. As a last resort, log out and back in.
- **There's no Dock icon, or no floating preview.** Both are settings: see **Settings ▸ General**.
- **The empty window shows no recent runs.** History may be off: see **Settings ▸ Actions ▸ History**. Runs show up once you save or copy their results.
- **macOS asks for access to Pictures, Desktop or Downloads.** Click **Allow**, so the app can read your images and write the results.
- **Build errors.** Check that App Sandbox is off, the destination is My Mac, and **Info.plist File** is `Ringan-Info.plist`. Otherwise open an issue with the full error text.

## Roadmap

**Video:**

- [x] Smart optimize, compress to size, downscale, convert and export frame
- [x] Edit: trim, split, reorder and join clips on a timeline, with a built-in player
- [x] Watched folders and the floating preview for video
- [ ] An optional hardware-encoder mode (VideoToolbox) for much faster encoding
- [ ] Tone mapping, so HDR videos can become SDR without looking flat
- [ ] Replace the audio track

**PDF:**

- [x] Drop PDFs into the window, as a third kind of file next to images and videos
- [x] Smart optimize, compress to size, PDF to images (with a page picker) and Organize (reorder, remove, duplicate and merge pages)
- [x] Watched folders: a **PDF Folders** tab in Settings, with the floating preview and the menu bar pause switch covering PDFs too
- [ ] **Images to PDF:** the images in your list as one PDF (or one each), on A4, Letter or pages that fit each image

**Everything else:**

- [ ] GIF support for images (including animated GIFs)
- [ ] Switching format when it saves a lot, such as a flat JPEG to PNG
- [ ] A Finder extension for a top-level right-click menu
- [x] A prebuilt, downloadable release, with in-app updates

## Releasing

For maintainers. A release is a tag on `main`; GitHub Actions does the rest ([release.yml](.github/workflows/release.yml)): it builds, signs and zips the app, creates the GitHub release, and adds it to the update feed, so installed copies are offered it within a day.

```bash
git switch main && git pull
git tag -a v1.2.0 -m "- Smart optimize is 20% smaller on screenshots
- Fixed: PDF pages could come out rotated"
git push origin v1.2.0
```

- The tag message becomes the release notes. Use plain lines and `- ` bullets: git removes lines starting with `#` from tag messages.
- Betas are tagged like `v1.2.0-beta.1`. They are marked as pre-releases and only offered to people who opted in.
- A release can't be taken back from people who already installed it. To fix a bad one, release the next patch version.
- To build a signed zip on your own Mac: `scripts/build-release.sh 1.2.0`. The signing certificate is made once with `scripts/make-signing-certificate.sh`.

## Credits and license

Ringan is released under the [MIT License](LICENSE).

It is built on [ImageMagick](https://imagemagick.org), [jpegoptim](https://github.com/tjko/jpegoptim), [pngquant](https://pngquant.org), [ffmpeg](https://ffmpeg.org), [Ghostscript](https://ghostscript.com) and [qpdf](https://qpdf.sourceforge.io), which are separate open-source projects under their own licenses and are not bundled (Ghostscript is AGPL-licensed). Inspired by [ihateimg.cv](https://ihateimg.cv).

Remove background uses [withoutBG Open Weights](https://withoutbg.com/open-weights-model), built with DINOv3 (Copyright Meta Platforms, Inc. and affiliates) and incorporating Depth Anything V2 and IS-Net. It is a separate, optional download with its full license notices, under the [withoutBG Open Weights license](https://withoutbg.com/open-weights-model/license) and the [DINOv3 License](https://ai.meta.com/resources/models-and-libraries/dinov3-license/), and is not covered by the MIT License.
