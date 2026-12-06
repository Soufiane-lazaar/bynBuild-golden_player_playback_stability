import { useState } from "react";

const GOLD = "#FFD700";

const features = [
  { t: "Video player", d: "Media3 / ExoPlayer, gestures, PiP, subtitles (SRT · VTT · ASS), audio tracks, A-B repeat, sleep timer, resume." },
  { t: "Music player", d: "Background playback, media notification, Bluetooth controls, queue, equalizer, bass, lyrics, gapless where supported." },
  { t: "Honest HDR & Dolby", d: "Detected vs Supported vs Active. Never labels SDR as Dolby Vision or claims Atmos without proof." },
  { t: "Browser", d: "Tabs, private tabs, bookmarks, history, desktop mode, find in page, download interception." },
  { t: "Download manager", d: "Queue, pause/resume, retry, duplicate detection, storage checks, HTTPS enforcement. No DRM bypass." },
  { t: "Local library", d: "MediaStore + Storage Access Framework, folders, playlists, favorites, rename/delete, hidden folders." },
  { t: "12 languages", d: "EN · AR (RTL) · FR · DE · ES · PT · IT · TR · RU · JA · ZH · HI, switchable instantly." },
  { t: "9 themes", d: "Gold & Black, Midnight, Emerald, Purple, Crimson, Silver, Rose Gold, Ocean, custom accent." },
];

const steps = [
  "Push the project folder to a GitHub repository.",
  "Open Actions → “Build GOLDEN PLAYER APK” (runs on push, or press Run workflow).",
  "When it is green, download the artifact GOLDEN-PLAYER-Android-Release.",
  "Unzip it and install app-release.apk on your phone.",
];

const tree = `pubspec.yaml
.github/workflows/build.yml   ← builds the APK
tools/patch_android.py        ← permissions, services, PiP
native/MainActivity.kt        ← MediaStore, codecs, HDR, PiP
native/res/                   ← icon, splash, notification icon
assets/l10n/*.json            ← 12 languages
lib/
 ├─ app  core  theme  localization  navigation
 ├─ domain  data  services
 └─ features/ home video_player music_player
              browser downloads library search settings
test/                          ← unit tests`;

const limits = [
  "The APK is built by GitHub Actions; it could not be compiled inside this authoring sandbox (no Android SDK). Dart analysis and 13 unit tests pass.",
  "No libVLC. Formats depend on ExoPlayer and the device’s decoders; unsupported files show a clear error.",
  "Dolby Atmos / Dolby Vision “active” cannot be verified by Android apps, so the app reports Detected and Supported only.",
  "Crossfade, virtualizer, HLS/DASH downloads and signed-in downloads are not offered. DRM and paywalls are never bypassed.",
  "Video has no lock-screen notification (music does). Embedded subtitle tracks are not selectable; external files are.",
];

export default function App() {
  const [open, setOpen] = useState(false);
  return (
    <div className="min-h-screen bg-black text-neutral-100" style={{ fontFamily: "ui-sans-serif, system-ui, sans-serif" }}>
      <div
        className="absolute inset-x-0 top-0 h-[480px] pointer-events-none"
        style={{ background: `radial-gradient(60% 80% at 50% 0%, ${GOLD}33, transparent 70%)` }}
      />
      <header className="relative mx-auto flex max-w-5xl items-center justify-between px-6 py-6">
        <div className="flex items-center gap-3">
          <div className="grid h-10 w-10 place-items-center rounded-full" style={{ background: `linear-gradient(135deg, ${GOLD}, #8a6d00)` }}>
            <svg viewBox="0 0 24 24" className="h-6 w-6" fill="#000"><path d="M8 5v14l11-7z" /></svg>
          </div>
          <span className="text-lg font-black tracking-[0.25em]" style={{ color: GOLD }}>GOLDEN PLAYER</span>
        </div>
        <span className="rounded-full border border-white/10 px-3 py-1 text-xs text-neutral-400">Flutter · Android</span>
      </header>

      <main className="relative mx-auto max-w-5xl px-6 pb-24">
        <section className="py-14 text-center">
          <h1 className="text-4xl font-black leading-tight sm:text-6xl">
            Your media. <span style={{ color: GOLD }}>Offline.</span> Honest.
          </h1>
          <p className="mx-auto mt-5 max-w-2xl text-neutral-400">
            A complete Flutter project: video &amp; music player, built-in browser and download manager. No account, no server, no tracking.
            The source is in this folder and builds to an APK with GitHub Actions.
          </p>
          <button
            onClick={() => setOpen(!open)}
            className="mt-8 rounded-full px-7 py-3 text-sm font-bold text-black transition hover:brightness-110"
            style={{ background: GOLD }}
          >
            {open ? "Hide build steps" : "How to get the APK"}
          </button>
          {open && (
            <ol className="mx-auto mt-6 max-w-xl space-y-3 text-left">
              {steps.map((s, i) => (
                <li key={i} className="flex gap-4 rounded-2xl border border-white/10 bg-white/5 p-4 backdrop-blur">
                  <span className="grid h-7 w-7 shrink-0 place-items-center rounded-full text-sm font-black text-black" style={{ background: GOLD }}>{i + 1}</span>
                  <span className="text-sm text-neutral-200">{s}</span>
                </li>
              ))}
            </ol>
          )}
        </section>

        <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {features.map((f) => (
            <div key={f.t} className="rounded-2xl border border-white/10 bg-gradient-to-br from-white/10 to-white/[0.02] p-5 shadow-xl shadow-black/40">
              <div className="mb-3 h-1 w-8 rounded" style={{ background: GOLD }} />
              <h3 className="font-bold">{f.t}</h3>
              <p className="mt-2 text-sm leading-relaxed text-neutral-400">{f.d}</p>
            </div>
          ))}
        </section>

        <section className="mt-14 grid gap-6 lg:grid-cols-2">
          <div className="rounded-2xl border border-white/10 bg-white/5 p-6">
            <h2 className="mb-4 text-sm font-bold uppercase tracking-widest" style={{ color: GOLD }}>Project structure</h2>
            <pre className="overflow-x-auto text-xs leading-relaxed text-neutral-300">{tree}</pre>
          </div>
          <div className="rounded-2xl border border-white/10 bg-white/5 p-6">
            <h2 className="mb-4 text-sm font-bold uppercase tracking-widest" style={{ color: GOLD }}>Honest limitations</h2>
            <ul className="space-y-3 text-sm text-neutral-300">
              {limits.map((l) => (
                <li key={l} className="flex gap-3">
                  <span style={{ color: GOLD }}>◆</span>
                  <span>{l}</span>
                </li>
              ))}
            </ul>
          </div>
        </section>

        <footer className="mt-14 text-center text-xs text-neutral-500">
          GOLDEN PLAYER is not Dolby-certified and ships no Dolby code. See README.md for the full report.
        </footer>
      </main>
    </div>
  );
}
