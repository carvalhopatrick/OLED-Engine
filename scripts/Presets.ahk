; ==============================================================================
; Presets.ahk  -  Per-app presets: data model, matching the running / focused app, reading and writing the presets ini
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (29):
;   NewPresetObj, PresetMax, PresetInt, InvalidatePresetCache, ClonePresetObj, PresetExeName,
;   PresetNormalizeExe, PresetHasExe, PresetNameTaken, PresetUniqueName, PresetSanitize,
;   PresetConflictName, PresetIsPinned, PresetTemplates, GetPresetForegroundExe, PresetAppRunning,
;   GetActivePresetIdx, GetPresetValue, PresetNeverDimActive, GetDesktopIdleSec, PresetTaskbarTarget,
;   PresetApplyTaskbar, ParsePresetsText, PresetToIniText, PresetsToIniText, LoadPresetsFromIni,
;   PresetNotifySaveFailure, SavePresetsToIni, PresetSummaryText
; ==============================================================================

; ------------------------------------------------------------------------------
; PRESETS - data model
; A preset is a named bundle of overrides that switches on while its apps run (or are focused), or when
; it is activated by hand. The first enabled preset in the list that matches wins (list order = priority).
; Every number is "0 = keep the normal setting".
; ------------------------------------------------------------------------------
NewPresetObj(name) {
    return { name: name, enabled: true, paths: [], neverDim: false, fgOnly: false, tbHide: false, m1Sec: 0, m1Dim: 0, m2Sec: 0, m2Dim: 0, deskSec: 0 }
}

PresetMax() {
    return 50
}

PresetInt(v, maxV := 3600) {
    return IsInteger(v) ? Max(0, Min(maxV, Integer(v))) : 0
}

InvalidatePresetCache() {
    global presetCacheTick, presetActiveIdx
    presetCacheTick := 0
    presetActiveIdx := 0
}

ClonePresetObj(src) {
    c := NewPresetObj(src.name)
    c.enabled := !!src.enabled
    c.neverDim := !!src.neverDim
    c.fgOnly := !!src.fgOnly
    c.tbHide := !!src.tbHide
    c.m1Sec := src.m1Sec
    c.m1Dim := src.m1Dim
    c.m2Sec := src.m2Sec
    c.m2Dim := src.m2Dim
    c.deskSec := src.deskSec
    for pa in src.paths {
        c.paths.Push(pa)
    }
    return c
}

