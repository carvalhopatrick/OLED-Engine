#Requires AutoHotkey v2.0
; ==============================================================================
; SelfTest.ahk  -  Diagnostic report window with a "Run Self-Test" button
;
; Part of OLED Engine. Included by OLED_Engine.ahk; do not run this file on its own.
; ShowHideDiagnostics() (Logging.ahk, Ctrl+Alt+H) builds the report text and calls SelfTest.Show(report).
;
; The self-test is SAFE: every check that touches the screen / cursor / icons is a few hundred ms long, is undone in a
; try / finally, and is skipped when that thing is already dimmed / hidden / in use. Results: PASS / FAIL / SKIP / INFO.
;   [Copy all] puts the report + results on the clipboard so they can be pasted into a chat.
; ==============================================================================
class SelfTest {
    static Gui       := ""
    static Edt       := ""
    static BtnRun    := ""
    static TxtStatus := ""
    static Report    := ""
    static Summary   := ""
    static Results   := []
    static Running   := false

    ; ---- window -----------------------------------------------------------------
    static Show(report) {
        this.Report  := report
        this.Results := []
        this.Summary := ""
        if IsObject(this.Gui) {
            try this.Gui.Destroy()
        }
        g := Gui("+AlwaysOnTop", "OLED Engine - diagnostic report")
        g.MarginX := 12
        g.MarginY := 10
        g.SetFont("s9", "Consolas")
        this.Edt := g.AddEdit("w640 r24 ReadOnly -Wrap +HScroll", report "`n(copied to the clipboard)")
        g.SetFont("s9", "Segoe UI")
        this.BtnRun := g.AddButton("w130 h30", "Run Self-Test")
        btnCopy  := g.AddButton("x+8 w100 h30", "Copy all")
        btnClose := g.AddButton("x+8 w90 h30 Default", "Close")
        this.TxtStatus := g.AddText("x+14 yp+7 w280", "")
        this.BtnRun.OnEvent("Click", (*) => SelfTest.Run())
        btnCopy.OnEvent("Click", (*) => SelfTest.Copy())
        btnClose.OnEvent("Click", (*) => SelfTest.Close())
        g.OnEvent("Close", (*) => SelfTest.Close())
        g.OnEvent("Escape", (*) => SelfTest.Close())
        this.Gui := g
        g.Show()
    }

    static Close() {
        if IsObject(this.Gui) {
            try this.Gui.Destroy()
        }
        this.Gui := ""
    }

    static Copy() {
        A_Clipboard := this.FullText()
        this.SetStatus("Copied to the clipboard.")
    }

    static SetStatus(txt) {
        try this.TxtStatus.Text := txt
    }

    static ResultText() {
        out := "===== SELF-TEST (" FormatTime(, "yyyy-MM-dd HH:mm:ss") ") =====`n"
        for r in this.Results {
            out .= "[" r.status "] " r.name (r.detail != "" ? "  -  " r.detail : "") "`n"
        }
        if (this.Summary != "") {
            out .= "`n" this.Summary "`n"
        }
        return out
    }

    static FullText() {
        return this.Report (this.Results.Length ? "`n`n" this.ResultText() : "")
    }

    static Refresh() {
        try {
            this.Edt.Value := this.FullText()
            SendMessage(0x115, 7, 0, this.Edt)    ; WM_VSCROLL / SB_BOTTOM: keep the newest result in view
        }
    }

    static Add(name, status, detail := "") {
        this.Results.Push({ name: name, status: status, detail: detail })
        this.Refresh()
    }

