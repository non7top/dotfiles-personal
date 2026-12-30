---
name: remove-bg
description: Remove the background from images (sprites, anime art, photos) locally in a container, and trim empty margins. Use when asked to remove, cut out or crop out a background, make an image transparent, or trim transparent padding.
---

# Background removal

Runs rembg on the CPU in a throwaway non-root container. Images stay on this machine.

```
~/.claude/skills/remove-bg/remove-bg.sh [--model NAME] [--trim] IMAGE...
```

- All images must be in one folder. Results go next to them as `<name>-transparent.png`; originals and existing files are never overwritten.
- `--model isnet-anime` (default) for drawings and sprites, `--model birefnet-general` for photos or when the default cuts badly.
- `--trim` crops empty margins, keeping 8 px.
- The first run builds the image and downloads the model (isnet-anime about 170 MB, birefnet-general about 930 MB).

## Already transparent images

Exit code 3 with `ALREADY TRANSPARENT` means an image has see-through pixels already. Nothing was written. Ask the user which they want, then rerun:

- `--trim-only`: keep the transparency, only crop margins (writes `<name>-trimmed.png`)
- `--force`: remove the background anyway

## Check the result

Look at the output image before reporting it. Transparency can render as black or white, so for a doubtful edge composite it over magenta first.

## Why not the GPU

On a Radeon 8060S under WSL (ROCm 7.2.4, MIGraphX) isnet-anime took 0.1 s per image against 0.4 s on CPU, but compiling took 11 minutes once, later startups 16 s, and the first image of a session came out fully transparent. birefnet-general on the GPU never finished a test.
