/**
 * Drawing operations for AI agents (reached through the app's MCP server).
 *
 * Every operation goes through the editor's public scene API, so the result
 * is an ordinary edit: it shows up live, marks the document as edited and is
 * one undo step.
 */
import {
  CaptureUpdateAction,
  convertToExcalidrawElements,
  exportToBlob,
  exportToSvg,
  Fonts,
  getCommonBounds,
  getVisibleSceneBounds,
  newElementWith,
} from "@excalidraw/excalidraw";
import {
  DEFAULT_ELEMENT_PROPS,
  DEFAULT_FONT_FAMILY,
  DEFAULT_FONT_SIZE,
  FONT_FAMILY,
  ROUNDNESS,
  getFontString,
  getLineHeight,
} from "@excalidraw/common";
import {
  Scene,
  charWidth,
  computeContainerDimensionForBoundText,
  fixBindingsAfterDeletion,
  getBoundTextElement,
  isBoundToContainer,
  measureText,
  mutateElement,
  newTextElement,
  normalizeText,
  redrawTextBoundingBox,
  updateBoundElements,
} from "@excalidraw/element";

import type { ExcalidrawImperativeAPI } from "@excalidraw/excalidraw/types";

type Element = any;
type Params = Record<string, any>;

export type AgentResult =
  | { ok: true; result: unknown }
  | { ok: false; error: string };

class AgentError extends Error {}
const fail = (message: string): never => {
  throw new AgentError(message);
};

/** Text bound to a shape or arrow (a "label"). Plain boolean on purpose: as a
 *  type guard it would narrow our loosely typed elements to `never`. */
const isLabel = (el: Element): boolean => isBoundToContainer(el);

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));
const round = (n: number) => Math.round(n * 10) / 10;

// ---------------------------------------------------------------------------
// Describing elements (compact, only non-default properties)
// ---------------------------------------------------------------------------

const STYLE_DEFAULTS: Record<string, unknown> = {
  strokeColor: DEFAULT_ELEMENT_PROPS.strokeColor,
  backgroundColor: DEFAULT_ELEMENT_PROPS.backgroundColor,
  fillStyle: DEFAULT_ELEMENT_PROPS.fillStyle,
  strokeWidth: DEFAULT_ELEMENT_PROPS.strokeWidth,
  strokeStyle: DEFAULT_ELEMENT_PROPS.strokeStyle,
  roughness: DEFAULT_ELEMENT_PROPS.roughness,
  opacity: DEFAULT_ELEMENT_PROPS.opacity,
};

const FONT_NAMES: Record<number, string> = Object.fromEntries(
  Object.entries(FONT_FAMILY).map(([name, value]) => [value, name]),
);

const describe = (el: Element, map: Map<string, Element>) => {
  const out: Params = {
    id: el.id,
    type: el.type,
    x: round(el.x),
    y: round(el.y),
    width: round(el.width),
    height: round(el.height),
  };
  if (el.angle) {
    out.angle = round(el.angle * 100) / 100;
  }
  if (el.type === "text") {
    out.text = el.originalText ?? el.text;
  }
  const label = getBoundTextElement(el, map as any);
  if (label) {
    out.label = label.originalText ?? label.text;
  }
  const text = el.type === "text" ? el : label;
  if (text) {
    if (text.fontSize !== DEFAULT_FONT_SIZE) {
      out.fontSize = text.fontSize;
    }
    if (text.fontFamily !== DEFAULT_FONT_FAMILY) {
      out.fontFamily = FONT_NAMES[text.fontFamily] ?? text.fontFamily;
    }
  }
  if (el.type === "arrow" || el.type === "line") {
    out.points = el.points.map(([px, py]: number[]) => [round(px), round(py)]);
    if (el.startBinding?.elementId) {
      out.start = el.startBinding.elementId;
    }
    if (el.endBinding?.elementId) {
      out.end = el.endBinding.elementId;
    }
    if (el.type === "arrow") {
      if (el.startArrowhead) {
        out.startArrowhead = el.startArrowhead;
      }
      if (el.endArrowhead !== "arrow") {
        out.endArrowhead = el.endArrowhead;
      }
      if (el.elbowed) {
        out.elbowed = true;
      }
    }
  }
  for (const [key, value] of Object.entries(STYLE_DEFAULTS)) {
    if (el[key] !== value) {
      out[key] = el[key];
    }
  }
  if (el.type === "frame" || el.type === "magicframe") {
    out.name = el.name;
  }
  if (el.groupIds?.length) {
    out.groupIds = el.groupIds;
  }
  if (el.frameId) {
    out.frameId = el.frameId;
  }
  if (el.link) {
    out.link = el.link;
  }
  if (el.locked) {
    out.locked = true;
  }
  return out;
};

