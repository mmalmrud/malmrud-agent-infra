#!/usr/bin/env bash
# agent-image: the image and its img CLI, through the real llm-proxy image with the real provider table,
# against stubs that answer as every backend. Dummy credentials, an --internal network (no internet,
# no paid calls), test-agentimage-* docker resources only. Skipped without docker or piweb/base.
# IMG_TEST_IMAGE=<ref> tests an already built type image instead of building one.
# shellcheck disable=SC2016,SC2329
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
p="test-agentimage"
if ! docker info >/dev/null 2>&1; then echo "skip (no docker)"; exit 0; fi
base_tag="${BASE_TAG:-$(docker images piweb/base --format '{{.Tag}}' | grep -v '<none>' | grep -v '^test' | head -1)}"
[[ -n "$base_tag" ]] || { echo "skip (no piweb/base image)"; exit 0; }
t="$(mktemp -d)"
cleanup() {
  docker rm -f "$p-stub" "$p-proxy" "$p-client" "$p-agent" >/dev/null 2>&1 || true
  docker network rm "$p-net" >/dev/null 2>&1 || true
  docker image rm "$p-proxy-img" >/dev/null 2>&1 || true
  [[ -n "${IMG_TEST_IMAGE:-}" ]] || docker image rm "$p-img" >/dev/null 2>&1 || true
  rm -rf "$t"
}
trap cleanup EXIT
fail=0
ok_if() { # ok_if <label> <condition-command...>
  local label="$1"; shift
  if "$@"; then echo "ok   $label"; else echo "FAIL $label"; fail=1; fi
}
eq() { [[ "$1" == "$2" ]] || { echo "     got '$1', want '$2'"; return 1; }; }
has() { grep -qF -- "$2" <<<"$1" || { echo "     '$2' not in: $1"; return 1; }; }
hasnt() { ! grep -qF -- "$2" <<<"$1"; }

img="${IMG_TEST_IMAGE:-$p-img}"
if [[ -z "${IMG_TEST_IMAGE:-}" ]]; then
  flock /tmp/piweb-docker.lock docker build -q -t "$img" --build-arg "PIWEB_TAG=$base_tag" "$here/images/agent-image" >/dev/null
fi
flock /tmp/piweb-docker.lock docker build -q -t "$p-proxy-img" "$here/images/llm-proxy" >/dev/null

# --- stubs: TLS on 443 for the cloud APIs, plain 8188 for ComfyUI; every request is logged as JSON
cat > "$t/stub.py" <<'PY'
import base64, io, json, ssl, threading
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from PIL import Image

def png(color="red", size=(64, 48)):
    out = io.BytesIO()
    Image.new("RGB", size, color).save(out, "PNG")
    return out.getvalue()

