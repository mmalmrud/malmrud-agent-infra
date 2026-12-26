---
name: comfyui-workflows
description: Using and adapting workflows for a user-run ComfyUI server. Read before changing or adding a ComfyUI workflow.
---
# ComfyUI workflows

## Where they live
- Shipped templates: `/usr/local/share/img/workflows/` (`txt2img`, `img2img`, `inpaint`). Do not edit them there.
- Your own or changed ones: `/workspace/.agent/comfyui/<name>.json`. A file with a shipped name replaces the template.

## Format
- The **API format** export of ComfyUI, not the editor's save format. It needs a node that saves an image.
- Placeholders in string values: `%prompt%`, `%negative%`, `%seed%`, `%width%`, `%height%`, `%model%` (checkpoint), `%image%`, `%mask%`, `%strength%`.

## Requirements
- Models, custom nodes and their names must exist on that server; ask the user rather than guess.
- The server is the user's machine: keep sizes and counts reasonable, and do not install or remove anything on it.
- The templates assume an ordinary checkpoint at SD-style settings. Other model families (for example FLUX) usually need their own exported workflow.
