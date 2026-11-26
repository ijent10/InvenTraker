export type ThemeMode = "Dark" | "Light" | "System"

export type AppTheme = {
  name?: string
  accent: string
  secondary: string
  background?: string
  backgroundSoft?: string
  panel?: string
  panelStrong?: string
  controlBg?: string
  controlHover?: string
  controlBorder?: string
  text?: string
  muted?: string
  subtle?: string
  buttonText?: string
  mode: ThemeMode
  dense: boolean
}

export const APP_THEME_STORAGE_KEY = "inventracker.personalTheme"
export const APP_SAVED_THEMES_STORAGE_KEY = "inventracker.savedThemes"
export const APP_THEME_EVENT = "inventracker-theme-change"

export const defaultAppTheme: AppTheme = {
  name: "Blue steel",
  accent: "#2563eb",
  secondary: "#14b8a6",
  background: "#020617",
  backgroundSoft: "#0f172a",
  panel: "#0f172a",
  panelStrong: "#111827",
  controlBg: "#020617",
  controlHover: "#172033",
  controlBorder: "#334155",
  text: "#f8fafc",
  muted: "#94a3b8",
  subtle: "#64748b",
  buttonText: "#ffffff",
  mode: "System",
  dense: false
}

export function isHexColor(value: string) {
  return /^#[0-9a-fA-F]{6}$/.test(value)
}

function normalizeHex(value: string, fallback: string) {
  return isHexColor(value) ? value : fallback
}

export function darken(hex: string, amount: number) {
  const normalized = hex.replace("#", "")
  if (normalized.length !== 6) return hex
  const parts = [0, 2, 4].map((start) => Number.parseInt(normalized.slice(start, start + 2), 16))
  const darkened = parts.map((part) => Math.max(0, Math.round(part * (1 - amount))))
  return `#${darkened.map((part) => part.toString(16).padStart(2, "0")).join("")}`
}

export function hexToSoft(hex: string, opacity: number) {
  const normalized = hex.replace("#", "")
  if (normalized.length !== 6) return `rgba(37, 99, 235, ${opacity})`
  const r = Number.parseInt(normalized.slice(0, 2), 16)
  const g = Number.parseInt(normalized.slice(2, 4), 16)
  const b = Number.parseInt(normalized.slice(4, 6), 16)
  return `rgba(${r}, ${g}, ${b}, ${opacity})`
}

export function mixHex(hex: string, target: string, amount: number) {
  const source = normalizeHex(hex, defaultAppTheme.accent).replace("#", "")
  const destination = normalizeHex(target, "#ffffff").replace("#", "")
  const mixed = [0, 2, 4].map((start) => {
    const sourcePart = Number.parseInt(source.slice(start, start + 2), 16)
    const destinationPart = Number.parseInt(destination.slice(start, start + 2), 16)
    return Math.round(sourcePart * (1 - amount) + destinationPart * amount)
  })

  return `#${mixed.map((part) => part.toString(16).padStart(2, "0")).join("")}`
}

export function colorContrast(first: string, second: string) {
  const luminance = (hex: string) => {
    const value = normalizeHex(hex, "#000000").slice(1)
    const channels = [0, 2, 4].map((offset) => {
      const channel = Number.parseInt(value.slice(offset, offset + 2), 16) / 255
      return channel <= 0.04045 ? channel / 12.92 : ((channel + 0.055) / 1.055) ** 2.4
    })
    return channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722
  }
  const a = luminance(first), b = luminance(second)
  return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)
}

export function contrastTextFor(hex: string) {
  return colorContrast(hex, "#ffffff") >= colorContrast(hex, "#000000") ? "#ffffff" : "#000000"
}

// Match the native palette: saved colors describe a theme, appearance belongs to the device.
export function deriveThemePalette(theme: AppTheme, mode: ThemeMode = "Light"): AppTheme {
  const dark = mode === "Dark"
  const tone = normalizeHex(theme.background ?? theme.accent, defaultAppTheme.accent)
  const background = mixHex(tone, dark ? "#080b12" : "#ffffff", dark ? 0.88 : 0.96)
  const panel = mixHex(tone, dark ? "#151d2b" : "#ffffff", dark ? 0.9 : 0.99)
  const panelStrong = mixHex(tone, dark ? "#202b3b" : "#ffffff", dark ? 0.88 : 0.98)
  const accessible = (source: string) => {
    const target = dark ? "#ffffff" : "#000000"
    for (let step = 0; step <= 40; step++) {
      const color = mixHex(source, target, step / 40)
      if ([background, panel, panelStrong].every((surface) => colorContrast(color, surface) >= (theme.name === "High contrast" ? 7 : 4.5))) return color
    }
    return target
  }
  const accent = accessible(normalizeHex(theme.accent, defaultAppTheme.accent))
  return {
    ...theme, mode, accent, secondary: accessible(normalizeHex(theme.secondary, defaultAppTheme.secondary)),
    background, panel, panelStrong,
    backgroundSoft: mixHex(tone, dark ? "#121b29" : "#f1f5f9", 0.9),
    controlBg: panel,
    controlHover: mixHex(accent, dark ? "#243147" : "#ffffff", 0.9),
    controlBorder: mixHex(accent, dark ? "#65748b" : "#b6c2d2", 0.75),
    text: dark ? "#f8fafc" : "#111827", muted: dark ? "#c0cad9" : "#475569",
    subtle: dark ? "#a8b6ca" : "#526077", buttonText: contrastTextFor(accent)
  }
}

