const HOST_NAME = "org.popomore.folio.clipper";
const MESSAGE_LIMIT = 4 * 1024 * 1024;
const DIRECT_BINARY_LIMIT = 2_000_000;
const CHUNK_BYTES = 1_500_000;
// Chrome enforces MAX_CAPTURE_VISIBLE_TAB_CALLS_PER_SECOND (2/sec); serialize & space calls safely.
const MIN_CAPTURE_INTERVAL_MS = 580;
let captureChain = Promise.resolve();
let lastCaptureStartMs = 0;

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function assertTabActive(tabId, windowId) {
  const tab = await chrome.tabs.get(tabId).catch(() => null);
  if (!tab || !tab.active || tab.windowId !== windowId) {
    throw new Error("Long screenshot canceled because the source tab is no longer active.");
  }
}

function captureVisibleTabThrottled(windowId, tabId) {
  const run = async () => {
    const waitMs = Math.max(0, MIN_CAPTURE_INTERVAL_MS - (Date.now() - lastCaptureStartMs));
    if (waitMs > 0) await sleep(waitMs);
    await assertTabActive(tabId, windowId);
    lastCaptureStartMs = Date.now();
    let dataUrl;
    try {
      dataUrl = await chrome.tabs.captureVisibleTab(windowId, { format: "png" });
    } catch (error) {
      if (String(error?.message || error).includes("MAX_CAPTURE_VISIBLE_TAB_CALLS_PER_SECOND")) {
        await sleep(650);
        await assertTabActive(tabId, windowId);
        lastCaptureStartMs = Date.now();
        dataUrl = await chrome.tabs.captureVisibleTab(windowId, { format: "png" });
      } else {
        throw error;
      }
    }
    await assertTabActive(tabId, windowId);
    return dataUrl;
  };
  const next = captureChain.then(run, run);
  captureChain = next.catch(() => {});
  return next;
}

function bytesToBase64(bytes) {
  let binary = "";
  const step = 0x8000;
  for (let i = 0; i < bytes.length; i += step) {
    binary += String.fromCharCode(...bytes.subarray(i, i + step));
  }
  return btoa(binary);
}

export async function sendNative(message) {
  if (new TextEncoder().encode(JSON.stringify(message)).length > MESSAGE_LIMIT) {
    throw new Error("This clip is too large. Try a shorter selection or Link.");
  }
  const reply = await chrome.runtime.sendNativeMessage(HOST_NAME, message).catch(() => {
    throw new Error("Could not reach Folio. Run folio install-clipper on this Mac and try again.");
  });
  if (reply?.error) throw new Error(reply.error);
  return reply;
}

export async function pingHost() {
  const reply = await sendNative({ action: "ping" });
  if (!reply?.ok) throw new Error("Could not reach Folio. Run folio install-clipper on this Mac and try again.");
  return reply;
}

export async function openSavedClip(filename, destination) {
  const payload = { action: "open", filename };
  if (destination && destination !== "local") payload.destination = destination;
  const reply = await sendNative(payload);
  if (!reply?.ok) throw new Error("Folio could not open this clip.");
  return reply;
}

export async function saveClip(message) {
  const reply = await sendNative(message);
  if (!reply?.filename) throw new Error(reply?.error || "Folio could not save this clip.");
  return reply.filename;
}

export async function saveBinaryClip({ title, format, bytes, destination }) {
  if (!(bytes instanceof Uint8Array) || !bytes.length) {
    throw new Error("Could not capture snapshot data.");
  }
  const destField = destination && destination !== "local" ? { destination } : {};
  if (bytes.length <= DIRECT_BINARY_LIMIT) {
    return saveClip({
      title,
      file: { format, data: bytesToBase64(bytes) },
      ...destField,
    });
  }

  const uploadId = crypto.randomUUID();
  for (let offset = 0; offset < bytes.length; offset += CHUNK_BYTES) {
    const slice = bytes.subarray(offset, offset + CHUNK_BYTES);
    await sendNative({
      action: "stage",
      uploadId,
      data: bytesToBase64(slice),
      ...destField,
    });
  }
  const reply = await sendNative({
    action: "commit",
    uploadId,
    title,
    format,
    ...destField,
  });
  if (!reply?.filename) throw new Error(reply?.error || "Folio could not save this snapshot.");
  return reply.filename;
}

