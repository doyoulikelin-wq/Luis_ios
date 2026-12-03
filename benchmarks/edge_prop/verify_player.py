"""Exercise the local production app using Playwright and a real Chromium browser.

Optional verification dependency: pip install playwright, then playwright install chromium.
An existing Chrome or Chromium binary can be used through --browser-executable.
"""
import argparse
import json
from pathlib import Path
from statistics import median
from urllib.parse import unquote, urlparse

TARGETS = ("16", "21", "29", "39", "111")


WATCH = """({id, idle, target, length}) => {
  window.frameWatch?.disconnect();
  const canvas = document.getElementById(id);
  const samples = new Set([0, Math.floor(length/2), length-1]);
  const seq = window.frameEvents = [];
  const record = () => {
    const clip = canvas.dataset.clip, frame = Number(canvas.dataset.frame);
    const prev = seq[seq.length-1];
    if (!clip || (prev && prev[0] === clip && prev[1] === frame)) return;
    let visible = null;
    if ((clip === target && samples.has(frame)) ||
        (clip === idle && (!prev || prev[0] === target))) {
      const {data} = canvas.getContext("2d").getImageData(0,0,canvas.width,canvas.height);
      visible = 0;
      for (let i=3; i<data.length; i+=4) if (data[i]>=128) visible++;
    }
    seq.push([clip,frame,performance.now(),visible]);
  };
  window.frameWatch = new MutationObserver(record);
  window.frameWatch.observe(canvas,{attributes:true,attributeFilter:["data-frame","data-clip"]});
  record();
}"""


def require(ok, message):
    if not ok:
        raise ValueError(message)


def watch(page, canvas, idle, clip):
    page.evaluate(WATCH, dict(id=canvas, idle=idle["id"], target=clip["id"], length=clip["length"]))


def played(page, idle, clip, fps):
    name = f'{clip["id"]} {clip["name"]}'
    page.wait_for_function("""([id,idle]) => {
      const seq=window.frameEvents, i=seq.findIndex(s=>s[0]===id);
      return i>0 && seq.slice(i+1).filter(s=>s[0]===idle).length>=4;
    }""", arg=[clip["id"], idle["id"]], timeout=60000)
    trace = page.evaluate("window.frameEvents")
    start = next(i for i, row in enumerate(trace) if row[0] == clip["id"])
    end = next(i for i in range(start + 1, len(trace)) if trace[i][0] != clip["id"])
    action = trace[start:end]
    resumed = trace[end:end+4]
    entry = (clip["entry"] - 1) % idle["length"]
    require(trace[start-1][:2] == [idle["id"], entry], f'{name}: unexpected entry {trace[start-1][:2]}')
    require([row[:2] for row in action] == [[clip["id"], i] for i in range(clip["length"])],
            f"{name}: incomplete or out-of-order action")
    expected = [[idle["id"], (clip["resume"] + i) % idle["length"]] for i in range(4)]
    require([row[:2] for row in resumed] == expected, f"{name}: incorrect resumed idle sequence")
    pixels = {row[1]: row[3] for row in action if row[3] is not None}
    idle_pixels = [trace[0][3], resumed[0][3]]
    require(len(pixels) == 3 and min(*pixels.values(), *idle_pixels) > 100, f"{name}: blank canvas")
    duration = (resumed[0][2] - action[0][2]) / 1000
    expected_seconds = len(action) / fps
    require(expected_seconds - 1/fps <= duration <= expected_seconds * 1.25 + 0.125,
            f"{name}: expected {expected_seconds:.3f}s of playback, measured {duration:.3f}s")
    times = [row[2] for row in action] + [resumed[0][2]]
    frame_times = [following - current for current, following in zip(times, times[1:])]
    return dict(id=clip["id"], name=clip["name"], idleBefore=entry, frames=len(action),
                expectedSeconds=round(expected_seconds, 3), elapsedSeconds=round(duration, 3),
                medianFrameMs=round(median(frame_times), 2), maxFrameMs=round(max(frame_times), 2),
                idleAfter=[row[1] for row in resumed],
                paintedOpaquePixels=pixels, idleOpaquePixels=idle_pixels)


def ranged(request, url, start, end, size):
    response = request.get(url, headers={"Range": f"bytes={start}-{end}"}, timeout=20000)
    try:
        require(response.status == 206, f"{url}: wanted HTTP 206, got {response.status}")
        data = response.body()
        require(len(data) == end-start+1, f"{url}: unexpected range body size {len(data)}")
        expected = f"bytes {start}-{end}/{size}"
        require(response.headers.get("content-range") == expected, f"{url}: expected {expected}")
        return data, response.headers.get("content-type", "")
    finally:
        response.dispose()


def verify_media(page, clip, base):
    links = page.locator("#media dt a").evaluate_all("(items)=>items.map(e=>e.href)")
    expected_kinds = {"transparent", "preview"}
    require(len(links) == 2 and set(clip["media"]) == expected_kinds, f'{clip["id"]}: missing video links')
    results = {}
    for kind, asset in clip["media"].items():
        expected = base + "/assets/" + asset["local"]
        url = next((link for link in links if unquote(link) == unquote(expected)), None)
        require(url, f"Missing video link {expected}")
        size = asset["bytes"]
        head, mime = ranged(page.request, url, 0, 31, size)
        tail, _ = ranged(page.request, url, size-12, size-1, size)
        if kind == "transparent":
            valid = head[:4] == bytes.fromhex("1a45dfa3") and mime.startswith("video/webm")
        else:
            valid = head[4:8] == b"ftyp" and mime.startswith("video/mp4")
        require(valid, f"{url}: unexpected signature/MIME {head[:12].hex()}, {mime}")
        results[kind] = dict(bytes=size, mime=mime, status=206, head=head[:12].hex(), tail=tail.hex())
    return results


