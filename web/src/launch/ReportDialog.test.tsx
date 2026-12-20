import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { ReportDialog } from './ReportDialog';

(globalThis as unknown as { IS_REACT_ACT_ENVIRONMENT: boolean }).IS_REACT_ACT_ENVIRONMENT = true;

const RECEIPT_ID = '12345678-1234-4123-8123-abcdef123456';
const receipt = { id: RECEIPT_ID, status: 'received', created_at: '2026-12-19T00:00:00Z' };
const fetchMock = vi.fn(async () => new Response(JSON.stringify(receipt), { status: 201, headers: { 'Content-Type': 'application/json' } }));

let container: HTMLDivElement;
let root: Root | null = null;
let onClose: ReturnType<typeof vi.fn>;

async function flush(ms = 0): Promise<void> {
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, ms)); });
}

async function waitFor(condition: () => boolean, tries = 80): Promise<void> {
  for (let i = 0; i < tries; i += 1) {
    if (condition()) return;
    await flush(2);
  }
  throw new Error('waitFor timed out');
}

async function mount(): Promise<void> {
  await act(async () => {
    root?.render(<ReportDialog apiOrigin="http://127.0.0.1:3300" target={{ trackId: 'track-1', title: 'Quiet Train' }} onClose={onClose as unknown as () => void} />);
  });
}

beforeEach(() => {
  vi.stubGlobal('fetch', fetchMock);
  fetchMock.mockClear();
  onClose = vi.fn();
  document.body.innerHTML = '<div id="app"></div>';
  container = document.getElementById('app') as HTMLDivElement;
  root = createRoot(container);
});

afterEach(async () => {
  await act(async () => { root?.unmount(); });
  root = null;
  vi.unstubAllGlobals();
});

describe('ReportDialog', () => {
  it('has no default reason, submit stays disabled until a reason is chosen, and labels match the app', async () => {
    await mount();
    const select = container.querySelector<HTMLSelectElement>('[data-testid="report-reason"]');
    const submit = container.querySelector<HTMLButtonElement>('[data-testid="report-submit"]');
    expect(select).not.toBeNull();
    expect(select?.value).toBe('');
    expect(select?.options[0].textContent).toBe('Choose a reason');
    expect(submit?.disabled).toBe(true);
    const labels = Array.from(select?.options ?? []).slice(1).map((option) => option.textContent);
    expect(labels).toEqual(['Copyright infringement', 'Sexual content', 'Hate or harassment', 'Violence or threats', 'Misinformation', 'Something else']);

    const details = container.querySelector<HTMLTextAreaElement>('[data-testid="report-details"]');
    expect(details?.placeholder).toBe("Tell us what's wrong — including if this imitates a real artist or person.");
    const text = container.textContent ?? '';
    expect(text).toContain('Report this track');
    expect(text).not.toMatch(/human will review|our team will|REPORT CONTENT/);
    expect(text.toLowerCase()).not.toContain('anonymous');

    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value')?.set;
      setter?.call(select, 'copyright');
      select?.dispatchEvent(new Event('change', { bubbles: true }));
    });
    expect(select?.value).toBe('copyright');
    expect(submit?.disabled).toBe(false);
  });

  it('submits the chosen reason with optional details and shows a short reference and kind confirmation', async () => {
    await mount();
    const select = container.querySelector<HTMLSelectElement>('[data-testid="report-reason"]') as HTMLSelectElement;
    const details = container.querySelector<HTMLTextAreaElement>('[data-testid="report-details"]') as HTMLTextAreaElement;
    const submit = container.querySelector<HTMLButtonElement>('[data-testid="report-submit"]') as HTMLButtonElement;
    await act(async () => {
      const selectSetter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value')?.set;
      selectSetter?.call(select, 'copyright');
      select.dispatchEvent(new Event('change', { bubbles: true }));
      const textSetter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')?.set;
      textSetter?.call(details, 'It copies a well-known melody.');
      details.dispatchEvent(new Event('input', { bubbles: true }));
    });
    await act(async () => { submit.click(); await new Promise((resolve) => setTimeout(resolve, 5)); });
    await waitFor(() => container.querySelector('[data-testid="report-success"]') !== null);

    expect(fetchMock).toHaveBeenCalledTimes(1);
    const [url, init] = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(url).toBe('http://127.0.0.1:3300/v1/report');
    expect(init.method).toBe('POST');
    expect(JSON.parse(String(init.body))).toEqual({ reason: 'copyright', track_id: 'track-1', details: 'It copies a well-known melody.' });

    const success = container.querySelector('[data-testid="report-success"]') as HTMLElement;
    const text = success.textContent ?? '';
    expect(text).toContain("Thanks — we'll take a look.");
    expect(text).toContain("If it breaks our rules, we'll remove it from the station.");
    expect(text).not.toMatch(/team will review|human will|may take.*down/i);
    expect(text).toContain(RECEIPT_ID.slice(-8));
    expect(text).not.toContain(RECEIPT_ID);
    expect(text).not.toContain(RECEIPT_ID.slice(0, 8));
    const back = container.querySelector<HTMLButtonElement>('[data-testid="report-close"]');
    expect(back?.textContent).toBe('Back to listening');
    await act(async () => { back?.click(); });
    expect(onClose).toHaveBeenCalledTimes(1);
  });

  it('shows friendly copy when the report cannot be sent', async () => {
    fetchMock.mockImplementationOnce(async () => new Response(JSON.stringify({ title: 'Too many', status: 429, code: 'IP_RATE_LIMITED' }), { status: 429, headers: { 'Content-Type': 'application/json' } }));
    await mount();
    const select = container.querySelector<HTMLSelectElement>('[data-testid="report-reason"]') as HTMLSelectElement;
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value')?.set;
      setter?.call(select, 'other');
      select.dispatchEvent(new Event('change', { bubbles: true }));
    });
    const submit = container.querySelector<HTMLButtonElement>('[data-testid="report-submit"]') as HTMLButtonElement;
    await act(async () => { submit.click(); await new Promise((resolve) => setTimeout(resolve, 5)); });
    await waitFor(() => container.querySelector('[data-testid="report-error"]') !== null);
    const error = container.querySelector('[data-testid="report-error"]')?.textContent ?? '';
    expect(error).toBe('This connection has reached its limit for today. Please try again tomorrow.');
    expect(container.querySelector('[data-testid="report-success"]')).toBeNull();
  });

  it('maps REPORT_RATE_LIMITED to the dedicated daily-limit copy', async () => {
    fetchMock.mockImplementationOnce(async () => new Response(JSON.stringify({ title: 'Too many reports', status: 429, code: 'REPORT_RATE_LIMITED' }), { status: 429, headers: { 'Content-Type': 'application/json' } }));
    await mount();
    const select = container.querySelector<HTMLSelectElement>('[data-testid="report-reason"]') as HTMLSelectElement;
    await act(async () => {
      const setter = Object.getOwnPropertyDescriptor(HTMLSelectElement.prototype, 'value')?.set;
      setter?.call(select, 'other');
      select.dispatchEvent(new Event('change', { bubbles: true }));
    });
    await act(async () => { (container.querySelector('[data-testid="report-submit"]') as HTMLButtonElement).click(); await new Promise((resolve) => setTimeout(resolve, 5)); });
    await waitFor(() => container.querySelector('[data-testid="report-error"]') !== null);
    expect(container.querySelector('[data-testid="report-error"]')?.textContent).toBe('Too many reports from this connection today. Please try again tomorrow.');
  });
});
