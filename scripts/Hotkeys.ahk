; ==============================================================================
; Hotkeys.ahk  -  Per-monitor hotkeys and the utility hotkeys (restore cursor / diagnostics / dev reload)
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (15):
;   GetMonitorHotkeyVar, SetMonitorHotkeyVar, GetUtilityHotkeyVar, SetUtilityHotkeyVar,
;   FormatHotkeyForDisplay, UnregisterAllMonitorHotkeys, RegisterAllMonitorHotkeys,
;   MakeMonitorHotkeyCallback, HandleMonitorHotkeyAction, IsMonitorDimmedNow, MakeMonitorGroupCallback,
;   HandleMonitorGroupHotkeyAction, NormalizeUtilityHotkey, RegisterUtilityHotkeys
;
; [shared-hotkeys] The same key can now be given to several monitors: it toggles all of them together.
; A dedicated "Toggle All Monitors" hotkey (Util_ToggleAll_Hotkey) toggles every connected monitor with one key.
;
; NOTE: this file ends with two start-up lines (RegisteredUtilityHotkeys := [] and RegisterUtilityHotkeys()).
;       Keep it the LAST include in OLED_Engine.ahk so they run after the start-up block, as before.
; ==============================================================================

GetMonitorHotkeyVar(monIdx) {
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    switch monIdx {
        case 1: return Mon1_Hotkey
        case 2: return Mon2_Hotkey
        case 3: return Mon3_Hotkey
        case 4: return Mon4_Hotkey
        case 5: return Mon5_Hotkey
        default: return ""
    }
}

SetMonitorHotkeyVar(monIdx, hkStr) {
    global Mon1_Hotkey, Mon2_Hotkey, Mon3_Hotkey, Mon4_Hotkey, Mon5_Hotkey
    cleanHk := Trim(hkStr)
    switch monIdx {
        case 1: Mon1_Hotkey := cleanHk
        case 2: Mon2_Hotkey := cleanHk
        case 3: Mon3_Hotkey := cleanHk
        case 4: Mon4_Hotkey := cleanHk
        case 5: Mon5_Hotkey := cleanHk
    }
}

GetUtilityHotkeyVar(key) {
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey, Util_Peek_Hotkey, Util_ToggleAll_Hotkey, Util_OpenSettings_Hotkey
    switch key {
        case "ToggleAll":     return Util_ToggleAll_Hotkey
        case "OpenSettings":  return Util_OpenSettings_Hotkey
        case "CursorRestore": return Util_CursorRestore_Hotkey
        case "Diagnostics":   return Util_Diagnostics_Hotkey
        case "DevReload":     return Util_DevReload_Hotkey
        case "Peek":          return Util_Peek_Hotkey
    }
    return ""
}

GetDefaultUtilityHotkey(key) {
    switch key {
        case "OpenSettings":  return "^!s"
        case "CursorRestore": return "^!c"
        case "Diagnostics":   return "^!h"
        case "DevReload":     return "^!r"
    }
    return ""
}

SetUtilityHotkeyVar(key, hk) {
    global Util_CursorRestore_Hotkey, Util_Diagnostics_Hotkey, Util_DevReload_Hotkey, Util_Peek_Hotkey, Util_ToggleAll_Hotkey, Util_OpenSettings_Hotkey
    hk := Trim(hk)
    switch key {
        case "ToggleAll":     Util_ToggleAll_Hotkey := hk
        case "OpenSettings":  Util_OpenSettings_Hotkey := hk
        case "CursorRestore": Util_CursorRestore_Hotkey := hk
        case "Diagnostics":   Util_Diagnostics_Hotkey := hk
        case "DevReload":     Util_DevReload_Hotkey := hk
        case "Peek":          Util_Peek_Hotkey := hk
    }
}

FormatHotkeyForDisplay(hkStr) {
    if (hkStr = "") {
        return ""
    }
    s := hkStr
    s := StrReplace(s, "^", "Ctrl+")
    s := StrReplace(s, "!", "Alt+")
    s := StrReplace(s, "+", "Shift+")
    s := StrReplace(s, "#", "Win+")
    return s
}

UnregisterAllMonitorHotkeys() {
    global RegisteredHotkeysList
    for item in RegisteredHotkeysList {
        try Hotkey(item.hk, item.fn, "Off")
    }
    RegisteredHotkeysList := []
}