    ; ---- runner -----------------------------------------------------------------
    static Run() {
        if this.Running {
            return
        }
        this.Running := true
        this.Results := []
        this.Summary := ""
        try this.BtnRun.Enabled := false
        this.SetStatus("Running self-test... (screen may flicker briefly)")
        t0 := A_TickCount
        tests := [
            ["Modules loaded",       ObjBindMethod(this, "TestModules")],
            ["Settings file",        ObjBindMethod(this, "TestSettings")],
            ["Monitors",             ObjBindMethod(this, "TestMonitors")],
            ["HDR state",            ObjBindMethod(this, "TestHdr")],
            ["Wake / Gentle settings", ObjBindMethod(this, "TestWakeSettings")],
            ["Hotkeys",              ObjBindMethod(this, "TestHotkeys")],
            ["Tray menu",            ObjBindMethod(this, "TestTray")],
            ["Never Dim",            ObjBindMethod(this, "TestNeverDim")],
            ["Never Dim rules",      ObjBindMethod(this, "TestNeverDimRules")],
            ["Live Status",          ObjBindMethod(this, "TestLiveStatus")],
            ["Pause dimming",        ObjBindMethod(this, "TestPause")],
            ["Settings window",      ObjBindMethod(this, "TestSettingsWindow")],
            ["Theme settings",       ObjBindMethod(this, "TestThemeSettings")],
            ["Accent colour",        ObjBindMethod(this, "TestAccent")],
            ["Theme palette",        ObjBindMethod(this, "TestThemePalette")],
            ["Backdrop on a window", ObjBindMethod(this, "TestBackdropWindow")],
            ["Manual dim (Monitor 1)", ObjBindMethod(this, "TestManualDim")],
            ["Manual dim (other monitors)", ObjBindMethod(this, "TestManualExtra")],
            ["Dim overlay (Monitor 1)", ObjBindMethod(this, "TestPrimaryDim")],
            ["Dim overlay (other monitors)", ObjBindMethod(this, "TestExtraDim")],
            ["Desktop icons",        ObjBindMethod(this, "TestIcons")],
            ["Cursor hide",          ObjBindMethod(this, "TestCursor")],
            ["Logging",              ObjBindMethod(this, "TestLogging")]
        ]
        for t in tests {
            try {
                t[2]()
            } catch as e {
                this.Add(t[1], "FAIL", "error: " e.Message " (" e.What ", line " e.Line ")")
            }
        }
        p := 0, f := 0, s := 0
        for r in this.Results {
            if (r.status = "PASS") {
                p += 1
            } else if (r.status = "FAIL") {
                f += 1
            } else if (r.status = "SKIP") {
                s += 1
            }
        }
        this.Summary := (f ? "RESULT: " f " FAILED" : "RESULT: ALL OK") "  (" p " passed, " f " failed, " s " skipped, " Round((A_TickCount - t0) / 1000, 1) " s)"
        this.Refresh()
        try DebugLogEvent("Self-test: " StrReplace(this.ResultText(), "`n", " | "))
        this.SetStatus(f ? "Done - " f " check(s) failed. Use Copy all and send it." : "Done - everything passed.")
        this.Running := false
        try this.BtnRun.Enabled := true
    }

    ; ---- tests ------------------------------------------------------------------
    static TestModules() {
        names := ["CheckIdleActivity", "RunDesktopHideLogic", "SetDesktopIconsTarget", "ApplyDesktopListViewAlpha",
            "HideSystemCursors", "RestoreSystemCursors", "StartPrimaryOverlayFade", "StartExtraFade",
            "GetAllMonitorContexts", "IsExcludedProcessRunning", "GetMoviePlayingMonitorsCached", "SyncWakeHooks",
            "SetupTrayMenu", "GetLiveStatusLines", "BrowserChromeApplySettings", "DebugLogEvent",
            "NeverDim", "ZoneDimming", "PanelZones"]
        missing := ""
        for name in names {
            ok := false
            try ok := IsObject(%name%)
            if !ok {
                missing .= (missing != "" ? ", " : "") name
            }
        }
        build := ""
        try build := BUILD_ID
        if (missing != "") {
            this.Add("Modules loaded", "FAIL", "missing: " missing)
        } else {
            this.Add("Modules loaded", "PASS", names.Length " core functions / classes found" (build != "" ? " (build " build ")" : ""))
        }
    }

    static TestSettings() {
        ini := IniPath
        if !FileExist(ini) {
            this.Add("Settings file", "FAIL", "settings.ini not found: " ini)
            return
        }
        SplitPath(ini, , &dir)
        tmp := dir "\oled_selftest.tmp"
        ok := false
        try {
            FileAppend("x", tmp)
            ok := FileExist(tmp) ? true : false
            FileDelete(tmp)
        }
        this.Add("Settings file", ok ? "PASS" : "FAIL", ok ? "found and its folder is writable" : "found, but its folder is NOT writable (settings cannot be saved): " dir)
    }