const boundsOf = (elements: readonly Element[]) => {
  if (!elements.length) {
    return null;
  }
  const [minX, minY, maxX, maxY] = getCommonBounds(elements);
  return {
    x: round(minX),
    y: round(minY),
    width: round(maxX - minX),
    height: round(maxY - minY),
  };
};

// ---------------------------------------------------------------------------
// Input normalization
// ---------------------------------------------------------------------------

const CREATABLE = new Set([
  "rectangle",
  "ellipse",
  "diamond",
  "text",
  "arrow",
  "line",
  "frame",
]);
const BINDABLE = new Set(["rectangle", "ellipse", "diamond", "text"]);
const INTERNAL_KEYS = [
  "isDeleted",
  "version",
  "versionNonce",
  "index",
  "boundElements",
  "containerId",
  "updated",
  "seed",
];

const FONT_ALIASES: Record<string, number> = {
  "hand-drawn": FONT_FAMILY.Excalifont,
  handdrawn: FONT_FAMILY.Excalifont,
  hand: FONT_FAMILY.Excalifont,
  normal: FONT_FAMILY.Nunito,
  sans: FONT_FAMILY.Nunito,
  code: FONT_FAMILY["Comic Shanns"],
  mono: FONT_FAMILY["Comic Shanns"],
  monospace: FONT_FAMILY["Comic Shanns"],
};

const fontFamilyValue = (value: unknown): number | undefined => {
  if (value === undefined || value === null) {
    return undefined;
  }
  if (typeof value === "number") {
    return value;
  }
  const key = String(value);
  const known =
    FONT_ALIASES[key.toLowerCase()] ??
    (FONT_FAMILY as Record<string, number>)[key] ??
    Object.entries(FONT_FAMILY).find(
      ([name]) => name.toLowerCase() === key.toLowerCase(),
    )?.[1];
  return known ?? fail(`unknown fontFamily "${key}" (use "hand-drawn", "normal" or "code")`);
};

const arrowhead = (value: unknown) =>
  value === null || value === "none" || value === "" ? null : value;

const endpoint = (value: unknown) =>
  typeof value === "string" ? { id: value } : value;

const normalizeLabel = (label: unknown) => {
  if (label === undefined || label === null) {
    return undefined;
  }
  const out: Params =
    typeof label === "string" ? { text: label } : { ...(label as Params) };
  if (typeof out.text !== "string") {
    fail("label must be a string or an object with a `text` string");
  }
  if (out.fontFamily !== undefined) {
    out.fontFamily = fontFamilyValue(out.fontFamily);
  }
  return out;
};

const normalizeSkeleton = (input: unknown, index: number): Params => {
  if (!input || typeof input !== "object" || Array.isArray(input)) {
    fail(`elements[${index}] must be an object`);
  }
  const item: Params = JSON.parse(JSON.stringify(input));
  for (const key of INTERNAL_KEYS) {
    delete item[key];
  }
  const where = `elements[${index}]${item.id ? ` (id "${item.id}")` : ""}`;
  if (!CREATABLE.has(item.type)) {
    fail(
      `${where}: unsupported type "${item.type}" (use one of ${[...CREATABLE].join(", ")})`,
    );
  }
  if (item.id !== undefined) {
    item.id = String(item.id);
  }
  if (item.type === "text" && typeof item.text !== "string") {
    fail(`${where}: text elements need a \`text\` string`);
  }
  if (item.label !== undefined) {
    item.label = normalizeLabel(item.label);
  }
  if (item.fontFamily !== undefined) {
    item.fontFamily = fontFamilyValue(item.fontFamily);
  }
  if (item.type === "arrow" || item.type === "line") {
    item.start = endpoint(item.start);
    item.end = endpoint(item.end);
  }
  for (const key of ["startArrowhead", "endArrowhead"]) {
    if (key in item) {
      item[key] = arrowhead(item[key]);
    }
  }
  // Match the editor's default look: rounded corners unless asked otherwise.
  const rounded = item.rounded;
  delete item.rounded;
  if (item.roundness === undefined && rounded !== false) {
    if (item.type === "rectangle") {
      item.roundness = { type: ROUNDNESS.ADAPTIVE_RADIUS };
    } else if (item.type === "diamond" || item.type === "arrow") {
      item.roundness = { type: ROUNDNESS.PROPORTIONAL_RADIUS };
    }
  }
  const routed =
    item.type === "arrow" &&
    item.start?.id &&
    item.end?.id &&
    item.points === undefined &&
    (item.x === undefined || item.y === undefined);
  if (
    !routed &&
    item.type !== "frame" &&
    (typeof item.x !== "number" || typeof item.y !== "number")
  ) {
    fail(
      `${where}: needs numeric x and y (arrows connecting two elements via start/end ids may omit them)`,
    );
  }
  return item;
};

