import { X } from 'lucide-react';
import { NightDrawer } from '../components/NightDrawer';
import { WEB_CLIENT_VERSION, legalHref, type BootstrapConfig } from './bootstrap';
import { LOCALES, LOCALE_META, isLocale, useI18n } from './i18n';

interface SettingsDrawerProps {
  config: BootstrapConfig;
  onClose: () => void;
}

/** Minimal settings: a short AI note, the language choice, legal links and the version. */
export function SettingsDrawer({ config, onClose }: SettingsDrawerProps) {
  const { t, locale, setLocale } = useI18n();
  return (
    <NightDrawer onClose={onClose} labelledBy="settings-drawer-title">
      <div className="night-drawer__top">
        <div className="night-drawer__top-left" />
        <button type="button" className="drawer-close" onClick={onClose} aria-label={t('Close settings drawer')}>
          {t('Close')} <X size={15} strokeWidth={1.4} aria-hidden="true" />
        </button>
      </div>
      <div className="night-drawer__scroll" data-testid="settings-drawer">
        <header className="drawer-heading">
          <h2 id="settings-drawer-title" className="drawer-title">{t('Settings')}</h2>
        </header>

        <section className="launch-settings-block" aria-label={t('About Midnight FM')}>
          <p className="launch-settings-copy">{t('Every song and every lyric on Midnight FM is made with AI.')}</p>
          <p className="launch-settings-copy">{t('No account needed · No name or email required.')}</p>
        </section>

        <section className="launch-settings-block" aria-label={t('Language')}>
          <label className="launch-settings-language" htmlFor="settings-language">
            <span className="field-label">{t('Language')}</span>
            <select
              id="settings-language"
              className="night-select launch-select launch-settings-language__select"
              value={locale}
              onChange={(event) => { if (isLocale(event.target.value)) setLocale(event.target.value); }}
              aria-label={t('Language')}
              data-testid="settings-language"
            >
              {LOCALES.map((code) => (
                <option key={code} value={code} lang={code} dir={LOCALE_META[code].dir}>
                  {LOCALE_META[code].nativeName}
                </option>
              ))}
            </select>
          </label>
        </section>

        <section className="launch-settings-block" aria-label={t('Legal and support')}>
          <ul className="launch-settings-links">
            <li><a href={legalHref(config, 'privacy')}>{t('Privacy Policy')}</a></li>
            <li><a href={legalHref(config, 'terms')}>{t('Terms of Use')}</a></li>
            <li><a href={`mailto:${config.legal.support_email}`}>{config.legal.support_email}</a></li>
          </ul>
        </section>

        <section className="launch-settings-block" aria-label={t('Version')}>
          <p className="launch-settings-version" data-testid="settings-version">{t('Version {version}', { version: WEB_CLIENT_VERSION })}</p>
        </section>
      </div>
    </NightDrawer>
  );
}
