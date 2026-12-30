import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { App } from './App';
// Copied unchanged from kuhyx/utils web_ui-v0.6.4 (npm workspaces cannot install a git subfolder).
import './ui.css';
import './styles.css';
// tips.js + tip-demos.js: copied unchanged from web_ui 0.9.0, for the same reason.
import './vendor/tips.js';

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
