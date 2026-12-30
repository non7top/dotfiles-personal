---
name: gpu-notes
description: Past results of GPU and local model work on this machine, kept in the shared memory. Use before planning, evaluating or debugging anything that could run on a GPU or a local model, such as ROCm, CUDA, MIGraphX, VRAM, onnxruntime, inference speed, image tagging, upscaling, background removal, embeddings or local LLMs, and after trying any of these.
---

# GPU and local model notes

The findings live in the `memory` MCP server, not in this file.

## Hardware

- AMD Ryzen AI MAX+ 392 (10 cores, 20 threads) with integrated Radeon 8060S (gfx1151), so no separate VRAM card.
- Linux is WSL2 with about 19 GiB of RAM. The GPU is exposed as `/dev/dxg`; there is no `/dev/kfd` or `/dev/dri`.
- No NVIDIA GPU listed here, so expect ROCm, not CUDA.

## Look up first

Before proposing or running anything, `memory_search` with `tags: ["gpu"]`, then once more with a query naming the task and model (no tags, to catch untagged entries). Say what was already tried, with its date, and do not repeat a failed attempt unless something it depended on has changed. If the tools are missing or nothing is found, say so.

## Record after

After an attempt, whether it worked or not, `memory_store` one entry per finding:
- hardware, driver and library versions, model, and the date
- what was run, the measured time and memory use, and the outcome or error
- tags: `gpu`, the repo name, the agent (`claude` or `agy`), and any of `rocm`, `cuda`, `vram`, the model and the task

If an entry is now wrong, replace it with `reference` on `memory_store` instead of adding a contradicting one.