RegisterAllMonitorHotkeys() {
    global RegisteredHotkeysList, MAX_MONITORS
    UnregisterAllMonitorHotkeys()

    ; [shared-hotkeys] Group monitors by hotkey: one key shared by several monitors is registered ONCE and toggles all of
    ; them (registering the same key twice would just replace the first monitor). The "Toggle All Monitors" key joins the
    ; same grouping, so if it matches a monitor key it simply wins and toggles everything.
    groups := Map()
    order := []
    monCount := GetDetectedMonitorCount()
    Loop Min(MAX_MONITORS, monCount) {
        idx := A_Index
        hkStr := Trim(GetMonitorHotkeyVar(idx))
        if (hkStr = "") {
            continue
        }
        id := StrLower(hkStr)
        if !groups.Has(id) {
            groups[id] := { hk: hkStr, idxs: [], all: false }
            order.Push(id)
        }
        groups[id].idxs.Push(idx)
    }
    allHk := Trim(GetUtilityHotkeyVar("ToggleAll"))
    if (allHk != "") {
        id := StrLower(allHk)
        if !groups.Has(id) {
            groups[id] := { hk: allHk, idxs: [], all: true }
            order.Push(id)
        }
        groups[id].all := true
    }
    for id in order {
        grp := groups[id]
        fn := MakeMonitorGroupCallback(grp)
        try {
            Hotkey(grp.hk, fn, "On")
            RegisteredHotkeysList.Push({ hk: grp.hk, fn: fn })
        }
    }
}

MakeMonitorHotkeyCallback(monIdx) {
    return (*) => HandleMonitorHotkeyAction(monIdx)
}

HandleMonitorHotkeyAction(monIdx) {
    global lastMonitorHotkeyTick
    if (monIdx > GetDetectedMonitorCount()) {
        return
    }
    lastMonitorHotkeyTick := A_TickCount    ; the keystrokes of this hotkey are not "activity" for the other monitors
    priIdx := MonitorGetPrimary()
    if (monIdx = priIdx) {
        TogglePrimaryDimOrBlackout()
    } else {
        ToggleSpecificExtraMonitor(monIdx)
    }
}

; True while this monitor is dimmed or blacked out (manually or by idle)
IsMonitorDimmedNow(monIdx) {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet
    if (monIdx = MonitorGetPrimary()) {
        return !!(isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed)
    }
    return !!(isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Has(monIdx))
}

MakeMonitorGroupCallback(grp) {
    return (*) => HandleMonitorGroupHotkeyAction(grp)
}

; One key for one or more monitors. If any monitor of the group is dimmed, the key wakes the dimmed ones; if none is,
; it dims them all. Each monitor keeps using its own Dim Level. grp.all = every connected monitor.
HandleMonitorGroupHotkeyAction(grp) {
    global lastMonitorHotkeyTick
    monCount := GetDetectedMonitorCount()
    idxs := []
    if grp.all {
        Loop monCount {
            idxs.Push(A_Index)
        }
    } else {
        for idx in grp.idxs {
            if (idx <= monCount) {
                idxs.Push(idx)
            }
        }
    }
    if (idxs.Length = 0) {
        return
    }
    lastMonitorHotkeyTick := A_TickCount    ; the keystrokes of this hotkey are not "activity" for the other monitors
    anyDimmed := false
    for idx in idxs {
        if IsMonitorDimmedNow(idx) {
            anyDimmed := true
            break
        }
    }
    priIdx := MonitorGetPrimary()
    for idx in idxs {
        ; checked live: waking one extra monitor can wake the others too, and those must not be toggled back on
        if (IsMonitorDimmedNow(idx) != anyDimmed) {
            continue
        }
        if (idx = priIdx) {
            TogglePrimaryDimOrBlackout()
        } else {
            ToggleSpecificExtraMonitor(idx)
        }
    }
}

RegisteredUtilityHotkeys := []
RegisteredPeekHotkey := ""

NormalizeUtilityHotkey(hk) {
    ; The Hotkey control cannot record left/right keys. Force Ctrl+Alt combos to the LEFT keys so AltGr never triggers them.
    if (InStr(hk, "^") && InStr(hk, "!")) {
        hk := RegExReplace(RegExReplace(hk, "(?<![<>])\^", "<^"), "(?<![<>])!", "<!")
    }
    return hk
}