    static TestMonitors() {
        n := GetDetectedMonitorCount()
        pri := MonitorGetPrimary()
        if (n < 1) {
            this.Add("Monitors", "FAIL", "no monitors detected")
            return
        }
        MonitorGet(pri, &l, &t, &r, &b)
        this.Add("Monitors", "PASS", n " monitor(s), primary = Monitor " pri " (" (r - l) "x" (b - t) ")")
        ctxs := GetAllMonitorContexts()
        txt := ""
        Loop n {
            txt .= (txt != "" ? " | " : "") "M" A_Index ": " (ctxs.Has(A_Index) ? FriendlyCtx(ctxs[A_Index].ctx) : "?")
        }
        this.Add("Activity detection", "PASS", txt)
    }

    static TestHdr() {
        hdr := IsPrimaryDisplayHdrEnabled()
        this.Add("HDR state", "INFO", "Monitor 1 HDR is " (hdr ? "ON" : "off"))
    }

    static TestNeverDim() {
        if PresetNeverDimActive() {
            this.Add("Never Dim", "INFO", "a Never Dim preset is active: screens will not dim (icon / cursor hiding still runs)")
        } else if IsExcludedProcessRunning() {
            this.Add("Never Dim", "INFO", "screens are being kept awake by: " (NeverDim.Why != "" ? NeverDim.Why : "a Never Dim app") " (icon / cursor hiding still runs)")
        } else {
            this.Add("Never Dim", "INFO", "nothing is blocking dimming right now")
        }
    }

    static TestLiveStatus() {
        lines := GetLiveStatusLines(MonitorGetPrimary(), true)
        if (IsObject(lines) && lines.Length >= 2) {
            this.Add("Live Status", "PASS", lines[2])
        } else {
            this.Add("Live Status", "FAIL", "GetLiveStatusLines returned no text")
        }
    }

    static TestPrimaryDim() {
        if (isAutoPrimaryDimmed || isManualBlackoutOn || isManualPrimaryDimOn || currentPrimaryAlpha > 0) {
            this.Add("Dim overlay (Monitor 1)", "SKIP", "Monitor 1 is already dimmed / blacked out")
            return
        }
        shown := false
        tr := ""
        try {
            StartPrimaryOverlayFade(80, 0)
            Sleep(150)
            shown := DllCall("IsWindowVisible", "Ptr", PrimaryOverlayGui.Hwnd, "Int") ? true : false
            tr := WinGetTransparent(PrimaryOverlayGui.Hwnd)
        } finally {
            StartPrimaryOverlayFade(0, 0)
        }
        Sleep(100)
        gone := !DllCall("IsWindowVisible", "Ptr", PrimaryOverlayGui.Hwnd, "Int")
        if (shown && tr = 80 && gone && currentPrimaryAlpha = 0) {
            this.Add("Dim overlay (Monitor 1)", "PASS", "dimmed to 80/255, then cleared")
        } else {
            this.Add("Dim overlay (Monitor 1)", "FAIL", "visible=" shown ", alpha=" tr " (wanted 80), cleared afterwards=" (gone ? "yes" : "NO"))
        }
    }

    static TestExtraDim() {
        n := GetDetectedMonitorCount()
        if (n < 2) {
            this.Add("Dim overlay (other monitors)", "SKIP", "only one monitor detected")
            return
        }
        if (isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0 || extraMonDimmedSet.Count > 0 || ExtraDimmerGuis.Length > 0) {
            this.Add("Dim overlay (other monitors)", "SKIP", "another monitor is already dimmed")
            return
        }
        pri := MonitorGetPrimary()
        target := 0
        Loop n {
            if (A_Index != pri) {
                target := A_Index
                break
            }
        }
        found := false
        a := -1
        try {
            StartExtraFade(80, 0, target)
            Sleep(150)
            for entry in ExtraDimmerGuis {
                if (IsObject(entry) && entry.monIdx = target) {
                    found := true
                    a := ExtraEntryAlpha(entry)
                }
            }
        } finally {
            StartExtraFade(0, 0)
        }
        Sleep(100)
        clean := (ExtraDimmerGuis.Length = 0)
        if (found && a = 80 && clean) {
            this.Add("Dim overlay (other monitors)", "PASS", "Monitor " target " dimmed to 80/255, then cleared")
        } else {
            this.Add("Dim overlay (other monitors)", "FAIL", "Monitor " target ": overlay found=" (found ? "yes" : "NO") ", alpha=" a " (wanted 80), cleared afterwards=" (clean ? "yes" : "NO"))
        }
    }

