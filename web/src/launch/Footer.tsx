import { legalHref, type BootstrapConfig } from './bootstrap';

interface LaunchFooterProps {
  config: BootstrapConfig;
}

/** Quiet footer: only the legal links and the age mark. AI disclosure lives in the content. */
export function LaunchFooter({ config }: LaunchFooterProps) {
  return (
    <footer className="launch-footer" data-testid="site-footer">
      <span className="launch-footer__mark">Midnight FM · 18+</span>
      <nav className="launch-footer__links" aria-label="Legal and support">
        <a href={legalHref(config, 'privacy')} data-testid="footer-privacy">Privacy</a>
        <a href={legalHref(config, 'terms')} data-testid="footer-terms">Terms</a>
        <a href={`mailto:${config.legal.support_email}`} data-testid="footer-support">Support</a>
      </nav>
    </footer>
  );
}
