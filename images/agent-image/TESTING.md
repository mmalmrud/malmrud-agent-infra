# image agent tests

2026-12-26. Stubs only: no real API or ComfyUI server was called, and no credential was used.
Base: `piweb/base:2026-12`.

## Automated
    tests/agent-image-test.sh

Builds the image and `llm-proxy`, and runs `img` through the real proxy with the shipped provider table (ComfyUI
line pointed at the stub) against stubs that answer as OpenAI, Gemini, fal, Replicate and ComfyUI on an
`--internal` network. It checks request shapes, proxy paths and injected credentials, sidecars, edits and masks,
the errors for unconfigured backends, and the started container (AGENTS.md, skills, `img.json`). All checks pass.

To test an already built image: `IMG_TEST_IMAGE=<ref> tests/agent-image-test.sh`.

## Build
    flock /tmp/piweb-docker.lock docker build -t piweb/agent-image:<tag> --build-arg PIWEB_TAG=<tag> images/agent-image

Size: 1.09 GB in `docker images`, against 1.06 GB for the base.

## Not verified
- No backend has been called for real. Request and response shapes follow the providers' public docs
  (OpenAI images API, Gemini `generateContent`, fal synchronous API, Replicate HTTP API), checked 2026-12-26;
  the model ids in `pi/img.json` come from the same docs.
- The ComfyUI workflow templates have not run on a ComfyUI server.
