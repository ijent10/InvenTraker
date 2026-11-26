import assert from 'node:assert/strict'
import { deriveThemePalette, colorContrast, applyAppTheme, APP_APPEARANCE_STORAGE_KEY } from '../src/lib/theme.ts'

for (const accent of ['#000000', '#ffffff', '#2563eb', '#14b8a6', '#ff00ff', '#ffff00', '#ef4444']) {
  for (const background of ['#000000', '#ffffff', '#482266']) {
    for (const mode of ['Light', 'Dark']) {
      const theme = { accent, secondary: '#ff9900', background, mode: 'Dark', dense: false }
      const palette = deriveThemePalette(theme, mode)
      for (const surface of [palette.background, palette.panel, palette.panelStrong]) {
        for (const color of [palette.accent, palette.secondary, palette.text, palette.muted, palette.subtle]) {
          assert.ok(colorContrast(color, surface) >= 4.5, `${mode}: ${color} on ${surface}`)
        }
      }
      assert.ok(colorContrast(palette.buttonText, palette.accent) >= 4.5)
      assert.equal(theme.accent, accent, 'Preview must preserve saved source colors')
      assert.equal(theme.mode, 'Dark', 'Preview must not mutate a saved theme')
    }
  }
}
const storage = new Map()
const properties = new Map()
globalThis.window = { localStorage: { getItem: (key) => storage.get(key) ?? null }, matchMedia: () => ({ matches: true }) }
globalThis.document = { documentElement: { style: { setProperty: (key, value) => properties.set(key, value) }, dataset: {} } }
const oldTheme = { accent: '#2563eb', secondary: '#14b8a6', background: '#000000', text: '#000000', mode: 'Dark', dense: false }
applyAppTheme(oldTheme)
assert.equal(document.documentElement.dataset.themeMode, 'light', 'System appearance overrides old per-theme mode')
assert.equal(properties.get('--app-text'), '#111827')
storage.set(APP_APPEARANCE_STORAGE_KEY, 'Dark')
applyAppTheme(oldTheme)
assert.equal(document.documentElement.dataset.themeMode, 'dark')
assert.equal(properties.get('--app-text'), '#f8fafc', 'Legacy fixed text cannot break the dark palette')
assert.ok(colorContrast(properties.get('--app-on-accent'), properties.get('--app-accent-strong')) >= 4.5, 'Hover actions must stay readable')
console.log('Theme checks passed: 42 palettes, readable text/actions, immutable previews and independent device appearance.')