export const APP_APPEARANCE_STORAGE_KEY = "inventraker.appearance.v1"
export function readAppearanceMode(): ThemeMode {
  if (typeof window === "undefined") return "System"
  const value = window.localStorage.getItem(APP_APPEARANCE_STORAGE_KEY)
  return value === "Light" || value === "Dark" ? value : "System"
}
export function storeAppearanceMode(mode: ThemeMode) {
  window.localStorage.setItem(APP_APPEARANCE_STORAGE_KEY, mode)
  applyAppTheme(readStoredAppTheme())
  window.dispatchEvent(new CustomEvent(APP_THEME_EVENT))
}

function resolveMode(mode: ThemeMode) {
  if (mode !== "System") return mode
  if (typeof window === "undefined") return "Dark"
  return window.matchMedia("(prefers-color-scheme: light)").matches ? "Light" : "Dark"
}

function coerceTheme(theme: Partial<AppTheme> | undefined, fallback = defaultAppTheme): AppTheme {
  const optionalColor = (value: string | undefined, fallbackValue: string | undefined) =>
    value === undefined ? fallbackValue : normalizeHex(value, fallbackValue ?? defaultAppTheme.accent)

  return {
    name: theme?.name ?? fallback.name,
    accent: normalizeHex(theme?.accent ?? fallback.accent, fallback.accent),
    secondary: normalizeHex(theme?.secondary ?? fallback.secondary, fallback.secondary),
    background: optionalColor(theme?.background, fallback.background),
    backgroundSoft: optionalColor(theme?.backgroundSoft, fallback.backgroundSoft),
    panel: optionalColor(theme?.panel, fallback.panel),
    panelStrong: optionalColor(theme?.panelStrong, fallback.panelStrong),
    controlBg: optionalColor(theme?.controlBg, fallback.controlBg),
    controlHover: optionalColor(theme?.controlHover, fallback.controlHover),
    controlBorder: optionalColor(theme?.controlBorder, fallback.controlBorder),
    text: optionalColor(theme?.text, fallback.text),
    muted: optionalColor(theme?.muted, fallback.muted),
    subtle: optionalColor(theme?.subtle, fallback.subtle),
    buttonText: optionalColor(theme?.buttonText, fallback.buttonText),
    mode: theme?.mode === "Light" || theme?.mode === "Dark" || theme?.mode === "System" ? theme.mode : fallback.mode,
    dense: Boolean(theme?.dense ?? fallback.dense)
  }
}

export function readStoredAppTheme(fallback = defaultAppTheme): AppTheme {
  if (typeof window === "undefined") return fallback

  try {
    const raw = window.localStorage.getItem(APP_THEME_STORAGE_KEY)
    if (!raw) return fallback
    return coerceTheme(JSON.parse(raw) as Partial<AppTheme>, fallback)
  } catch {
    return fallback
  }
}

export function storeAppTheme(theme: AppTheme) {
  if (typeof window === "undefined") return
  window.localStorage.setItem(APP_THEME_STORAGE_KEY, JSON.stringify(coerceTheme(theme)))
}

export function readSavedAppThemes(): AppTheme[] {
  if (typeof window === "undefined") return []

  try {
    const raw = window.localStorage.getItem(APP_SAVED_THEMES_STORAGE_KEY)
    if (!raw) return []
    const parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) return []
    return parsed.map((theme) => coerceTheme(theme as Partial<AppTheme>))
  } catch {
    return []
  }
}

export function storeSavedAppThemes(themes: AppTheme[]) {
  if (typeof window === "undefined") return
  window.localStorage.setItem(APP_SAVED_THEMES_STORAGE_KEY, JSON.stringify(themes.map((theme) => coerceTheme(theme))))
}

