# Ringan: design rules

Ringan is a quiet, fast Mac utility that makes files smaller (and converts them), entirely on-device.
Feel: light, calm, trustworthy. Think Preview / Pixelmator / Transmit, not a landing page.

## Principles
- Native first: system fonts, semantic colors, SF Symbols, standard controls. Use
  ContentUnavailableView, Table, List, Inspector, Toolbar, Settings scene where they fit.
- One accent color (system accent). No decorative gradients, no multicolor icon tiles.
- Max 2 type sizes per screen. No centered marketing headlines.
- One primary action per screen. Everything else is secondary or in a menu.
- No chip/pill lists of file formats. If formats must be shown, one line of plain text.
- The entire window is the drop target. Show a clear hover state (system-style highlight border),
  and accept folders and paste (Cmd+V) with no extra button needed.
- Empty states show real state: recent jobs, last-used preset, watched folders, total saved.
  They never list features.
- Show outcomes in numbers: "48 MB -> 6 MB (87% smaller)". Numbers are the brand.
- Motion: only system transitions, under 0.25s, respect Reduce Motion.
- Must work in light, dark, and increased contrast; full keyboard navigation and VoiceOver labels.

## Process
- Before writing final UI, produce SwiftUI #Previews for review.
- After each UI change: build, screenshot the window (light + dark), and critique it against
  these rules before reporting done.
- Do not add UI elements that are not in the agreed layout.
