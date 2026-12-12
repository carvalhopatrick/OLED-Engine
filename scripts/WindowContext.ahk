; ==============================================================================
; WindowContext.ahk  -  What is on each monitor right now: window classification, video / media / game detection, drag detection, exclusions
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (35):
;   IsExcludedProcessRunning, IsInGameOrFullscreenSession, GetForegroundWindowSnapshot,
;   IsShellWindowClass, IsWindowBigOnMonitor, GetMonitorOwnerWindows, CtxPriority,
;   ClassifyBrowserContext, ClassifyWindowContext, GetAllMonitorContexts, GetMonitorContextInfo,
;   GetMonitorContext, GetPrimaryContext, GetExtraContext, MonCtxSummary, IsMediaActivelyPlaying,
;   IsDisplayRequestedByApp, IsScriptWindowDrag, IsWindowDragActive, GetMoviePlayingMonitorsCached,
;   IsMediaActivelyPlayingRaw, QueryGsmtcPlaybackState, QueryGsmtcPlaybackStateRaw,
;   IsSilentMediaPlayerActive, HasActiveAudioSession, IsWindowFullscreenOnMonitor,
;   IsWindowMaximizedOnMonitor, GetPlayerStatusText, IsWindowExplicitlyPaused, GetWindowMonitorIndex,
;   IsKnownVideoTabTitle, IsWindowCoveredOnMonitor, GetMoviePlayingMonitors, IsCompGameRunning,
;   IsCompGameOnMonitor
; ==============================================================================

IsExcludedProcessRunning() {
    global cachedExcludedRunning, lastExcludedCheckTick, Excluded_Processes, LiveStatusFast, Never_Dim_On_Share
    if PresetNeverDimActive() {
        return true
    }
    if (Excluded_Processes.Length = 0 && !Never_Dim_On_Share) {    ; [share-never-dim] an empty list no longer skips the screen-share check
        return false
    }

    if (A_TickCount - lastExcludedCheckTick < (LiveStatusFast ? 500 : 1000)) {    ; [live-fast] shorter while the Live Status is on screen
        return cachedExcludedRunning
    }
    if IsScriptWindowDrag() {    ; [smooth-2] keep the last answer while the Settings window is being dragged
        return cachedExcludedRunning
    }
    lastExcludedCheckTick := A_TickCount

    cachedExcludedRunning := NeverDim.Evaluate() ? true : false
    return cachedExcludedRunning
}

IsInGameOrFullscreenSession() {
    ctx := GetPrimaryContext()
    if (ctx = "comp_game" || ctx = "normal_game" || IsCompGameRunning()) {
        return true
    }
    fgHwnd := DllCall("GetForegroundWindow", "Ptr")
    if (fgHwnd && fgHwnd != A_ScriptHwnd) {
        Loop GetDetectedMonitorCount() {
            if IsWindowFullscreenOnMonitor(fgHwnd, A_Index) {
                return true
            }
        }
    }
    return false
}

GetForegroundWindowSnapshot() {
    fgHwnd := DllCall("GetForegroundWindow", "Ptr")
    if !fgHwnd {
        return { hwnd: 0, class: "", exe: "", pid: 0, title: "", valid: false }
    }
    fgClass := ""
    fgExe   := ""
    fgPid   := 0
    fgTitle := ""
    try fgClass := WinGetClass("ahk_id " fgHwnd)
    try fgExe   := WinGetProcessName("ahk_id " fgHwnd)
    try fgPid   := WinGetPID("ahk_id " fgHwnd)
    try fgTitle := WinGetTitle("ahk_id " fgHwnd)

    if (fgClass = "" || fgClass = "Progman" || fgClass = "WorkerW" || fgClass = "Shell_TrayWnd" || fgClass = "Shell_SecondaryTrayWnd") {
        return { hwnd: fgHwnd, class: fgClass, exe: fgExe, pid: fgPid, title: fgTitle, valid: false }
    }
    return { hwnd: fgHwnd, class: fgClass, exe: fgExe, pid: fgPid, title: fgTitle, valid: true }
}

; ------------------------------------------------------------------------------
; PER-MONITOR ACTIVITY DETECTION
; Every monitor now looks at ITS OWN top window instead of sharing the foreground window.
; ------------------------------------------------------------------------------
IsShellWindowClass(cls) {
    return (cls = "" || cls = "Progman" || cls = "WorkerW" || cls = "Shell_TrayWnd" || cls = "Shell_SecondaryTrayWnd")
}

IsWindowBigOnMonitor(hwnd, monIdx) {
    try {
        MonitorGet(monIdx, &ml, &mt, &mr, &mb)
        WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
        return (ww * wh) >= ((mr - ml) * (mb - mt) * 0.10)
    }
    return false
}

; Returns Map(monIdx -> [window snapshots]) with the visible stack on each monitor, from the top down to (and including)
; the first maximized / fullscreen window. Looking at the whole visible stack (not only the single top window) means an
; overlay, a helper window or a player's separate video window can no longer hide a paused video.
GetMonitorOwnerWindows(fgSnap, monCount) {
    stacks := Map()
    done   := Map()
    seen   := Map()
    ownPid := DllCall("GetCurrentProcessId", "UInt")

    AddWin(mi, w) {
        if !stacks.Has(mi) {
            stacks[mi] := []
        }
        stacks[mi].Push(w)
        seen[w.hwnd] := true
        try {
            if (WinGetMinMax("ahk_id " w.hwnd) = 1 || IsWindowFullscreenOnMonitor(w.hwnd, mi)) {
                done[mi] := true
            }
        }
    }

    if (IsObject(fgSnap) && fgSnap.valid && fgSnap.pid != ownPid) {
        fm := GetWindowMonitorIndex(fgSnap.hwnd)
        if (fm > 0) {
            AddWin(fm, { hwnd: fgSnap.hwnd, class: fgSnap.class, exe: fgSnap.exe, pid: fgSnap.pid, title: fgSnap.title, valid: true, isFg: true })
        }
    }

    hwnd  := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    steps := 0
    while (hwnd && done.Count < monCount && steps < 300) {
        steps += 1
        try {
            if (!seen.Has(hwnd) && DllCall("IsWindowVisible", "Ptr", hwnd, "Int") && !DllCall("IsIconic", "Ptr", hwnd, "Int")) {
                cloaked := 0
                DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
                exStyle := DllCall("GetWindowLongPtr", "Ptr", hwnd, "Int", -20, "Ptr")
                if (!cloaked && !(exStyle & 0x80) && !(exStyle & 0x20) && !(exStyle & 0x08000000)) {
                    mi := GetWindowMonitorIndex(hwnd)
                    if (mi > 0 && !done.Has(mi) && (!stacks.Has(mi) || stacks[mi].Length < 6)) {
                        pid := WinGetPID("ahk_id " hwnd)
                        cls := WinGetClass("ahk_id " hwnd)
                        if (pid != ownPid && !IsShellWindowClass(cls) && IsWindowBigOnMonitor(hwnd, mi)) {
                            AddWin(mi, { hwnd: hwnd, class: cls, exe: WinGetProcessName("ahk_id " hwnd), pid: pid, title: WinGetTitle("ahk_id " hwnd), valid: true, isFg: false })
                        }
                    }
                }
            }
        }
        hwnd := DllCall("GetWindow", "Ptr", hwnd, "UInt", 2, "Ptr")
    }
    return stacks
}

