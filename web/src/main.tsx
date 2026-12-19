import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import './styles.css';
import { LaunchApp } from './launch/LaunchApp';

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <LaunchApp />
  </StrictMode>,
);
