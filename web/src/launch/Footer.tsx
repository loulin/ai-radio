import { legalHref, type BootstrapConfig } from './bootstrap';
import { useI18n } from './i18n';

interface LaunchFooterProps {
  config: BootstrapConfig;
}

/** Quiet footer: only the legal links and the age mark. AI disclosure lives in the content. */
export function LaunchFooter({ config }: LaunchFooterProps) {
  const { t } = useI18n();
  return (
    <footer className="launch-footer" data-testid="site-footer">
      <span className="launch-footer__mark">Midnight FM · 18+</span>
      <nav className="launch-footer__links" aria-label={t('Legal and support')}>
        <a href={legalHref(config, 'privacy')} data-testid="footer-privacy">{t('Privacy')}</a>
        <a href={legalHref(config, 'terms')} data-testid="footer-terms">{t('Terms')}</a>
        <a href={`mailto:${config.legal.support_email}`} data-testid="footer-support">{t('Support')}</a>
      </nav>
    </footer>
  );
}