CtxPriority(ctx) {
    switch ctx {
        case "comp_game":     return 5
        case "movie_playing": return 4
        case "normal_game":   return 3
        case "movie_paused":  return 2
        default:              return 1
    }
}

; [browser-owner-fix] Windows reports play / pause per BROWSER PROGRAM (brave.exe), never per window. Every window of that browser
; used to inherit the state: a video playing or paused on Monitor 1 made a maximized Brave window on Monitor 2 "playing" /
; "paused" as well (and its 30-minute "seen" memory was polluted the same way). Now only the window that can really be the
; one with the video owns the state: a fullscreen window, or one whose tab title is a known video site; with neither,
; the top-most window of that browser. Every other window of the browser is treated as a normal desktop window.
IsBrowserMediaOwner(snap, isFs) {
    return GetBrowserOwnerInfo(snap.exe).owners.Has(snap.hwnd)
}

; [minimized-owner-fix] True when the video of this browser is most likely in a MINIMIZED window (nothing visible owns it).
; Then no visible window of that browser may be given the playing / paused state, on any monitor.
BrowserHiddenOwnerActive(exe) {
    return GetBrowserOwnerInfo(exe).hidden
}

; Which windows of this browser can own its media state (cached 500 ms). Returns { tick, owners: Map(hwnd -> true), hidden }.
; Owners are visible windows only. "hidden" is true when a media session exists but its window is minimized: either a minimized
; window with a known video-site tab, or the window that owned the state before and is minimized now (remembered 30 min).
; Minimized windows are not on any monitor, so they are never a context of their own and never fall back to another window.
GetBrowserOwnerInfo(exe) {
    static cache := Map(), lastOwner := Map()
    exeLow := StrLower(exe)
    now := A_TickCount
    if (cache.Has(exeLow) && (now - cache[exeLow].tick) <= 500) {
        return cache[exeLow]
    }
    owners := Map()
    topHwnd := 0
    hasExplicit := false
    minimizedVideoTab := false
    for hwnd in WinGetList("ahk_exe " exe) {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int") {
                continue
            }
            if (WinGetMinMax("ahk_id " hwnd) = -1) {
                if IsKnownVideoTabTitle(WinGetTitle("ahk_id " hwnd)) {
                    minimizedVideoTab := true
                }
                continue
            }
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "UInt*", &cloaked, "UInt", 4)
            if cloaked {
                continue
            }
            WinGetPos(, , &ww, &wh, "ahk_id " hwnd)
            if (ww < 200 || wh < 150) {
                continue
            }
            mi := GetWindowMonitorIndex(hwnd)
            if (mi <= 0) {
                continue
            }
            if !topHwnd {
                topHwnd := hwnd
            }
            if (IsWindowFullscreenOnMonitor(hwnd, mi) || IsKnownVideoTabTitle(WinGetTitle("ahk_id " hwnd))) {
                owners[hwnd] := true
                hasExplicit := true
            }
        }
    }
    hidden := false
    if (QueryGsmtcPlaybackState(exe) != 0) {    ; a media session exists (playing / paused / stopped)
        if minimizedVideoTab {
            hidden := true
        } else if (!hasExplicit && lastOwner.Has(exeLow)) {
            lo := lastOwner[exeLow]
            try {
                if ((now - lo.tick) < 1800000 && WinExist("ahk_id " lo.hwnd) && WinGetMinMax("ahk_id " lo.hwnd) = -1) {
                    hidden := true
                }
            }
        }
    }
    if (!hidden && !hasExplicit && topHwnd) {
        owners[topHwnd] := true
    }
    if (!hidden) {
        for h, _ in owners {
            lastOwner[exeLow] := { hwnd: h, tick: now }
            break
        }
    }
    info := { tick: now, owners: owners, hidden: hidden }
    cache[exeLow] := info
    return info
}

; Browser video on this monitor. Returns "movie_playing", "movie_paused" or "" (not a video situation).
; A paused fullscreen video used to fall through to "Standard game" because browsers drop / stop reporting their
; media session after a pause. Now: paused (5) or stopped (3) counts, and a session that vanishes after having
; been seen playing / paused is remembered for 30 minutes.
ClassifyBrowserContext(snap, monIdx, isFs, isMax) {
    static lastMediaSeen := Map(), lastMediaTitle := Map()
    key  := snap.hwnd
    now  := A_TickCount
    pb   := QueryGsmtcPlaybackState(snap.exe)
    full := (isFs || isMax)

    ; Playing: GSMTC says so (4), or - for browsers whose media session Windows can't match (Firefox, some Chromium
    ; builds) - the browser has an audible audio session while fullscreen / maximized.
    playing := (pb = 4)
    if (!playing && full && pb != 5 && pb != 3) {
        try playing := HasSustainedBrowserAudio(snap.pid, snap.exe)
    }
    if playing {
        lastMediaSeen[key] := now, lastMediaTitle[key] := snap.title
        if (full && IsWindowCoveredOnMonitor(snap.hwnd, monIdx)) {
            return "desktop"
        }
        return "movie_playing"
    }

    if !full {
        ; [browser-owner-fix] a paused windowed video (known video-site tab) now counts as paused too
        if ((pb = 5 || pb = 3) && IsKnownVideoTabTitle(snap.title)) {
            lastMediaSeen[key] := now, lastMediaTitle[key] := snap.title
            return "movie_paused"
        }
        return ""
    }

    ; [paused-fix] A leftover / background media session (paused or stopped) said nothing about THIS maximized window, so a plain
    ; maximized browser (no video-site tab) showed "video paused". Maximized now needs a video-site tab title or a recent
    ; real playing; the checks below handle that. Fullscreen still counts as paused.
    if ((pb = 5 || pb = 3) && (isFs || IsKnownVideoTabTitle(snap.title))) {
        lastMediaSeen[key] := now, lastMediaTitle[key] := snap.title
        return "movie_paused"
    }

    ; No media session and no sound. A fullscreen browser here is a paused / idle video, never a "game".
    if isFs {
        return "movie_paused"
    }
    ; Maximized only: use it as paused when a video was seen on this window in the last 30 minutes or the tab is a video site
    ; [closed-tab-fix] ...but only while the window still shows the same page: closing / switching the video tab changes the
    ; title, and the old memory used to keep the window "paused" for 30 minutes.
    if (lastMediaSeen.Has(key) && (now - lastMediaSeen[key]) < 1800000 && lastMediaTitle.Has(key) && snap.title = lastMediaTitle[key]) {
        return "movie_paused"
    }
    if IsKnownVideoTabTitle(snap.title) {
        return "movie_paused"
    }
    return ""
}

; [stuck-fix] True while a known video player program (MPC-HC, VLC, mpv...) is running. Cached 1.5 s.
IsVideoPlayerProcessRunning() {
    global Media_Player_Processes
    static lastTick := 0, lastResult := false
    if (A_TickCount - lastTick < 1500) {
        return lastResult
    }
    lastTick := A_TickCount
    lastResult := false
    for proc in Media_Player_Processes {
        if (StrLower(proc) = "applicationframehost.exe") {
            continue
        }
        if ProcessExist(proc) {
            lastResult := true
            break
        }
    }
    return lastResult
}

