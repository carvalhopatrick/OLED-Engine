; ==============================================================================
; DesktopIcons.ahk  -  Desktop icon hiding: shell / rename / context-menu detection, smooth fade, re-hide hook
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (22):
;   IsWindowHung, IsShellForeground, IsDesktopHoldActive, IsEditingFileName, IsContextMenuOpen,
;   IsPointInDesktopShell, DesktopClickDeselectWatch, DeselectDesktopOnEmptyClick,
;   RestoreDesktopIconsImmediate, IsDesktopClick, RunDesktopHideLogic, SafeRun, RunIconHideLogic,
;   SetDesktopIconsTarget, StepDesktopIconFade, ApplyDesktopListViewAlpha, IconVisibleAlpha,
;   EnforceDesktopIconAlpha, GetDesktopListViewHwnd, StartDesktopIconWinEventHook,
;   DesktopIconWinEventProc, ReassertIconsNow
; ==============================================================================

; Returns true when renaming a desktop icon (LVM_GETEDITCONTROL) or typing in an Explorer/Desktop Edit box
; True if the window's thread is stuck. Calling into a stuck Explorer window would freeze this script too.
IsWindowHung(hwnd) {
    return !!DllCall("IsHungAppWindow", "Ptr", hwnd, "Int")
}

; True while a rename / context menu is holding the icons visible. If that "hold" has lasted over 30 s and the
; user is not touching anything, it is a leftover Explorer popup window, not a real menu, so it stops blocking the hide.
; True when the window with focus is the desktop / taskbar / Explorer's own popups. A rename or desktop menu can only
; exist while one of those has focus; a menu or popup of the app you are typing in must not hold the icons visible.
IsShellForeground(&cls) {
    static shell := Map("Progman", 1, "WorkerW", 1, "Shell_TrayWnd", 1, "Shell_SecondaryTrayWnd", 1
        , "XamlExplorerHostPopupWindow", 1, "#32768", 1, "Windows.UI.Core.CoreWindow", 1
        , "NotifyIconOverflowWindow", 1, "TopLevelWindowForOverflowXamlIsland", 1
        , "ForegroundStaging", 1, "MultitaskingViewFrame", 1)
    cls := ""
    fg := DllCall("GetForegroundWindow", "Ptr")
    if !fg {
        return true
    }
    try cls := WinGetClass("ahk_id " fg)
    return (cls = "" || shell.Has(cls))
}

; True only when the desktop itself is the active foreground window (not an app or taskbar/flyout).
IsDesktopFocused() {
    fgHwnd := DllCall("GetForegroundWindow", "Ptr")
    if !fgHwnd {
        return false
    }
    fgClass := ""
    try fgClass := WinGetClass("ahk_id " fgHwnd)
    return (fgClass = "Progman" || fgClass = "WorkerW")
}