; "C:\Apps\Foo\foo.exe" -> "foo.exe"; "foo.exe" -> "foo.exe"
PresetExeName(path) {
    p := Trim(path, " `t`"")
    if (p = "") {
        return ""
    }
    SplitPath(p, &exeName)
    return exeName
}

; Turns whatever the user typed into a clean .exe file name, or "" when it can't be one
PresetNormalizeExe(nm) {
    n := Trim(nm, " `t`"'")
    if (n = "") {
        return ""
    }
    SplitPath(n, &base)
    if (base = "" || StrLen(base) > 120 || RegExMatch(base, '[\*\?"<>\|/:]')) {
        return ""
    }
    if !RegExMatch(base, "i)\.exe$") {
        base .= ".exe"
    }
    return base
}

PresetHasExe(p, exeName) {
    for pa in p.paths {
        if (PresetExeName(pa) = exeName) {
            return true
        }
    }
    return false
}

PresetNameTaken(nm, skip, list) {
    for q in list {
        if (IsObject(skip) && ObjPtr(q) = ObjPtr(skip)) {
            continue
        }
        if (q.name = nm) {
            return true
        }
    }
    return false
}

PresetUniqueName(name, skip := "", list := "") {
    global Presets
    if !IsObject(list) {
        list := Presets
    }
    cand := name
    n := 1
    while PresetNameTaken(cand, skip, list) {
        n += 1
        cand := name " (" n ")"
    }
    return cand
}

; Makes any preset (loaded, imported or hand-edited) safe to use: clean name, no blank / duplicate apps, numbers in range
PresetSanitize(p, idx := 1) {
    p.name := Trim(StrReplace(StrReplace(p.name, "`r", " "), "`n", " "))
    if (p.name = "") {
        p.name := "Preset " idx
    }
    if (StrLen(p.name) > 48) {
        p.name := SubStr(p.name, 1, 48)
    }
    cleaned := []
    seen := Map()
    for pa in p.paths {
        en := PresetExeName(pa)
        if (en = "" || seen.Has(StrLower(en)) || cleaned.Length >= 40) {
            continue
        }
        seen[StrLower(en)] := 1
        cleaned.Push(pa)
    }
    p.paths := cleaned
    p.enabled := !!p.enabled
    p.neverDim := !!p.neverDim
    p.fgOnly := !!p.fgOnly
    p.tbHide := !!p.tbHide
    p.m1Sec := PresetInt(p.m1Sec)
    p.m1Dim := PresetInt(p.m1Dim, 100)
    p.m2Sec := PresetInt(p.m2Sec)
    p.m2Dim := PresetInt(p.m2Dim, 100)
    p.deskSec := PresetInt(p.deskSec)
}

; Name of an earlier (higher-priority) enabled preset that shares an app with p, or ""
PresetConflictName(p) {
    global Presets
    for q in Presets {
        if (ObjPtr(q) = ObjPtr(p)) {
            return ""
        }
        if !q.enabled {
            continue
        }
        for pa in p.paths {
            en := PresetExeName(pa)
            if (en != "" && PresetHasExe(q, en)) {
                return q.name
            }
        }
    }
    return ""
}

PresetIsPinned(p) {
    global presetPinned
    return IsObject(p) && IsObject(presetPinned) && ObjPtr(p) = ObjPtr(presetPinned)
}

; Ready-made starting points offered by the New button
PresetTemplates() {
    list := []

    t := NewPresetObj("Creative apps")
    t.label := "Creative apps (never dim)"
    t.paths := ["Resolve.exe", "Adobe Premiere Pro.exe", "AfterFX.exe", "Photoshop.exe", "Illustrator.exe", "blender.exe"]
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Meetings and calls")
    t.label := "Meetings and calls (never dim)"
    t.paths := ["Zoom.exe", "ms-teams.exe", "Teams.exe", "slack.exe"]
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Streaming and recording")
    t.label := "Streaming and recording (never dim)"
    t.paths := ["obs64.exe", "obs32.exe"]
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Presentations")
    t.label := "Presentations (never dim while focused)"
    t.paths := ["POWERPNT.EXE"]
    t.fgOnly := true
    t.neverDim := true
    list.Push(t)

    t := NewPresetObj("Reading and documents")
    t.label := "Reading and documents (slower dimming)"
    t.paths := ["AcroRd32.exe", "Acrobat.exe", "SumatraPDF.exe", "WINWORD.EXE"]
    t.fgOnly := true
    t.m1Sec := 120
    t.m2Sec := 60
    list.Push(t)

    t := NewPresetObj("Keep screens on")
    t.label := "Manual: keep screens on (use Activate Now)"
    t.neverDim := true
    list.Push(t)

    return list
}

; ------------------------------------------------------------------------------
; PRESETS - matching (what the engine asks, many times a second, so it is cached)
; ------------------------------------------------------------------------------
; Exe name of the window you are working in. Our own windows (Settings, overlays) never change the answer.
GetPresetForegroundExe() {
    global presetFgExe
    try {
        hwnd := WinExist("A")
        if hwnd {
            pid := WinGetPID("ahk_id " hwnd)
            if (pid != ProcessExist()) {
                presetFgExe := WinGetProcessName("ahk_id " hwnd)
            }
        }
    }
    return presetFgExe
}

PresetAppRunning(p) {
    fgExe := ""
    if p.fgOnly {
        fgExe := GetPresetForegroundExe()
        if (fgExe = "") {
            return false
        }
    }
    for path in p.paths {
        exeName := PresetExeName(path)
        if (exeName = "") {
            continue
        }
        if (fgExe != "") {
            if (exeName = fgExe) {
                return true
            }
        } else if ProcessExist(exeName) {
            return true
        }
    }
    return false
}

GetActivePresetIdx(force := false) {
    global Presets, presetActiveIdx, presetCacheTick, presetPinned
    if (!force && (A_TickCount - presetCacheTick) < 1500) {
        return presetActiveIdx
    }
    presetCacheTick := A_TickCount
    found := 0
    ; A preset activated by hand wins over everything, until it is released, disabled or deleted
    if IsObject(presetPinned) {
        for i, p in Presets {
            if (ObjPtr(p) = ObjPtr(presetPinned)) {
                if p.enabled {
                    found := i
                }
                break
            }
        }
        if !found {
            presetPinned := ""
        }
    }
    if !found {
        for i, p in Presets {
            if (p.enabled && PresetAppRunning(p)) {
                found := i
                break
            }
        }
    }
    if (found != presetActiveIdx) {
        presetActiveIdx := found
        DebugLogEvent(found ? ("Preset active: " Presets[found].name) : "No preset active - using the normal settings")
        SetTimer(PresetApplyTaskbar, -150)
    }
    return presetActiveIdx
}

GetPresetValue(key) {
    global Presets
    idx := GetActivePresetIdx()
    if (idx < 1 || idx > Presets.Length) {
        return 0
    }
    p := Presets[idx]
    return p.HasProp(key) ? p.%key% : 0
}

PresetNeverDimActive() {
    return !!GetPresetValue("neverDim")
}

GetDesktopIdleSec() {
    global Desktop_Idle_Sec
    v := GetPresetValue("deskSec")
    return (v > 0) ? v : Desktop_Idle_Sec
}

; The taskbar hides when the General-tab switch is on, or while a preset with "Hide the taskbar" is active
PresetTaskbarTarget() {
    global Taskbar_AutoHide_Enabled
    if Taskbar_AutoHide_Enabled {
        return true
    }
    return (GetPresetValue("tbHide") && !GetPresetValue("neverDim")) ? true : false
}

PresetApplyTaskbar() {
    try SyncWindowsTaskbarAutoHide(PresetTaskbarTarget())
}

; ------------------------------------------------------------------------------
; PRESETS - storage (<script>.presets.ini, written atomically with a .bak of the previous save)
; ------------------------------------------------------------------------------
ParsePresetsText(text, extras := "") {
    list := []
    cur := ""
    section := ""
    if (SubStr(text, 1, 1) = Chr(0xFEFF)) {
        text := SubStr(text, 2)
    }
    for rawLine in StrSplit(StrReplace(text, "`r", ""), "`n") {
        ln := Trim(rawLine)
        if (ln = "" || SubStr(ln, 1, 1) = ";") {
            continue
        }
        if (ln = "[Extras]") {
            section := "extras"
            continue
        }
        if (ln = "[Preset]") {
            cur := NewPresetObj("")
            list.Push(cur)
            section := "preset"
            continue
        }
        if (SubStr(ln, 1, 1) = "[") {
            section := ""
            continue
        }
        eq := InStr(ln, "=")
        if !eq {
            continue
        }
        k := Trim(SubStr(ln, 1, eq - 1))
        v := Trim(SubStr(ln, eq + 1))
        if (section = "extras") {
            if IsObject(extras) {
                extras[k] := v
            }
        } else if (section = "preset" && IsObject(cur)) {
            switch k {
                case "Name": cur.name := v
                case "Enabled": cur.enabled := (v = "1")
                case "Paths": cur.paths := (v = "") ? [] : StrSplit(v, "|", " `t")
                case "NeverDim": cur.neverDim := (v = "1")
                case "FgOnly": cur.fgOnly := (v = "1")
                case "TbHide": cur.tbHide := (v = "1")
                case "M1Sec": cur.m1Sec := PresetInt(v)
                case "M1Dim": cur.m1Dim := PresetInt(v, 100)
                case "M2Sec": cur.m2Sec := PresetInt(v)
                case "M2Dim": cur.m2Dim := PresetInt(v, 100)
                case "DeskSec": cur.deskSec := PresetInt(v)
            }
        }
    }
    return list
}

PresetToIniText(p) {
    t := "`n[Preset]`n"
    t .= "Name=" StrReplace(StrReplace(p.name, "`r", " "), "`n", " ") "`n"
    t .= "Enabled=" (p.enabled ? 1 : 0) "`n"
    t .= "Paths=" JoinArray(p.paths, "|") "`n"
    t .= "NeverDim=" (p.neverDim ? 1 : 0) "`n"
    t .= "FgOnly=" (p.fgOnly ? 1 : 0) "`n"
    t .= "TbHide=" (p.tbHide ? 1 : 0) "`n"
    t .= "M1Sec=" p.m1Sec "`n"
    t .= "M1Dim=" p.m1Dim "`n"
    t .= "M2Sec=" p.m2Sec "`n"
    t .= "M2Dim=" p.m2Dim "`n"
    t .= "DeskSec=" p.deskSec "`n"
    return t
}

PresetsToIniText(list, withExtras := true) {
    global Taskbar_AutoHide_Enabled, LongIdle_Off_Enabled, LongIdle_Off_Min, LongIdle_Off_Monitors, Run_As_Admin
    global Browser_Dim_Enabled, Browser_Dim_Percent, Browser_Dim_Delay_Sec, Browser_Dim_VideoOnly, Browser_Dim_MaximizedOnly, Browser_Dim_FallbackH
    out := ""
    if withExtras {
        out .= "[Extras]`n"
        out .= "TaskbarAutoHide=" (Taskbar_AutoHide_Enabled ? 1 : 0) "`n"
        out .= "LongIdleOff=" (LongIdle_Off_Enabled ? 1 : 0) "`n"
        out .= "LongIdleMin=" LongIdle_Off_Min "`n"
        out .= "LongIdleMonitors=" LongIdle_Off_Monitors "`n"
        out .= "RunAsAdmin=" (Run_As_Admin ? 1 : 0) "`n"
        out .= "BrowserDim=" (Browser_Dim_Enabled ? 1 : 0) "`n"
        out .= "BrowserDimPct=" Browser_Dim_Percent "`n"
        out .= "BrowserDimDelay=" Browser_Dim_Delay_Sec "`n"
        out .= "BrowserDimVideoOnly=" (Browser_Dim_VideoOnly ? 1 : 0) "`n"
        out .= "BrowserDimMaxOnly=" (Browser_Dim_MaximizedOnly ? 1 : 0) "`n"
        out .= "BrowserDimFallbackH=" Browser_Dim_FallbackH "`n"
    }
    for p in list {
        out .= PresetToIniText(p)
    }
    return out
}

LoadPresetsFromIni() {
    global Presets, PresetsIniPath, Taskbar_AutoHide_Enabled, LongIdle_Off_Enabled, LongIdle_Off_Min, LongIdle_Off_Monitors, Run_As_Admin
    global Browser_Dim_Enabled, Browser_Dim_Percent, Browser_Dim_Delay_Sec, Browser_Dim_VideoOnly, Browser_Dim_MaximizedOnly, Browser_Dim_FallbackH
    Presets := []
    ; Main file first; if it is unreadable or damaged, fall back to the backup of the previous save
    for srcPath in [PresetsIniPath, PresetsIniPath ".bak"] {
        if !FileExist(srcPath) {
            continue
        }
        text := ""
        try {
            text := FileRead(srcPath, "UTF-8")
        } catch {
            continue
        }
        if (Trim(text) = "") {
            continue
        }
        extras := Map()
        list := ParsePresetsText(text, extras)
        if (list.Length = 0 && extras.Count = 0) {
            continue
        }
        if extras.Has("TaskbarAutoHide") {
            Taskbar_AutoHide_Enabled := (extras["TaskbarAutoHide"] = "1")
        }
        if extras.Has("LongIdleOff") {
            LongIdle_Off_Enabled := (extras["LongIdleOff"] = "1")
        }
        if extras.Has("LongIdleMin") {
            LongIdle_Off_Min := Max(1, PresetInt(extras["LongIdleMin"], 1440))
        }
        if extras.Has("LongIdleMonitors") {
            LongIdle_Off_Monitors := (Trim(extras["LongIdleMonitors"]) = "") ? "all" : Trim(extras["LongIdleMonitors"])
        }
        if extras.Has("RunAsAdmin") {
            Run_As_Admin := (extras["RunAsAdmin"] = "1")
        }
                if extras.Has("BrowserDim") {
            Browser_Dim_Enabled := (extras["BrowserDim"] = "1")
        }
        if extras.Has("BrowserDimPct") {
            Browser_Dim_Percent := PresetInt(extras["BrowserDimPct"], 100)
        }
        if extras.Has("BrowserDimDelay") {
            Browser_Dim_Delay_Sec := Max(1, PresetInt(extras["BrowserDimDelay"], 3600))
        }
        if extras.Has("BrowserDimVideoOnly") {
            Browser_Dim_VideoOnly := (extras["BrowserDimVideoOnly"] = "1")
        }
        if extras.Has("BrowserDimMaxOnly") {
            Browser_Dim_MaximizedOnly := (extras["BrowserDimMaxOnly"] = "1")
        }
        if extras.Has("BrowserDimFallbackH") {
            Browser_Dim_FallbackH := Max(20, PresetInt(extras["BrowserDimFallbackH"], 400))
        }
        for i, p in list {
            if (Presets.Length >= PresetMax()) {
                break
            }
            PresetSanitize(p, i)
            p.name := PresetUniqueName(p.name)
            Presets.Push(p)
        }
        if (srcPath != PresetsIniPath) {
            DebugLogEvent("Presets file was unreadable - restored from the backup copy")
        }
        return
    }
}

PresetNotifySaveFailure() {
    static lastTick := 0
    if (lastTick && (A_TickCount - lastTick) < 60000) {
        return
    }
    lastTick := A_TickCount
    try TrayTip("Your presets could not be saved. Check that the config folder is writable and the disk is not full.", "OLED Engine - Presets", 2)
}

SavePresetsToIni() {
    global Presets, PresetsIniPath
    if (PresetsIniPath = "") {
        return false
    }
    out := PresetsToIniText(Presets, true)
    tmp := PresetsIniPath ".tmp"
    try {
        if FileExist(tmp) {
            FileDelete(tmp)
        }
        f := FileOpen(tmp, "w", "UTF-8")
        f.Write(out)
        f.Close()
        if (FileGetSize(tmp) < 1) {
            throw Error("The temporary presets file came out empty")
        }
        if FileExist(PresetsIniPath) {
            try FileCopy(PresetsIniPath, PresetsIniPath ".bak", 1)
        }
        FileMove(tmp, PresetsIniPath, 1)
        return true
    } catch as err {
        DebugLogEvent("Saving presets failed: " err.Message)
        PresetNotifySaveFailure()
        return false
    }
}

; ------------------------------------------------------------------------------
; PRESETS - one-line description of what a preset does (shown on the tab)
; ------------------------------------------------------------------------------
PresetSummaryText(p) {
    if !p.enabled {
        return "This preset is switched off, so it never activates."
    }
    parts := []
    n := p.paths.Length
    if (n = 0) {
        parts.Push("No apps added yet: it only turns on with Activate Now.")
    } else if p.fgOnly {
        parts.Push("Active while " (n = 1 ? "this app is" : "one of these " n " apps is") " the focused window.")
    } else {
        parts.Push("Active while " (n = 1 ? "this app is" : "any of these " n " apps is") " running.")
    }
    if p.neverDim {
        parts.Push("Nothing dims, blacks out or hides.")
    } else {
        ov := []
        if (p.m1Sec > 0) {
            ov.Push("Monitor 1 dims after " p.m1Sec " s")
        }
        if (p.m1Dim > 0) {
            ov.Push("Monitor 1 dim " p.m1Dim "%")
        }
        if (p.m2Sec > 0) {
            ov.Push("Monitors 2+ dim after " p.m2Sec " s")
        }
        if (p.m2Dim > 0) {
            ov.Push("Monitors 2+ dim " p.m2Dim "%")
        }
        if (p.deskSec > 0) {
            ov.Push("icons hide after " p.deskSec " s")
        }
        if p.tbHide {
            ov.Push("taskbar hidden")
        }
        parts.Push(ov.Length ? ("Changes: " JoinArray(ov, ", ") ".") : "No overrides set, so the normal settings still apply.")
    }
    cf := PresetConflictName(p)
    if (cf != "") {
        parts.Push("Shares an app with '" cf "' (higher in the list), which wins.")
    }
    return JoinArray(parts, " ")
}