def verify_site(page, base, result):
    catalog = page.request.get(base + "/assets/catalog.json").json()
    result["archive"] = catalog["archive"]
    clips = {clip["id"]: clip for clip in catalog["actions"]}
    idle = clips[catalog["idleId"]]
    topic = page.request.get(base + "/data/topics.json").json()["items"][0]
    sample = topic["cards"][0]
    page.goto(base + "/")
    page.wait_for_selector(f'#pet-canvas[data-clip="{idle["id"]}"]', timeout=20000)
    watch(page, "pet-canvas", idle, clips[topic["actionId"]])
    page.locator("#question").fill(sample["question"])
    page.click("#submit-question")
    require(page.locator("#reply-title").inner_text() == sample["question"], "Wrong question in reply")
    require(topic["title"] in page.locator("#topic-label").inner_text(), "Wrong question category")
    result["question"] = dict(title=topic["title"], question=sample["question"],
                              **played(page, idle, clips[topic["actionId"]], catalog["fps"]))

    page.goto(base + "/actions.html#action-" + TARGETS[0])
    page.wait_for_selector(f'#stage[data-clip="{idle["id"]}"]', timeout=20000)
    installed = page.locator("#actions .row-state.ready").count()
    require(installed == len(clips) == 115, f"{installed} of {len(clips)} actions are installed")
    result["installed"] = installed
    for ident in TARGETS:
        clip = clips[ident]
        page.locator(f'#actions button[data-id="{ident}"]').click()
        require(page.locator("#chosen-id").inner_text() == ident and page.url.endswith("#action-" + ident),
                f"{ident}: index selected the wrong action")
        require(page.locator("#chosen-name").inner_text() == clip["name"], f"{ident}: incorrect action title")
        variants = verify_media(page, clip, base)
        watch(page, "stage", idle, clip)
        page.click("#play")
        result["actionIndex"].append(dict(**played(page, idle, clip, catalog["fps"]), media=variants))

    url = page.locator("#release").evaluate("e=>e.href")
    require(urlparse(url).netloc == urlparse(base).netloc, f"Archive link does not point to the local release: {url}")
    size = catalog["archive"]["bytes"]
    head, mime = ranged(page.request, url, 0, 3, size)
    require(head == b"PK\x03\x04", f"{url}: invalid ZIP header")
    # A valid ZIP may contain an archive comment of up to 65535 bytes after the 22-byte end record.
    tail, _ = ranged(page.request, url, max(0, size-65557), size-1, size)
    signature = b"PK\x05\x06"
    pos = tail.rfind(signature)
    require(pos >= 0 and pos + 22 <= len(tail) and
            pos + 22 + int.from_bytes(tail[pos+20:pos+22], "little") == len(tail),
            f"{url}: missing or truncated ZIP end record")
    result["archiveDownload"] = dict(url=url, bytes=size, mime=mime, head=head.hex(), status=206,
                                     endRecordOffset=size-len(tail)+pos)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", required=True, help="URL of the unpacked, running release")
    parser.add_argument("--out", type=Path, required=True, help="Path to the JSON verification receipt")
    parser.add_argument("--browser-executable", type=Path, help="Use an existing Chrome or Chromium install")
    args = parser.parse_args()
    try:
        from playwright.sync_api import sync_playwright
    except ImportError:
        parser.error("Install the optional 'playwright' Python package to run browser verification")
    base = args.url.rstrip("/")
    require(urlparse(base).scheme in {"http", "https"}, "Expected a running HTTP(S) site")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    errors = []
    result = dict(url=base, passed=False, actionIndex=[], browserErrors=errors)
    try:
        with sync_playwright() as playwright:
            browser = playwright.chromium.launch(
                executable_path=str(args.browser_executable) if args.browser_executable else None,
                headless=True, args=["--autoplay-policy=no-user-gesture-required"])
            context = browser.new_context(viewport={"width": 1440, "height": 940}, locale="zh-CN")
            page = context.new_page()
            page.on("pageerror", lambda error: errors.append(str(error)))
            page.on("response", lambda r: errors.append(f"{r.status} {r.url}")
                    if r.status >= 400 and r.request.resource_type in {"image", "media"} else None)
            page.on("requestfailed", lambda r: errors.append(f"{r.failure} {r.url}")
                    if r.resource_type in {"image", "media"} and r.failure != "net::ERR_ABORTED" else None)
            try:
                verify_site(page, base, result)
                require(not errors, f"Browser errors: {errors}")
                result["passed"] = True
            finally:
                context.close()
                browser.close()
    except Exception as error:
        result["error"] = repr(error)
        raise
    finally:
        args.out.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n", encoding="utf8")
    print(f"Verified the question, {len(TARGETS)} index sequences, 10 media links and archive. {args.out}")


if __name__ == "__main__":
    main()
