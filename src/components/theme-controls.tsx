"use client"

import { useEffect, useMemo, useState } from "react"
import { Button, Field, TextInput, ToggleRow } from "@/components/ui"
import { readCloudWorkspacePreferences, writeCloudWorkspacePreferences } from "@/lib/cloud-preferences"
import {
  APP_THEME_EVENT, applyAndStoreAppTheme, defaultAppTheme, deriveThemePalette,
  isHexColor, readSavedAppThemes, readStoredAppTheme, saveNamedAppTheme,
  storeSavedAppThemes, type AppTheme
} from "@/lib/theme"

type ColorField = "accent" | "secondary" | "background"
const colorFields: { field: ColorField; label: string; fallback: string }[] = [
  { field: "accent", label: "Accent color", fallback: "#2563eb" },
  { field: "secondary", label: "Secondary color", fallback: "#14b8a6" },
  { field: "background", label: "Background tone", fallback: "#2563eb" }
]

export function ThemeControls({ defaultAccent = "#2563eb", defaultSecondary = "#14b8a6", defaultMode }: {
  defaultAccent?: string; defaultSecondary?: string; defaultMode?: "Dark" | "Light" | "System"
}) {
  void defaultMode
  const fallback = useMemo<AppTheme>(() => ({ name: "My custom theme", accent: defaultAccent, secondary: defaultSecondary, background: defaultAccent, mode: "System", dense: false }), [defaultAccent, defaultSecondary])
  const [theme, setTheme] = useState(fallback)
  const [drafts, setDrafts] = useState<Partial<Record<ColorField, string>>>({})
  const [savedThemes, setSavedThemes] = useState<AppTheme[]>([])
  const [message, setMessage] = useState("")
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    let active = true
    const sync = () => { setTheme(readStoredAppTheme(fallback)); setSavedThemes(readSavedAppThemes()); setDrafts({}) }
    sync()
    readCloudWorkspacePreferences().then((preferences) => {
      if (!active) return
      if (preferences?.theme) setTheme(preferences.theme)
      if (preferences?.savedThemes) { setSavedThemes(preferences.savedThemes); storeSavedAppThemes(preferences.savedThemes) }
    }).catch(() => {})
    window.addEventListener(APP_THEME_EVENT, sync)
    return () => { active = false; window.removeEventListener(APP_THEME_EVENT, sync) }
  }, [fallback])

  function update(next: Partial<AppTheme>) { setTheme((current) => ({ ...current, ...next, mode: "System" })); setMessage("") }
  function updateColor(field: ColorField, input: string) {
    const value = input.trim()
    const normalized = /^[0-9a-fA-F]{6}$/.test(value) ? `#${value}` : value
    setDrafts((current) => ({ ...current, [field]: input }))
    if (isHexColor(normalized)) update({ [field]: normalized })
  }
  const invalid = Object.values(drafts).some((value) => !isHexColor(value?.startsWith("#") ? value : `#${value}`))
  async function save() {
    if (saving || invalid) return
    setSaving(true)
    const named = { ...theme, name: theme.name?.trim() || "My custom theme", mode: "System" as const }
    const next = saveNamedAppTheme(named)
    setSavedThemes(next)
    applyAndStoreAppTheme(named)
    try {
      const synced = await writeCloudWorkspacePreferences({ theme: named, savedThemes: next })
      setMessage(synced ? `${named.name} saved across your devices.` : `${named.name} saved in this browser. Sign in to sync it.`)
    } catch { setMessage(`${named.name} saved in this browser. Cloud sync is unavailable; try saving again.`) }
    finally { setSaving(false) }
  }
  async function remove(name?: string) {
    const next = savedThemes.filter((saved) => saved.name !== name)
    setSavedThemes(next); storeSavedAppThemes(next)
    const synced = await writeCloudWorkspacePreferences({ savedThemes: next }).catch(() => false)
    setMessage(synced ? "Saved theme removed." : "Removed in this browser; cloud sync is unavailable.")
  }

  return (
    <div className="grid gap-5">
      <Field label="Theme name"><TextInput value={theme.name ?? ""} onChange={(event) => update({ name: event.target.value })} maxLength={60} /></Field>
      <div className="grid gap-4 md:grid-cols-3">
        {colorFields.map(({ field, label, fallback: colorFallback }) => {
          const value = theme[field] ?? colorFallback
          const draft = drafts[field]
          const valid = draft === undefined || isHexColor(draft.startsWith("#") ? draft : `#${draft}`)
          return <Field key={field} label={label}>
            <div className="grid grid-cols-[56px_1fr] gap-2">
              <TextInput aria-label={`${label} picker`} type="color" value={isHexColor(value) ? value : colorFallback} onChange={(event) => { update({ [field]: event.target.value }); setDrafts((current) => ({ ...current, [field]: event.target.value })) }} className="p-1" />
              <TextInput aria-label={`${label} hex`} aria-invalid={!valid} value={draft ?? value} onChange={(event) => updateColor(field, event.target.value)} maxLength={7} />
            </div>
            {!valid ? <p role="alert" className="mt-1 text-sm text-red-600">Use six hex digits, such as #2563eb.</p> : null}
          </Field>
        })}
      </div>
      <p className="text-sm text-[var(--app-muted)]">Choose the colors; surfaces, text, and buttons stay readable in both appearances. Your device’s appearance setting controls which one you use.</p>
      <div className="grid gap-4 md:grid-cols-2">
        {(["Light", "Dark"] as const).map((mode) => {
          const palette = deriveThemePalette(theme, mode)
          return <section key={mode} aria-label={`${mode} theme preview`} className="rounded-xl border p-4" style={{ background: palette.background, color: palette.text, borderColor: palette.controlBorder, colorScheme: mode.toLowerCase() }}>
            <h3 className="font-semibold">{mode} preview</h3>
            <div className="mt-3 rounded-lg border p-4" style={{ background: palette.panel, borderColor: palette.controlBorder }}>
              <p className="font-semibold">Inventory</p><p className="mt-1 text-sm" style={{ color: palette.muted }}>12 items ready for your next shift</p>
              <div className="mt-3 rounded-md border p-2 text-sm" style={{ background: palette.controlBg, borderColor: palette.controlBorder }}>Search inventory…</div>
              <div className="mt-3 flex flex-wrap gap-2">
                <span className="rounded-md px-3 py-2 text-sm font-semibold" style={{ background: palette.accent, color: palette.buttonText }}>Add item</span>
                <span className="rounded-md border px-3 py-2 text-sm font-semibold" style={{ color: palette.secondary, borderColor: palette.controlBorder }}>View details</span>
              </div>
            </div>
          </section>
        })}
      </div>
      <ToggleRow title="Compact layout" description="Use tighter spacing for dashboards and tables." checked={theme.dense} onChange={(event) => update({ dense: event.currentTarget.checked })} />
      <div className="flex flex-wrap gap-2">
        <Button disabled={saving || invalid} onClick={() => void save()}>{saving ? "Saving…" : "Save named theme"}</Button>
        <Button variant="secondary" disabled={saving} onClick={() => { setTheme({ ...defaultAppTheme, mode: "System" }); setDrafts({}); setMessage("Default colors loaded. Save to apply them.") }}>Reset to default colors</Button>
      </div>
      {message ? <p role="status" className="text-sm text-[var(--app-muted)]">{message}</p> : null}
      {savedThemes.length ? <div className="grid gap-2"><h3 className="font-semibold">Saved themes</h3>{savedThemes.map((saved) => <div key={saved.name} className="flex items-center justify-between gap-3 rounded-md border border-[var(--app-border)] p-3">
        <button type="button" className="min-h-11 text-left font-semibold" onClick={() => { setTheme(saved); setDrafts({}); setMessage("Theme loaded into the editor. Save to apply your changes.") }}>{saved.name}</button>
        <Button variant="ghost" onClick={() => void remove(saved.name)}>Delete</Button>
      </div>)}</div> : null}
    </div>
  )
}
