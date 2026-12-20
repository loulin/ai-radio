/* Shared modal layer stack: only the topmost dialog handles Escape and Tab trapping. */

export const FOCUSABLE = [
  'a[href]',
  'button:not([disabled])',
  'input:not([disabled])',
  'textarea:not([disabled])',
  'select:not([disabled])',
  '[tabindex]:not([tabindex="-1"])',
].join(',');

const layers: symbol[] = [];

export function pushModalLayer(): symbol {
  const token = Symbol('modal-layer');
  layers.push(token);
  return token;
}

export function removeModalLayer(token: symbol): void {
  const index = layers.indexOf(token);
  if (index >= 0) layers.splice(index, 1);
}

export function isTopModalLayer(token: symbol): boolean {
  return layers.length > 0 && layers[layers.length - 1] === token;
}

/** Keep keyboard focus inside the topmost dialog; Escape is handled by the caller. */
export function trapTabKey(event: KeyboardEvent, container: HTMLElement | null): void {
  if (!container) return;
  const items = Array.from(container.querySelectorAll<HTMLElement>(FOCUSABLE)).filter(
    (element) => element.offsetParent !== null,
  );
  if (items.length === 0) {
    event.preventDefault();
    container.focus();
    return;
  }
  const first = items[0];
  const last = items[items.length - 1];
  const active = document.activeElement;
  const inside = active instanceof Node && container.contains(active);
  if (event.shiftKey) {
    if (!inside || active === first || active === container) {
      event.preventDefault();
      last.focus();
    }
  } else if (!inside || active === last) {
    event.preventDefault();
    first.focus();
  }
}