export function saveNamedAppTheme(theme: AppTheme) {
  const safeTheme = coerceTheme(theme)
  const existingThemes = readSavedAppThemes()
  const nextThemes = [safeTheme, ...existingThemes.filter((candidate) => candidate.name !== safeTheme.name)].slice(0, 24)
  storeSavedAppThemes(nextThemes)
  return nextThemes
}

export function applyAppTheme(theme: AppTheme) {
  if (typeof document === "undefined") return

  const mode = resolveMode(readAppearanceMode())
  const safeTheme = deriveThemePalette(coerceTheme(theme), mode)
  const root = document.documentElement
  const accent = safeTheme.accent
  const accentStrong = mixHex(accent, safeTheme.buttonText === "#ffffff" ? "#000000" : "#ffffff", 0.12)
  const soft = hexToSoft(safeTheme.accent, mode === "Dark" ? 0.22 : 0.14)

  root.style.setProperty("--app-accent", accent)
  root.style.setProperty("--app-accent-strong", accentStrong)
  root.style.setProperty("--app-accent-soft", soft)
  root.style.setProperty("--app-secondary", safeTheme.secondary)

  if (mode === "Light") {
    root.style.setProperty("--app-bg", safeTheme.background ?? "#f8fafc")
    root.style.setProperty("--app-bg-soft", safeTheme.backgroundSoft ?? mixHex(safeTheme.accent, "#ffffff", 0.9))
    root.style.setProperty("--app-panel", hexToSoft(safeTheme.panel ?? "#ffffff", 0.9))
    root.style.setProperty("--app-panel-strong", hexToSoft(safeTheme.panelStrong ?? safeTheme.panel ?? "#ffffff", 0.98))
    root.style.setProperty("--app-border", safeTheme.controlBorder ?? mixHex(safeTheme.accent, "#cbd5e1", 0.82))
    root.style.setProperty("--app-control-bg", safeTheme.controlBg ?? "#ffffff")
    root.style.setProperty("--app-control-bg-hover", safeTheme.controlHover ?? mixHex(safeTheme.accent, "#ffffff", 0.93))
    root.style.setProperty("--app-control-border", safeTheme.controlBorder ?? mixHex(safeTheme.accent, "#cbd5e1", 0.72))
    root.style.setProperty("--app-control-text", safeTheme.text ?? "#0f172a")
    root.style.setProperty("--app-text", safeTheme.text ?? "#0f172a")
    root.style.setProperty("--app-muted", safeTheme.muted ?? "#475569")
    root.style.setProperty("--app-subtle", safeTheme.subtle ?? "#64748b")
    root.style.setProperty("--app-on-accent", safeTheme.buttonText ?? "#ffffff")
    root.dataset.themeMode = "light"
  } else {
    root.style.setProperty("--app-bg", safeTheme.background ?? darken(safeTheme.accent, 0.91))
    root.style.setProperty("--app-bg-soft", safeTheme.backgroundSoft ?? darken(safeTheme.accent, 0.78))
    root.style.setProperty("--app-panel", hexToSoft(safeTheme.panel ?? "#0f172a", 0.78))
    root.style.setProperty("--app-panel-strong", hexToSoft(safeTheme.panelStrong ?? safeTheme.panel ?? "#0f172a", 0.94))
    root.style.setProperty("--app-border", safeTheme.controlBorder ?? darken(safeTheme.accent, 0.62))
    root.style.setProperty("--app-control-bg", safeTheme.controlBg ?? "rgba(2, 6, 23, 0.72)")
    root.style.setProperty("--app-control-bg-hover", safeTheme.controlHover ?? "rgba(15, 23, 42, 0.92)")
    root.style.setProperty("--app-control-border", safeTheme.controlBorder ?? darken(safeTheme.accent, 0.56))
    root.style.setProperty("--app-control-text", safeTheme.text ?? "#f8fafc")
    root.style.setProperty("--app-text", safeTheme.text ?? "#f8fafc")
    root.style.setProperty("--app-muted", safeTheme.muted ?? "#94a3b8")
    root.style.setProperty("--app-subtle", safeTheme.subtle ?? "#64748b")
    root.style.setProperty("--app-on-accent", safeTheme.buttonText ?? "#ffffff")
    root.dataset.themeMode = "dark"
  }

  root.dataset.themePreference = readAppearanceMode().toLowerCase()
  root.dataset.density = safeTheme.dense ? "compact" : "comfortable"
}

export function applyAndStoreAppTheme(theme: AppTheme) {
  const safeTheme = coerceTheme(theme)
  applyAppTheme(safeTheme)
  storeAppTheme(safeTheme)
  window.dispatchEvent(new CustomEvent(APP_THEME_EVENT, { detail: safeTheme }))
}
