import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.jsx'
import { discoverBackend } from './api.js'

// Render the shell immediately; backend discovery runs in parallel so a
// slow health probe never blocks the home screen or navigation from mounting.
createRoot(document.getElementById('root')).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
discoverBackend().catch(() => {})
