const limit = 4 * 1024 * 1024;

export async function saveClip(message) {
  if (new TextEncoder().encode(JSON.stringify(message)).length > limit) {
    throw new Error("This clip is too large. Try a shorter selection or Link.");
  }
  const reply = await chrome.runtime.sendNativeMessage("org.popomore.folio.clipper", message).catch(() => {
    throw new Error("Could not reach Folio. Run folio install-clipper on this Mac and try again.");
  });
  if (!reply?.filename) throw new Error(reply?.error || "Folio could not save this clip.");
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

export function mediaClip(kind, url, title, source) {
  if (!/^https?:\/\//i.test(url)) {
    throw new Error("This media needs a direct HTTP or HTTPS file URL.");
  }
  return { title, media: { kind, url }, source };
}
