import { useEffect, useRef, type ReactNode } from 'react';
import { FOCUSABLE, isTopModalLayer, pushModalLayer, removeModalLayer, trapTabKey } from '../launch/modalLayer';

interface NightDrawerProps {
  children: ReactNode;
  onClose: () => void;
  labelledBy?: string;
}

/** A focus-contained glass sheet that floats in from the edge of the room. */
export function NightDrawer({ children, onClose, labelledBy = 'night-drawer-title' }: NightDrawerProps) {
  const sheetRef = useRef<HTMLElement | null>(null);

  useEffect(() => {
    const layer = pushModalLayer();
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const sheet = sheetRef.current;
    const autofocus = sheet?.querySelector<HTMLElement>('[data-drawer-autofocus]');
    const focusables = sheet ? Array.from(sheet.querySelectorAll<HTMLElement>(FOCUSABLE)) : [];
    (autofocus ?? focusables[0] ?? sheet)?.focus();

    const handleKeyDown = (event: KeyboardEvent) => {
      // A report dialog (or another modal) opened above the drawer owns the keyboard.
      if (!isTopModalLayer(layer)) return;
      if (event.key === 'Escape') {
        // A row overflow menu inside the sheet consumes Escape first and closes only itself.
        if (sheet?.querySelector('[role="menu"]')) return;
        event.preventDefault();
        onClose();
        return;
      }
      if (event.key !== 'Tab' || !sheet) return;
      trapTabKey(event, sheet);
    };

    document.addEventListener('keydown', handleKeyDown, true);
    return () => {
      document.removeEventListener('keydown', handleKeyDown, true);
      removeModalLayer(layer);
      previous?.focus();
    };
  }, [onClose]);

  return (
    <div className="drawer-layer">
      <div className="drawer-layer__scrim" onClick={onClose} aria-hidden="true" />
      <aside
        ref={sheetRef}
        className="night-drawer"
        role="dialog"
        aria-modal="true"
        aria-labelledby={labelledBy}
        tabIndex={-1}
      >
        {children}
      </aside>
    </div>
  );
}
