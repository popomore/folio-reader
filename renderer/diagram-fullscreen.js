export const MIN_SCALE = 0.25;
export const MAX_SCALE = 8;
export const MAX_FIT_SCALE = 2.5;
export const ZOOM_STEP = 1.25;

export function clampScale(scale) {
  if (!Number.isFinite(scale)) return 1;
  return Math.min(MAX_SCALE, Math.max(MIN_SCALE, scale));
}

export function parseSvgDimensions(svg) {
  const viewBox = svg.getAttribute("viewBox");
  if (viewBox) {
    const parts = viewBox
      .trim()
      .split(/[\s,]+/)
      .map(Number);
    if (parts.length === 4 && parts[2] > 0 && parts[3] > 0) {
      return { width: parts[2], height: parts[3] };
    }
  }
  const attrWidth = Number.parseFloat(svg.getAttribute("width") ?? "");
  const attrHeight = Number.parseFloat(svg.getAttribute("height") ?? "");
  if (
    Number.isFinite(attrWidth) &&
    attrWidth > 0 &&
    !String(svg.getAttribute("width")).includes("%") &&
    Number.isFinite(attrHeight) &&
    attrHeight > 0 &&
    !String(svg.getAttribute("height")).includes("%")
  ) {
    return { width: attrWidth, height: attrHeight };
  }
  const rect = typeof svg.getBoundingClientRect === "function" ? svg.getBoundingClientRect() : null;
  if (rect && rect.width > 0 && rect.height > 0) {
    return { width: rect.width, height: rect.height };
  }
  return { width: 640, height: 360 };
}

export function fitDiagramScale(width, height, stageWidth, stageHeight, padding = 48) {
  if (!(width > 0 && height > 0 && stageWidth > 0 && stageHeight > 0)) return 1;
  const availableWidth = Math.max(80, stageWidth - padding * 2);
  const availableHeight = Math.max(80, stageHeight - padding * 2);
  const fitted = Math.min(availableWidth / width, availableHeight / height, MAX_FIT_SCALE);
  return clampScale(fitted);
}

export function zoomAroundPoint(state, nextScale, focalX, focalY) {
  const scale = clampScale(nextScale);
  const ratio = scale / state.scale;
  return {
    scale,
    tx: focalX - (focalX - state.tx) * ratio,
    ty: focalY - (focalY - state.ty) * ratio,
  };
}

export function rewriteSvgIds(markup, prefix, suffix = "-fullscreen") {
  if (!prefix) return markup;
  const escaped = prefix.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const pattern = new RegExp(`(?<![A-Za-z0-9_-])${escaped}(?![A-Za-z0-9])`, "g");
  return markup.replace(pattern, `${prefix}${suffix}`);
}

function cloneMermaidSvg(svg) {
  const { width, height } = parseSvgDimensions(svg);
  const clone = svg.cloneNode(true);
  const oldId = svg.getAttribute("id");
  if (oldId) {
    const rewritten = rewriteSvgIds(clone.outerHTML, oldId);
    const holder = document.createElement("div");
    holder.innerHTML = rewritten;
    const parsed = holder.firstElementChild;
    if (parsed) {
      return { svg: normalizeFullscreenSvg(parsed, width, height), width, height };
    }
  }
  return { svg: normalizeFullscreenSvg(clone, width, height), width, height };
}

function normalizeFullscreenSvg(svg, width, height) {
  svg.style.maxWidth = "none";
  svg.style.width = `${width}px`;
  svg.style.height = `${height}px`;
  svg.setAttribute("width", String(width));
  svg.setAttribute("height", String(height));
  return svg;
}

export function attachMermaidExpand(figure, index, fullscreen) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "diagram-expand";
  button.setAttribute("aria-label", "View diagram full screen");
  button.title = "Full Screen";
  button.textContent = "Full Screen";
  button.addEventListener("click", () => {
    const svg = figure.querySelector("svg");
    if (svg) fullscreen.open(index, svg, button);
  });
  figure.append(button);

  const svg = figure.querySelector("svg");
  if (svg) {
    svg.addEventListener("dblclick", () => fullscreen.open(index, svg, button));
  }
}