    static TestIcons() {
        cfg := "fade on idle: " (Desktop_Hide_Enabled ? "ON, after " GetDesktopIdleSec() " s" : "OFF")
        lv := GetDesktopListViewHwnd()
        if !lv {
            this.Add("Desktop icons", "FAIL", "Explorer's desktop icon list was not found (" cfg ")")
            return
        }
        if areDesktopIconsHidden {
            this.Add("Desktop icons", "SKIP", "icons are hidden right now (" cfg ")")
            return
        }
        if IsDesktopHoldActive(A_TickCount) {
            this.Add("Desktop icons", "SKIP", "a rename / right-click menu is open on the desktop")
            return
        }
        key := 0, a := 255, fl := 0
        hid := false
        try {
            ApplyDesktopListViewAlpha(lv, 0)
            Sleep(120)
            if DllCall("GetLayeredWindowAttributes", "Ptr", lv, "UInt*", &key, "UChar*", &a, "UInt*", &fl, "Int") {
                hid := (a <= 1)
            }
        } finally {
            ApplyDesktopListViewAlpha(lv, IconVisibleAlpha())
        }
        Sleep(120)
        ex := DllCall("GetWindowLongPtr", "Ptr", lv, "Int", -20, "Ptr")
        restored := false
        if !(ex & 0x80000) {
            restored := true
        } else {
            a2 := 0
            if DllCall("GetLayeredWindowAttributes", "Ptr", lv, "UInt*", &key, "UChar*", &a2, "UInt*", &fl, "Int") {
                restored := (a2 = IconVisibleAlpha())
            }
        }
        if (hid && restored) {
            this.Add("Desktop icons", "PASS", "hid and restored OK (" cfg ")")
        } else {
            this.Add("Desktop icons", "FAIL", "hidden=" (hid ? "yes" : "NO (alpha " a ")") ", restored=" (restored ? "yes" : "NO") " (" cfg ")")
        }
    }

    static TestCursor() {
        if (isCursorIdleHidden || areCursorsHidden) {
            this.Add("Cursor hide", "SKIP", "the cursor is hidden right now")
            return
        }
        blankOk := false
        try {
            HideSystemCursors(true)
            Critical("Off")    ; HideSystemCursors leaves this thread uninterruptible
            blankOk := IsSystemCursorBlank(32512)
        } finally {
            RestoreSystemCursors()
        }
        Sleep(80)
        backOk := !IsSystemCursorBlank(32512)
        if (blankOk && backOk) {
            this.Add("Cursor hide", "PASS", "arrow cursor blanked and restored (hide on idle: " (Cursor_Hide_Enabled ? "ON" : "OFF") ")")
        } else {
            this.Add("Cursor hide", "FAIL", "blanked=" (blankOk ? "yes" : "NO") ", restored=" (backOk ? "yes" : "NO") " (press Ctrl+Alt+C if the cursor looks wrong)")
        }
    }

    ; ---- extra checks: rules, hotkeys, tray, settings window, reversible actions -------
    static TestWakeSettings() {
        names := ["Move", "Click", "Move + Click"]
        txt := ""
        bad := ""
        Loop GetDetectedMonitorCount() {
            w := GetWakeMode(A_Index)
            g := GetGentleDim(A_Index)
            if !(IsInteger(w) && w >= 1 && w <= 3) {
                bad .= "Monitor " A_Index " wake mode = '" w "'; "
                continue
            }
            txt .= (txt != "" ? " | " : "") "M" A_Index ": wake " names[w] ", gentle " (g ? "on" : "off")
        }
        this.Add("Wake / Gentle settings", bad = "" ? "PASS" : "FAIL", bad = "" ? txt : RTrim(bad, "; "))
    }

    static TestHotkeys() {
        bad := ""
        seen := Map()
        total := 0
        for key in ["CursorRestore", "Diagnostics", "DevReload", "OpenSettings"] {
            hk := NormalizeUtilityHotkey(Trim(GetUtilityHotkeyVar(key)))
            if (hk = "") {
                continue
            }
            found := false
            for it in RegisteredUtilityHotkeys {
                if (it.HasProp("key") && it.key = key && it.hk = hk && it.ok) {
                    found := true
                    break
                }
            }
            if !found {
                bad .= "Utility hotkey " key " ('" hk "') is not registered; "
            }
        }
        for it in RegisteredUtilityHotkeys {
            total += 1
            if (!IsObject(it.fn) || it.hk = "") {
                bad .= "a utility hotkey has no key / handler; "
                continue
            }
            if seen.Has(it.hk) {
                bad .= "'" it.hk "' is used twice; "
            }
            seen[it.hk] := true
        }
        Loop Min(MAX_MONITORS, GetDetectedMonitorCount()) {
            hk := Trim(GetMonitorHotkeyVar(A_Index))
            if (hk = "") {
                continue
            }
            found := false
            for it in RegisteredHotkeysList {
                if (it.hk = hk) {
                    found := true
                    break
                }
            }
            if !found {
                bad .= "Monitor " A_Index " hotkey '" hk "' is not registered (invalid or already taken); "
                continue
            }
            total += 1
            if seen.Has(hk) {
                bad .= "'" hk "' is used twice; "
            }
            seen[hk] := true
        }
        this.Add("Hotkeys", bad = "" ? "PASS" : "FAIL", bad = "" ? total " hotkey(s) registered, no duplicates (nothing was pressed)" : RTrim(bad, "; "))
    }