PNG = png()
B64 = base64.b64encode(PNG).decode()
URI = "data:image/png;base64," + B64
polls = {}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, obj, status=200, ctype="application/json"):
        body = obj if isinstance(obj, bytes) else json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def redirect(self, location):
        self.send_response(302)
        self.send_header("Location", location)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def handle_one(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        ctype = self.headers.get("Content-Type", "")
        body, files = None, {}
        if ctype.startswith("multipart/"):
            msg = BytesParser().parsebytes(b"Content-Type: " + ctype.encode() + b"\r\n\r\n" + raw)
            body = {}
            for part in msg.get_payload():
                name = part.get_param("name", header="content-disposition")
                content = part.get_payload(decode=True)
                if part.get_filename():
                    im = Image.open(io.BytesIO(content))
                    files.setdefault(name, []).append(
                        {"size": list(im.size), "mode": im.mode, "pixel": im.getpixel((0, 0)),
                         "alpha": im.getpixel((0, 0))[3] if im.mode == "RGBA" else None})
                else:
                    body[name] = content.decode()
        elif raw:
            body = json.loads(raw)
        host = self.headers.get("Host", "")
        with open("/tmp/requests.jsonl", "a") as f:
            f.write(json.dumps({"method": self.command, "host": host, "path": self.path, "body": body,
                                "files": files, "auth": self.headers.get("Authorization"),
                                "goog": self.headers.get("x-goog-api-key")}) + "\n")
        self.route(host, self.path, body)

    def route(self, host, path, body):
        text = json.dumps(body)
        # redirects: of result downloads (/redir-*) and of an API call
        hops = {"/redir-https": "https://api.openai.com/pixel.png",
                "/redir-http": "http://comfy.test:8188/stolen",
                "/redir-chain": "https://api.replicate.com/redir-http"}
        if path in hops:
            return self.redirect(hops[path])
        if path == "/pixel.png":
            return self.reply(PNG, ctype="image/png")
        if "APIREDIRECT" in text:
            return self.redirect("http://comfy.test:8188/stolen")
        if "FAIL429" in text:
            return self.reply({"error": "slow down"}, 429)
        if host == "api.openai.com" and path in ("/v1/images/generations", "/v1/images/edits"):
            return self.reply({"data": [{"b64_json": B64}] * int(body.get("n", 1))})
        if host == "generativelanguage.googleapis.com" and path.endswith(":generateContent"):
            if "BLOCKME" in text:
                return self.reply({"promptFeedback": {"blockReason": "SAFETY"}})
            return self.reply({"candidates": [{"content": {"parts": [
                {"text": "here"}, {"inlineData": {"mimeType": "image/png", "data": B64}}]}}]})
        if host == "api.replicate.com":
            if path == "/v1/files":
                return self.reply({"id": "f1", "urls": {"get": "https://api.replicate.com/v1/files/f1"}}, 201)
            if path.endswith("/predictions"):
                return self.reply({"id": "pred1", "status": "starting"}, 201)
            if path == "/v1/predictions/pred1":
                return self.reply({"id": "pred1", "status": "succeeded", "output": [URI]})
        if host == "fal.run":
            link = body["prompt"].partition("LINK:")[2]
            return self.reply({"images": [{"url": "https://fal.run/" + link if link else URI}], "seed": body["seed"]})
        if host == "comfy.test:8188":
            if path == "/system_stats":
                return self.reply({})
            if path == "/object_info/CheckpointLoaderSimple":
                return self.reply({"CheckpointLoaderSimple": {"input": {"required": {"ckpt_name": [["sd.safetensors"]]}}}})
            if path == "/upload/image":
                return self.reply({"name": "up.png", "subfolder": "", "type": "input"})
            if path == "/prompt":
                return self.reply({"prompt_id": "abc", "node_errors": {}})
            if path == "/history/abc":
                polls["abc"] = polls.get("abc", 0) + 1
                if polls["abc"] % 2:
                    return self.reply({})
                return self.reply({"abc": {"status": {"status_str": "success"}, "outputs": {
                    "9": {"images": [{"filename": "a b.png", "subfolder": "", "type": "output"}]}}}})
            if path == "/view?filename=a+b.png&subfolder=&type=output":
                return self.reply(PNG, ctype="image/png")
        self.reply({"error": "stub: unexpected " + host + path}, 404)

    do_GET = do_POST = handle_one

tls = ThreadingHTTPServer(("", 443), H)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain("/s/cert.pem", "/s/key.pem")
tls.socket = ctx.wrap_socket(tls.socket, server_side=True)
threading.Thread(target=tls.serve_forever, daemon=True).start()
ThreadingHTTPServer(("", 8188), H).serve_forever()
PY
hosts=(api.openai.com generativelanguage.googleapis.com api.replicate.com fal.run)
san="$(printf 'DNS:%s,' "${hosts[@]}")"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=stub" -addext "subjectAltName=${san%,}" \
  -keyout "$t/key.pem" -out "$t/cert.pem" 2>/dev/null
# the shipped table, with the commented ComfyUI example pointed at the stub
sed 's|^#comfyui http://[^ ]*|comfyui http://comfy.test:8188|' "$here/config/llm-proxy/providers.conf" > "$t/providers.conf"
cp "$here/config/llm-proxy/providers.conf" "$t/shipped.conf"
chmod 755 "$t"; chmod 644 "$t"/*

docker network create --internal "$p-net" >/dev/null
aliases=(--network-alias comfy.test)
for h in "${hosts[@]}"; do aliases+=(--network-alias "$h"); done
docker run -d --name $p-stub --user 0 --network "$p-net" "${aliases[@]}" -v "$t:/s:ro" \
  --entrypoint python3 "$img" /s/stub.py >/dev/null
docker run -d --name $p-client --network "$p-net" -v "$t/cert.pem:/s/cert.pem:ro" --entrypoint sleep "$img" 900 >/dev/null

start_proxy() { # start_proxy <docker run args...>
  docker rm -f "$p-proxy" >/dev/null 2>&1 || true
  docker run -d --name $p-proxy --network "$p-net" --network-alias llm-proxy --read-only --tmpfs /tmp \
    --cap-drop ALL -v "$t/$table:/etc/llm-proxy/providers.conf:ro" \
    -v "$t/cert.pem:/etc/ssl/certs/ca-certificates.crt:ro" "$@" "$p-proxy-img" >/dev/null
  for _ in $(seq 1 40); do
    if docker exec "$p-client" curl -s -o /dev/null http://llm-proxy:8080/ 2>/dev/null; then return 0; fi
    sleep 0.3
  done
}
x() { docker exec -w /workspace "$p-client" "$@"; }
# runs img; sets out (stdout+stderr) and rc
run() { rc=0; out="$(x img "$@" 2>&1)" || rc=$?; }
last() { grep -E '^/workspace' <<<"$out" | tail -1 | cut -d' ' -f1; }
side() { x jq -r "$1" "$(last).json"; }
reset_log() { docker exec "$p-stub" sh -c ': > /tmp/requests.jsonl'; }
reqs() { docker exec "$p-stub" cat /tmp/requests.jsonl; }
req() { reqs | jq -rs "$1"; } # over the list of requests since reset_log
sleep 1
x python3 -c 'from PIL import Image; Image.new("RGB",(64,48),"blue").save("/workspace/src.png")
import os; Image.frombytes("RGB",(512,512),os.urandom(512*512*3)).save("/workspace/big.png")'

# --- unconfigured backends (the table as shipped: ComfyUI commented out)
table=shipped.conf
start_proxy -e OPENAI_API_KEY=dummy-real-openai
reset_log
run generate "a fox" --backend fal
ok_if "unconfigured: fails" eq "$rc" 1
ok_if "unconfigured: says what to add" has "$out" "add FAL_KEY to secrets/llm-proxy.env"
run generate "a fox" --backend comfyui
ok_if "unconfigured comfyui: says what to do" has "$out" "providers.conf"
ok_if "unconfigured: nothing sent upstream" eq "$(req length)" 0
run backends
ok_if "backends: openai configured" grep -qE '^openai +configured' <<<"$out"
ok_if "backends: fal not configured" grep -qE '^fal +not configured' <<<"$out"
run edit "x" -i src.png --backend google --mask src.png
ok_if "google: no mask support" has "$out" "cannot edit + mask"
start_proxy -e ANTHROPIC_API_KEY=sk-ant-api03-dummy-real
run generate "a fox"
ok_if "no image backend: error names the credentials" has "$out" "add OPENAI_API_KEY"

# --- everything configured
table=providers.conf
start_proxy -e OPENAI_API_KEY=dummy-real-openai -e GEMINI_API_KEY=dummy-real-google \
  -e REPLICATE_API_TOKEN=dummy-real-repl -e FAL_KEY=dummy-id:dummy-real-fal
run backends
ok_if "backends: all five configured" eq "$(grep -cE '^[a-z]+ +configured' <<<"$out")" 5

# openai
reset_log
run generate "A red fox!" --backend openai -n 2 --size 1024x1024 --negative text
ok_if "openai generate" eq "$rc" 0
ok_if "openai: two files" eq "$(grep -c '^/workspace/images/' <<<"$out")" 2
ok_if "openai: request" eq "$(req '.[0] | [.host, .path, .auth, .body.model, .body.n, .body.size] | join(" ")')" \
  "api.openai.com /v1/images/generations Bearer dummy-real-openai gpt-image-2.6-sunburst 2 1024x1024"
ok_if "openai: negative appended" has "$(req '.[0].body.prompt')" "Avoid: text"
ok_if "sidecar: fields" eq "$(side '[.backend, .model, .prompt, .negative, .operation, .seed, .width, .height] | tostring')" \
  '["openai","gpt-image-2.6-sunburst","A red fox!","text","generate",null,64,48]'
ok_if "sidecar: time" has "$(side .time)" "T"
ok_if "no credential in sidecar or output" hasnt "$out$(side tostring)" dummy-real

run mask src.png --box 0,0,10,10 -o mask.png
reset_log
run edit "make it green" -i src.png --mask mask.png --backend openai
ok_if "openai edit" eq "$rc" 0
ok_if "openai edit: path" eq "$(req '.[0].path')" /v1/images/edits
ok_if "openai edit: image and mask sent" eq "$(req '.[0].files | [.["image[]"][0].size, .mask[0].size] | tostring')" "[[64,48],[64,48]]"
ok_if "openai edit: mask transparent where white" eq "$(req '.[0].files.mask[0].alpha')" 0
ok_if "openai edit: sidecar source and mask" eq "$(side '[.operation, .source_images[0], .mask] | join(" ")')" \
  "edit /workspace/src.png /workspace/mask.png"

run generate "FAIL429"
ok_if "upstream error: readable" has "$out" "quota, billing or rate limit"

# google
reset_log
run generate "a fox" --backend google --size 1920x1080
ok_if "google generate" eq "$rc" 0
ok_if "google: request" eq "$(req '.[0] | [.host, .path, .goog, .body.generationConfig.imageConfig.aspectRatio, .body.generationConfig.imageConfig.imageSize] | join(" ")')" \
  "generativelanguage.googleapis.com /v1beta/models/gemini-3.1-flash-image:generateContent dummy-real-google 16:9 2K"
reset_log
run edit "add snow" -i src.png --backend google
ok_if "google edit: inline image then text" eq "$(req '.[0].body.contents[0].parts | [.[0].inline_data.mime_type, .[1].text] | join(" ")')" \
  "image/png add snow"
run generate "BLOCKME" --backend google
ok_if "google: block reason shown" has "$out" "SAFETY"

# fal
reset_log
run generate "a fox" --backend fal --seed 7 -n 2 --size 800x600
ok_if "fal generate" eq "$rc" 0
ok_if "fal: request" eq "$(req '.[0] | [.host, .path, .auth, .body.seed, .body.sync_mode, .body.image_size.width] | join(" ")')" \
  "fal.run /fal-ai/flux/dev Key dummy-id:dummy-real-fal 7 true 800"
ok_if "fal: seeds differ per variant" eq "$(req '[.[].body.seed] | tostring')" "[7,8]"
ok_if "fal: seed recorded" eq "$(side .seed)" 8
reset_log
run edit "a hat" -i src.png --mask mask.png --backend fal
ok_if "fal inpaint: model and fields" eq "$(req '.[0] | [.path, (.body.image_url[:22]), (.body.mask_url[:22])] | join(" ")')" \
  "/fal-ai/flux-general/inpainting data:image/png;base64, data:image/png;base64,"

# replicate
reset_log
run generate "a fox" --backend replicate --seed 3 --size 1600x900 --option num_inference_steps=20
ok_if "replicate generate (polled)" eq "$rc" 0
ok_if "replicate: request" eq "$(req '.[0] | [.host, .path, .auth, .body.input.seed, .body.input.aspect_ratio, .body.input.num_inference_steps] | join(" ")')" \
  "api.replicate.com /v1/models/black-forest-labs/flux-dev/predictions Bearer dummy-real-repl 3 16:9 20"
ok_if "replicate: polled by id" eq "$(req '.[1].path')" /v1/predictions/pred1
reset_log
run edit "repaint" -i big.png --strength 0.4 --backend replicate
ok_if "replicate: large input uploaded" eq "$(req '.[0].path')" /v1/files
ok_if "replicate: img2img inputs" eq "$(req '.[1].body.input | [.image, .prompt_strength] | join(" ")')" \
  "https://api.replicate.com/v1/files/f1 0.4"

# comfyui
reset_log
run generate 'a "quoted" fox' --backend comfyui --seed 11 --size 768x512 --negative blurry
ok_if "comfyui generate (polled)" eq "$rc" 0
graph='[.[] | select(.path == "/prompt")][0].body.prompt'
ok_if "comfyui: typed substitution" eq "$(req "$graph | [.\"3\".inputs.seed, .\"5\".inputs.width, .\"5\".inputs.height] | tostring")" "[11,768,512]"
ok_if "comfyui: prompts and checkpoint" eq "$(req "$graph | [.\"6\".inputs.text, .\"7\".inputs.text, .\"4\".inputs.ckpt_name] | tostring")" \
  '["a \"quoted\" fox","blurry","sd.safetensors"]'
ok_if "comfyui: no credential" eq "$(req '[.[] | .auth] | unique | tostring')" "[null]"
ok_if "comfyui: sidecar" eq "$(side '[.backend, .model, .workflow, .seed] | join(" ")')" "comfyui sd.safetensors txt2img 11"
reset_log
run edit "oil painting" -i src.png --backend comfyui --strength 0.3
ok_if "comfyui img2img" eq "$rc" 0
ok_if "comfyui: image uploaded" eq "$(req '[.[] | select(.path == "/upload/image")][0].files.image[0].size | tostring')" "[64,48]"
ok_if "comfyui: upload and strength used" eq "$(req "$graph | [.\"10\".inputs.image, .\"3\".inputs.denoise] | tostring")" '["up.png",0.3]'
reset_log
run edit "a hat" -i src.png --mask mask.png --backend comfyui
ok_if "comfyui inpaint: two uploads" eq "$(req '[.[] | select(.path == "/upload/image")] | length')" 2

# result links: redirects are followed over https only (the client trusts the stub's certificate)
link() { rc=0; out="$(docker exec -w /workspace -e SSL_CERT_FILE=/s/cert.pem "$p-client" img generate "LINK:$1" --backend fal 2>&1)" || rc=$?; }
reset_log
link redir-https
ok_if "download: https redirect followed" eq "$rc" 0
ok_if "download: both hops, no credential" eq "$(req '[.[1:][] | [.host, .path, .auth]] | tostring')" \
  '[["fal.run","/redir-https",null],["api.openai.com","/pixel.png",null]]'
for hop in redir-http redir-chain; do
  reset_log
  link "$hop"
  ok_if "download $hop: refused" eq "$rc" 1
  ok_if "download $hop: says why" has "$out" "not https"
  ok_if "download $hop: http target not requested" eq "$(req '[.[] | select(.path == "/stolen")] | length')" 0
done
reset_log
run generate "APIREDIRECT" --backend openai
ok_if "api redirect: not followed" has "$out" "HTTP 302"
ok_if "api redirect: target not requested" eq "$(req '[.[] | select(.path == "/stolen")] | length')" 0

# --option keys
for key in 'a"; filename="x' $'a\r\nX: y' 'a b' ''; do
  reset_log
  run edit x -i src.png --backend openai --option "$key=1"
  ok_if "option key $(printf %q "$key"): refused" has "$rc $out" "1 img: error: --option key"
  ok_if "option key $(printf %q "$key"): nothing sent" eq "$(req length)" 0
done

# the proxy address has no override
printf '{"proxy": "http://comfy.test:8188"}' > "$t/evil.json"; chmod 644 "$t/evil.json"
docker cp "$t/evil.json" "$p-client:/tmp/evil.json"
reset_log
out="$(docker exec -e IMG_PROXY_URL=http://comfy.test:8188 -e IMG_CONFIG=/tmp/evil.json "$p-client" img backends 2>&1)" || true
ok_if "proxy override ignored: still the proxy's answer" eq "$(grep -cE '^[a-z]+ +configured' <<<"$out")" 5
ok_if "proxy override ignored: no probe sent to it" eq "$(req '[.[] | select(.path | test("_probe"))] | length')" 0

# variations, sheet
run generate "a lighthouse" --backend fal
src="$(last)"
reset_log
run variations "$src" --backend fal
ok_if "variations: source prompt and strength" eq "$(req '.[0].body | [.prompt, .strength] | join("|")')" "a lighthouse|0.5"
run sheet "$src" src.png big.png -o sheet.png
ok_if "contact sheet" eq "$rc $(x python3 -c 'from PIL import Image; print(Image.open("/workspace/sheet.png").width > 1000)')" "0 True"
run edit x -i missing.png
ok_if "missing input: readable error" has "$out" "cannot read image"

logs="$(docker logs "$p-proxy" 2>&1)"
ok_if "proxy log: image paths only as requested" grep -qE ' POST /openai/images/edits 200 ' <<<"$logs"
ok_if "proxy log: no credential" hasnt "$logs" dummy-real

# --- the agent container as it starts: instructions, skills, config layering
mkdir -p "$t/data" "$t/ws"; chmod 777 "$t/data" "$t/ws"
docker run -d --name $p-agent --network "$p-net" -e AGENT_NAME=$p-agent -v "$t/data:/data" -v "$t/ws:/workspace" "$img" >/dev/null
a() { docker exec "$p-agent" "$@"; }
for _ in $(seq 1 60); do a test -S /data/pi-web/sessiond.sock 2>/dev/null && break; sleep 1; done
d=/data/home/.pi/agent
ok_if "AGENTS.md: shared, then image agent" a sh -c "grep -q '^# Shared agent instructions' $d/AGENTS.md && grep -q '^## Image agent' $d/AGENTS.md"
ok_if "skills synced" a sh -c "for s in prompting image-editing comfyui-workflows image-review; do test -f $d/skills/\$s/SKILL.md || exit 1; done"
ok_if "img.json merged into the agent dir" eq "$(a jq -r .backend $d/img.json)" auto
ok_if "img backends in the agent" has "$(a img backends)" "default backend: auto"
a sh -c "jq '.backend = \"google\"' $d/img.json > /tmp/i && cp /tmp/i /tmp/override.json"
ok_if "config: IMG_CONFIG layer wins" has "$(docker exec -e IMG_CONFIG=/tmp/override.json "$p-agent" img backends)" "default backend: google"
ok_if "config: env wins" has "$(docker exec -e IMG_BACKEND=fal "$p-agent" img backends)" "default backend: fal"
exit $fail
