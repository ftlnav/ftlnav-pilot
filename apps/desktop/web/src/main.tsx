import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import '@dashboard-collections/framework/styles.css'
import './styles/pilot.css'
import { App } from './App.tsx'

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
