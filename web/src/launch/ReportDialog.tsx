import { useEffect, useRef, useState, type FormEvent } from 'react';
import { Check, LoaderCircle, X } from 'lucide-react';
import {
  REPORT_REASONS,
  friendlyErrorCopy,
  shouldRefreshFlagsFor,
  submitReport,
  type ReportPayload,
  type ReportReason,
  type ReportReceipt,
} from './api';
import { shortReference } from './format';
import { interpolateNodes, useI18n } from './i18n';
import { isTopModalLayer, pushModalLayer, removeModalLayer, trapTabKey } from './modalLayer';

export interface ReportTarget {
  trackId?: string;
  requestId?: string;
  title: string;
}

/** English source keys for each structured report reason. */
export const REASON_LABELS: Record<ReportReason, string> = {
  copyright: 'Copyright infringement',
  sexual_content: 'Sexual content',
  hate_harassment: 'Hate or harassment',
  violence: 'Violence or threats',
  misinformation: 'Misinformation',
  other: 'Something else',
};

interface ReportDialogProps {
  apiOrigin: string;
  target: ReportTarget;
  onClose: () => void;
  onApiError?: () => void;
}

export function ReportDialog({ apiOrigin, target, onClose, onApiError }: ReportDialogProps) {
  const { t } = useI18n();
  const [reason, setReason] = useState<ReportReason | ''>('');
  const [details, setDetails] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState<unknown | null>(null);
  const [receipt, setReceipt] = useState<ReportReceipt | null>(null);
  const dialogRef = useRef<HTMLDivElement | null>(null);
  const previousFocus = useRef<Element | null>(null);

  useEffect(() => {
    const layer = pushModalLayer();
    previousFocus.current = document.activeElement;
    dialogRef.current?.focus();
    const onKeyDown = (event: KeyboardEvent) => {
      if (!isTopModalLayer(layer)) return;
      if (event.key === 'Escape') {
        event.preventDefault();
        onClose();
        return;
      }
      if (event.key === 'Tab') trapTabKey(event, dialogRef.current);
    };
    document.addEventListener('keydown', onKeyDown, true);
    return () => {
      document.removeEventListener('keydown', onKeyDown, true);
      removeModalLayer(layer);
      if (previousFocus.current instanceof HTMLElement) previousFocus.current.focus();
    };
  }, [onClose]);

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault();
    if (!reason || submitting || receipt) return;
    setSubmitting(true);
    setError(null);
    const payload: ReportPayload = { reason };
    if (target.trackId) payload.track_id = target.trackId;
    if (target.requestId) payload.request_id = target.requestId;
    if (details.trim()) payload.details = details.trim().slice(0, 1000);
    try {
      const result = await submitReport(apiOrigin, payload);
      setReceipt(result);
    } catch (cause) {
      setError(cause);
      if (shouldRefreshFlagsFor(cause)) onApiError?.();
    } finally {
      setSubmitting(false);
    }
  };

  return (
    <div className="launch-dialog-layer">
      <div className="launch-dialog-layer__scrim" onClick={onClose} aria-hidden="true" />
      <div
        ref={dialogRef}
        className="launch-dialog"
        role="dialog"
        aria-modal="true"
        aria-labelledby="report-dialog-title"
        tabIndex={-1}
        data-testid="report-dialog"
      >
        <div className="launch-dialog__top">
          <button type="button" className="launch-dialog__close" onClick={onClose} aria-label={t('Close report dialog')}>
            <X size={16} strokeWidth={1.4} aria-hidden="true" />
          </button>
        </div>

        {receipt ? (
          <div className="launch-report-success" data-testid="report-success" role="status">
            <span className="launch-report-success__icon" aria-hidden="true"><Check size={18} strokeWidth={1.5} /></span>
            <h2 id="report-dialog-title">{t("Thanks — we'll take a look.")}</h2>
            <p>{t("If it breaks our rules, we'll remove it from the station.")}</p>
            <p className="launch-report-success__ref">{t('Reference')} <code data-testid="report-reference">{shortReference(receipt.id)}</code></p>
            <button type="button" className="launch-btn launch-btn--primary" onClick={onClose} data-testid="report-close">
              {t('Back to listening')}
            </button>
          </div>
        ) : (
          <form className="launch-report-form" onSubmit={(event) => void handleSubmit(event)} noValidate>
            <h2 id="report-dialog-title" className="launch-dialog__title">{t('Report this track')}</h2>
            <p className="launch-dialog__intro">
              {interpolateNodes(t("You're reporting {title}. Tell us what's wrong."), {
                title: <span className="launch-dialog__target">{target.title}</span>,
              })}
            </p>
            <label className="launch-field">
              <span className="field-label">{t('Reason')}</span>
              <select
                className="night-select launch-select"
                value={reason}
                onChange={(event) => setReason(event.target.value as ReportReason | '')}
                data-testid="report-reason"
                required
              >
                <option value="" disabled>{t('Choose a reason')}</option>
                {REPORT_REASONS.map((item) => (
                  <option key={item} value={item}>{t(REASON_LABELS[item])}</option>
                ))}
              </select>
            </label>
            <label className="launch-field">
              <span className="field-label">{t('Details')} <span className="launch-field__optional">{t('optional')}</span></span>
              <textarea
                className="request-textarea launch-textarea"
                value={details}
                onChange={(event) => setDetails(event.target.value.slice(0, 1000))}
                placeholder={t("Tell us what's wrong — including if this imitates a real artist or person.")}
                rows={4}
                maxLength={1000}
                data-testid="report-details"
              />
              <span className="launch-char-count">{details.length} / 1000</span>
            </label>
            {error !== null && <p className="launch-error" role="alert" data-testid="report-error">{friendlyErrorCopy(error, t)}</p>}
            <div className="launch-dialog__actions">
              <button type="button" className="launch-btn launch-btn--quiet" onClick={onClose}>{t('Cancel')}</button>
              <button
                type="submit"
                className="launch-btn launch-btn--primary"
                disabled={submitting || reason === ''}
                data-testid="report-submit"
              >
                {submitting && <LoaderCircle className="launch-spin" size={14} aria-hidden="true" />}
                {submitting ? t('Sending…') : t('Send report')}
              </button>
            </div>
          </form>
        )}
      </div>
    </div>
  );
}
