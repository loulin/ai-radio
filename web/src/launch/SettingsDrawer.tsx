import { X } from 'lucide-react';
import { NightDrawer } from '../components/NightDrawer';
import { WEB_CLIENT_VERSION, legalHref, type BootstrapConfig } from './bootstrap';

interface SettingsDrawerProps {
  config: BootstrapConfig;
  onClose: () => void;
}

/** Minimal settings: a short AI note, the legal links and the version. Nothing else. */
export function SettingsDrawer({ config, onClose }: SettingsDrawerProps) {
  return (
    <NightDrawer onClose={onClose} labelledBy="settings-drawer-title">
      <div className="night-drawer__top">
        <div className="night-drawer__top-left" />
        <button type="button" className="drawer-close" onClick={onClose} aria-label="Close settings drawer">
          Close <X size={15} strokeWidth={1.4} aria-hidden="true" />
        </button>
      </div>
      <div className="night-drawer__scroll" data-testid="settings-drawer">
        <header className="drawer-heading">
          <h2 id="settings-drawer-title" className="drawer-title">Settings</h2>
        </header>

        <section className="launch-settings-block" aria-label="About Midnight FM">
          <p className="launch-settings-copy">Every song and every lyric on Midnight FM is made with AI.</p>
          <p className="launch-settings-copy">No account needed · No name or email required.</p>
        </section>

        <section className="launch-settings-block" aria-label="Legal and support">
          <ul className="launch-settings-links">
            <li><a href={legalHref(config, 'privacy')}>Privacy Policy</a></li>
            <li><a href={legalHref(config, 'terms')}>Terms of Use</a></li>
            <li><a href={`mailto:${config.legal.support_email}`}>{config.legal.support_email}</a></li>
          </ul>
        </section>

        <section className="launch-settings-block" aria-label="Version">
          <p className="launch-settings-version" data-testid="settings-version">Version {WEB_CLIENT_VERSION}</p>
        </section>
      </div>
    </NightDrawer>
  );
}