    static TestTray() {
        names := ["OpenSettingsGui", "ShowOledCareStatus", "ToggleAutomationPause", "TrayPauseFor", "ResumeDimmingNow",
            "TogglePrimaryDimOrBlackout", "ToggleSpecificExtraMonitor", "ToggleAutoDimMaster", "ToggleDesktopIconsAndCursorNow",
            "ToggleHdrSdrMode", "ToggleActiveHdrSdrSwitch", "MarkPixelRefreshed", "RefreshTrayPresetsMenu", "RefreshTrayHideMenu",
            "RefreshTrayPauseMenu"]
        missing := ""
        for name in names {
            ok := false
            try ok := IsObject(%name%)
            if !ok {
                missing .= (missing != "" ? ", " : "") name
            }
        }
        cnt := 0
        try cnt := DllCall("GetMenuItemCount", "Ptr", A_TrayMenu.Handle, "Int")
        noLabel := ""
        enabled := 0
        for item in TrayMenuItems {
            if !item.enabled {
                continue
            }
            enabled += 1
            lbl := ""
            try lbl := GetTrayItemMenuLabel(item.id)
            if (lbl = "") {
                noLabel .= (noLabel != "" ? ", " : "") item.id
            }
        }
        if (missing != "") {
            this.Add("Tray menu", "FAIL", "missing handlers: " missing)
        } else if (noLabel != "") {
            this.Add("Tray menu", "FAIL", "items with no label: " noLabel)
        } else if (cnt < 3) {
            this.Add("Tray menu", "FAIL", "the tray menu has only " cnt " entries")
        } else {
            this.Add("Tray menu", "PASS", cnt " entries, " enabled " enabled item(s) labelled, " names.Length " handlers found (nothing was clicked)")
        }
    }

    static TestNeverDimRules() {
        ; Pure parsing checks: they never touch the live Never Dim list.
        cases := [["obs64.exe", "obs64.exe", 31], ["game.exe:F", "game.exe", 1], ["zoom.exe:WBN", "zoom.exe", 28],
            ["old.exe:-", "old.exe", 0], ["x.exe:fm", "x.exe", 3]]
        bad := ""
        for c in cases {
            items := NeverDim.ParseItems(c[1])
            if (items.Length != 1 || items[1].exe != c[2] || items[1].mask != c[3]) {
                bad .= "'" c[1] "' parsed wrong; "
            }
        }
        items := NeverDim.ParseItems("a.exe:F, A.exe:M ,  , b.exe")
        if (items.Length != 2 || items[1].mask != 3 || items[2].mask != 31) {
            bad .= "duplicate / blank handling wrong; "
        }
        if (NeverDim.Summary(31) != "Always (any state)" || NeverDim.Summary(0) != "Never (rule is off)" || NeverDim.Summary(5) != "Fullscreen, Windowed") {
            bad .= "rule summary text wrong; "
        }
        this.Add("Never Dim rules", bad = "" ? "PASS" : "FAIL", bad = "" ? (cases.Length + 2) " parsing checks OK (F / M / W / B / N letters, :- off, duplicates, blanks)" : RTrim(bad, "; "))
    }

    static TestPause() {
        if isAutomationPaused {
            this.Add("Pause dimming", "SKIP", "dimming is already paused")
            return
        }
        pausedOk := false
        try {
            TrayPauseFor(5)
            pausedOk := (isAutomationPaused && pauseResumeAtTick > A_TickCount + 240000)
        } finally {
            if isAutomationPaused {
                ResumeDimmingNow()
            }
        }
        resumedOk := (!isAutomationPaused && pauseResumeAtTick = 0)
        if (pausedOk && resumedOk) {
            this.Add("Pause dimming", "PASS", "paused for 5 min, then resumed")
        } else {
            this.Add("Pause dimming", "FAIL", "paused=" (pausedOk ? "yes" : "NO") ", resumed=" (resumedOk ? "yes" : "NO") " (check the tray: Pause Dimming > Resume)")
        }
    }

