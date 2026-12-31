# TinyTimer

A dead-simple, dark frosted-glass floating timer pill for macOS (`00:00:00`) that stays on top of everything (including full-screen apps), tracks which apps and browser tabs you spend time in, and opens your daily dashboard the second you hit **End**.

Works locally **out of the box** and syncs across your Mac and phone with **Supabase + Vercel/Netlify**.

## What's inside

- **`TinyTimer.app`** (`macos/`): Native SwiftUI/AppKit floating capsule (`00:00:00`, Play/Pause, End, `⋯` menu). Drag anywhere, always-on-top across all Spaces & full-screen apps, never auto-pauses when idle.
- **`web/`**: Responsive dark dashboard (desktop + mobile) with natural-language daily overview (*"Today you spent 1h 18m — 32m on Visual Studio Code, 22m on github.com…"*), **App / Site** vs. **Exact Tab** breakdown, 7-day bar chart, and session timeline strips.
- **`supabase/schema.sql`**: Postgres schema with Row Level Security (`sessions` and `activity_segments`).

## 1. Build & Run on Mac (works immediately)

```bash
chmod +x macos/build.sh
./macos/build.sh
open TinyTimer.app
```

- Click **Play** to start (`00:00:00`).
- macOS may ask once for Automation permission so TinyTimer can read the active Chrome/Safari tab domain & title.
- Click **Pause** to pause (paused time is excluded from activity tracking).
- Click **End** to reset back to `00:00:00` and automatically open today's dashboard in your browser.
- A tiny timer icon also lives in your macOS menu bar to show/hide the pill, reset its position, open the dashboard, or quit.

All local sessions are saved to `~/Library/Application Support/TinyTimer/sessions.json`.

## 2. Enable Cloud Sync (Supabase)

1. Create a free project at [supabase.com](https://supabase.com).
2. Open **SQL Editor**, paste the contents of `supabase/schema.sql`, and click **Run**.
3. Go to **Project Settings → API** and copy your **Project URL** and **anon public key**.
4. Click `⋯` on the TinyTimer floating pill → **Cloud**, paste the URL & anon key, click **Save Settings**, and sign up / sign in with your email and password.
   - Any previously saved local sessions automatically queue and upload to Supabase!

## 3. Deploy the Dashboard for Your Phone (Vercel or Netlify)

1. Add your Supabase URL and anon key to `web/config.js`:
   ```js
   window.TINY_TIMER_CONFIG = {
     supabaseUrl: "https://YOUR_PROJECT.supabase.co",
     supabaseAnonKey: "YOUR_ANON_KEY"
   };
   ```
2. Deploy the `web/` folder to **Vercel** or **Netlify** (no build step needed — publish directory is `web/`).
3. Paste your deployed URL into **TinyTimer → `⋯` → Cloud → Web Dashboard URL** and click **Save Settings**.
   - Now hitting **End** on your Mac automatically opens your live cloud dashboard!
   - Open the same URL on your phone and sign in to view your days from anywhere.

## Notes

- **Supported browsers for domain + tab title tracking**: Google Chrome, Safari, Arc, Brave, Microsoft Edge, Vivaldi, and Opera. Other apps are tracked by app name (e.g. `Visual Studio Code`, `Terminal`, `Figma`).
- **Privacy**: Local session data stays in `~/Library/Application Support/TinyTimer/`. In Supabase, Row Level Security guarantees only your authenticated user can access your rows.