RegisterUtilityHotkeys() {
    global RegisteredUtilityHotkeys
    for item in RegisteredUtilityHotkeys {
        try Hotkey(item.hk, item.fn, "Off")
    }
    RegisteredUtilityHotkeys := []
    list := [
        { key: "CursorRestore", fn: (*) => (SetCursorIdleHidden(false), RestoreSystemCursors()) },
        { key: "Diagnostics",   fn: (*) => ShowHideDiagnostics() },
        { key: "DevReload",     fn: (*) => (DebugLogEvent("Dev reload hotkey triggered"), Reload()) },
        { key: "OpenSettings",  fn: (*) => OpenSettingsGui() }    ; [hide-tray] still works while the tray icon is hidden
    ]
    for item in list {
        hk := NormalizeUtilityHotkey(Trim(GetUtilityHotkeyVar(item.key)))
        if (hk = "") {
            continue    ; blank = disabled
        }
        try {
            Hotkey(hk, item.fn, "On")
            RegisteredUtilityHotkeys.Push({ hk: hk, fn: item.fn, key: item.key, ok: true })
        }
    }
    RegisterPeekHotkey()
    try ApplyHideTrayIcon()    ; [hide-tray] the icon only hides while the Open Settings hotkey is registered
}

; ------------------------------------------------------------------------------
; [peek] Peek hotkey: HOLD to undim every screen, release to dim again at once. No default key (empty = off).
; While the key is held the idle loop and the fast wake poll are paused (IdleEngine.ahk / Wake.ahk), so nothing wakes or
; resets a timer; on release the screens fade back to exactly what they were and the input baselines are reset, so the
; key press / mouse moves made during the peek do not count as activity.
; ------------------------------------------------------------------------------
RegisterPeekHotkey() {
    global RegisteredPeekHotkey, Util_Peek_Hotkey
    if (RegisteredPeekHotkey != "") {
        try Hotkey(RegisteredPeekHotkey, "Off")
        RegisteredPeekHotkey := ""
    }
    hk := NormalizeUtilityHotkey(Trim(Util_Peek_Hotkey))
    if (hk = "") {
        return
    }
    try {
        Hotkey(hk, PeekHotkeyDown, "On")
        RegisteredPeekHotkey := hk
    }
}

PeekHotkeyDown(hkName := "") {
    global isPeekActive
    if isPeekActive {
        return
    }
    keyName := RegExReplace(hkName, "^[~*$<>^!+#]+")    ; the real key, without its modifiers
    if (keyName = "") {
        return
    }
    PeekBegin()
    try {
        KeyWait(keyName)    ; held until the key is let go
    } finally {
        PeekEnd()
    }
}

PeekBegin() {
    global isPeekActive, peekSavedPrimary, peekSavedExtra, targetPrimaryAlpha, targetExtraAlpha
    isPeekActive     := true
    peekSavedPrimary := targetPrimaryAlpha
    peekSavedExtra   := targetExtraAlpha
    try DebugLogEvent("Peek: started (Monitor 1 overlay " peekSavedPrimary ", other monitors " peekSavedExtra ")")
    if (peekSavedPrimary > 0) {
        StartPrimaryOverlayFade(0)
    }
    if (peekSavedExtra > 0) {
        StartExtraFade(0)
    }
}

PeekEnd() {
    global isPeekActive, peekSavedPrimary, peekSavedExtra, targetPrimaryAlpha, targetExtraAlpha
    global prevTimeIdle, lastMouseX, lastMouseY, prevLButtonDown, prevRButtonDown
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, primaryPreDimAlpha
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonPreDimSet
    if !isPeekActive {
        return
    }
    ; Input made during the peek (the key, mouse moves, clicks) must not look like activity once the loops run again
    prevTimeIdle := A_TimeIdlePhysical
    pt := Buffer(8, 0)
    if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        lastMouseX := NumGet(pt, 0, "Int")
        lastMouseY := NumGet(pt, 4, "Int")
    }
    prevLButtonDown := GetKeyState("LButton", "P")
    prevRButtonDown := GetKeyState("RButton", "P")
    try ClickLatch(&latchL, &latchR)    ; clears Windows' "button pressed since last check" bits
    try FastWakePoll(true)              ; reset the fast wake poll's baselines
    isPeekActive := false

    ; Back to dimmed. Only if nothing else changed the overlay meanwhile (a tray / hotkey change during the peek wins).
    priStillDim := isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed || primaryPreDimAlpha > 0
    if (peekSavedPrimary > 0 && targetPrimaryAlpha = 0 && priStillDim) {
        StartPrimaryOverlayFade(peekSavedPrimary)
    }
    extStillDim := isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0 || extraMonPreDimSet.Count > 0
    if (peekSavedExtra > 0 && targetExtraAlpha = 0 && extStillDim) {
        StartExtraFade(peekSavedExtra)
    }
    peekSavedPrimary := 0
    peekSavedExtra   := 0
    try DebugLogEvent("Peek: ended - screens dimmed again")
}

RegisterUtilityHotkeys()
InitHideTrayIcon()    ; [hide-tray] start-up: hides the tray icon if the option is on