    static TestSettingsWindow() {
        if IsObject(SettingsGui) {
            this.Add("Settings window", "SKIP", "Settings is already open - close it and run the test again")
            return
        }
        OpenSettingsGui()
        t := A_TickCount
        while (!IsObject(SettingsGui) && A_TickCount - t < 4000) {
            Sleep(50)
        }
        if !IsObject(SettingsGui) {
            this.Add("Settings window", "FAIL", "the Settings window did not open")
            return
        }
        tabCount := 0
        boxes := 0
        vis := false
        try {
            Sleep(300)
            tabCount := SendMessage(0x1304, 0, 0, SettingsTabsCtrl.Hwnd)    ; TCM_GETITEMCOUNT
            boxes := LiveStatusRefs.Length
            vis := DllCall("IsWindowVisible", "Ptr", SettingsGui.Hwnd, "Int") ? true : false
        } finally {
            try CloseSettingsGuiFaded()
        }
        Sleep(200)
        closed := !IsObject(SettingsGui)
        if (vis && tabCount >= 1 && closed) {
            this.Add("Settings window", "PASS", "opened, " tabCount " tabs built, " boxes " Live Status box(es), closed again (no setting was changed)")
        } else {
            this.Add("Settings window", "FAIL", "visible=" (vis ? "yes" : "NO") ", tabs=" tabCount ", closed again=" (closed ? "yes" : "NO"))
        }
    }

    static TestManualDim() {
        if (isAutoPrimaryDimmed || isManualBlackoutOn || isManualPrimaryDimOn || currentPrimaryAlpha > 0) {
            this.Add("Manual dim (Monitor 1)", "SKIP", "Monitor 1 is already dimmed / blacked out")
            return
        }
        if (GetActivePrimaryDimAlpha() <= 0) {
            this.Add("Manual dim (Monitor 1)", "SKIP", "Monitor 1 Dim Level is 0%")
            return
        }
        engaged := false
        kind := ""
        try {
            TogglePrimaryDimOrBlackout()
            engaged := (isManualBlackoutOn || isManualPrimaryDimOn)
            kind := isManualBlackoutOn ? "blackout" : "dim"
            Sleep(Min(Primary_Fade_Ms, 1500) + 200)
        } finally {
            if (isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed) {
                TogglePrimaryDimOrBlackout()
            }
        }
        Sleep(300)
        cleared := (!isManualBlackoutOn && !isManualPrimaryDimOn && currentPrimaryAlpha = 0)
        if (engaged && cleared) {
            this.Add("Manual dim (Monitor 1)", "PASS", "manual " kind " switched on, then off (may play your dim / wake sounds)")
        } else {
            this.Add("Manual dim (Monitor 1)", "FAIL", "switched on=" (engaged ? "yes" : "NO") ", cleared afterwards=" (cleared ? "yes" : "NO") " (press your Monitor 1 hotkey if the screen stays dim)")
        }
    }

    static TestManualExtra() {
        n := GetDetectedMonitorCount()
        if (n < 2) {
            this.Add("Manual dim (other monitors)", "SKIP", "only one monitor detected")
            return
        }
        if (isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0 || extraMonDimmedSet.Count > 0) {
            this.Add("Manual dim (other monitors)", "SKIP", "another monitor is already dimmed")
            return
        }
        pri := MonitorGetPrimary()
        target := 0
        Loop n {
            if (A_Index != pri && GetEffectiveExtraMonAlpha(A_Index) > 0) {
                target := A_Index
                break
            }
        }
        if !target {
            this.Add("Manual dim (other monitors)", "SKIP", "every other monitor has Dim Level 0%")
            return
        }
        engaged := false
        try {
            ToggleSpecificExtraMonitor(target)
            engaged := (isManualExtraDimOn || manualExtraMonSet.Has(target))
            Sleep(500)
        } finally {
            if (isManualExtraDimOn || manualExtraMonSet.Count > 0) {
                ToggleSpecificExtraMonitor(target)
            }
        }
        Sleep(300)
        cleared := (!isManualExtraDimOn && manualExtraMonSet.Count = 0)
        if (engaged && cleared) {
            this.Add("Manual dim (other monitors)", "PASS", "Monitor " target " dimmed by hand, then woken")
        } else {
            this.Add("Manual dim (other monitors)", "FAIL", "Monitor " target ": switched on=" (engaged ? "yes" : "NO") ", cleared afterwards=" (cleared ? "yes" : "NO"))
        }
    }