; Classifies ONE window as seen on ONE monitor.
ClassifyWindowContext(snap, monIdx) {
    global Comp_Game_Processes, Media_Player_Processes, Browser_Processes

    exeLow := StrLower(snap.exe)
    isFg   := (snap.HasProp("isFg") && snap.isFg)

    for proc in Comp_Game_Processes {
        if (exeLow = StrLower(proc)) {
            return "comp_game"
        }
    }

    isMediaApp := false
    for proc in Media_Player_Processes {
        if (exeLow = StrLower(proc)) {
            isMediaApp := true
            break
        }
    }
    isBrowser := false
    for proc in Browser_Processes {
        if (exeLow = StrLower(proc)) {
            isBrowser := true
            break
        }
    }

    isFs  := IsWindowFullscreenOnMonitor(snap.hwnd, monIdx)
    isMax := IsWindowMaximizedOnMonitor(snap.hwnd, monIdx)

   if isBrowser {
        if !IsBrowserMediaOwner(snap, isFs) {
            return "desktop"    ; [browser-owner-fix] not the window with the video
        }
        r := ClassifyBrowserContext(snap, monIdx, isFs, isMax)
        if (r != "") {
            return r
        }
        ; Windowed video: the browser has no fullscreen / maximized video, but while one plays it keeps the display on
        ; [stuck-fix] ES_DISPLAY_REQUIRED is system-wide: a video player (MPC-HC...) playing or even paused on another monitor
        ; made every browser window look like a playing video. Only trust it when the browser has no media session of its own
        ; (Windows knows nothing about it) and no video player is running that could be the one asking.
        ; When ES_DISPLAY_REQUIRED is suppressed (e.g. PowerToys Awake), still detect audible windowed browser videos
        if (GetIgnoreDisplayKeepAwake() && !IsWindowCoveredOnMonitor(snap.hwnd, monIdx)
            && QueryGsmtcPlaybackState(snap.exe) = 0 && HasSustainedBrowserAudio(snap.pid, snap.exe)) {
            return "movie_playing"
        }
        if (IsDisplayRequestedByApp() && !IsWindowCoveredOnMonitor(snap.hwnd, monIdx)
            && QueryGsmtcPlaybackState(snap.exe) = 0 && !IsVideoPlayerProcessRunning()) {
            return "movie_playing"
        }
    }

    if isMediaApp {
        if (!isFs && (snap.title = "Media Player Classic Home Cinema" || snap.title = "MPC-BE")) {
            return "desktop"
        }
        if (exeLow != "applicationframehost.exe" && isFs && !IsWindowExplicitlyPaused(snap.hwnd, snap.exe, snap.title)) {
            return "movie_playing"
        }
        if IsMediaActivelyPlaying(snap.hwnd, snap.pid, snap.exe, snap.title) {
            return "movie_playing"
        }
        ; A windowed player that is not clearly paused but is keeping the display on is playing
        if (IsDisplayRequestedByApp() && !IsWindowExplicitlyPaused(snap.hwnd, snap.exe, snap.title)) {
            return "movie_playing"
        }
        ; [paused-fix] a paused player that another window (e.g. a browser you just opened) hides is not a visible paused video
        if (!isFg && IsWindowCoveredOnMonitor(snap.hwnd, monIdx)) {
            return "desktop"
        }
        return "movie_paused"
    }

    if (isFg && !isBrowser) {
        qState := 0
        if (DllCall("shell32\SHQueryUserNotificationState", "Int*", &qState, "Int") = 0) {
            if (qState = 3 || qState = 2) {
                return "normal_game"
            }
        }
    }
    if (isFs && !isBrowser) {
        return "normal_game"
    }
    return "desktop"
}

; Map(monIdx -> { ctx, snap, carried }) for every monitor. Cached for 150 ms so the 120 ms timer and the Live Status
; boxes can call it freely.  carried: 0 = the monitor's own window decided, -1 = a competitive game process is running,
; N = a game is running on Monitor N (only used when Extra_Game_Carryover_Enabled is on; Monitor 1 never carries).
GetAllMonitorContexts(fgSnap := "") {
    global Extra_Game_Carryover_Enabled
    static cache := Map(), cacheTick := 0
    if (cache.Count > 0 && (A_TickCount - cacheTick) < 150) {
        return cache
    }

    monCount := GetDetectedMonitorCount()
    priIdx   := MonitorGetPrimary()
    if !IsObject(fgSnap) {
        fgSnap := GetForegroundWindowSnapshot()
    }
    stacks := GetMonitorOwnerWindows(fgSnap, monCount)

    result := Map()
    Loop monCount {
        m := A_Index
        ctx  := "desktop"
        snap := ""
        why  := ""
        if stacks.Has(m) {
            for w in stacks[m] {
                wCtx := "desktop"
                try wCtx := ClassifyWindowContext(w, m)
                catch as err {
                    wCtx := "desktop"
                    why .= "ERR(" w.exe ": " err.Message ") "
                }
                why .= w.exe "=" wCtx " "
                if (CtxPriority(wCtx) > CtxPriority(ctx) || (!IsObject(snap) && wCtx = ctx)) {
                    ctx  := wCtx
                    snap := w
                }
            }
        }
        result[m] := { ctx: ctx, snap: snap, carried: 0, why: Trim(why) }
    }

    if Extra_Game_Carryover_Enabled {
        Loop monCount {
            m := A_Index
            if (m = priIdx || result[m].ctx != "desktop") {
                continue
            }
            src := 0
            for om, info in result {
                if (om != m && info.ctx = "comp_game") {
                    src := om
                    break
                }
            }
            if (src > 0) {
                result[m].ctx := "comp_game"
                result[m].carried := src
                continue
            }
            if IsCompGameRunning() {
                result[m].ctx := "comp_game"
                result[m].carried := -1
                continue
            }
            for om, info in result {
                if (om != m && info.ctx = "normal_game") {
                    src := om
                    break
                }
            }
            if (src > 0) {
                result[m].ctx := "normal_game"
                result[m].carried := src
            }
        }
    }

    cache := result
    cacheTick := A_TickCount
    return cache
}

GetMonitorContextInfo(monIdx, fgSnap := "") {
    all := GetAllMonitorContexts(fgSnap)
    if all.Has(monIdx) {
        return all[monIdx]
    }
    return { ctx: "desktop", snap: "", carried: 0, why: "" }
}

GetMonitorContext(monIdx, fgSnap := "") {
    return GetMonitorContextInfo(monIdx, fgSnap).ctx
}

GetPrimaryContext(snap := "") {
    return GetMonitorContext(MonitorGetPrimary(), snap)
}

; Legacy helper: context of the first non-primary monitor (per-monitor code should use GetMonitorContext)
GetExtraContext(snap := "") {
    priIdx := MonitorGetPrimary()
    Loop GetDetectedMonitorCount() {
        if (A_Index != priIdx) {
            return GetMonitorContext(A_Index, snap)
        }
    }
    return "desktop"
}

MonCtxSummary() {
    priIdx := MonitorGetPrimary()
    parts := []
    for m, info in GetAllMonitorContexts() {
        if (m != priIdx) {
            parts.Push("M" m ": " FriendlyCtx(info.ctx) (info.why != "" ? " [" info.why "]" : ""))
        }
    }
    out := ""
    for t in parts {
        out .= (out = "" ? "" : ", ") t
    }
    return out = "" ? "none" : out
}