// ---------------------------------------------------------------------------
// Arrow routing between two elements (straight, edge to edge)
// ---------------------------------------------------------------------------

type Box = { type: string; x: number; y: number; width: number; height: number };

const ARROW_GAP = 6;

const edgePoint = (box: Box, dx: number, dy: number) => {
  const hw = Math.max(box.width / 2, 1);
  const hh = Math.max(box.height / 2, 1);
  const cx = box.x + box.width / 2;
  const cy = box.y + box.height / 2;
  let t: number;
  if (box.type === "ellipse") {
    t = 1 / Math.sqrt((dx / hw) ** 2 + (dy / hh) ** 2);
  } else if (box.type === "diamond") {
    t = 1 / (Math.abs(dx) / hw + Math.abs(dy) / hh);
  } else {
    t = Math.min(
      dx ? hw / Math.abs(dx) : Infinity,
      dy ? hh / Math.abs(dy) : Infinity,
    );
  }
  const length = Math.hypot(dx, dy);
  return {
    x: cx + dx * t + (dx / length) * ARROW_GAP,
    y: cy + dy * t + (dy / length) * ARROW_GAP,
  };
};

const routeArrow = (arrow: Params, from: Box, to: Box) => {
  let dx = to.x + to.width / 2 - (from.x + from.width / 2);
  let dy = to.y + to.height / 2 - (from.y + from.height / 2);
  if (!dx && !dy) {
    dx = 1;
  }
  const start = edgePoint(from, dx, dy);
  const end = edgePoint(to, -dx, -dy);
  arrow.x = start.x;
  arrow.y = start.y;
  arrow.points = [
    [0, 0],
    [end.x - start.x, end.y - start.y],
  ];
  arrow.width = Math.abs(end.x - start.x);
  arrow.height = Math.abs(end.y - start.y);
};

// ---------------------------------------------------------------------------
// Activity indicator ("Claude is drawing…")
// ---------------------------------------------------------------------------

let activityNode: HTMLDivElement | null = null;
let activityTimer: ReturnType<typeof setTimeout> | undefined;

export const setAgentActivity = (label: string | null) => {
  clearTimeout(activityTimer);
  if (!activityNode) {
    activityNode = document.createElement("div");
    activityNode.className = "agent-activity";
    activityNode.setAttribute("role", "status");
    document.body.appendChild(activityNode);
  }
  if (label) {
    activityNode.textContent = label;
    activityNode.classList.add("agent-activity--visible");
  } else {
    // Linger a little so back-to-back calls don't flicker.
    activityTimer = setTimeout(
      () => activityNode?.classList.remove("agent-activity--visible"),
      1500,
    );
  }
};

// ---------------------------------------------------------------------------
// Fonts: text is measured when it is created, so the hand-drawn fonts
// (including the CJK glyphs, which load on demand) must be ready by then or
// labels wrap too early.
// ---------------------------------------------------------------------------

/** Loads the fonts the given text elements need; true if any were missing. */
const loadFontsFor = async (elements: readonly Element[]) => {
  const texts = elements.filter((el) => el.type === "text");
  if (!texts.length) {
    return false;
  }
  const loaded = await Fonts.loadElementsFonts(texts);
  if (!loaded.length) {
    return false;
  }
  for (const el of texts) {
    charWidth.clearCache(getFontString(el));
  }
  return true;
};

/** Converts skeletons, measuring text with the real fonts. */
const convertWithFonts = async (
  skeletons: Params[],
  opts: { regenerateIds: boolean },
) => {
  const elements = convertToExcalidrawElements(skeletons as any, opts) as Element[];
  if (await loadFontsFor(elements)) {
    return convertToExcalidrawElements(skeletons as any, opts) as Element[];
  }
  return elements;
};

/** Makes sure `text` can be measured in `fontFamily`. */
const loadFontsForText = (text: string, fontFamily: number) =>
  loadFontsFor([newTextElement({ x: 0, y: 0, text, fontFamily: fontFamily as any })]);

