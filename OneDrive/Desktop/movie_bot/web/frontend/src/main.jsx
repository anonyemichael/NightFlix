import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import App from './App.jsx'
import { discoverBackend } from './api.js'

// Find which port the backend is on before the first request goes out
// (bounded: each probe times out after 1.5s)
discoverBackend().finally(() => {
  createRoot(document.getElementById('root')).render(
    <StrictMode>
      <App />
    </StrictMode>,
  )
})
