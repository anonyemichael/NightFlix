import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.jsx'
import { discoverBackend } from './api.js'

// The Electron main process starts the local API before opening this
// window. Resolve its port quickly before mounting pages that fetch data.
discoverBackend().finally(() => {
  createRoot(document.getElementById('root')).render(
    <StrictMode>
      <App />
    </StrictMode>,
  )
})
