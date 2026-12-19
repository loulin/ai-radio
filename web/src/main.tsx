import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import './styles.css';
import { LaunchApp } from './launch/LaunchApp';
import { I18nProvider, initLaunchLocale } from './launch/i18n';

// Resolve lang/dir before the first paint so a non-English (or RTL) visit never flashes.
const initialLocale = initLaunchLocale();

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <I18nProvider initialLocale={initialLocale}>
      <LaunchApp />
    </I18nProvider>
  </StrictMode>,
);