export function createMermaidFullscreen() {
  let activeIndex = null;
  let trigger = null;
  let overlay = null;
  let stage = null;
  let canvas = null;
  let zoomLabel = null;
  let diagramSize = { width: 640, height: 360 };
  let state = { scale: 1, tx: 0, ty: 0 };
  let userAdjusted = false;
  const pointers = new Map();
  let pinch = null;
  let lastTap = { time: 0, x: 0, y: 0 };

  function renderTransform() {
    if (!canvas || !zoomLabel) return;
    canvas.style.transform = `translate3d(${state.tx}px, ${state.ty}px, 0) scale(${state.scale})`;
    zoomLabel.textContent = `${Math.round(state.scale * 100)}%`;
  }

  function stageMetrics() {
    const rect = stage.getBoundingClientRect();
    const width = rect.width || window.innerWidth;
    const height = rect.height || window.innerHeight;
    const padding = width < 640 ? 24 : 56;
    return { rect, width, height, padding };
  }

  function fitToStage() {
    if (!stage) return;
    const { width, height, padding } = stageMetrics();
    const scale = fitDiagramScale(diagramSize.width, diagramSize.height, width, height, padding);
    state = {
      scale,
      tx: (width - diagramSize.width * scale) / 2,
      ty: (height - diagramSize.height * scale) / 2,
    };
    userAdjusted = false;
    renderTransform();
  }

  function zoomBy(factor, focalX, focalY) {
    if (!stage) return;
    const { width, height } = stageMetrics();
    const x = focalX ?? width / 2;
    const y = focalY ?? height / 2;
    state = zoomAroundPoint(state, state.scale * factor, x, y);
    userAdjusted = true;
    renderTransform();
  }

  function toggleZoom(focalX, focalY) {
    if (!stage) return;
    const { width, height, padding } = stageMetrics();
    const fitted = fitDiagramScale(diagramSize.width, diagramSize.height, width, height, padding);
    if (Math.abs(state.scale - fitted) > 0.08) {
      fitToStage();
      return;
    }
    const target = clampScale(Math.max(fitted * 2, 1.5));
    state = zoomAroundPoint(state, target, focalX, focalY);
    userAdjusted = true;
    renderTransform();
  }

  function mountSvg(svg, preserveTransform) {
    const cloned = cloneMermaidSvg(svg);
    diagramSize = { width: cloned.width, height: cloned.height };
    canvas.replaceChildren(cloned.svg);
    if (preserveTransform) {
      renderTransform();
    } else {
      fitToStage();
    }
  }

  function onKeyDown(event) {
    if (activeIndex === null) return;
    if (event.key === "Escape") {
      event.preventDefault();
      close();
    } else if (event.key === "+" || event.key === "=") {
      event.preventDefault();
      zoomBy(ZOOM_STEP);
    } else if (event.key === "-" || event.key === "_") {
      event.preventDefault();
      zoomBy(1 / ZOOM_STEP);
    } else if (event.key === "0") {
      event.preventDefault();
      fitToStage();
    }
  }

  function onResize() {
    if (activeIndex !== null && !userAdjusted) {
      fitToStage();
    }
  }

  function onWheel(event) {
    if (activeIndex === null) return;
    event.preventDefault();
    const { rect } = stageMetrics();
    const x = event.clientX - rect.left;
    const y = event.clientY - rect.top;
    if (event.ctrlKey || event.metaKey) {
      const factor = Math.exp(-event.deltaY * 0.01);
      zoomBy(factor, x, y);
    } else {
      state = {
        ...state,
        tx: state.tx - event.deltaX,
        ty: state.ty - event.deltaY,
      };
      userAdjusted = true;
      renderTransform();
    }
  }

  function onPointerDown(event) {
    if (event.button !== 0 && event.pointerType === "mouse") return;
    stage.setPointerCapture(event.pointerId);
    pointers.set(event.pointerId, { x: event.clientX, y: event.clientY });
    stage.classList.add("is-dragging");
    if (pointers.size === 2) {
      const [first, second] = [...pointers.values()];
      pinch = {
        distance: Math.hypot(second.x - first.x, second.y - first.y) || 1,
        midX: (first.x + second.x) / 2,
        midY: (first.y + second.y) / 2,
      };
    } else {
      pinch = null;
    }
  }

  function onPointerMove(event) {
    const previous = pointers.get(event.pointerId);
    if (!previous) return;
    const next = { x: event.clientX, y: event.clientY };
    pointers.set(event.pointerId, next);
    if (pointers.size === 1) {
      state = {
        ...state,
        tx: state.tx + (next.x - previous.x),
        ty: state.ty + (next.y - previous.y),
      };
      userAdjusted = true;
      renderTransform();
    } else if (pointers.size === 2) {
      const [first, second] = [...pointers.values()];
      const distance = Math.hypot(second.x - first.x, second.y - first.y) || 1;
      const midX = (first.x + second.x) / 2;
      const midY = (first.y + second.y) / 2;
      if (pinch) {
        const { rect } = stageMetrics();
        const shifted = {
          ...state,
          tx: state.tx + (midX - pinch.midX),
          ty: state.ty + (midY - pinch.midY),
        };
        state = zoomAroundPoint(
          shifted,
          shifted.scale * (distance / pinch.distance),
          midX - rect.left,
          midY - rect.top,
        );
        userAdjusted = true;
        renderTransform();
      }
      pinch = { distance, midX, midY };
    }
  }

  function onPointerUp(event) {
    const isTouch = event.pointerType === "touch";
    pointers.delete(event.pointerId);
    if (pointers.size < 2) pinch = null;
    if (pointers.size === 0) stage.classList.remove("is-dragging");
    if (isTouch && pointers.size === 0) {
      const now = Date.now();
      const near = Math.hypot(event.clientX - lastTap.x, event.clientY - lastTap.y) < 32;
      if (now - lastTap.time < 300 && near) {
        const { rect } = stageMetrics();
        toggleZoom(event.clientX - rect.left, event.clientY - rect.top);
        lastTap = { time: 0, x: 0, y: 0 };
      } else {
        lastTap = { time: now, x: event.clientX, y: event.clientY };
      }
    }
  }

  function ensureOverlay() {
    if (overlay) return;
    overlay = document.createElement("div");
    overlay.className = "diagram-lightbox";
    overlay.setAttribute("role", "dialog");
    overlay.setAttribute("aria-modal", "true");
    overlay.setAttribute("aria-label", "Mermaid diagram full screen");

    const bar = document.createElement("div");
    bar.className = "diagram-lightbox-bar";

    const controls = document.createElement("div");
    controls.className = "diagram-lightbox-controls";

    const makeButton = (label, ariaLabel, action, extraClass = "") => {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = extraClass ? `diagram-lightbox-btn ${extraClass}` : "diagram-lightbox-btn";
      btn.textContent = label;
      btn.setAttribute("aria-label", ariaLabel);
      btn.addEventListener("click", action);
      return btn;
    };

    const zoomOutBtn = makeButton("−", "Zoom out", () => zoomBy(1 / ZOOM_STEP));
    zoomLabel = makeButton("100%", "Reset zoom to fit", fitToStage, "diagram-lightbox-zoom");
    const zoomInBtn = makeButton("+", "Zoom in", () => zoomBy(ZOOM_STEP));
    const fitBtn = makeButton("Fit", "Fit diagram to screen", fitToStage);
    const closeBtn = makeButton("Done", "Close full screen", close, "diagram-lightbox-close");

    controls.append(zoomOutBtn, zoomLabel, zoomInBtn, fitBtn);
    bar.append(controls, closeBtn);

    stage = document.createElement("div");
    stage.className = "diagram-stage";
    canvas = document.createElement("div");
    canvas.className = "diagram-canvas";
    stage.append(canvas);

    stage.addEventListener("wheel", onWheel, { passive: false });
    stage.addEventListener("pointerdown", onPointerDown);
    stage.addEventListener("pointermove", onPointerMove);
    stage.addEventListener("pointerup", onPointerUp);
    stage.addEventListener("pointercancel", onPointerUp);
    stage.addEventListener("dblclick", (event) => {
      const { rect } = stageMetrics();
      toggleZoom(event.clientX - rect.left, event.clientY - rect.top);
    });

    overlay.append(bar, stage);
  }

  function open(index, svg, sourceButton = null) {
    ensureOverlay();
    activeIndex = index;
    trigger = sourceButton;
    pointers.clear();
    pinch = null;
    if (!overlay.isConnected) {
      document.body.append(overlay);
      window.addEventListener("keydown", onKeyDown);
      window.addEventListener("resize", onResize);
    }
    document.documentElement.classList.add("diagram-lightbox-open");
    mountSvg(svg, false);
    overlay.querySelector(".diagram-lightbox-close")?.focus();
  }

  function refresh(index, svg) {
    if (activeIndex !== index || !overlay?.isConnected) return;
    if (!svg) {
      close();
      return;
    }
    mountSvg(svg, userAdjusted);
  }

  function close() {
    if (activeIndex === null) return;
    activeIndex = null;
    pointers.clear();
    pinch = null;
    document.documentElement.classList.remove("diagram-lightbox-open");
    window.removeEventListener("keydown", onKeyDown);
    window.removeEventListener("resize", onResize);
    canvas?.replaceChildren();
    overlay?.remove();
    if (trigger?.isConnected) trigger.focus();
    trigger = null;
  }

  return {
    get activeIndex() {
      return activeIndex;
    },
    open,
    refresh,
    close,
  };
}