; Keeps "playing" true for 3 s after the last positive reading, so a quiet scene or a short audio hiccup can't flip the screen
; between "video playing" and "video paused" (that flip used to make Monitor 1 dim and wake over and over).
IsMediaActivelyPlaying(hwnd, pid, exeName, cachedTitle := "") {
    static lastPlayingTick := Map()
    key := StrLower(exeName) "_" hwnd
    if IsMediaActivelyPlayingRaw(hwnd, pid, exeName, cachedTitle) {
        lastPlayingTick[key] := A_TickCount
        return true
    }
    ; A clear "Paused" reading ends the hold immediately - the hold only bridges readings that are merely quiet / missing
    if IsWindowExplicitlyPaused(hwnd, exeName, cachedTitle) {
        if lastPlayingTick.Has(key) {
            lastPlayingTick.Delete(key)
        }
        return false
    }
    return lastPlayingTick.Has(key) && (A_TickCount - lastPlayingTick[key]) < 2000
}

; True while some app asks Windows to keep the display on (ES_DISPLAY_REQUIRED, 0x2). Browsers and video players make
; that request while a video plays - also in a small window - and Windows lets any normal program read it, so this needs
; no admin rights. The request is system-wide (it does not say which window made it), so callers combine it with the
; browser / player windows they can see. Polled from the idle loop; the answer is cached for 400 ms and held for 2.5 s
; after the last positive reading so a short gap can't flip the screen between "playing" and "idle".
IsDisplayRequestedByApp() {
    static lastPollTick := 0, lastTrueTick := 0, lastRaw := false, lastLogged := false
    if GetIgnoreDisplayKeepAwake() {
        if lastLogged {
            lastLogged := false
            try DebugLogEvent("Display kept on by an app (ES_DISPLAY_REQUIRED): ignored (keep-awake suppression enabled)")
        }
        lastPollTick := 0
        lastRaw := false
        lastTrueTick := 0
        return false
    }
    now := A_TickCount
    if (now - lastPollTick >= 400) {
        lastPollTick := now
        raw := false
        try {
            esState := Buffer(4, 0)
            ; SystemExecutionState = 16 -> ULONG made of the ES_* flags that apps have requested
            status := DllCall("powrprof\CallNtPowerInformation", "Int", 16, "Ptr", 0, "UInt", 0, "Ptr", esState.Ptr, "UInt", 4, "Int")
            raw := (status = 0) && ((NumGet(esState, 0, "UInt") & 0x2) != 0)   ; ES_DISPLAY_REQUIRED
        }
        lastRaw := raw
        if raw {
            lastTrueTick := now
        }
        held := raw || (now - lastTrueTick) < 2500
        if (held != lastLogged) {
            lastLogged := held
            try DebugLogEvent("Display kept on by an app (ES_DISPLAY_REQUIRED): " (held ? "yes - windowed video counts as playing" : "no"))
        }
    }
    return lastRaw || (now - lastTrueTick) < 2500
}