IsDesktopHoldActive(now) {
    static holdSince := 0, loggedStale := false, staleLatched := false
    isEdit := IsEditingFileName()
    isMenu := !isEdit && IsContextMenuOpen()
    if !(isEdit || isMenu) {
        holdSince := 0
        loggedStale := false
        staleLatched := false
        return false
    }
    fgCls := ""
    if !IsShellForeground(&fgCls) {
        if (holdSince != 0) {
            DebugLogEvent("Desktop hold released: focus is on a normal app (" fgCls ")")
        }
        ; A rename is cancelled when focus leaves. A menu keeps its start time, so a leftover popup is
        ; recognised as stale at once when the desktop gets focus again.
        if isEdit {
            holdSince := 0
        }
        return false
    }
    if (holdSince = 0) {
        holdSince := now
        DebugLogEvent("Desktop hold started (" (isEdit ? "rename" : "menu") ") - foreground: " fgCls)
    }
    if staleLatched {
        return false
    }
    ; A rename box can stay open a long time. A menu nobody touches for a few seconds is a leftover popup.
    staleAfterMs := isEdit ? 30000 : 8000
    staleIdleMs  := isEdit ? 5000 : 3000
    if ((now - holdSince) > staleAfterMs && A_TimeIdle > staleIdleMs) {
        staleLatched := true
        if !loggedStale {
            loggedStale := true
            DebugLogEvent("Desktop hide: ignoring a rename / context-menu hold that has lasted too long (stale Explorer popup)")
        }
        return false
    }
    return true
}
IsEditingFileName() {
    if (lvHwnd := GetDesktopListViewHwnd()) {
        try {
            if !IsWindowHung(lvHwnd) {
                editHwnd := 0
                ; LVM_GETEDITCONTROL with a 150 ms timeout instead of waiting up to 5 s
                if (DllCall("SendMessageTimeoutW", "Ptr", lvHwnd, "UInt", 0x1018, "Ptr", 0, "Ptr", 0, "UInt", 0x2, "UInt", 150, "Ptr*", &editHwnd, "Ptr") && editHwnd != 0) {
                    return true
                }
            }
        }
    }

    fgHwnd := DllCall("GetForegroundWindow", "Ptr")
    if !fgHwnd {
        return false
    }
    fgClass := ""
    try fgClass := WinGetClass("ahk_id " fgHwnd)
    ; Only the desktop itself matters here. A File Explorer window with its search box focused must not keep the desktop icons / cursor awake.
    if (fgClass != "Progman" && fgClass != "WorkerW") {
        return false
    }
    try {
        if (hFocus := ControlGetFocus("A")) {
            focusClass := WinGetClass("ahk_id " hFocus)
            return (focusClass = "Edit" || InStr(focusClass, "Edit"))
        }
    }
    return false
}