    ; ---- colours / themes / accents / backdrops ---------------------------------------
    ; These never switch your real theme and never save anything (changing the theme rewrites the script file).
    ; They check the saved values, then run the palette code with temporary values and put everything back.
    static TestThemeSettings() {
        bad := ""
        if !(UI_Accent_Mode = "windows" || UI_Accent_Mode = "custom") {
            bad .= "accent mode '" UI_Accent_Mode "' is not windows / custom; "
        }
        if (UI_Accent_Mode = "custom" && !RegExMatch(UI_Accent_Color, "i)^[0-9a-f]{6}$")) {
            bad .= "accent colour '" UI_Accent_Color "' is not RRGGBB; "
        }
        if (UI_Custom_Color != "" && !RegExMatch(UI_Custom_Color, "i)^[0-9a-f]{6}$")) {
            bad .= "background colour '" UI_Custom_Color "' is not RRGGBB; "
        }
        known := false
        for m in BackdropModes() {
            if (m = UI_Backdrop) {
                known := true
            }
        }
        if !known {
            bad .= "backdrop '" UI_Backdrop "' is not none / mica / micaalt / acrylic; "
        }
        if (bad != "") {
            this.Add("Theme settings", "FAIL", RTrim(bad, "; "))
            return
        }
        bd := ThemeBackdropActive ? UI_Backdrop " (active)" : (UI_Backdrop != "none" ? UI_Backdrop " (NOT active: needs Windows 11 22H2+)" : "none")
        bg := (UI_Custom_Color != "") ? ("#" UI_Custom_Color (ThemeBackdropActive ? " (unused while a backdrop is on)" : "")) : "plain"
        this.Add("Theme settings", "PASS", (UI_Dark_Mode ? "Dark" : "Light") ", background " bg ", accent " (UI_Accent_Mode = "custom" ? "#" UI_Accent_Color : "follows Windows") ", backdrop " bd)
    }

    static TestAccent() {
        sys := GetSystemAccentColorBGR()
        cur := GetWindowsAccentColorBGR()
        if !(IsInteger(sys) && IsInteger(cur) && IsInteger(ThemeAccentRgb)) {
            this.Add("Accent colour", "FAIL", "the accent colour could not be read")
            return
        }
        if (cur != RgbToBgr(ThemeAccentRgb)) {
            this.Add("Accent colour", "FAIL", "the colour used by sliders / toggles does not match the theme accent")
            return
        }
        this.Add("Accent colour", "PASS", "in use: #" Format("{:06X}", ThemeAccentRgb) " (Windows accent is #" Format("{:06X}", RgbToBgr(sys)) ")")
    }