; [smooth-2] True while THIS script's own window (the Settings window) is being dragged / resized. That move loop runs on the
; script's own thread, so any timer callback that fires meanwhile delays the window directly. Asks for this thread's state
; (not the foreground thread's), so dragging other programs' windows never matches.
IsScriptWindowDrag() {
    static gti := Buffer(A_PtrSize = 8 ? 72 : 48, 0)
    NumPut("UInt", gti.Size, gti, 0)
    if !DllCall("GetGUIThreadInfo", "UInt", DllCall("GetCurrentThreadId", "UInt"), "Ptr", gti.Ptr, "Int") {
        return false
    }
    return (NumGet(gti, 4, "UInt") & 0x2) != 0
}

; [smooth-1] True while the user is moving / resizing a window by its title bar or edge (GUI_INMOVESIZE on the foreground thread).
; Used to keep the heavy background scans from running in the middle of a drag.
IsWindowDragActive() {
    static gti := Buffer(A_PtrSize = 8 ? 72 : 48, 0)
    NumPut("UInt", gti.Size, gti, 0)
    if !DllCall("GetGUIThreadInfo", "UInt", 0, "Ptr", gti.Ptr, "Int") {
        return false
    }
    return (NumGet(gti, 4, "UInt") & 0x2) != 0
}

GetMoviePlayingMonitorsCached() {
    global LiveStatusFast
    static cachedMons := Map(), lastScanTick := 0
    if (A_TickCount - lastScanTick < (LiveStatusFast ? 500 : 1500)) {    ; [live-fast] shorter while the Live Status is on screen;    ; [smooth-1] was 700 ms
        return cachedMons
    }
    if IsWindowDragActive() {    ; [smooth-1] never run the all-windows scan (COM / media-session calls) mid-drag; reuse the last result
        return cachedMons
    }
    lastScanTick := A_TickCount
    cachedMons := GetMoviePlayingMonitors()
    return cachedMons
}
IsMediaActivelyPlayingRaw(hwnd, pid, exeName, cachedTitle := "") {
    title := ""
    try {
        title := (cachedTitle != "") ? cachedTitle : WinGetTitle("ahk_id " hwnd)
        if (InStr(title, "Paused") || InStr(title, "Stopped")) {
            return false
        }
    }
    st := GetPlayerStatusText(hwnd)
    if (st = "paused" || st = "stopped") {
        return false
    }
    if (st = "playing") {
        return true
    }
    ; [fullscreen-fix] MPC-HC / MPC-BE without a visible status label (fullscreen): the title-based "silent player" guess
    ; below would call any loaded file "playing", even when paused. Use the audio / media-session logic instead.
    exeLowR := StrLower(exeName)
    if (InStr(exeLowR, "mpc-hc") || InStr(exeLowR, "mpc-be")) {
        return !IsWindowExplicitlyPaused(hwnd, exeName, title)
    }

    ; Primary: WinRT Global System Media Transport Controls (works when muted or zero volume)
    gsmtcState := QueryGsmtcPlaybackState(exeName)
    if (gsmtcState = 4) {
        return true
    }
    if (gsmtcState = 5 || gsmtcState = 3) {
        return false
    }

    ; Backup 1: Media player window/control heuristics for silent or no-audio-track files
    if IsSilentMediaPlayerActive(hwnd, exeName, title) {
        return true
    }

    ; Backup 2: WASAPI audio session / peak meter
    return HasActiveAudioSession(pid, exeName)
}

QueryGsmtcPlaybackState(targetExe) {
    return MediaSessionMonitor.PlaybackState(targetExe)
}

class MediaSessionMonitor {
    static Manager := 0
    static Operation := 0
    static AsyncInfo := 0
    static RequestStarted := 0
    static CancelRequested := false
    static Busy := false
    static NextCheck := 0
    static Snapshot := Map()

    static PlaybackState(targetExe) {
        global LiveStatusFast
        now := A_TickCount
        if (!this.Busy && now >= this.NextCheck) {
            this.Busy := true
            try {
                this.Refresh(now, LiveStatusFast ? 300 : 700)
            } catch {
                this.Snapshot := Map()
                this.NextCheck := A_TickCount + 10000
                this.Manager := 0
            } finally {
                this.Busy := false
            }
        }

        target := StrLower(targetExe)
        base := RegExReplace(target, "\.exe$")
        if (target = "") {
            return 0
        }

        state := 0
        for appId, playback in this.Snapshot {
            if (InStr(appId, target)
                || (base != "" && RegExMatch(appId, "(^|[^a-z0-9])\Q" base "\E([^a-z0-9]|$)"))
                || (base = "msedge" && RegExMatch(appId, "(^|[^a-z0-9])edge([^a-z0-9]|$)"))
                || (base = "stremio" && InStr(appId, "stremio"))) {
                if (playback = 4) {
                    return 4
                }
                state := playback
            }
        }
        return state
    }

    static Refresh(now, interval) {
        this.NextCheck := now + interval
        if this.Manager {
            this.Snapshot := this.ReadSessions()
            return
        }

        if !this.Operation {
            this.StartRequest(now)
            return
        }

        status := 0
        ComCall(7, this.AsyncInfo, "Int*", &status)
        if (status = 0) {
            ; Retain the request until it finishes, even after asking Windows to cancel it.
            if (!this.CancelRequested && now - this.RequestStarted >= 15000) {
                this.CancelRequested := true
                try ComCall(9, this.AsyncInfo)
            }
            return
        }

        try {
            if (status = 1) {
                ComCall(8, this.Operation, "Ptr*", &manager := 0)
                this.Manager := ComValue(13, manager, 1)
            }
        } finally {
            try ComCall(10, this.AsyncInfo)
            this.AsyncInfo := 0
            this.Operation := 0
        }

        if this.Manager {
            this.Snapshot := this.ReadSessions()
        } else {
            this.NextCheck := now + 10000
        }
    }

    static StartRequest(now) {
        className := "Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager"
        factoryId := Buffer(16)
        asyncInfoId := Buffer(16)
        DllCall("ole32\CLSIDFromString", "WStr", "{2050c4ee-11a0-57de-aed7-c97c70338245}", "Ptr", factoryId, "HRESULT")
        DllCall("ole32\CLSIDFromString", "WStr", "{00000036-0000-0000-C000-000000000046}", "Ptr", asyncInfoId, "HRESULT")
        DllCall("combase\WindowsCreateString", "WStr", className, "UInt", StrLen(className), "Ptr*", &hClass := 0, "HRESULT")
        try {
            DllCall("combase\RoGetActivationFactory", "Ptr", hClass, "Ptr", factoryId, "Ptr*", &pFactory := 0, "HRESULT")
            factory := ComValue(13, pFactory, 1)
            ComCall(6, factory, "Ptr*", &pOperation := 0)
            this.Operation := ComValue(13, pOperation, 1)
            this.RequestStarted := now
            this.CancelRequested := false
            try {
                ComCall(0, this.Operation, "Ptr", asyncInfoId, "Ptr*", &pAsyncInfo := 0)
                this.AsyncInfo := ComValue(13, pAsyncInfo, 1)
            } catch {
                ; A request whose status cannot be read stays disabled until app exit.
                this.NextCheck := 0x7FFFFFFFFFFFFFFF
            }
        } finally {
            DllCall("combase\WindowsDeleteString", "Ptr", hClass)
        }
    }

    static ReadSessions() {
        result := Map()
        ComCall(7, this.Manager, "Ptr*", &pSessions := 0)
        if !pSessions {
            return result
        }
        sessions := ComValue(13, pSessions, 1)
        ComCall(7, sessions, "UInt*", &count := 0)
        Loop count {
            try {
                ComCall(6, sessions, "UInt", A_Index - 1, "Ptr*", &pSession := 0)
                if !pSession {
                    continue
                }
                session := ComValue(13, pSession, 1)
                ComCall(6, session, "Ptr*", &hAppId := 0)
                if !hAppId {
                    continue
                }
                try {
                    raw := DllCall("combase\WindowsGetStringRawBuffer", "Ptr", hAppId, "UInt*", &length := 0, "Ptr")
                    appId := raw && length ? StrLower(StrGet(raw, length, "UTF-16")) : ""
                } finally {
                    DllCall("combase\WindowsDeleteString", "Ptr", hAppId)
                }
                if (appId = "" || result.Get(appId, 0) = 4) {
                    continue
                }
                ComCall(9, session, "Ptr*", &pInfo := 0)
                if !pInfo {
                    continue
                }
                info := ComValue(13, pInfo, 1)
                ComCall(7, info, "Int*", &status := 0)
                if (status = 4 || status = 5 || status = 3) {
                    result[appId] := status
                }
            }
        }
        return result
    }

    static Shutdown() {
        this.NextCheck := 0x7FFFFFFFFFFFFFFF
        this.Snapshot := Map()
        if this.AsyncInfo {
            try {
                ComCall(7, this.AsyncInfo, "Int*", &status := 0)
                if (status = 0) {
                    ComCall(9, this.AsyncInfo)
                } else {
                    ComCall(10, this.AsyncInfo)
                }
            }
        }
        this.AsyncInfo := 0
        this.Operation := 0
        this.Manager := 0
    }
}

IsSilentMediaPlayerActive(hwnd, exeName, title) {
    exeLow := StrLower(exeName)
    ; MPC-HC / MPC-BE: shows "Playing" in status bar or active media filename in title
    if (InStr(exeLow, "mpc-hc") || InStr(exeLow, "mpc-be")) {
        try {
            for ctrl in WinGetControls("ahk_id " hwnd) {
                if InStr(ctrl, "Static") {
                    txt := ControlGetText(ctrl, "ahk_id " hwnd)
                    if (txt = "Playing" || InStr(txt, "Playing")) {
                        return true
                    }
                }
            }
        }
        return (title != "" && title != "Media Player Classic Home Cinema" && title != "MPC-BE")
    }
    ; VLC: active file loaded when title has a media name prefix
    if (exeLow = "vlc.exe") {
        return (InStr(title, " - VLC media player") && title != "VLC media player")
    }
    ; mpv: active file loaded when title has a media name prefix
    if (exeLow = "mpv.exe") {
        return (InStr(title, " - mpv") && title != "mpv")
    }
    return false
}

HasActiveAudioSession(targetPid, targetExe, maxAgeMs := 800) {
    static audioCache := Map()
    cacheKey := targetPid "_" StrLower(targetExe)
    now := A_TickCount
    if (audioCache.Has(cacheKey) && (now - audioCache[cacheKey].tick) < maxAgeMs) {
        return audioCache[cacheKey].active
    }
    isActive := false
    targetExeLow := StrLower(targetExe)

    try {
        enumerator := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")
        pDevice := 0
        ComCall(4, enumerator, "UInt", 0, "UInt", 1, "Ptr*", &pDevice)
        if pDevice {
            device := ComValue(13, pDevice, 1)
            iidMgr2 := Buffer(16, 0)
            DllCall("ole32\CLSIDFromString", "Str", "{77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F}", "Ptr", iidMgr2.Ptr)
            pMgr := 0
            ComCall(3, device, "Ptr", iidMgr2.Ptr, "UInt", 23, "Ptr", 0, "Ptr*", &pMgr)
            if pMgr {
                mgr := ComValue(13, pMgr, 1)
                pEnum := 0
                ComCall(5, mgr, "Ptr*", &pEnum)
                if pEnum {
                    enum := ComValue(13, pEnum, 1)
                    count := 0
                    ComCall(3, enum, "Int*", &count)
                    iidCtrl2 := Buffer(16, 0)
                    DllCall("ole32\CLSIDFromString", "Str", "{BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D}", "Ptr", iidCtrl2.Ptr)
                    iidMeter := Buffer(16, 0)
                    DllCall("ole32\CLSIDFromString", "Str", "{C02216F6-8C67-4B5B-9D00-D008E73E0064}", "Ptr", iidMeter.Ptr)

                    Loop count {
                        pCtrl := 0
                        ComCall(4, enum, "Int", A_Index - 1, "Ptr*", &pCtrl)
                        if pCtrl {
                            ctrl := ComValue(13, pCtrl, 1)
                            state := 0
                            ComCall(3, ctrl, "Int*", &state)
                            if (state = 1) {
                                pCtrl2 := 0
                                if (ComCall(0, ctrl, "Ptr", iidCtrl2.Ptr, "Ptr*", &pCtrl2, "Int") = 0 && pCtrl2) {
                                    ctrl2 := ComValue(13, pCtrl2, 1)
                                    sPid := 0
                                    ComCall(14, ctrl2, "UInt*", &sPid)
                                    matched := (sPid = targetPid)
                                    if (!matched && sPid > 0) {
                                        sExe := ""
                                        try sExe := StrLower(ProcessGetName(sPid))
                                        if (sExe = targetExeLow || (targetExeLow = "stremio.exe" && sExe = "stremio-runtime.exe")) {
                                            matched := true
                                        }
                                    }
                                    if matched {
                                        pMeter := 0
                                        if (ComCall(0, ctrl, "Ptr", iidMeter.Ptr, "Ptr*", &pMeter, "Int") = 0 && pMeter) {
                                            meter := ComValue(13, pMeter, 1)
                                            peak := 0.0
                                            ComCall(3, meter, "Float*", &peak)
                                            if (peak > 0.0001) {
                                                isActive := true
                                            }
                                            meter := 0
                                        } else {
                                            isActive := true
                                        }
                                    }
                                    ctrl2 := 0
                                }
                            }
                            ctrl := 0
                            if isActive {
                                break
                            }
                        }
                    }
                    enum := 0
                }
                mgr := 0
            }
            device := 0
        }
    }
    ; Window and process IDs accumulate during long sessions. Bound this cache.
    if (audioCache.Count >= 128 && !audioCache.Has(cacheKey)) {
        audioCache.Clear()
    }
    audioCache[cacheKey] := { tick: now, active: isActive }
    return isActive
}

; Requires continuous audible browser audio for at least minMs (default 3 s) before treating a browser
; without a GSMTC media session as "Video playing". Prevents brief notification chimes (e.g. Chrome
; web notifications) from resetting the idle timer or waking a dimmed monitor.
HasSustainedBrowserAudio(targetPid, targetExe, minMs := 3000) {
    static activeRuns := Map()
    key := StrLower(targetExe)
    if (key = "") {
        return false
    }
    now := A_TickCount
    if !HasActiveAudioSession(targetPid, targetExe) {
        if activeRuns.Has(key) {
            activeRuns.Delete(key)
        }
        return false
    }
    if (!activeRuns.Has(key) || (now - activeRuns[key].lastTick) > 2000) {
        activeRuns[key] := { since: now, lastTick: now }
        return false
    }
    activeRuns[key].lastTick := now
    return (now - activeRuns[key].since) >= minMs
}

IsWindowFullscreenOnMonitor(hwnd, monIndex) {
    if !hwnd || !WinExist("ahk_id " hwnd)
        return false

    if (WinGetMinMax(hwnd) = -1)
        return false

    MonitorGet(monIndex, &mLeft, &mTop, &mRight, &mBottom)
    monW := mRight - mLeft
    monH := mBottom - mTop

    WinGetPos(&wX, &wY, &wW, &wH, hwnd)

    cX := wX + (wW // 2)
    cY := wY + (wH // 2)
    if (cX < mLeft || cX >= mRight || cY < mTop || cY >= mBottom)
        return false

    return (Abs(wW - monW) <= 2 && Abs(wH - monH) <= 2)
}

IsWindowMaximizedOnMonitor(hwnd, monIdx) {
    try {
        if (WinGetMinMax("ahk_id " hwnd) != 1) {
            return false
        }
        MonitorGetWorkArea(monIdx, &mLeft, &mTop, &mRight, &mBottom)
        WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
        cx := wx + (ww // 2)
        cy := wy + (wh // 2)
        return (cx >= mLeft && cx < mRight && cy >= mTop && cy < mBottom)
    }
    return false
}

; Reads the player's own status label ("Playing" / "Paused" / "Stopped", e.g. MPC-HC / MPC-BE). Returns "playing", "paused", "stopped" or "".
; This is the most direct and instant signal, so it is checked before any cached system-wide media state.
GetPlayerStatusText(hwnd, onlyVisible := true) {
    try {
        for ctrl in WinGetControls("ahk_id " hwnd) {
            if InStr(ctrl, "Static") {
                ; [fullscreen-fix] MPC-HC / MPC-BE hide their status bar in fullscreen; the hidden label keeps old text
                ; (e.g. "Paused"), which made a playing fullscreen video look paused. Only read labels that are visible.
                try {
                    if (onlyVisible && !DllCall("IsWindowVisible", "Ptr", ControlGetHwnd(ctrl, "ahk_id " hwnd), "Int")) {
                        continue
                    }
                }
                txt := ControlGetText(ctrl, "ahk_id " hwnd)
                if (txt = "Paused" || InStr(txt, "Paused")) {
                    return "paused"
                }
                if (txt = "Stopped") {
                    return "stopped"
                }
                if (txt = "Playing" || InStr(txt, "Playing")) {
                    return "playing"
                }
            }
        }
    }
    return ""
}

IsWindowExplicitlyPaused(hwnd, exeName, cachedTitle := "") {
    title := ""
    try title := (cachedTitle != "") ? cachedTitle : WinGetTitle("ahk_id " hwnd)
    if (InStr(title, "Paused") || InStr(title, "Stopped")) {
        return true
    }
    st := GetPlayerStatusText(hwnd)
    if (st = "paused" || st = "stopped") {
        return true
    }
    if (st = "playing") {
        return false
    }
    gsmtc := QueryGsmtcPlaybackState(exeName)
    ; [fullscreen-fix] MPC-HC / MPC-BE: no visible status label (fullscreen) -> do not trust "Stopped" / stale session data.
    ; Playing = Windows says so, the display is kept on, or the player has audible audio.
    exeLow := StrLower(exeName)
    if (InStr(exeLow, "mpc-hc") || InStr(exeLow, "mpc-be")) {
        static lastSignalTick := Map()
        key := hwnd
        audioOn := false
        try audioOn := HasActiveAudioSession(WinGetPID("ahk_id " hwnd), exeName, 150)    ; [instant-pause] fresh audio reading (150 ms)
        ; [instant-pause] the player's own (hidden) status label: "Paused" + no sound = paused right now, no hold
        hiddenSt := ""
        try hiddenSt := GetPlayerStatusText(hwnd, false)
        labelPaused := ((hiddenSt = "paused" || hiddenSt = "stopped") && gsmtc != 4 && !audioOn)
        if (gsmtc = 4 || audioOn) {
            lastSignalTick[key] := A_TickCount
        } else if ((gsmtc = 5 || labelPaused) && lastSignalTick.Has(key)) {
            lastSignalTick.Delete(key)    ; Windows / the player says "paused" -> no hold, pause is detected at once
        }
        ; keep "playing" for 1.5 s after the last signal so a quiet scene does not flip to paused
        held := lastSignalTick.Has(key) && (A_TickCount - lastSignalTick[key]) < 1500
        paused := (gsmtc = 5) || labelPaused || !(gsmtc = 4 || audioOn || held)
        try MpcDebugLog(hwnd, title, st, gsmtc, audioOn, held, paused)
        return paused
    }
    return (gsmtc = 5 || gsmtc = 3)
}

; [mpc-debug] Writes what the pause detection sees for MPC-HC / MPC-BE to the debug log, only when something changes.
; Look for "MPC signals" lines in the log.
MpcDebugLog(hwnd, title, st, gsmtc, audioOn, held, paused) {
    static lastSig := "", lastTick := 0
    labels := ""
    try {
        for ctrl in WinGetControls("ahk_id " hwnd) {
            if InStr(ctrl, "Static") {
                vis := 0
                try vis := DllCall("IsWindowVisible", "Ptr", ControlGetHwnd(ctrl, "ahk_id " hwnd), "Int")
                txt := ""
                try txt := ControlGetText(ctrl, "ahk_id " hwnd)
                txt := SubStr(StrReplace(StrReplace(txt, "`r"), "`n", " "), 1, 30)
                if (txt != "") {
                    labels .= ctrl (vis ? "[shown]" : "[hidden]") "='" txt "' "
                }
            }
        }
    }
    sig := (paused ? "PAUSED" : "PLAYING") "|st=" st "|gsmtc=" gsmtc "|audio=" audioOn "|held=" held "|" labels
    if (sig = lastSig || (A_TickCount - lastTick) < 500) {
        return
    }
    lastSig := sig
    lastTick := A_TickCount
    try DebugLogEvent("MPC signals: result=" (paused ? "PAUSED" : "PLAYING") " | statusLabel=" (st = "" ? "none" : st) " | mediaSession=" gsmtc " (4=playing 5=paused 3=stopped 0=unknown) | audibleAudio=" (audioOn ? "yes" : "no") " | 4sHold=" (held ? "yes" : "no") " | displayRequested=" (IsDisplayRequestedByApp() ? "yes" : "no") " | title=" SubStr(title, 1, 40) " | labels: " labels)
}

GetWindowMonitorIndex(hwnd) {
    try {
        WinGetPos(&wx, &wy, &ww, &wh, "ahk_id " hwnd)
        if (ww <= 0 || wh <= 0) {
            return 0
        }
        cx := wx + (ww // 2)
        cy := wy + (wh // 2)
        monCount := GetDetectedMonitorCount()
        Loop monCount {
            MonitorGet(A_Index, &mL, &mT, &mR, &mB)
            if (cx >= mL && cx < mR && cy >= mT && cy < mB) {
                return A_Index
            }
        }
        bestMon := 0
        bestArea := 0
        Loop monCount {
            MonitorGet(A_Index, &mL, &mT, &mR, &mB)
            ix1 := Max(wx, mL)
            iy1 := Max(wy, mT)
            ix2 := Min(wx + ww, mR)
            iy2 := Min(wy + wh, mB)
            if (ix2 > ix1 && iy2 > iy1) {
                area := (ix2 - ix1) * (iy2 - iy1)
                if (area > bestArea) {
                    bestArea := area
                    bestMon := A_Index
                }
            }
        }
        return bestMon
    }
    return 0
}

IsKnownVideoTabTitle(title) {
    ; Whole words only: "Plex" must not match "Complex", "Max" must not match "Maximum", "Kick" must not match "Kickstarter"
    static sites := "YouTube|Twitch|Netflix|Prime Video|Disney\+|Crunchyroll|Plex|Jellyfin|Emby|Vimeo|Kick|Bilibili|Dailymotion|Hulu|Max"
    static pat := "i)(?<![a-z0-9])(" sites ")(?![a-z0-9])"
    static onlySite := "i)^\s*(" sites ")\s*$"
    static browserTail := "i)\s+[-\x{2013}\x{2014}]\s+(Brave|Google Chrome|Chromium|Microsoft Edge|Mozilla Firefox|Firefox|Opera GX|Opera|Vivaldi|Arc|Zen)\s*$"
    if !RegExMatch(title, pat) {
        return false
    }
    ; [home-page-fix] the site's start / browse page is only the site name ("YouTube", "(3) YouTube", "Netflix - Brave"): that is
    ; not a video, so it must not count as "video paused". A video page has more in the title ("Some video - YouTube").
    t := RegExReplace(title, browserTail)
    t := RegExReplace(t, "^\(\d+\)\s*")
    if RegExMatch(t, onlySite) {
        return false
    }
    return true
}

IsWindowCoveredOnMonitor(targetHwnd, monIdx) {
    if (!targetHwnd || !WinExist("ahk_id " targetHwnd)) {
        return false
    }

    tX := 0, tY := 0, tW := 0, tH := 0
    try {
        WinGetPos(&tX, &tY, &tW, &tH, "ahk_id " targetHwnd)
    } catch {
        return false
    }
    if (tW <= 0 || tH <= 0) {
        return false
    }

    tRight  := tX + tW
    tBottom := tY + tH
    tArea   := tW * tH
    ownPid  := DllCall("GetCurrentProcessId", "UInt")

    ; [covered-fix] A MAXIMIZED window's rectangle reaches ~8 px under the taskbar, so the (always on top) taskbar counted as
    ; "a window covering the video" and every maximized video came out as "desktop" (fullscreen only worked because the
    ; taskbar is hidden then). Now the taskbar / desktop, this script's own windows and tool windows never count, and a window
    ; only covers the video when it hides at least half of it.
    hCur := DllCall("GetTopWindow", "Ptr", 0, "Ptr")
    while (hCur && hCur != targetHwnd) {
        if (hCur != A_ScriptHwnd && DllCall("IsWindowVisible", "Ptr", hCur, "Int")) {
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hCur, "UInt", 14, "Int*", &cloaked, "UInt", 4)
            if (cloaked = 0 && WinGetMinMax("ahk_id " hCur) != -1) {
                exStyle := DllCall("GetWindowLongPtr", "Ptr", hCur, "Int", -20, "Ptr")
                if !(exStyle & 0x20) && !(exStyle & 0x80) {
                    cCls := ""
                    try cCls := WinGetClass("ahk_id " hCur)
                    cPid := 0
                    DllCall("GetWindowThreadProcessId", "Ptr", hCur, "UInt*", &cPid, "UInt")
                    if (cPid != ownPid && !IsShellWindowClass(cCls)) {
                        oX := 0, oY := 0, oW := 0, oH := 0
                        try {
                            WinGetPos(&oX, &oY, &oW, &oH, "ahk_id " hCur)
                        } catch {
                            oW := 0
                            oH := 0
                        }
                        if (oW > 0 && oH > 0) {
                            oRight  := oX + oW
                            oBottom := oY + oH
                            ovLeft   := Max(tX, oX)
                            ovTop    := Max(tY, oY)
                            ovRight  := Min(tRight, oRight)
                            ovBottom := Min(tBottom, oBottom)
                            if (ovRight > ovLeft && ovBottom > ovTop && ((ovRight - ovLeft) * (ovBottom - ovTop)) * 2 >= tArea) {
                                return true
                            }
                        }
                    }
                }
            }
        }
        hCur := DllCall("GetWindow", "Ptr", hCur, "UInt", 2, "Ptr")
    }
    return false
}

GetMoviePlayingMonitors() {
    global Media_Player_Processes, Browser_Processes
    activeMons := Map()
    monCount := GetDetectedMonitorCount()
    gsmtcCache := Map()
    browserWindows := Map()

    checkGsmtc := (exe) => (
        gsmtcCache.Has(exe)
            ? gsmtcCache[exe]
            : (gsmtcCache[exe] := QueryGsmtcPlaybackState(exe))
    )

    for hwnd in WinGetList() {
        try {
            if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int") {
                continue
            }
            cloaked := 0
            DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "Int*", &cloaked, "UInt", 4)
            if (cloaked != 0) {
                continue
            }
            if (WinGetMinMax("ahk_id " hwnd) = -1) {
                continue
            }
            exe := WinGetProcessName("ahk_id " hwnd)
            if (exe = "") {
                continue
            }
            exeLow := StrLower(exe)

            isMedia := false
            for proc in Media_Player_Processes {
                if (exeLow = StrLower(proc)) {
                    isMedia := true
                    break
                }
            }

            if isMedia {
                if (exeLow = "applicationframehost.exe") {
                    pid := WinGetPID("ahk_id " hwnd)
                    if (checkGsmtc(exe) = 4 || HasActiveAudioSession(pid, exe)) {
                        monIdx := GetWindowMonitorIndex(hwnd)
                        if (monIdx > 0) {
                            activeMons[monIdx] := true
                        }
                    }
                    continue
                }
                title := WinGetTitle("ahk_id " hwnd)
                if (title = "" || title = "Media Player Classic Home Cinema" || title = "MPC-BE" || title = "VLC media player" || title = "mpv") {
                    continue
                }
                if IsWindowExplicitlyPaused(hwnd, exe, title) {
                    continue
                }
                fsMon := 0
                Loop monCount {
                    if IsWindowFullscreenOnMonitor(hwnd, A_Index) {
                        fsMon := A_Index
                        break
                    }
                }
                if (fsMon > 0) {
                    activeMons[fsMon] := true
                    continue
                }
                pid := WinGetPID("ahk_id " hwnd)
                if IsMediaActivelyPlaying(hwnd, pid, exe, title) {
                    monIdx := GetWindowMonitorIndex(hwnd)
                    if (monIdx > 0) {
                        activeMons[monIdx] := true
                    }
                }
                continue
            }

            isBrowser := false
            for proc in Browser_Processes {
                if (exeLow = StrLower(proc)) {
                    isBrowser := true
                    break
                }
            }

            if isBrowser {
                if !browserWindows.Has(exeLow) {
                    browserWindows[exeLow] := []
                }
                fsMon := 0
                Loop monCount {
                    if IsWindowFullscreenOnMonitor(hwnd, A_Index) {
                        fsMon := A_Index
                        break
                    }
                }
                browserWindows[exeLow].Push({
                    hwnd: hwnd,
                    exe: exe,
                    title: WinGetTitle("ahk_id " hwnd),
                    fsMon: fsMon,
                    monIdx: (fsMon > 0) ? fsMon : GetWindowMonitorIndex(hwnd)
                })
            }
        }
    }

    for exeLow, winList in browserWindows {
        if (winList.Length = 0) {
            continue
        }
        repExe := winList[1].exe
        pb := checkGsmtc(repExe)

        hasFs := false
        for w in winList {
            if (w.fsMon > 0) {
                hasFs := true
                break
            }
        }

        isMediaExe := false
        for mProc in Media_Player_Processes {
            if (StrLower(repExe) = StrLower(mProc)) {
                isMediaExe := true
                break
            }
        }

        if isMediaExe {
            for w in winList {
                if (w.monIdx > 0 && WinGetMinMax("ahk_id " w.hwnd) = 0 && !IsWindowFullscreenOnMonitor(w.hwnd, w.monIdx)) {
                    wPid := 0
                    try wPid := WinGetPID("ahk_id " w.hwnd)
                    if (pb = 4 || (wPid > 0 && HasActiveAudioSession(wPid, w.exe))) {
                        activeMons[w.monIdx] := true
                    }
                }
            }
            continue
        }

        ; "Playing" is only known per BROWSER PROGRAM (all of its windows together), never per window. Marking every maximized
        ; window of that browser made an unrelated page on another monitor count as a movie, so that monitor never dimmed.
        ; Now only a window that can really be the one playing is marked: a fullscreen window, or one whose tab title is a
        ; known video site; with neither, only the top-most browser window (and only if nothing covers it).
        playing := (pb = 4)
        if (!playing && pb != 5 && pb != 3) {
            ; No media-session answer: fall back to "this browser has audible audio", checked on its maximized / fullscreen windows
            for w in winList {
                if (w.monIdx > 0 && WinExist("ahk_id " w.hwnd)) {
                    try {
                        if (WinGetMinMax("ahk_id " w.hwnd) = 1 || w.fsMon > 0) {
                            wPid := 0
                            try wPid := WinGetPID("ahk_id " w.hwnd)
                            if (wPid > 0 && HasSustainedBrowserAudio(wPid, w.exe)) {
                                playing := true
                                break
                            }
                        }
                    }
                }
            }
        }
        if playing {
            matchedVideoTab := false
            for w in winList {
                if (w.monIdx > 0 && (w.fsMon > 0 || IsKnownVideoTabTitle(w.title)) && WinExist("ahk_id " w.hwnd)) {
                    try {
                        isMaxOrFs := (WinGetMinMax("ahk_id " w.hwnd) = 1 || IsWindowFullscreenOnMonitor(w.hwnd, w.monIdx))
                        if (!isMaxOrFs || !IsWindowCoveredOnMonitor(w.hwnd, w.monIdx)) {
                            activeMons[w.monIdx] := true
                            matchedVideoTab := true
                        }
                    }
                }
            }
            w1 := winList[1]
            if (!matchedVideoTab && !BrowserHiddenOwnerActive(repExe) && w1.monIdx > 0 && WinExist("ahk_id " w1.hwnd)) {    ; [minimized-owner-fix]
                try {
                    isMaxOrFs1 := (WinGetMinMax("ahk_id " w1.hwnd) = 1 || IsWindowFullscreenOnMonitor(w1.hwnd, w1.monIdx))
                    if (!isMaxOrFs1 || !IsWindowCoveredOnMonitor(w1.hwnd, w1.monIdx)) {
                        activeMons[w1.monIdx] := true
                    }
                }
            }
        }
    }

    return activeMons
}

IsCompGameRunning() {
    global cachedCompRunning, lastCompCheckTick, Comp_Game_Processes
    if (A_TickCount - lastCompCheckTick < 1000) {
        return cachedCompRunning
    }
    lastCompCheckTick := A_TickCount

    for proc in Comp_Game_Processes {
        if ProcessExist(proc) {
            cachedCompRunning := true
            return true
        }
    }
    cachedCompRunning := false
    return false
}

; True when a competitive game is running AND its own window is on this monitor (a monitor that merely
; inherited the game state through "game carryover" does not count).
IsCompGameOnMonitor(mon) {
    if !IsCompGameRunning() {
        return false
    }
    try {
        info := GetMonitorContextInfo(mon)
        return (info.ctx = "comp_game" && info.carried = 0)
    }
    return false
}