; True while a classic (#32768) or visible uncloaked Windows 11 XAML context menu is open
IsContextMenuOpen() {
    if WinExist("ahk_class #32768") {
        return true
    }
    for hwnd in WinGetList("ahk_class XamlExplorerHostPopupWindow") {
        if !DllCall("IsWindowVisible", "Ptr", hwnd, "Int") {
            continue
        }
        cloaked := 0
        DllCall("dwmapi\DwmGetWindowAttribute", "Ptr", hwnd, "UInt", 14, "Int*", &cloaked, "UInt", 4)
        if (cloaked = 0) {
            try {
                WinGetPos(, , &w, &h, "ahk_id " hwnd)
                if (w > 0 && h > 0) {
                    return true
                }
            }
        }
    }
    return false
}
; Returns true when (curX, curY) is over empty desktop space or desktop icons
IsPointInDesktopShell(curX, curY) {
    pt := Buffer(8, 0)
    NumPut("Int", curX, "Int", curY, pt)
    hwnd := DllCall("WindowFromPoint", "Int64", NumGet(pt, 0, "Int64"), "Ptr")
    if !hwnd {
        return false
    }
    hRoot := DllCall("GetAncestor", "Ptr", hwnd, "UInt", 2, "Ptr")
    for h in [hwnd, hRoot] {
        if !h {
            continue
        }
        cls := ""
        try cls := WinGetClass("ahk_id " h)
        if (cls = "Progman" || cls = "WorkerW" || cls = "SHELLDLL_DefView" || cls = "SysListView32") {
            return true
        }
    }
    return false
}

; Kept as a no-op stub in case any timer still references it; plain SW_SHOWNA/SW_HIDE handles empty-space clicks natively.
DesktopClickDeselectWatch() {
}

RestoreDesktopIconsImmediate() {
    global areDesktopIconsHidden, targetIconAlpha, currentIconAlpha, lastDesktopIconActiveTick
    lastDesktopIconActiveTick := A_TickCount
    areDesktopIconsHidden := false
    targetIconAlpha := IconVisibleAlpha()
    currentIconAlpha := targetIconAlpha
    SetTimer(StepDesktopIconFade, 0)
    SetDesktopIconsTarget(true)
}
; Returns true on a left or right mouse button press while the cursor is on the desktop
IsDesktopClick(lBtnDown, prevLButtonDown, rBtnDown, prevRButtonDown, curX, curY) {
    lPressed := lBtnDown && !prevLButtonDown
    rPressed := rBtnDown && !prevRButtonDown
    if (!lPressed && !rPressed) {
        return false
    }
    return IsPointInDesktopShell(curX, curY)
}

; Hides / restores the cursor and the desktop icons on idle. Runs on every idle tick, including while a "never dim" preset is active.
; Cursor and icons now run completely separately: each has its own on/off check, its own timer and its own error
; guard, so a problem in one can never stop the other. The cursor goes first so a slow Explorer cannot delay it.
RunDesktopHideLogic(now) {
    SafeRun(RunCursorHideLogic.Bind(now), "cursor hide")
    SafeRun(RunIconHideLogic.Bind(now), "icon hide")
}

SafeRun(fn, label) {
    try {
        fn()
    } catch as e {
        DebugLogEvent("Error in " label ": " e.Message)
    }
}

; Desktop icons: own idle timer and own rename / menu hold. Never touches the cursor timer.
RunIconHideLogic(now) {
    global Desktop_Hide_Enabled, isManualPrimaryDimOn, areDesktopIconsHidden, lastDesktopIconActiveTick
    deskIdleSec := GetDesktopIdleSec()
    iconsOn := (Desktop_Hide_Enabled && !isManualPrimaryDimOn && deskIdleSec > 0)
    if !iconsOn {
        if areDesktopIconsHidden {
            SetDesktopIconsTarget(true)
        }
        return
    }
    ; The rename / menu check pokes Explorer, so asking 2-3 times a second is plenty. Hiding the icons still does its own live check.
    static holdTick := 0, holdCached := false
    if (now - holdTick >= 400) {
        holdTick := now
        holdCached := IsDesktopHoldActive(now)
    }
    holdActive := holdCached
    ; [drag-select-fix] Left button held on empty desktop / icons = selection box in progress: never hide the icons mid-drag
    if (!holdActive && GetKeyState("LButton", "P")) {
        mpt := Buffer(8, 0)
        if (DllCall("GetCursorPos", "Ptr", mpt.Ptr) && IsPointInDesktopShell(NumGet(mpt, 0, "Int"), NumGet(mpt, 4, "Int"))) {
            holdActive := true
        }
    }
    if holdActive {
        lastDesktopIconActiveTick := now
        if areDesktopIconsHidden {
            SetDesktopIconsTarget(true)
        }
    } else if ((now - lastDesktopIconActiveTick) >= deskIdleSec * 1000) {
        if !areDesktopIconsHidden {
            SetDesktopIconsTarget(false)
        }
    }
}

SetDesktopIconsTarget(visible) {
    global areDesktopIconsHidden, targetIconAlpha, currentIconAlpha, activeIconFadeStep, Icon_Fade_Ms, lastDesktopIconActiveTick, iconFadeTimerFn

    if (!visible && IsDesktopHoldActive(A_TickCount)) {
        lastDesktopIconActiveTick := A_TickCount
        return
    }

    if (visible) {
        lastDesktopIconActiveTick := A_TickCount
    }

    areDesktopIconsHidden := !visible
    if !visible {
        try StartCursorWatchdog()
    }
    SyncWakeHooks()
    targetIconAlpha := visible ? IconVisibleAlpha() : 0
    lvHwnd := GetDesktopListViewHwnd()
    if !lvHwnd {
        currentIconAlpha := targetIconAlpha    ; keep state consistent; EnforceDesktopIconAlpha applies it once the list view exists
        return
    }

    if (!visible || Icon_Fade_Ms <= 0) {    ; [fade-flash-fix] hide instantly (the fade-out flashed black); wake still fades
        SetTimer(iconFadeTimerFn, 0)
        currentIconAlpha := targetIconAlpha
        ApplyDesktopListViewAlpha(lvHwnd, currentIconAlpha)
        return
    }

    diff := Abs(targetIconAlpha - currentIconAlpha)
    if (diff = 0) {
        ApplyDesktopListViewAlpha(lvHwnd, currentIconAlpha)
        return
    }

    ticks := Max(1, Icon_Fade_Ms // 16)
    activeIconFadeStep := Max(1, Ceil(diff / ticks))
    SetTimer(iconFadeTimerFn, 16)
}

StepDesktopIconFade() {
    global currentIconAlpha, targetIconAlpha, activeIconFadeStep
    lvHwnd := GetDesktopListViewHwnd()
    if !lvHwnd {
        SetTimer(iconFadeTimerFn, 0)
        currentIconAlpha := targetIconAlpha    ; lets EnforceDesktopIconAlpha apply the state once Explorer's list view exists again
        return
    }

    if (currentIconAlpha < targetIconAlpha) {
        currentIconAlpha := Min(targetIconAlpha, currentIconAlpha + activeIconFadeStep)
    } else if (currentIconAlpha > targetIconAlpha) {
        currentIconAlpha := Max(targetIconAlpha, currentIconAlpha - activeIconFadeStep)
    }

    ApplyDesktopListViewAlpha(lvHwnd, currentIconAlpha)
    if (currentIconAlpha = targetIconAlpha) {
        SetTimer(iconFadeTimerFn, 0)
    }
}

; True unless the user disabled "Show desktop icons" in Windows (HideIcons = 1 in the Explorer Advanced key).
; This is a Windows setting, so it is not changed by this app hiding the icon list with ShowWindow.
AreWindowsDesktopIconsEnabled() {
    try {
        return RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced", "HideIcons", 0) != 1
    }
    return true
}

ApplyDesktopListViewAlpha(lvHwnd, alpha) {
    if IsWindowHung(lvHwnd) {
        return    ; Explorer is busy: try again on the next tick instead of freezing with it
    }
    ; [no-layer-fix] Plain show / hide only. Switching the list into see-through (layered) mode flashed black.
    exStyle := DllCall("GetWindowLongPtr", "Ptr", lvHwnd, "Int", -20, "Ptr")
    if (exStyle & 0x80000) {    ; left over from an older build
        DllCall("SetWindowLongPtr", "Ptr", lvHwnd, "Int", -20, "Ptr", exStyle & ~0x80000)
        DllCall("RedrawWindow", "Ptr", lvHwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x0585)
    }
    show := alpha > 0
    ; [startup-icons-fix] Never force the icon list visible when the user turned desktop icons off in Windows
    ; (right-click desktop > View > Show desktop icons). Explorer keeps that list hidden itself; SW_SHOWNA would override it.
    if (show && !AreWindowsDesktopIconsEnabled()) {
        return
    }
    if (!!DllCall("IsWindowVisible", "Ptr", lvHwnd, "Int") != show) {
        DllCall("ShowWindow", "Ptr", lvHwnd, "Int", show ? 8 : 0)    ; SW_SHOWNA / SW_HIDE
    }
}

; Visible icons are always fully opaque: a see-through (colour-keyed) list cannot draw the desktop selection box.
; Idle = fully hidden (alpha 0).
IconVisibleAlpha() {
    return 255
}
; Re-applies the layered alpha while icons are hidden so Explorer / WorkerW refreshes can't reset visibility
EnforceDesktopIconAlpha(now := 0, force := false) {
    global areDesktopIconsHidden, currentIconAlpha, targetIconAlpha, lastIconEnforceTick, ICON_ENFORCE_MS
    global lastIconAlphaMismatchTick, iconFadeTimerFn
    if (now = 0) {
        now := A_TickCount
    }
    if !areDesktopIconsHidden {
        lastIconAlphaMismatchTick := 0
        return
    }
    if (!force && (now - lastIconEnforceTick) < ICON_ENFORCE_MS) {
        return
    }
    lastIconEnforceTick := now
    if (currentIconAlpha != targetIconAlpha) {
        ; fade still running. [hide-fix-5] If it has been "running" for over 1 s the fade timer was lost: snap to the target
        ; instead of skipping the enforcement forever.
        if (lastIconAlphaMismatchTick = 0) {
            lastIconAlphaMismatchTick := now
            return
        }
        if ((now - lastIconAlphaMismatchTick) < Max(1000, Icon_Fade_Ms + 500)) {
            return
        }
        SetTimer(iconFadeTimerFn, 0)
        currentIconAlpha := targetIconAlpha
    }
    lastIconAlphaMismatchTick := 0
    lvHwnd := GetDesktopListViewHwnd()
    if lvHwnd {
        ApplyDesktopListViewAlpha(lvHwnd, currentIconAlpha)
    }
}

GetDesktopListViewHwnd() {
    global desktopLvHwndCache
    hProgman := DllCall("FindWindow", "Str", "Progman", "Ptr", 0, "Ptr")
    hShell   := DllCall("FindWindowEx", "Ptr", hProgman, "Ptr", 0, "Str", "SHELLDLL_DefView", "Ptr", 0, "Ptr")
    if !hShell {
        hWorker := 0
        Loop {
            hWorker := DllCall("FindWindowEx", "Ptr", 0, "Ptr", hWorker, "Str", "WorkerW", "Ptr", 0, "Ptr")
            if !hWorker {
                break
            }
            hShell := DllCall("FindWindowEx", "Ptr", hWorker, "Ptr", 0, "Str", "SHELLDLL_DefView", "Ptr", 0, "Ptr")
            if hShell {
                break
            }
        }
    }
    lv := hShell ? DllCall("FindWindowEx", "Ptr", hShell, "Ptr", 0, "Str", "SysListView32", "Ptr", 0, "Ptr") : 0
    desktopLvHwndCache := lv
    return lv
}

; [hide-fix-5] Windows tells us the instant ANY window is shown. If it is the desktop icon list and the icons are supposed to be
; hidden, hide them again at once (the 100 ms poll alone left a visible gap whenever Explorer re-showed them).
StartDesktopIconWinEventHook() {
    global iconWinEventHook, iconWinEventCb
    if iconWinEventHook {
        return
    }
    iconWinEventCb := CallbackCreate(DesktopIconWinEventProc, , 7)
    ; EVENT_OBJECT_SHOW (0x8002), out-of-context, skip events from this process (0x2)
    iconWinEventHook := DllCall("SetWinEventHook", "UInt", 0x8002, "UInt", 0x8002, "Ptr", 0, "Ptr", iconWinEventCb
        , "UInt", 0, "UInt", 0, "UInt", 0x2, "Ptr")
}

StopDesktopIconWinEventHook() {
    global iconWinEventHook, iconWinEventCb
    if iconWinEventHook {
        try DllCall("UnhookWinEvent", "Ptr", iconWinEventHook)
        iconWinEventHook := 0
    }
    if iconWinEventCb {
        try CallbackFree(iconWinEventCb)
        iconWinEventCb := 0
    }
}

DesktopIconWinEventProc(hHook, event, hwnd, idObject, idChild, idThread, eventTime) {
    global areDesktopIconsHidden, desktopLvHwndCache
    if (!areDesktopIconsHidden || idObject != 0 || !hwnd) {
        return
    }
    if (hwnd != desktopLvHwndCache) {
        buf := Buffer(64, 0)
        DllCall("GetClassNameW", "Ptr", hwnd, "Ptr", buf.Ptr, "Int", 32)
        if (StrGet(buf, "UTF-16") != "SysListView32") {
            return
        }
        hParent := DllCall("GetParent", "Ptr", hwnd, "Ptr")
        if !hParent {
            return
        }
        DllCall("GetClassNameW", "Ptr", hParent, "Ptr", buf.Ptr, "Int", 32)
        if (StrGet(buf, "UTF-16") != "SHELLDLL_DefView") {
            return
        }
    }
    SetTimer(ReassertIconsNow, -1)
}

ReassertIconsNow() {
    DebugLogEvent("Desktop icons: Explorer showed the icon list again - hiding it again")
    EnforceDesktopIconAlpha(0, true)
}