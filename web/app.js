(() => {
  "use strict";

  const PALETTE = [
    "#34d399", "#60a5fa", "#a78bfa", "#fbbf24",
    "#f472b6", "#2dd4bf", "#fb923c", "#818cf8",
    "#4ade80", "#38bdf8", "#f87171", "#c084fc"
  ];

  const AUTH_STORAGE_KEY = "tinytimer.supabase.auth";

  const state = {
    mode: "local", // "local" | "cloud"
    supabaseUrl: "",
    supabaseAnonKey: "",
    auth: null,
    loginMode: "password", // "password" | "magic"
    allSessions: [],
    selectedDate: getLocalDateString(new Date()),
    highlightedSessionId: null,
    groupMode: "site",
    sampleMode: false
  };

  const els = {};

  function init() {
    bindElements();
    readQueryParams();
    els.datePicker.value = state.selectedDate;
    attachEvents();
    bootstrap();
  }

  function bindElements() {
    const ids = [
      "loginScreen", "loginSubtitle",
      "passwordForm", "pwEmail", "pwInput", "pwSignInBtn", "pwSignUpBtn",
      "magicForm", "magicEmail", "sendMagicBtn",
      "toggleAuthModeBtn", "useLocalBtn", "loginNotice", "loginError",
      "appShell", "modeBadge", "prevDayBtn", "nextDayBtn", "datePicker", "todayBtn",
      "refreshBtn", "authBtn", "sampleBanner", "exitSampleBtn",
      "dashboardContent", "heroDateLabel", "heroSummary",
      "kpiTotal", "kpiSessions", "kpiApps", "kpiLongest",
      "stackedBar", "breakdownList", "weekTotalLabel", "weekChart",
      "sessionCountSub", "sessionsList",
      "emptyState", "emptyDateLabel", "previewSampleBtn",
      "accountModal", "closeAccountModal", "signedInEmail", "signOutBtn"
    ];
    ids.forEach((id) => { els[id] = document.getElementById(id); });
  }

  function readQueryParams() {
    const params = new URLSearchParams(window.location.search);
    const date = params.get("date");
    const session = params.get("session");
    if (date && /^\d{4}-\d{2}-\d{2}$/.test(date)) {
      state.selectedDate = date;
    }
    if (session) {
      state.highlightedSessionId = session.toLowerCase();
    }
  }

  function attachEvents() {
    els.prevDayBtn.addEventListener("click", () => shiftDate(-1));
    els.nextDayBtn.addEventListener("click", () => shiftDate(1));
    els.todayBtn.addEventListener("click", () => {
      state.selectedDate = getLocalDateString(new Date());
      state.highlightedSessionId = null;
      syncDateUI();
      render();
    });
    els.datePicker.addEventListener("change", () => {
      if (els.datePicker.value) {
        state.selectedDate = els.datePicker.value;
        state.highlightedSessionId = null;
        render();
      }
    });
    els.refreshBtn.addEventListener("click", () => loadSessions());

    document.querySelectorAll(".seg-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll(".seg-btn").forEach((b) => b.classList.remove("active"));
        btn.classList.add("active");
        state.groupMode = btn.dataset.group;
        render();
      });
    });

    els.previewSampleBtn.addEventListener("click", () => {
      state.sampleMode = true;
      state.allSessions = buildSampleSessions(state.selectedDate);
      render();
    });

    els.exitSampleBtn.addEventListener("click", () => {
      state.sampleMode = false;
      loadSessions();
    });

    // Login actions
    els.passwordForm.addEventListener("submit", handlePasswordSignIn);
    els.pwSignUpBtn.addEventListener("click", handlePasswordSignUp);
    els.magicForm.addEventListener("submit", handleSendMagicLink);
    els.toggleAuthModeBtn.addEventListener("click", toggleLoginMode);
    els.useLocalBtn.addEventListener("click", async () => {
      showDashboardShell();
      state.allSessions = await fetchLocalSessions();
      render();
    });

    // Header auth button
    els.authBtn.addEventListener("click", () => {
      if (state.auth) {
        openAccountModal();
      } else {
        showLoginScreen();
      }
    });
    els.closeAccountModal.addEventListener("click", closeAccountModal);
    els.accountModal.addEventListener("click", (e) => {
      if (e.target === els.accountModal) closeAccountModal();
    });
    els.signOutBtn.addEventListener("click", handleSignOut);
  }

  async function bootstrap() {
    const staticCfg = window.TINY_TIMER_CONFIG || {};
    let supaUrl = (staticCfg.supabaseUrl || "").trim().replace(/\/+$/, "");
    let supaKey = (staticCfg.supabaseAnonKey || "").trim();

    if ((!supaUrl || !supaKey) && isLocalHost()) {
      try {
        const res = await fetch("/api/config", { cache: "no-store" });
        if (res.ok) {
          const localCfg = await res.json();
          if (localCfg.supabaseUrl && localCfg.supabaseAnonKey) {
            supaUrl = String(localCfg.supabaseUrl).trim().replace(/\/+$/, "");
            supaKey = String(localCfg.supabaseAnonKey).trim();
          }
        }
      } catch (_) {}
    }

    if (supaUrl && supaKey) {
      state.mode = "cloud";
      state.supabaseUrl = supaUrl;
      state.supabaseAnonKey = supaKey;
      state.auth = loadStoredAuth();
      els.useLocalBtn.classList.toggle("hidden", !isLocalHost());
      await handleMagicLinkCallback();
      updateAuthUI();
    } else {
      state.mode = "local";
      updateBadge("Local", false);
      showDashboardShell();
    }

    await loadSessions();
  }

  function isLocalHost() {
    return location.hostname === "127.0.0.1" || location.hostname === "localhost";
  }

  function updateBadge(text, isCloud) {
    els.modeBadge.textContent = text;
    els.modeBadge.classList.toggle("cloud", isCloud);
  }

  function showLoginScreen() {
    clearLoginMessages();
    els.appShell.classList.add("hidden");
    els.loginScreen.classList.remove("hidden");
  }

  function showDashboardShell() {
    els.loginScreen.classList.add("hidden");
    els.appShell.classList.remove("hidden");
  }

  function clearLoginMessages() {
    els.loginError.classList.add("hidden");
    els.loginNotice.classList.add("hidden");
  }

  function showLoginError(msg) {
    els.loginNotice.classList.add("hidden");
    els.loginError.textContent = msg;
    els.loginError.classList.remove("hidden");
  }

  function showLoginNotice(msg) {
    els.loginError.classList.add("hidden");
    els.loginNotice.textContent = msg;
    els.loginNotice.classList.remove("hidden");
  }

  function toggleLoginMode() {
    clearLoginMessages();
    state.loginMode = state.loginMode === "password" ? "magic" : "password";
    const isMagic = state.loginMode === "magic";
    els.passwordForm.classList.toggle("hidden", isMagic);
    els.magicForm.classList.toggle("hidden", !isMagic);
    els.toggleAuthModeBtn.textContent = isMagic
      ? "Use password instead"
      : "Email me a magic link instead";
    els.loginSubtitle.textContent = isMagic
      ? "We'll email you a one-click sign-in link."
      : "Access your synced timeline from your Mac or phone.";
  }

  async function handleMagicLinkCallback() {
    const hashStr = window.location.hash.startsWith("#") ? window.location.hash.slice(1) : "";
    const hashParams = new URLSearchParams(hashStr);
    const queryParams = new URLSearchParams(window.location.search);

    const errDesc = hashParams.get("error_description") || queryParams.get("error_description");
    if (errDesc) {
      showLoginScreen();
      showLoginError(errDesc.replace(/\+/g, " "));
      cleanAuthUrlParams();
      return;
    }

    const accessToken = hashParams.get("access_token");
    const refreshToken = hashParams.get("refresh_token");
    if (!accessToken || !refreshToken) return;

    const expiresIn = Number(hashParams.get("expires_in") || "3600");
    cleanAuthUrlParams();

    try {
      const userRes = await fetch(`${state.supabaseUrl}/auth/v1/user`, {
        headers: {
          apikey: state.supabaseAnonKey,
          Authorization: `Bearer ${accessToken}`
        }
      });
      if (!userRes.ok) throw new Error("Could not load your account details.");
      const user = await userRes.json();
      saveStoredAuth({
        access_token: accessToken,
        refresh_token: refreshToken,
        user,
        expires_at: Date.now() + (expiresIn - 60) * 1000
      });
    } catch (err) {
      showLoginScreen();
      showLoginError(err.message);
    }
  }

  function cleanAuthUrlParams() {
    const url = new URL(window.location.href);
    url.hash = "";
    url.searchParams.delete("error");
    url.searchParams.delete("error_description");
    url.searchParams.delete("error_code");
    window.history.replaceState({}, document.title, url.toString());
  }

  async function handlePasswordSignIn(e) {
    e.preventDefault();
    clearLoginMessages();
    const email = els.pwEmail.value.trim();
    const password = els.pwInput.value;
    if (!email || !password) return;

    els.pwSignInBtn.disabled = true;
    els.pwSignInBtn.textContent = "Signing in…";
    try {
      const res = await fetch(`${state.supabaseUrl}/auth/v1/token?grant_type=password`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          apikey: state.supabaseAnonKey
        },
        body: JSON.stringify({ email, password })
      });
      const json = await res.json().catch(() => ({}));
      if (!res.ok || !json.access_token) {
        throw new Error(json.error_description || json.msg || json.message || "Invalid email or password.");
      }
      saveStoredAuth({
        access_token: json.access_token,
        refresh_token: json.refresh_token,
        user: json.user,
        expires_at: Date.now() + ((json.expires_in || 3600) - 60) * 1000
      });
      updateAuthUI();
      await loadSessions();
    } catch (err) {
      showLoginError(err.message);
    } finally {
      els.pwSignInBtn.disabled = false;
      els.pwSignInBtn.textContent = "Sign In";
    }
  }

  async function handlePasswordSignUp() {
    clearLoginMessages();
    const email = els.pwEmail.value.trim();
    const password = els.pwInput.value;
    if (!email || password.length < 6) {
      showLoginError("Enter your email and a password (6+ characters).");
      return;
    }

    els.pwSignUpBtn.disabled = true;
    try {
      const res = await fetch(`${state.supabaseUrl}/auth/v1/signup`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          apikey: state.supabaseAnonKey
        },
        body: JSON.stringify({ email, password })
      });
      const json = await res.json().catch(() => ({}));
      if (!res.ok) {
        throw new Error(json.error_description || json.msg || json.message || "Could not create account.");
      }
      if (json.access_token) {
        saveStoredAuth({
          access_token: json.access_token,
          refresh_token: json.refresh_token,
          user: json.user,
          expires_at: Date.now() + ((json.expires_in || 3600) - 60) * 1000
        });
        updateAuthUI();
        await loadSessions();
      } else {
        showLoginNotice("Account created! Check your email to confirm, then click Sign In.");
      }
    } catch (err) {
      showLoginError(err.message);
    } finally {
      els.pwSignUpBtn.disabled = false;
    }
  }

  async function handleSendMagicLink(e) {
    e.preventDefault();
    clearLoginMessages();
    const email = els.magicEmail.value.trim();
    if (!email) return;

    els.sendMagicBtn.disabled = true;
    els.sendMagicBtn.textContent = "Sending…";
    try {
      const redirectTo = encodeURIComponent(`${window.location.origin}${window.location.pathname}`);
      const res = await fetch(`${state.supabaseUrl}/auth/v1/otp?redirect_to=${redirectTo}`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          apikey: state.supabaseAnonKey
        },
        body: JSON.stringify({ email, create_user: true })
      });
      if (!res.ok) {
        const json = await res.json().catch(() => ({}));
        const raw = json.error_description || json.msg || json.message || "Could not send login link.";
        if (raw.toLowerCase().includes("rate limit")) {
          throw new Error("Email rate limit reached (Supabase free tier allows only ~2–4 emails/hr). Use password sign-in above or try again later.");
        }
        throw new Error(raw);
      }
      showLoginNotice(`Login link sent to ${email}. Check your inbox and click it!`);
    } catch (err) {
      showLoginError(err.message);
    } finally {
      els.sendMagicBtn.disabled = false;
      els.sendMagicBtn.textContent = "Send login link";
    }
  }

  async function loadSessions() {
    state.sampleMode = false;

    if (state.mode === "cloud") {
      if (state.auth) {
        showDashboardShell();
        try {
          await ensureFreshToken();
          state.allSessions = await fetchCloudSessions();
          updateBadge("Cloud", true);
        } catch (err) {
          console.error(err);
          if (isLocalHost()) {
            state.allSessions = await fetchLocalSessions();
            updateBadge("Local", false);
          } else {
            showLoginScreen();
            return;
          }
        }
      } else if (isLocalHost()) {
        // On the user's own Mac right after hitting End, show their local sessions immediately
        // instead of forcing a redundant browser login!
        showDashboardShell();
        state.allSessions = await fetchLocalSessions();
        updateBadge("Mac Local", false);
      } else {
        state.allSessions = [];
        showLoginScreen();
        return;
      }
    } else {
      showDashboardShell();
      state.allSessions = await fetchLocalSessions();
      updateBadge("Local", false);
    }

    render();
  }

  async function fetchLocalSessions() {
    try {
      const res = await fetch("/api/sessions", { cache: "no-store" });
      if (!res.ok) return [];
      const data = await res.json();
      return Array.isArray(data) ? data : [];
    } catch (_) {
      return [];
    }
  }

  async function fetchCloudSessions() {
    const headers = {
      apikey: state.supabaseAnonKey,
      Authorization: `Bearer ${state.auth.access_token}`
    };

    const [sessionsRes, segmentsRes] = await Promise.all([
      fetch(`${state.supabaseUrl}/rest/v1/sessions?select=*&order=started_at.desc&limit=300`, { headers }),
      fetch(`${state.supabaseUrl}/rest/v1/activity_segments?select=*&order=started_at.asc&limit=5000`, { headers })
    ]);

    if (!sessionsRes.ok) {
      throw new Error("Could not fetch sessions from Supabase.");
    }
    const sessions = await sessionsRes.json();
    const segments = segmentsRes.ok ? await segmentsRes.json() : [];

    const bySession = new Map();
    for (const seg of segments) {
      if (!bySession.has(seg.session_id)) bySession.set(seg.session_id, []);
      bySession.get(seg.session_id).push(seg);
    }

    return sessions.map((s) => ({
      ...s,
      segments: bySession.get(s.id) || []
    }));
  }

  async function deleteSession(sessionId) {
    if (state.sampleMode) {
      state.allSessions = state.allSessions.filter((s) => s.id !== sessionId);
      render();
      return;
    }

    if (!confirm("Delete this session?")) return;

    if (state.mode === "cloud" && state.auth) {
      try {
        await ensureFreshToken();
        await fetch(`${state.supabaseUrl}/rest/v1/sessions?id=eq.${encodeURIComponent(sessionId)}`, {
          method: "DELETE",
          headers: {
            apikey: state.supabaseAnonKey,
            Authorization: `Bearer ${state.auth.access_token}`
          }
        });
      } catch (err) {
        console.error(err);
      }
    } else if (isLocalHost()) {
      await fetch(`/api/sessions/${encodeURIComponent(sessionId)}`, { method: "DELETE" });
    }

    state.allSessions = state.allSessions.filter((s) => s.id !== sessionId);
    render();
  }

  function loadStoredAuth() {
    try {
      const raw = localStorage.getItem(AUTH_STORAGE_KEY);
      return raw ? JSON.parse(raw) : null;
    } catch (_) {
      return null;
    }
  }

  function saveStoredAuth(auth) {
    state.auth = auth;
    if (auth) {
      localStorage.setItem(AUTH_STORAGE_KEY, JSON.stringify(auth));
    } else {
      localStorage.removeItem(AUTH_STORAGE_KEY);
    }
    updateAuthUI();
  }

  async function ensureFreshToken() {
    if (!state.auth) return;
    if (Date.now() < (state.auth.expires_at || 0)) return;
    const res = await fetch(`${state.supabaseUrl}/auth/v1/token?grant_type=refresh_token`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        apikey: state.supabaseAnonKey
      },
      body: JSON.stringify({ refresh_token: state.auth.refresh_token })
    });
    if (!res.ok) {
      saveStoredAuth(null);
      throw new Error("Session expired");
    }
    const json = await res.json();
    saveStoredAuth({
      access_token: json.access_token,
      refresh_token: json.refresh_token,
      user: json.user,
      expires_at: Date.now() + ((json.expires_in || 3600) - 60) * 1000
    });
  }

  function updateAuthUI() {
    if (state.mode !== "cloud") {
      els.authBtn.classList.add("hidden");
      showDashboardShell();
      return;
    }
    els.authBtn.classList.remove("hidden");
    if (state.auth) {
      els.authBtn.textContent = state.auth.user?.email?.split("@")[0] || "Account";
      updateBadge("Cloud", true);
      showDashboardShell();
    } else {
      els.authBtn.textContent = "Sign In";
      if (!isLocalHost()) {
        showLoginScreen();
      }
    }
  }

  function openAccountModal() {
    els.signedInEmail.textContent = state.auth?.user?.email || "";
    els.accountModal.classList.remove("hidden");
  }

  function closeAccountModal() {
    els.accountModal.classList.add("hidden");
  }

  async function handleSignOut() {
    closeAccountModal();
    saveStoredAuth(null);
    state.allSessions = [];
    if (isLocalHost()) {
      await loadSessions();
    } else {
      showLoginScreen();
    }
  }

  // MARK: - Rendering

  function render() {
    els.sampleBanner.classList.toggle("hidden", !state.sampleMode);

    const daySessions = state.allSessions
      .filter((s) => s.session_date === state.selectedDate)
      .sort((a, b) => new Date(b.started_at) - new Date(a.started_at));

    const dateLabel = formatFriendlyDate(state.selectedDate);
    els.heroDateLabel.textContent = dateLabel;
    els.emptyDateLabel.textContent = dateLabel;

    if (daySessions.length === 0) {
      els.dashboardContent.classList.add("hidden");
      els.emptyState.classList.remove("hidden");
      return;
    }

    els.emptyState.classList.add("hidden");
    els.dashboardContent.classList.remove("hidden");

    const totalSec = daySessions.reduce((acc, s) => acc + (s.total_seconds || 0), 0);
    const allSegments = daySessions.flatMap((s) => s.segments || []);
    const groupedSite = aggregateSegments(allSegments, "site");
    const groupedActive = aggregateSegments(allSegments, state.groupMode);
    const longestStretch = allSegments.reduce((m, seg) => Math.max(m, seg.duration_seconds || 0), 0);

    const colorMap = new Map();
    groupedSite.forEach((item, idx) => {
      colorMap.set(item.key, PALETTE[idx % PALETTE.length]);
    });

    els.kpiTotal.textContent = formatClock(totalSec);
    els.kpiSessions.textContent = String(daySessions.length);
    els.kpiApps.textContent = String(groupedSite.length);
    els.kpiLongest.textContent = formatShortDuration(longestStretch);

    els.heroSummary.innerHTML = buildHeroSummary(dateLabel, totalSec, groupedSite);
    renderBreakdown(groupedActive, colorMap);
    renderWeekChart();
    renderSessions(daySessions, colorMap);
  }

  function buildHeroSummary(dateLabel, totalSec, groupedSite) {
    const prefix = dateLabel === "Today" ? "Today you spent" : "You spent";
    if (groupedSite.length === 0) {
      return `${prefix} <strong>${formatShortDuration(totalSec)}</strong> focused across your session${totalSec > 0 ? "" : "s"}.`;
    }
    const top = groupedSite.slice(0, 4);
    const parts = top.map((item) => {
      return `<strong>${formatShortDuration(item.seconds)}</strong> on <span class="pill-token">${escapeHtml(item.key)}</span>`;
    });
    let breakdownPhrase = "";
    if (parts.length === 1) {
      breakdownPhrase = parts[0];
    } else if (parts.length === 2) {
      breakdownPhrase = `${parts[0]} and ${parts[1]}`;
    } else {
      breakdownPhrase = `${parts.slice(0, -1).join(", ")}, and ${parts[parts.length - 1]}`;
    }
    const remainder = groupedSite.length - top.length;
    const extra = remainder > 0 ? ` (+${remainder} more)` : "";
    return `${prefix} <strong>${formatShortDuration(totalSec)}</strong> — ${breakdownPhrase}${extra}.`;
  }

  function renderBreakdown(items, colorMap) {
    const segTotal = items.reduce((sum, i) => sum + i.seconds, 0);
    if (items.length === 0 || segTotal === 0) {
      els.stackedBar.innerHTML = "";
      els.breakdownList.innerHTML = `<p style="font-size:13px;color:var(--text-muted)">No app/tab breakdown recorded for this session yet.</p>`;
      return;
    }

    els.stackedBar.innerHTML = items.map((item, idx) => {
      const pct = (item.seconds / segTotal) * 100;
      const color = colorMap.get(item.groupKey) || PALETTE[idx % PALETTE.length];
      return `<div class="stacked-seg" style="width:${pct.toFixed(2)}%;background:${color}" title="${escapeHtml(item.key)} — ${formatShortDuration(item.seconds)}"></div>`;
    }).join("");

    els.breakdownList.innerHTML = items.map((item, idx) => {
      const pct = (item.seconds / segTotal) * 100;
      const color = colorMap.get(item.groupKey) || PALETTE[idx % PALETTE.length];
      return `
        <div class="breakdown-row">
          <div class="breakdown-top">
            <div class="breakdown-name" title="${escapeHtml(item.key)}">
              <span class="swatch" style="background:${color}"></span>
              <span class="label-text">${escapeHtml(item.key)}</span>
            </div>
            <div class="breakdown-meta">
              ${formatShortDuration(item.seconds)}
              <span class="pct">${Math.round(pct)}%</span>
            </div>
          </div>
          <div class="bar-track">
            <div class="bar-fill" style="width:${pct.toFixed(2)}%;background:${color}"></div>
          </div>
        </div>
      `;
    }).join("");
  }

  function renderWeekChart() {
    const days = [];
    const anchor = parseLocalDate(state.selectedDate);
    for (let i = 6; i >= 0; i--) {
      const d = new Date(anchor);
      d.setDate(anchor.getDate() - i);
      const iso = getLocalDateString(d);
      const secs = state.allSessions
        .filter((s) => s.session_date === iso)
        .reduce((sum, s) => sum + (s.total_seconds || 0), 0);
      days.push({
        iso,
        shortDay: d.toLocaleDateString(undefined, { weekday: "short" }).slice(0, 2),
        secs
      });
    }

    const weekTotal = days.reduce((s, d) => s + d.secs, 0);
    const maxSec = Math.max(60, ...days.map((d) => d.secs));
    els.weekTotalLabel.textContent = `${formatShortDuration(weekTotal)} total`;

    els.weekChart.innerHTML = days.map((d) => {
      const h = d.secs > 0 ? Math.max(6, Math.round((d.secs / maxSec) * 100)) : 0;
      const active = d.iso === state.selectedDate ? "active" : "";
      const mins = d.secs > 0 ? formatCompact(d.secs) : "—";
      return `
        <div class="week-col ${active}" data-date="${d.iso}" title="${d.iso}: ${formatShortDuration(d.secs)}">
          <div class="week-bar-wrap">
            <div class="week-bar" style="height:${h}%"></div>
          </div>
          <span class="week-day">${d.shortDay}</span>
          <span class="week-mins">${mins}</span>
        </div>
      `;
    }).join("");

    els.weekChart.querySelectorAll(".week-col").forEach((col) => {
      col.addEventListener("click", () => {
        state.selectedDate = col.dataset.date;
        state.highlightedSessionId = null;
        syncDateUI();
        render();
      });
    });
  }

  function renderSessions(daySessions, colorMap) {
    els.sessionCountSub.textContent = `${daySessions.length} session${daySessions.length === 1 ? "" : "s"}`;
    els.sessionsList.innerHTML = daySessions.map((s) => {
      const segs = s.segments || [];
      const segTotal = segs.reduce((sum, seg) => sum + (seg.duration_seconds || 0), 0) || s.total_seconds || 1;
      const isHighlighted = state.highlightedSessionId && s.id.toLowerCase() === state.highlightedSessionId;
      const grouped = aggregateSegments(segs, "site").slice(0, 3);

      const stripHtml = segs.length > 0
        ? segs.map((seg) => {
            const key = seg.domain || seg.app_name;
            const color = colorMap.get(key) || PALETTE[0];
            const w = ((seg.duration_seconds || 0) / segTotal) * 100;
            return `<div style="width:${Math.max(1, w).toFixed(2)}%;background:${color}" title="${escapeHtml(seg.label)} (${formatShortDuration(seg.duration_seconds)})"></div>`;
          }).join("")
        : `<div style="width:100%;background:rgba(255,255,255,0.12)"></div>`;

      const tagsHtml = grouped.map((g) => `<span class="session-tag">${escapeHtml(g.key)} · ${formatShortDuration(g.seconds)}</span>`).join("");

      return `
        <div class="session-card ${isHighlighted ? "highlighted" : ""}">
          <div class="session-top">
            <span class="session-range">${formatTime(s.started_at)} – ${formatTime(s.ended_at)}</span>
            <div class="session-actions">
              <span class="session-dur">${formatClock(s.total_seconds)}</span>
              <button class="del-btn" data-delete-id="${escapeHtml(s.id)}" title="Delete session">×</button>
            </div>
          </div>
          <div class="session-strip">${stripHtml}</div>
          <div class="session-tags">${tagsHtml}</div>
        </div>
      `;
    }).join("");

    els.sessionsList.querySelectorAll("[data-delete-id]").forEach((btn) => {
      btn.addEventListener("click", () => deleteSession(btn.dataset.deleteId));
    });
  }

  function aggregateSegments(segments, mode) {
    const map = new Map();
    for (const seg of segments) {
      const secs = seg.duration_seconds || 0;
      if (secs <= 0) continue;
      const groupKey = seg.domain || seg.app_name || "Unknown";
      const key = mode === "exact" ? (seg.label || groupKey) : groupKey;
      const existing = map.get(key);
      if (existing) {
        existing.seconds += secs;
      } else {
        map.set(key, { key, groupKey, seconds: secs });
      }
    }
    return Array.from(map.values()).sort((a, b) => b.seconds - a.seconds);
  }

  function shiftDate(deltaDays) {
    const d = parseLocalDate(state.selectedDate);
    d.setDate(d.getDate() + deltaDays);
    state.selectedDate = getLocalDateString(d);
    state.highlightedSessionId = null;
    syncDateUI();
    render();
  }

  function syncDateUI() {
    els.datePicker.value = state.selectedDate;
  }

  function getLocalDateString(date) {
    const y = date.getFullYear();
    const m = String(date.getMonth() + 1).padStart(2, "0");
    const d = String(date.getDate()).padStart(2, "0");
    return `${y}-${m}-${d}`;
  }

  function parseLocalDate(isoDate) {
    const [y, m, d] = isoDate.split("-").map(Number);
    return new Date(y, m - 1, d);
  }

  function formatFriendlyDate(isoDate) {
    const today = getLocalDateString(new Date());
    const yest = new Date();
    yest.setDate(yest.getDate() - 1);
    if (isoDate === today) return "Today";
    if (isoDate === getLocalDateString(yest)) return "Yesterday";
    const d = parseLocalDate(isoDate);
    return d.toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric", year: "numeric" });
  }

  function formatClock(totalSeconds) {
    const clamped = Math.max(0, Math.floor(totalSeconds || 0));
    const h = String(Math.floor(clamped / 3600)).padStart(2, "0");
    const m = String(Math.floor((clamped % 3600) / 60)).padStart(2, "0");
    const s = String(clamped % 60).padStart(2, "0");
    return `${h}:${m}:${s}`;
  }

  function formatShortDuration(totalSeconds) {
    const sec = Math.max(0, Math.round(totalSeconds || 0));
    if (sec < 60) return `${sec}s`;
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    if (h === 0) return `${m}m`;
    if (m === 0) return `${h}h`;
    return `${h}h ${m}m`;
  }

  function formatCompact(totalSeconds) {
    const sec = Math.max(0, Math.round(totalSeconds || 0));
    if (sec < 60) return `${sec}s`;
    const h = Math.floor(sec / 3600);
    const m = Math.floor((sec % 3600) / 60);
    return h > 0 ? `${h}h${m > 0 ? m : ""}` : `${m}m`;
  }

  function formatTime(isoString) {
    const d = new Date(isoString);
    return d.toLocaleTimeString(undefined, { hour: "2-digit", minute: "2-digit" });
  }

  function escapeHtml(text) {
    return String(text ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function buildSampleSessions(dateStr) {
    const base = parseLocalDate(dateStr);
    const makeTime = (h, m) => new Date(base.getFullYear(), base.getMonth(), base.getDate(), h, m, 0).toISOString();
    const prevDate = (daysAgo) => {
      const d = new Date(base);
      d.setDate(base.getDate() - daysAgo);
      return getLocalDateString(d);
    };

    return [
      {
        id: "sample-1",
        session_date: dateStr,
        started_at: makeTime(9, 30),
        ended_at: makeTime(10, 48),
        total_seconds: 4680,
        segments: [
          { app_name: "Visual Studio Code", domain: null, tab_title: null, label: "Visual Studio Code", started_at: makeTime(9, 30), ended_at: makeTime(10, 2), duration_seconds: 1920 },
          { app_name: "Google Chrome", domain: "github.com", tab_title: "productivity_timer · Pull Requests", label: "github.com · productivity_timer · Pull Requests", started_at: makeTime(10, 2), ended_at: makeTime(10, 24), duration_seconds: 1320 },
          { app_name: "Google Chrome", domain: "supabase.com", tab_title: "SQL Editor", label: "supabase.com · SQL Editor", started_at: makeTime(10, 24), ended_at: makeTime(10, 39), duration_seconds: 900 },
          { app_name: "Google Chrome", domain: "youtube.com", tab_title: "Lo-fi focus mix", label: "youtube.com · Lo-fi focus mix", started_at: makeTime(10, 39), ended_at: makeTime(10, 48), duration_seconds: 540 }
        ]
      },
      {
        id: "sample-2",
        session_date: dateStr,
        started_at: makeTime(11, 15),
        ended_at: makeTime(11, 45),
        total_seconds: 1800,
        segments: [
          { app_name: "Terminal", domain: null, tab_title: null, label: "Terminal", started_at: makeTime(11, 15), ended_at: makeTime(11, 31), duration_seconds: 960 },
          { app_name: "Google Chrome", domain: "vercel.com", tab_title: "Deployments", label: "vercel.com · Deployments", started_at: makeTime(11, 31), ended_at: makeTime(11, 45), duration_seconds: 840 }
        ]
      },
      { id: "sample-prev-1", session_date: prevDate(1), started_at: makeTime(10, 0), ended_at: makeTime(11, 20), total_seconds: 4800, segments: [] },
      { id: "sample-prev-2", session_date: prevDate(2), started_at: makeTime(14, 0), ended_at: makeTime(14, 52), total_seconds: 3120, segments: [] },
      { id: "sample-prev-3", session_date: prevDate(4), started_at: makeTime(15, 0), ended_at: makeTime(16, 40), total_seconds: 6000, segments: [] }
    ];
  }

  document.addEventListener("DOMContentLoaded", init);
})();