    static TestThemePalette() {
        global UI_Dark_Mode, UI_Custom_Color, UI_Accent_Mode, UI_Accent_Color, UI_Backdrop
        sDark := UI_Dark_Mode, sCust := UI_Custom_Color, sAm := UI_Accent_Mode, sAc := UI_Accent_Color, sBd := UI_Backdrop
        scen := [
            { n: "Dark, plain",               dark: true,  cust: "",       bd: "none",    am: "custom",  ac: "FD8C7A" },
            { n: "Light, plain",              dark: false, cust: "",       bd: "none",    am: "custom",  ac: "0078D4" },
            { n: "Custom dark background",    dark: true,  cust: "202030", bd: "none",    am: "custom",  ac: "FD8C7A" },
            { n: "Custom light background",   dark: false, cust: "F0F0F0", bd: "none",    am: "custom",  ac: "0078D4" },
            { n: "Custom mid-tone background", dark: true, cust: "808080", bd: "none",    am: "custom",  ac: "FD8C7A" },
            { n: "Mica, dark",                dark: true,  cust: "000000", bd: "mica",    am: "custom",  ac: "FD8C7A" },
            { n: "Mica Alt, dark",            dark: true,  cust: "000000", bd: "micaalt", am: "custom",  ac: "FD8C7A" },
            { n: "Acrylic, light",            dark: false, cust: "",       bd: "acrylic", am: "custom",  ac: "0078D4" },
            { n: "Windows accent",            dark: true,  cust: "",       bd: "none",    am: "windows", ac: "FD8C7A" },
            { n: "Bad accent text",           dark: true,  cust: "",       bd: "none",    am: "custom",  ac: "zzzzzz" },
            { n: "Unknown backdrop name",     dark: true,  cust: "",       bd: "bogus",   am: "custom",  ac: "FD8C7A" }
        ]
        bad := ""
        try {
            for sc in scen {
                UI_Dark_Mode := sc.dark
                UI_Custom_Color := sc.cust
                UI_Backdrop := sc.bd
                UI_Accent_Mode := sc.am
                UI_Accent_Color := sc.ac
                RefreshThemeColors()
                wantActive := ((sc.bd = "mica" || sc.bd = "micaalt" || sc.bd = "acrylic") && BackdropSupported()) ? true : false
                if ((ThemeBackdropActive ? true : false) != wantActive) {
                    bad .= sc.n ": backdrop active=" (ThemeBackdropActive ? "yes" : "no") " (wanted " (wantActive ? "yes" : "no") "); "
                }
                if (sc.bd = "bogus" && UI_Backdrop != "none") {
                    bad .= sc.n ": was not reset to none; "
                }
                if (RegExMatch(sc.cust, "i)^[0-9a-f]{6}$") && !wantActive && UI_Dark_Mode != (RelLuminance(Integer("0x" sc.cust)) < 0.179)) {
                    bad .= sc.n ": dark / light was not derived from the colour; "
                }
                if (ContrastRatio(ThemeTextRgb, ThemeBgRgb) < 4.5 || ContrastRatio(ThemeTextRgb, ThemeSurfaceRgb) < 4.5) {
                    bad .= sc.n ": text is hard to read; "
                }
                if (ContrastRatio(ThemeAccentRgb, ThemeBgRgb) < 2.9) {
                    bad .= sc.n ": accent is hard to see; "
                }
            }
        } finally {
            UI_Dark_Mode := sDark
            UI_Custom_Color := sCust
            UI_Accent_Mode := sAm
            UI_Accent_Color := sAc
            UI_Backdrop := sBd
            RefreshThemeColors()    ; back to your real palette
        }
        this.Add("Theme palette", bad = "" ? "PASS" : "FAIL", bad = "" ? scen.Length " theme / colour / accent / backdrop combinations all readable (your real theme was put back)" : RTrim(bad, "; "))
    }

    static TestBackdropWindow() {
        if !BackdropSupported() {
            this.Add("Backdrop on a window", "SKIP", "needs Windows 11 22H2 or newer (this is " A_OSVersion ")")
            return
        }
        g := Gui("+ToolWindow", "OLED Engine self-test")
        bad := ""
        readable := true
        try {
            ApplyGuiTheme(g, UI_Dark_Mode)
            Sleep(200)
            dm := -1
            if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", g.Hwnd, "UInt", 20, "Int*", &dm, "UInt", 4) = 0 && dm != (UI_Dark_Mode ? 1 : 0)) {
                bad .= "dark title bar not applied; "
            }
            for pair in [["mica", 2], ["acrylic", 3], ["micaalt", 4], ["none", 1]] {
                hr := DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", g.Hwnd, "UInt", 38, "Int*", pair[2], "UInt", 4)
                if (hr != 0) {
                    bad .= pair[1] " rejected by Windows (0x" Format("{:X}", hr & 0xFFFFFFFF) "); "
                    continue
                }
                v := -1
                if (DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", g.Hwnd, "UInt", 38, "Int*", &v, "UInt", 4) = 0) {
                    if (v != pair[2]) {
                        bad .= pair[1] " read back as " v "; "
                    }
                } else {
                    readable := false
                }
            }
        } finally {
            try g.Destroy()
        }
        if (bad != "") {
            this.Add("Backdrop on a window", "FAIL", RTrim(bad, "; "))
        } else {
            this.Add("Backdrop on a window", "PASS", "Mica, Acrylic, Mica Alt and none accepted by Windows on a hidden test window" (readable ? " and read back correctly" : " (Windows does not allow reading the value back)"))
        }
    }

    static TestLogging() {
        DebugLogEvent("Self-test: logging check")
        this.Add("Logging", "PASS", "log call worked (the debug log file is only written while Debug_Log_Enabled is on)")
    }
}