/**
 * Shapes with a label but no size get one that fits the text with some
 * breathing room (the converter would otherwise wrap at every space).
 */
const MIN_SIZE: Record<string, [number, number]> = {
  rectangle: [120, 60],
  ellipse: [120, 60],
  diamond: [140, 80],
};

const fitLabeledShapes = async (items: Params[]) => {
  for (const item of items) {
    const min = MIN_SIZE[item.type];
    if (!min || !item.label?.text || (item.width !== undefined && item.height !== undefined)) {
      continue;
    }
    const fontFamily = item.label.fontFamily ?? DEFAULT_FONT_FAMILY;
    const fontSize = item.label.fontSize ?? DEFAULT_FONT_SIZE;
    await loadFontsForText(item.label.text, fontFamily);
    const metrics = measureText(
      normalizeText(item.label.text),
      getFontString({ fontFamily, fontSize }),
      getLineHeight(fontFamily),
    );
    if (item.width === undefined) {
      item.width = Math.max(
        min[0],
        computeContainerDimensionForBoundText(metrics.width + 30, item.type),
      );
    }
    if (item.height === undefined) {
      item.height = Math.max(
        min[1],
        computeContainerDimensionForBoundText(metrics.height + 16, item.type),
      );
    }
  }
};

// ---------------------------------------------------------------------------
// Operations
// ---------------------------------------------------------------------------

