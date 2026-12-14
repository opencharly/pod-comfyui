---
name: comfyui
description: 'ComfyUI image generation server with CUDA GPU support.

  Runs as a supervisord service on port 8188 with persistent storage.

  MUST be invoked before building, deploying, configuring, or troubleshooting the
  comfyui box.'
---

# comfyui

GPU-accelerated ComfyUI image generation server with node-based workflow UI.

## Box Properties

| Property | Value |
|----------|-------|
| Base | `podcdi.pod-cdi` (pod) / a GPU VM image (VM) |
| Candies | agent-forwarding, comfyui, dbus, charly |
| Platforms | linux/amd64 |
| Ports | 8188, 8189, 8190 |
| Registry | ghcr.io/opencharly |

## Full Candy Stack

1. the **box** chooses the GPU substrate: `cachyos`/`fedora` → `nvidia-cdi`/`pod-cdi`
   (`layer-cdi`, injected host driver) **or** a GPU VM image (`layer-nvidia` + `layer-cuda`,
   baked driver)
2. `pixi` → `python` → `supervisord` (the candy's only `require:`)
3. `comfyui` — ComfyUI server, models/output volume

The candy declares NO CUDA dependency: it needs the supervisord service, clones ComfyUI
(Python), and takes its CUDA runtime from the `cu130` PyTorch wheels and its driver from
whatever substrate the box picked.

## Ports

| Port | Service | Protocol |
|------|---------|----------|
| 8188 | ComfyUI web UI and its API, assets included (`--enable-assets`) | HTTP |
| 8189 | Comfy API v2 (`comfy-api-proxy`) | HTTP, `/api/v2/` |
| 8190 | MCP server (`comfy-mcp` behind `mcp-proxy`) | Streamable HTTP, `/mcp` |

## Quick Start

```bash
charly box build comfyui
charly config comfyui
charly start comfyui
# Open http://localhost:8188
```

## Key Candies

- `/charly-comfyui:comfyui` — ComfyUI installation, supervisord service, volume
- `/charly-distros:cdi` — the POD GPU contract (host-injected driver, no baked user-space)
- `/charly-distros:nvidia` / `/charly-distros:cuda` — the VM driver + toolkit layers, composed
  by the box, never by this candy
- `/charly-infrastructure:dbus-layer` — session bus for desktop notifications
- `/charly-tools:charly` — in-container `charly` CLI toolchain (scripting, service management)
- `/charly-distros:agent-forwarding` — SSH/GPG/direnv agent forwarding

## Related Boxes

- `podcdi.pod-cdi` — the pod GPU base (`layer-cdi`); a GPU VM image is the VM base
- **CachyOS/Fedora variants** — `comfyui-cdi` in the `opencharly/distro-cachyos` and
  `opencharly/distro-fedora` submodules. See `/charly-distros:cachyos`.

## Verification

After `charly start`:
- `charly status comfyui` — container running
- `charly service status comfyui` — all services RUNNING
- `curl -s -o /dev/null -w '%{http_code}' http://localhost:8188` — ComfyUI HTTP returns 200

## The API v2 and the MCP server

Each runs as its own service against the ComfyUI of the same pod (the MCP bridge from a `pixi`
environment of its own, because it needs an older `mcp` library than the server). Neither asks for a token or a Comfy account: publish them on a loopback address only, which
is the default. Other containers on the pod network reach the API v2 without authentication.

Point an MCP client at `http://127.0.0.1:<published 8190>/mcp`. The bridge accepts requests whose
`Host` names a loopback address, so it serves clients on the host, not other pods. The API v2
accepts input uploads; it places no model files (it is started without `--comfyui-base-dir`).
The ComfyUI agent is not installed: it needs a Comfy account and paid credits and runs through
Comfy's online service.

## Dynamic VRAM (the default)

ComfyUI runs **Dynamic VRAM** (`comfy_aimdo`) by default on Nvidia with torch >= 2.8.
It faults model weights in per layer and evicts under pressure, so a model larger than the
card (Qwen-Image-Edit-2511 int8 is ~19 GiB on a 16 GiB RTX 4080 SUPER) runs without OOM.
Do **not** pass `--lowvram`, `--novram`, `--highvram`, `--gpu-only` or
`--disable-dynamic-vram`: each disables the allocator. `--disable-smart-memory` is the legacy
aggressive-offload switch and is also forbidden: it forces a release after every prompt
instead of letting the allocator keep what fits.

The launcher passes exactly one memory knob, `--vram-headroom "${COMFYUI_VRAM_HEADROOM}"`
(default `1`): VRAM kept completely free, counting other apps. It is a shared-GPU policy, not
a memory bound.

Two checks defend the contract:
- `comfyui-vram-offload` runs one small prompt, asserts a successful completion, and records
  the device peak. It does NOT assert a per-run load delta or a post-prompt release: Dynamic
  VRAM keeps a model resident, so a warm run legitimately shows little or no rise.
- `comfyui-launch-flags` isolates the `exec` line and requires `--vram-headroom` while
  forbidding every legacy mode flag. It fails on the pre-cutover launcher.
- `comfyui-idle-unload` runs after `comfyui-vram-offload` (which leaves the checkpoint resident),
  POSTs `/free {"unload_models":true,"free_memory":true}` and requires the server's own
  `vram_free` to recover. A check that only asserted `200` would pass over a server that
  answers and releases nothing.

## Idle unload (the shared-card policy)

Dynamic VRAM keeps what fits **resident after a prompt** — measured on this host at ~12 GiB held
on a 16 GiB card while the queue was empty. On a shared card that starves every other GPU
workload, so the launcher starts `idle-unload.sh` in its own session: after
`COMFYUI_IDLE_UNLOAD_SECS` (default **300** = five minutes; `0` disables) with an empty queue and
no new `/history` entry, it POSTs `/free` once and re-arms on the next prompt. Measured:
`/free` took the live pod from **11,840 MiB to 402 MiB** (all model weights released; the residual
is the process's CUDA context), and the next generation reloaded and returned 200.

A first prompt after an idle period pays a model reload — that is the trade for a card other
workloads can use. The policy is logged to `<state>/idle-unload.log`.

## ComfyUI-Manager

The launcher passes `--enable-manager`, and `pixi.toml` pins the `comfyui-manager` **package**
(`==4.6`) — the legacy `custom_nodes/ComfyUI-Manager` clone is deliberately absent
(`comfyui-legacy-manager-absent`). The package is load-bearing: without it `main.py` disables the
flag, `/api/manager/version` answers 404, and the frontend's Nodes Manager shows *"Please upgrade
ComfyUI-Manager to version 4.2.1 or higher"* on every page. `comfyui-manager-version` asserts the
package is importable and at least 4.2.1.

## When to Use This Skill

**MUST be invoked** when the task involves the comfyui box, image generation, or ComfyUI workflows. Invoke this skill BEFORE reading source code or launching Explore agents.

## Model manifest, workflows and the shared model store

Every model-SET file is declared once in `models/model-manifest.tsv` (format
`<subdir>/<filename>|<url>|<sha256>`), copied into the image at
`/opt/comfyui/model-manifest.tsv` and read by `start-comfyui.sh` on every boot. The default
checkpoint is the one exception: `COMFYUI_MODEL_URL` / `COMFYUI_MODEL_SHA256` remain its single
source and it is fetched synchronously before the server starts, so it is NOT duplicated here.
For the set, the launcher writes the manifest to the state volume, the background fetcher
verifies each sha256 before moving a file into place, and an existing file is skipped. The core set is
~128 GiB (the Qwen-Image-2.1/Edit-2511, Z-Image-Turbo bf16/int8 and Wan 2.2 files plus the
required companions `qwen3vl_8b`, the t2i PE and the Wan low-noise expert). The build-time
`comfyui-model-manifest-complete` check fails when a shipped API workflow references a model
with no manifest row, and `comfyui-workflow-provides-match` decodes each `*_WORKFLOW_B64`
env_provide value and byte-compares it to the committed `workflows/*.api.json` file so the
transport copy cannot drift.

The model store is the candy's mount point `comfyui-models` (`lease: shared`), which its `default:` gives
the named store `comfyui-models`: every deployment of every box naming it mounts
`$CHARLY_DATA_HOME/volume/comfyui-models`, so a model one of them downloaded is there for all. Each deployment's ComfyUI
state is its own, `$CHARLY_DATA_HOME/volume/<deployment>--comfyui`.

API workflows shipped for Open WebUI (`workflows/*.api.json`):
- `qwen-image-2.1-turbo-t2i.api.json` — Qwen-Image-2.1 Turbo int8, `ManualSigmas` 8-step
  schedule, `qwen3vl_8b` text encoder (`CLIPLoader.type=qwen_image`); the PE prompt-enhancer
  branch is pruned so the 8.8 GiB PE is not loaded for Open WebUI generation.
- `qwen-image-edit-2511-lightning.api.json` — Edit-2511 int8 + Lightning 4-step LoRA,
  `qwen_2.5_vl_7b_fp8_scaled`, `qwen_image` CLIP type, `LoadImage` + `FluxKontextImageScale`.
- `z-image-turbo-int8.api.json` / `z-image-turbo-bf16.api.json` — the reliable fallback and
  the quality variant. bf16 weights are ~18 GiB and stream; prefer int8 at 1024².
- `wan2.2-5b-ti2v.api.json` — direct ComfyUI only (Open WebUI 0.13.4 has no video backend).

The bundled templates are the direct-UI entry points; `#<uuid>` is not a route. Use
`?template=<slug>&source=default`:

```
http://localhost:8188/?template=image_qwen_image_2_1_turbo_t2i&source=default
http://localhost:8188/?template=image_qwen_image_edit_2511_int8&source=default
http://localhost:8188/?template=image_z_image_turbo_int8&source=default
http://localhost:8188/?template=video_wan2_2_5B_ti2v&source=default
http://localhost:8188/?template=video_wan2_2_14B_t2v&source=default
```

Every file is sha256-checked before it is moved into place; a partial download lands in a
`.part` and is RESUMED on the next attempt (`--continue-at -`).

To generate with Z-Image-Turbo: load the diffusion model, the Qwen3 text encoder and the `ae`
VAE, then sample at **8 steps with cfg 1** — Turbo is a Decoupled-DMD distilled checkpoint
(8 NFEs); `res_multistep`/`simple` is the bundled schedule. A normal 20-step cfg 7 workflow
produces noise. Qwen-Image-2.1 Turbo uses its `ManualSigmas` schedule and Edit-2511 uses the
Lightning 4-step LoRA.

### The shared LoRA shelf

A LoRA trained in **pod-ai-toolkit** reaches this pod through ONE host directory mounted on both
sides, so there is no copy step:

| Pod | Mount |
|---|---|
| `ai-toolkit` | host dir → `/workspace/shared-loras` |
| `comfyui` | the same host dir → `~/ComfyUI/models/loras` |

The candy declares the shelf as the mount point `shared-loras` (`lease: shared`), which its
`default:` gives the named store `shared-loras`, so every comfyui deployment and every other box
naming that store meet in `$CHARLY_DATA_HOME/volume/shared-loras`. The store is mounted OVER the
`loras` directory of the model store: anything you drop there shows up in ComfyUI's LoraLoader. A
LoRA trained in the toolkit pod appears without a restart when both pods mount the same directory.
To keep the LoRAs in a directory of your own, place the mount at deploy time, on each pod:

```bash
charly config comfyui --bind shared-loras=/path/to/loras
```

## Curated templates (the Templates dialog)

The pod installs `templates/` as a pod-owned custom-node module in the state volume
(`<base>/custom_nodes/charly_templates/`), refreshed in place when `templates/VERSION` changes.
It is the only surface that lists **our** graphs in the frontend's Templates dialog without
patching upstream, and it never touches a user's own workflows.

| slug | capability | models |
|---|---|---|
| `qwen-image-2.1-turbo-t2i` | T2I, 8-step (includes the 9B prompt-enhancer t2i branch) | turbo int8 UNET, qwen3vl_8b, 2.1 VAE, PE t2i |
| `qwen-image-2.1-turbo-edit` | image edit (includes the prompt-enhancer i2i branch) | turbo int8, qwen3vl_8b, 2.1 VAE, PE i2i |
| `qwen-image-edit-2511-lightning` | single-image edit, 4-step Lightning LoRA | edit_2511 int8, qwen_2.5_vl, qwen_image_vae |
| `qwen-image-edit-2511-multi-angle` | **two LoRAs stacked** (Lightning + multi-angles) with `CameraAngle` | same + both LoRAs |
| `z-image-turbo-int8` / `z-image-turbo-bf16` | T2I, 8-step cfg 1 | z_image int8/bf16, qwen_3_4b, `ae` |
| `z-image-turbo-lora` | **Z-Image + the distill-patch LoRA** (`LoraLoaderModelOnly`, strength widget); the `lora_name` widget also lists every LoRA on the shared shelf, so it doubles as the "try any LoRA" template | + `z_image_turbo_distill_patch_lora_bf16`, any of `models/loras` |
| `wan2.2-5b-ti2v` | text (+optional first frame) → video | wan 5B TI2V, umt5, wan2.2_vae |
| `wan2.2-14b-t2v` | high+low noise T2V with **both** Wan Lightning LoRAs — **EXPERIMENTAL on a 16 GB card**, never run by a bed | both 14B UNETs, both LoRAs, umt5, wan_2.1_vae |
| `sd15-baseline` | the classic checkpoint T2I path | `v1-5-pruned-emaonly-fp16` (env-sourced) |
| `sam3d-body` | **SAM 3D Body** pose/mesh pipeline (video-shaped): tracking + detector + MoGe geometry → `Save3DAdvanced` + `SaveVideo` | sam_3d_body_dinov3_bf16, sam3.1_multiplex, rt_detr_v4-x-hgnet, moge_2_vitl |

**Open one:** `http://<pod>:8188/?template=charly-<slug>&source=charly_templates` (the frontend's
Templates dialog lists them under "charly_templates" as well). A first open after an image update
may need a page reload: the module is refreshed at start.

**One canonical source, generated twins.** `templates/ui/*.json` are the graphs; every packaged
one is a *flattened* copy of the pinned `comfyui_workflow_templates_json` template named in
`templates/manifest.tsv`, and `templates/api/*.json` are generated from them by
`scripts/ui-to-api.py` (widget order from `templates/object_info.json`). `comfyui-templates-complete`
proves regeneration is a no-op, that every model a template names has a manifest row, and that
every manifest model is showcased — or listed in `templates/allowlist.tsv` with its reason (today:
`loras/pytorch_lora_weights`, whose base Qwen-Image-2.1 model is not in the set).

**Coverage note:** adding a model to `models/model-manifest.tsv` without a template fails the build.
That is the point; the allow-list is the explicit escape hatch.


## Nodes 2.0 and the pixi platform

**Nodes 2.0 is the pod default.** The frontend's Vue node renderer is the setting
`Comfy.VueNodes.Enabled`; the launcher seeds it `true` in
`user/default/comfy.settings.json` **only when the key is absent**, so a user who turns it off keeps
their choice and every other setting is preserved. `comfyui-nodes-2-default` asserts the key is
present in the file the frontend reads at start.

**The lock is resolved for the platform the env installs on.** `pixi.toml` declares the platform
inline as `platforms = [{ name = "linux-64-glibc-2-39", platform = "linux-64", glibc = "2.39" }]`,
so pixi resolves the platform as `linux-64-glibc-2-39` and `pixi.lock` carries that platform entry.
A lock resolved for a bare `linux-64` cannot install against a manifest that names
`linux-64-glibc-2-39`:

```
× the lock file has no entry for platform 'linux-64-glibc-2-39' in environment 'default'
```

The platform must be declared **here**, not left to the builder: charly 2026.330.2107 removed the
builder's `[system-requirements]` injection, so a candy that relied on the injection now resolves
for a bare `linux-64` and no longer matches its glibc lock. Use the inline `platforms` spelling,
not `[system-requirements]`: pixi 0.84.2 deprecates the section and prints a warning when it parses
the manifest, while the inline form is warning-free and resolves the same platform. `pixi lock
--check` on pixi 0.84.2 reports the committed lock up to date.

## Related

- `/charly-image:image` — image family umbrella (`candy:` image entries — those carrying `base:`/`from:` — in `charly.yml`, build/validate/inspect/list)
- `/charly-build:build` — the embedded build vocabulary (distros, builders, init-systems)