export function mediaTitle(url, fallback) {
  try {
    const path = new URL(url).pathname.split("/").pop();
    return decodeURIComponent(path).replace(/\.[a-z0-9]{2,5}$/i, "") || fallback;
  } catch {
    return fallback;
  }
}

export function mediaClip(kind, url, title, source, destination) {
  if (!/^https?:\/\//i.test(url)) {
    throw new Error("This media needs a direct HTTP or HTTPS file URL.");
  }
  const payload = { title, media: { kind, url }, source };
  if (destination && destination !== "local") payload.destination = destination;
  return payload;
}

export async function captureLongImage(tabId, windowId, format = "png") {
  await assertTabActive(tabId, windowId);
  const [{ result: metrics }] = await chrome.scripting.executeScript({
    target: { tabId },
    func: () => ({
      scrollX: window.scrollX,
      scrollY: window.scrollY,
      viewportWidth: window.innerWidth,
      viewportHeight: window.innerHeight,
      fullHeight: Math.max(
        document.documentElement.scrollHeight,
        document.body ? document.body.scrollHeight : 0
      ),
      dpr: Math.min(window.devicePixelRatio || 1, 2),
    }),
  });

  if (!metrics || metrics.viewportHeight <= 0 || metrics.viewportWidth <= 0) {
    throw new Error("Could not measure this page for screenshot capture.");
  }

  const maxCssHeight = Math.floor(14000 / metrics.dpr);
  const totalCssHeight = Math.min(metrics.fullHeight, maxCssHeight);
  const offsets = [];
  for (let y = 0; y < totalCssHeight; y += metrics.viewportHeight) {
    offsets.push(Math.min(y, Math.max(0, totalCssHeight - metrics.viewportHeight)));
    if (offsets.length >= 24) break;
  }
  const uniqueOffsets = [...new Set(offsets)];
  const bitmaps = [];

  try {
    for (let i = 0; i < uniqueOffsets.length; i++) {
      await assertTabActive(tabId, windowId);
      const y = uniqueOffsets[i];
      await chrome.scripting.executeScript({
        target: { tabId },
        args: [y, i > 0],
        func: (targetY, hideFixed) => {
          window.scrollTo(0, targetY);
          if (hideFixed) {
            for (const el of document.querySelectorAll("*")) {
              const style = getComputedStyle(el);
              if (style.position === "fixed" || style.position === "sticky") {
                if (!el.dataset.folioHiddenFixed) {
                  el.dataset.folioHiddenFixed = el.style.visibility || "__empty__";
                  el.style.visibility = "hidden";
                }
              }
            }
          }
        },
      });
      await sleep(140);
      const dataUrl = await captureVisibleTabThrottled(windowId, tabId);
      const blob = await (await fetch(dataUrl)).blob();
      const bitmap = await createImageBitmap(blob);
      bitmaps.push({ y, bitmap });
    }
  } catch (error) {
    for (const { bitmap } of bitmaps) bitmap.close();
    throw error;
  } finally {
    await chrome.scripting.executeScript({
      target: { tabId },
      args: [metrics.scrollX, metrics.scrollY],
      func: (origX, origY) => {
        for (const el of document.querySelectorAll("[data-folio-hidden-fixed]")) {
          const prev = el.dataset.folioHiddenFixed;
          el.style.visibility = prev === "__empty__" ? "" : prev;
          delete el.dataset.folioHiddenFixed;
        }
        window.scrollTo(origX, origY);
      },
    }).catch(() => {});
  }

  const first = bitmaps[0].bitmap;
  const scale = first.width / metrics.viewportWidth;
  const canvasWidth = first.width;
  const canvasHeight = Math.max(first.height, Math.round(totalCssHeight * scale));
  const canvas = new OffscreenCanvas(canvasWidth, canvasHeight);
  const ctx = canvas.getContext("2d");

  for (const { y, bitmap } of bitmaps) {
    ctx.drawImage(bitmap, 0, Math.round(y * scale));
    bitmap.close();
  }

  const mime = format === "webp" ? "image/webp" : "image/png";
  const outputBlob = await canvas.convertToBlob({ type: mime, quality: 0.92 });
  const bytes = new Uint8Array(await outputBlob.arrayBuffer());
  return { bytes, width: canvasWidth, height: canvasHeight, frames: bitmaps.length };
}