export const createAgent = (api: ExcalidrawImperativeAPI) => {
  const allElements = () => api.getSceneElementsIncludingDeleted() as Element[];
  const liveElements = () => api.getSceneElements() as Element[];
  const liveMap = () => new Map(liveElements().map((el) => [el.id, el]));

  /** Shallow copies of the whole scene that helpers may mutate freely. */
  const workingScene = () => {
    const copies = allElements().map((el) => ({ ...el }));
    return {
      copies,
      byId: new Map(copies.map((el) => [el.id, el])),
      scene: new Scene(copies as any, { skipValidation: true }),
    };
  };

  const commit = (
    elements: Element[],
    captureUpdate: (typeof CaptureUpdateAction)[keyof typeof CaptureUpdateAction] = CaptureUpdateAction.IMMEDIATELY,
  ) =>
    api.updateScene({ elements, captureUpdate });

  /**
   * If the new part would be off screen, moves the camera to show the whole
   * drawing, and waits for that before anything is drawn (scene updates
   * would cut the camera animation short).
   */
  const reveal = async (newElements: Element[]) => {
    if (!newElements.length) {
      return;
    }
    const [minX, minY, maxX, maxY] = getCommonBounds(newElements);
    const appState = api.getAppState();
    const [vx1, vy1, vx2, vy2] = getVisibleSceneBounds(appState);
    // Shapes touching the window edge count as off screen.
    const margin = 48 / appState.zoom.value;
    if (
      minX >= vx1 + margin &&
      minY >= vy1 + margin &&
      maxX <= vx2 - margin &&
      maxY <= vy2 - margin
    ) {
      return;
    }
    const [x1, y1, x2, y2] = getCommonBounds([...liveElements(), ...newElements]);
    const duration = 300;
    api.setViewport({
      target: { x: x1, y: y1, width: x2 - x1, height: y2 - y1 },
      fit: "scale-down",
      animation: { duration },
    });
    await sleep(duration + 50);
  };

  /**
   * Adds elements one shape at a time so the drawing builds up visibly,
   * recorded as a single undo step.
   */
  const insertAnimated = async (
    newElements: Element[],
    { animate = true, patch }: { animate?: boolean; patch?: (el: Element) => Element } = {},
  ) => {
    const newIds = new Set(newElements.map((el) => el.id));
    const labels = new Map<string, Element[]>();
    for (const el of newElements) {
      if (isLabel(el) && newIds.has(el.containerId)) {
        labels.set(el.containerId, [...(labels.get(el.containerId) ?? []), el]);
      }
    }
    const units = newElements
      .filter((el) => !(isLabel(el) && newIds.has(el.containerId)))
      .map((el) => [el, ...(labels.get(el.id) ?? [])]);

    const rest = () => allElements().filter((el) => !newIds.has(el.id));

    await reveal(newElements);
    if (animate && units.length > 1) {
      const delay = Math.max(25, Math.min(140, 1600 / units.length));
      const shown: Element[] = [];
      for (const unit of units.slice(0, -1)) {
        shown.push(...unit);
        // Not undoable on their own: these frames are folded into the final step.
        commit([...rest(), ...shown], CaptureUpdateAction.EVENTUALLY);
        await sleep(delay);
      }
    }
    // The editor captures an update as its difference from what is on screen,
    // so take the preview frames back out first (same tick: nothing flickers),
    // then add everything as one undo step.
    const others = rest();
    commit(others, CaptureUpdateAction.NEVER);
    commit([...(patch ? others.map(patch) : others), ...newElements], CaptureUpdateAction.IMMEDIATELY);
    const map = liveMap();
    return units.map(([el]) => describe(map.get(el.id) ?? el, map));
  };

  // ---- read ----------------------------------------------------------------

  const read = (params: Params) => {
    const map = liveMap();
    let elements = liveElements().filter((el) => !isLabel(el));
    if (Array.isArray(params.ids) && params.ids.length) {
      const wanted = new Set(params.ids.map(String));
      elements = elements.filter((el) => wanted.has(el.id));
    }
    const appState = api.getAppState();
    return {
      name: appState.name,
      viewBackgroundColor: appState.viewBackgroundColor,
      bounds: boundsOf(liveElements()),
      elementCount: elements.length,
      elements: elements.map((el) => describe(el, map)),
    };
  };

  const info = () => {
    const elements = liveElements();
    return {
      elementCount: elements.filter((el) => !isLabel(el)).length,
      bounds: boundsOf(elements),
    };
  };

  // ---- add -------------------------------------------------------------------

  const add = async (params: Params) => {
    const input = params.elements;
    if (!Array.isArray(input) || !input.length) {
      fail("`elements` must be a non-empty array");
    }
    const items = (input as unknown[]).map(normalizeSkeleton);
    await fitLabeledShapes(items);

    const existingIds = new Set(allElements().map((el) => el.id));
    const live = liveMap();
    const batchIds = new Set<string>();
    for (const item of items) {
      if (item.id === undefined) {
        continue;
      }
      if (existingIds.has(item.id)) {
        fail(`id "${item.id}" already exists on the canvas; use update_elements to change it`);
      }
      if (batchIds.has(item.id)) {
        fail(`id "${item.id}" is used twice`);
      }
      batchIds.add(item.id);
    }

    // Arrows may connect to elements already on the canvas: those take part in
    // the conversion as stand-ins, and only their new bindings are kept.
    const standIns = new Map<string, Params>();
    for (const item of items) {
      if (item.type !== "arrow") {
        continue;
      }
      for (const side of ["start", "end"] as const) {
        const id = item[side]?.id;
        if (!id || batchIds.has(id)) {
          continue;
        }
        const target = live.get(id);
        if (!target) {
          fail(`arrow ${side} "${id}": no element with this id`);
        }
        if (!BINDABLE.has(target.type) || isLabel(target)) {
          fail(`arrow ${side} "${id}": arrows can only connect to rectangles, ellipses, diamonds and text`);
        }
        standIns.set(id, {
          type: target.type,
          id,
          x: target.x,
          y: target.y,
          width: target.width,
          height: target.height,
          angle: target.angle,
          ...(target.type === "text"
            ? {
                text: target.originalText ?? target.text,
                fontSize: target.fontSize,
                fontFamily: target.fontFamily,
                lineHeight: target.lineHeight,
              }
            : {}),
        });
      }
    }

    // Arrows without coordinates are routed between their final shapes, so
    // convert the shapes once first to learn their sizes (labels grow them).
    const routed = items.filter(
      (item) => item.type === "arrow" && (item.x === undefined || item.y === undefined),
    );
    if (routed.length) {
      const boxes = new Map<string, Box>();
      for (const el of live.values()) {
        boxes.set(el.id, el);
      }
      const shapes = items.filter((item) => item.type !== "arrow");
      for (const el of await convertWithFonts(shapes, { regenerateIds: false })) {
        boxes.set(el.id, el as Box);
      }
      for (const arrow of routed) {
        const from = boxes.get(arrow.start.id);
        const to = boxes.get(arrow.end.id);
        if (!from || !to) {
          fail(`arrow from "${arrow.start.id}" to "${arrow.end.id}": unknown element`);
        }
        routeArrow(arrow, from!, to!);
      }
    }

    const converted = await convertWithFonts([...standIns.values(), ...items], {
      regenerateIds: false,
    });

    const newBindings = new Map<string, any[]>();
    for (const el of converted) {
      if (standIns.has(el.id)) {
        newBindings.set(el.id, el.boundElements ?? []);
      }
    }
    const newElements = converted.filter((el) => !standIns.has(el.id));

    const added = await insertAnimated(newElements, {
      animate: params.animate !== false,
      patch: newBindings.size
        ? (el) => {
            const extra = newBindings.get(el.id);
            if (!extra) {
              return el;
            }
            const current = el.boundElements ?? [];
            const missing = extra.filter(
              (b: any) => !current.some((c: any) => c.id === b.id),
            );
            return missing.length
              ? newElementWith(el, { boundElements: [...current, ...missing] })
              : el;
          }
        : undefined,
    });
    return { added, canvas: info() };
  };

  // ---- update ----------------------------------------------------------------

  const STYLE_KEYS = [
    "strokeColor",
    "backgroundColor",
    "fillStyle",
    "strokeWidth",
    "strokeStyle",
    "roughness",
    "opacity",
    "link",
    "locked",
    "groupIds",
    "startArrowhead",
    "endArrowhead",
    "textAlign",
    "verticalAlign",
  ];

  const update = async (params: Params) => {
    const changes = params.elements;
    if (!Array.isArray(changes) || !changes.length) {
      fail("`elements` must be a non-empty array of {id, ...changes}");
    }
    // Fonts first: loading is async, the edit below is not.
    const current = liveMap();
    for (const change of changes as Params[]) {
      const el = current.get(String(change?.id));
      const text = change?.text ?? change?.label;
      if (el && typeof text === "string" && text) {
        const family =
          fontFamilyValue(change.fontFamily) ??
          getBoundTextElement(el, current as any)?.fontFamily ??
          el.fontFamily ??
          DEFAULT_FONT_FAMILY;
        await loadFontsForText(text, family);
      }
    }
    const { copies, byId, scene } = workingScene();
    const touched: Element[] = [];

    for (const change of changes as Params[]) {
      const el = byId.get(String(change?.id));
      if (!el || el.isDeleted) {
        fail(`no element with id "${change?.id}"`);
      }
      if (isLabel(el)) {
        fail(`"${el.id}" is the label of "${el.containerId}"; update the container's \`label\` instead`);
      }
      const map = scene.getNonDeletedElementsMap();
      const updates: Params = {};
      for (const key of STYLE_KEYS) {
        if (key in change) {
          updates[key] = key.endsWith("Arrowhead") ? arrowhead(change[key]) : change[key];
        }
      }
      for (const key of ["x", "y", "width", "height", "angle"]) {
        if (key in change) {
          if (typeof change[key] !== "number") {
            fail(`"${key}" must be a number`);
          }
          updates[key] = change[key];
        }
      }
      if ("rounded" in change) {
        updates.roundness = change.rounded
          ? {
              type:
                el.type === "rectangle"
                  ? ROUNDNESS.ADAPTIVE_RADIUS
                  : ROUNDNESS.PROPORTIONAL_RADIUS,
            }
          : null;
      }
      if ("points" in change && (el.type === "arrow" || el.type === "line")) {
        updates.points = change.points;
      }

      const textUpdates: Params = {};
      if ("fontSize" in change) {
        textUpdates.fontSize = change.fontSize;
      }
      if ("fontFamily" in change) {
        textUpdates.fontFamily = fontFamilyValue(change.fontFamily);
        textUpdates.lineHeight = getLineHeight(textUpdates.fontFamily);
      }

      if (el.type === "text") {
        Object.assign(updates, textUpdates);
        if ("text" in change || Object.keys(textUpdates).length) {
          const text = normalizeText(String(change.text ?? el.originalText ?? el.text));
          const fontSize = updates.fontSize ?? el.fontSize;
          const fontFamily = updates.fontFamily ?? el.fontFamily;
          const metrics = measureText(
            text,
            getFontString({ fontSize, fontFamily }),
            updates.lineHeight ?? el.lineHeight,
          );
          Object.assign(updates, {
            text,
            originalText: text,
            width: metrics.width,
            height: metrics.height,
          });
        }
      }

      mutateElement(el, map, updates);
      touched.push(el);

      // Labels (text bound to shapes and arrows).
      let label = getBoundTextElement(el, map) as Element | null;
      if ("label" in change) {
        const text = change.label === null ? "" : String(change.label);
        if (label && !text) {
          mutateElement(label, map, { isDeleted: true });
          mutateElement(el, map, {
            boundElements: (el.boundElements ?? []).filter((b: any) => b.id !== label.id),
          });
          label = null;
        } else if (label) {
          mutateElement(label, map, { text, originalText: text });
        } else if (text) {
          if (!["rectangle", "ellipse", "diamond", "arrow"].includes(el.type)) {
            fail(`"${el.id}" (${el.type}) cannot have a label`);
          }
          label = newTextElement({
            x: 0,
            y: 0,
            text,
            textAlign: "center",
            verticalAlign: "middle",
            containerId: el.id,
            strokeColor: el.strokeColor,
          }) as Element;
          copies.push(label);
          byId.set(label.id, label);
          scene.replaceAllElements(copies as any, { skipValidation: true });
          mutateElement(el, scene.getNonDeletedElementsMap(), {
            boundElements: [...(el.boundElements ?? []), { type: "text", id: label.id }],
          });
        }
      }
      if (label) {
        const labelUpdates: Params = { ...textUpdates };
        if ("strokeColor" in change && !("labelColor" in change)) {
          labelUpdates.strokeColor = change.strokeColor;
        }
        if ("labelColor" in change) {
          labelUpdates.strokeColor = change.labelColor;
        }
        mutateElement(label, scene.getNonDeletedElementsMap(), labelUpdates);
        redrawTextBoundingBox(label, el, scene);
        touched.push(label);
      }
      updateBoundElements(el, scene);
    }

    commit(copies);
    const map = liveMap();
    return {
      updated: touched
        .filter((el) => !isLabel(el) && map.has(el.id))
        .map((el) => describe(map.get(el.id), map)),
    };
  };

  // ---- delete ----------------------------------------------------------------

  const remove = (params: Params) => {
    const { copies, byId } = workingScene();
    let targets: Element[];
    if (params.all === true) {
      targets = copies.filter((el) => !el.isDeleted);
    } else {
      if (!Array.isArray(params.ids) || !params.ids.length) {
        fail("pass `ids` (non-empty array), or `all: true` to clear the canvas");
      }
      targets = (params.ids as unknown[]).map((id) => {
        const el = byId.get(String(id));
        return el && !el.isDeleted ? el : fail(`no element with id "${id}"`);
      });
    }
    const deleted = new Set<string>();
    const markDeleted = (el: Element) => {
      if (deleted.has(el.id)) {
        return;
      }
      deleted.add(el.id);
      for (const bound of el.boundElements ?? []) {
        const text = byId.get(bound.id);
        if (bound.type === "text" && text) {
          markDeleted(text);
        }
      }
    };
    targets.forEach(markDeleted);

    const map = new Map(copies.map((el) => [el.id, el]));
    const deletedElements: Element[] = [];
    for (const id of deleted) {
      const el = byId.get(id);
      mutateElement(el, map as any, { isDeleted: true });
      deletedElements.push(el);
    }
    for (const el of copies) {
      if (el.isDeleted) {
        continue;
      }
      if (el.boundElements?.some((b: any) => b.type === "text" && deleted.has(b.id))) {
        mutateElement(el, map as any, {
          boundElements: el.boundElements.filter((b: any) => !deleted.has(b.id)),
        });
      }
      if (el.frameId && deleted.has(el.frameId)) {
        mutateElement(el, map as any, { frameId: null });
      }
    }
    fixBindingsAfterDeletion(copies, deletedElements);
    commit(copies);
    return {
      deleted: deletedElements.filter((el) => !isLabel(el)).map((el) => el.id),
      canvas: info(),
    };
  };

  // ---- mermaid ---------------------------------------------------------------

  const mermaid = async (params: Params) => {
    const definition = String(params.definition ?? "").trim();
    if (!definition) {
      fail("`definition` must be a Mermaid diagram");
    }
    const { parseMermaidToExcalidraw } = await import(
      "@excalidraw/mermaid-to-excalidraw"
    );
    let parsed;
    try {
      parsed = await parseMermaidToExcalidraw(definition);
    } catch (error: any) {
      // Same fallback as the editor's own Mermaid dialog.
      if (!definition.includes('"')) {
        fail(`Mermaid error: ${error?.message ?? error}`);
      }
      try {
        parsed = await parseMermaidToExcalidraw(definition.replace(/"/g, "'"));
      } catch {
        fail(`Mermaid error: ${error?.message ?? error}`);
      }
    }
    const elements = await convertWithFonts(parsed!.elements as Params[], {
      regenerateIds: true,
    });
    if (!elements.length) {
      fail("the Mermaid diagram produced no elements");
    }

    // Place at (x, y), or to the right of what is already there.
    const [minX, minY] = getCommonBounds(elements);
    let targetX = params.x;
    let targetY = params.y;
    if (typeof targetX !== "number" || typeof targetY !== "number") {
      const existing = liveElements();
      if (existing.length) {
        const [, eMinY, eMaxX] = getCommonBounds(existing);
        targetX = eMaxX + 100;
        targetY = eMinY;
      } else {
        targetX = 0;
        targetY = 0;
      }
    }
    const dx = targetX - minX;
    const dy = targetY - minY;
    const placed = elements.map((el) => ({ ...el, x: el.x + dx, y: el.y + dy }));
    if (parsed!.files) {
      api.addFiles(Object.values(parsed!.files));
    }
    const added = await insertAnimated(placed, { animate: params.animate !== false });
    return { added, canvas: info() };
  };

  // ---- images ----------------------------------------------------------------

  const exportTargets = (ids: unknown) => {
    let elements = liveElements();
    if (Array.isArray(ids) && ids.length) {
      const wanted = new Set(ids.map(String));
      elements = elements.filter(
        (el) => wanted.has(el.id) || (el.containerId && wanted.has(el.containerId)),
      );
    }
    return elements.length ? elements : fail("nothing to draw: the canvas (or selection) is empty");
  };

  const blobToBase64 = (blob: Blob) =>
    new Promise<string>((resolve, reject) => {
      const reader = new FileReader();
      reader.onload = () => resolve(String(reader.result).split(",")[1] ?? "");
      reader.onerror = () => reject(reader.error);
      reader.readAsDataURL(blob);
    });

  const png = async (
    elements: Element[],
    { maxSize, scale, dark, background }: { maxSize: number; scale: number; dark: boolean; background: boolean },
  ) => {
    const [minX, minY, maxX, maxY] = getCommonBounds(elements);
    const size = Math.max(maxX - minX, maxY - minY) + 48;
    const fits = size * scale <= maxSize;
    const blob = await exportToBlob({
      elements,
      files: api.getFiles(),
      mimeType: "image/png",
      exportPadding: 24,
      appState: {
        ...api.getAppState(),
        exportBackground: background,
        exportWithDarkMode: dark,
        exportScale: fits ? scale : 1,
        exportEmbedScene: false,
      },
      ...(fits ? {} : { maxWidthOrHeight: maxSize }),
    });
    const bitmap = await createImageBitmap(blob);
    const result = {
      data: await blobToBase64(blob),
      mimeType: "image/png",
      width: bitmap.width,
      height: bitmap.height,
    };
    bitmap.close();
    return result;
  };

  const snapshot = async (params: Params) =>
    png(exportTargets(params.ids), {
      maxSize: Math.min(Math.max(Number(params.maxSize) || 1400, 200), 2400),
      scale: 2,
      dark: false,
      background: true,
    });

  const exportImage = async (params: Params) => {
    const elements = exportTargets(params.ids);
    const dark = params.dark === true;
    const background = params.background !== false;
    if (params.format === "svg") {
      const svg = await exportToSvg({
        elements,
        files: api.getFiles(),
        exportPadding: 24,
        appState: {
          ...api.getAppState(),
          exportBackground: background,
          exportWithDarkMode: dark,
          exportEmbedScene: false,
        },
      });
      return { svg: svg.outerHTML };
    }
    return png(elements, {
      maxSize: 8192,
      scale: Math.min(Math.max(Number(params.scale) || 2, 1), 4),
      dark,
      background,
    });
  };

  // ---- dispatch --------------------------------------------------------------

  const handlers: Record<string, (params: Params) => unknown> = {
    info,
    read,
    add,
    update,
    delete: remove,
    mermaid,
    snapshot,
    exportImage,
  };

  // One operation at a time per window, in arrival order.
  let queue: Promise<unknown> = Promise.resolve();

  return (method: string, params: Params = {}): Promise<AgentResult> => {
    const run = async (): Promise<AgentResult> => {
      const handler = handlers[method];
      if (!handler) {
        return { ok: false, error: `unknown operation "${method}"` };
      }
      try {
        return { ok: true, result: await handler(params ?? {}) };
      } catch (error: any) {
        if (!(error instanceof AgentError)) {
          console.error(`agent ${method} failed`, error);
        }
        return { ok: false, error: String(error?.message ?? error) };
      }
    };
    const result = queue.then(run, run);
    queue = result;
    return result;
  };
};
