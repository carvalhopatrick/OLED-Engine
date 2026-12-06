; ==============================================================================
; Wake.ahk  -  Waking dimmed monitors: mouse hook, fast wake poll, instant wake, manual-dim wake, gamepad activity
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (16):
;   IsAnyDimOrHideActive, SyncWakeHooks, StartWakeMouseHook, StopWakeMouseHook, SetWakePoll,
;   FastWakePoll, GetForegroundWindowPoint, TriggerInstantWake, ArmManualPrimaryWake,
;   ArmManualExtraMonWake, RearmManualWakeAnchors, WakeManualExtraMon, ProcessManualExtraWake,
;   ProcessManualPrimaryWake, IsGamepadActive, LoadXInputLibrary
; ==============================================================================

; [wheel-wake] Mouse-wheel ticks (the idle timer never saw them). The hotkeys only store a timestamp, and the ~ prefix lets the scroll
; through untouched. CheckIdleActivity and FastWakePoll compare lastWheelTick with the last value they saw.
#HotIf
~*WheelUp::
~*WheelDown::
~*WheelLeft::
~*WheelRight::
{
    global lastWheelTick
    lastWheelTick := A_TickCount
}

IsAnyDimOrHideActive() {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, currentPrimaryAlpha, targetPrimaryAlpha
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, currentExtraAlpha, targetExtraAlpha
    global isCursorIdleHidden, areDesktopIconsHidden
    return isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed
        || (currentPrimaryAlpha > 0) || (targetPrimaryAlpha > 0)
        || isManualExtraDimOn || isAutoExtraDimmed || (manualExtraMonSet.Count > 0)
        || (currentExtraAlpha > 0) || (targetExtraAlpha > 0)
        || isCursorIdleHidden || areDesktopIconsHidden
}

SyncWakeHooks() {
    if IsAnyDimOrHideActive() {
        StartWakeMouseHook()
    } else {
        StopWakeMouseHook()
    }
}

StartWakeMouseHook() {
    global wakeHookInitX, wakeHookInitY
    pt := Buffer(8, 0)
    if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        wakeHookInitX := NumGet(pt, 0, "Int")
        wakeHookInitY := NumGet(pt, 4, "Int")
    }
    SetWakePoll(true)
}

StopWakeMouseHook() {
    SetWakePoll(false)
}

SetWakePoll(enable) {
    static running := false
    if (enable = running) {
        return
    }
    running := enable
    if enable {
        FastWakePoll(true)
    }
    SetTimer(FastWakePoll, enable ? 40 : 0)
}
; Hook-free wake detection. Runs only while something is dimmed or hidden.
FastWakePoll(resetBaseline := false) {
    global isSessionLocked, areDesktopIconsHidden, lastDesktopIconActiveTick, wakeHookInitX, wakeHookInitY, MANUAL_WAKE_MOVE_PX
    global isManualExtraDimOn, manualExtraMonSet, isAutoExtraDimmed
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed, lastWheelTick
    static primWasDim := false, seenWheelTick := 0
    static prevIdle := 0, prevL := false, prevR := false, prevX := -99999, prevY := -99999
    static rcL := 0, rcT := 0, rcR := 0, rcB := 0, rectTick := 0

    if !IsSet(rectTick) {
        prevIdle := 0, prevL := false, prevR := false, prevX := -99999, prevY := -99999
        rcL := 0, rcT := 0, rcR := 0, rcB := 0, rectTick := 0
    }
    if !IsSet(wakeHookInitX) {
        wakeHookInitX := -99999
    }
    if !IsSet(wakeHookInitY) {
        wakeHookInitY := -99999
    }
    global isPeekActive
    if (isPeekActive && !resetBaseline) {    ; [peek] the Peek key is held: no wake detection meanwhile (Hotkeys.ahk)
        return
    }
    if (!resetBaseline && (IsScriptWindowDrag() || IsWindowDragActive())) {    ; [smooth-2] [drag-lag] also while ANY window is being dragged: this 40 ms poll (cursor guard, icon enforce) made the pointer lag
        return
    }

 if resetBaseline {
        prevIdle := A_TimeIdlePhysical
        seenWheelTick := lastWheelTick
        prevL := GetKeyState("LButton", "P")
        prevR := GetKeyState("RButton", "P")
        pt0 := Buffer(8, 0)
        if DllCall("GetCursorPos", "Ptr", pt0.Ptr) {
            prevX := NumGet(pt0, 0, "Int")
            prevY := NumGet(pt0, 4, "Int")
            wakeHookInitX := prevX
            wakeHookInitY := prevY
        }
        return
    }

    if isSessionLocked {
        return
    }
    pt := Buffer(8, 0)
    if !DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        return
    }
    curX := NumGet(pt, 0, "Int")
    curY := NumGet(pt, 4, "Int")
    now := A_TickCount

    ; [hide-fix-4] Keep the pointer hidden / shown in step with where it is every 40 ms (the idle loop only runs every 120 ms,
    ; every 1 s during competitive games), and put hidden desktop icons back to hidden quickly if Explorer showed them again.
    SafeRun(UpdateCursorVisibility, "cursor visibility")
    SafeRun(CursorHideGuard, "cursor guard")
    SafeRun(EnforceDesktopIconAlpha.Bind(now), "icon enforce")

    ; Monitor 1 rectangle, refreshed every 2 seconds
    if (now - rectTick > 2000) {
        rectTick := now
        try MonitorGet(MonitorGetPrimary(), &rcL, &rcT, &rcR, &rcB)
    }
    onPrimary := (curX >= rcL && curX < rcR && curY >= rcT && curY < rcB)

    ; [click-wake] While Monitor 1 is dimmed / blacked out the competitive-game exemption below must not apply: it skipped the click
    ; check, so in Click wake mode a click could never wake Monitor 1 while a competitive game was running (moves still did, via the idle loop).
    primDim := isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed
    if (primDim && !primWasDim) {
        ClickLatch(&dropL, &dropR)    ; start fresh: clicks made while playing must not count as a wake click
    }
    primWasDim := primDim
    ; Competitive game running, cursor on Monitor 1 and Monitor 1 awake: do nothing at all
    if (onPrimary && !primDim && IsCompGameRunning()) {
        wakeHookInitX := curX
        wakeHookInitY := curY
        prevX := curX
        prevY := curY
        return
    }

    lDown := GetKeyState("LButton", "P")
    rDown := GetKeyState("RButton", "P")
    lPress := lDown && !prevL
    rPress := rDown && !prevR
    if primDim {    ; [click-wake] also count a click that was released before this poll saw the button down (short clicks fall between polls)
        ClickLatch(&latchL, &latchR)
        lPress := lPress || latchL
        rPress := rPress || latchR
    }
    prevL := lDown
    prevR := rDown
    wheelNow := (lastWheelTick != seenWheelTick)    ; [wheel-wake] a scroll since the previous poll counts like a click
    seenWheelTick := lastWheelTick

    ; Left or right click on empty desktop space brings the icons back
    if ((lPress || rPress) && areDesktopIconsHidden && IsPointInDesktopShell(curX, curY)) {
        lastDesktopIconActiveTick := now
        RestoreDesktopIconsImmediate()
    }

  idleNow := A_TimeIdlePhysical
    idleDropped := (idleNow < prevIdle)
    prevIdle := idleNow
    samePos := (curX = prevX && curY = prevY)
    prevX := curX
    prevY := curY

    moveThresh := Max(4, MANUAL_WAKE_MOVE_PX)
    if (Abs(curX - wakeHookInitX) > moveThresh || Abs(curY - wakeHookInitY) > moveThresh) {
        ; real mouse movement
        wakeHookInitX := curX
        wakeHookInitY := curY
        if (areDesktopIconsHidden && !isManualBlackoutOn && IsDesktopFocused()) {
            lastDesktopIconActiveTick := now
            RestoreDesktopIconsImmediate()
        }
        if !onPrimary {
            CursorRevealTick(true)
            ; Secondary monitor: a click always wakes. Plain mouse movement also wakes a MANUALLY dimmed / blacked-out monitor
            ; (the grace window and the move threshold keep jitter from doing it).
            if (lPress || rPress || wheelNow) {
                TriggerInstantWake(curX, curY, true, false)
            } else if (isManualExtraDimOn || manualExtraMonSet.Count > 0 || isAutoExtraDimmed) {
                TriggerInstantWake(curX, curY, false, false)
            }
        } else {
            CursorRevealTick(true)
            TriggerInstantWake(curX, curY, !!(lPress || rPress || wheelNow), false)
        }
   } else if ((idleDropped && samePos) || lPress || rPress || wheelNow) {
        ; key press, click or wheel without the cursor moving
        TriggerInstantWake(curX, curY, true, !(lPress || rPress || wheelNow))
    }
}

; [click-wake] Left / right button pressed since the previous call, even if it was already released again. Windows keeps this bit
; for the whole system, so it is only read while Monitor 1 is dimmed / blacked out and is cleared once when that starts.
ClickLatch(&latchL, &latchR) {
    latchL := (DllCall("GetAsyncKeyState", "Int", 0x01, "Short") & 1) != 0
    latchR := (DllCall("GetAsyncKeyState", "Int", 0x02, "Short") & 1) != 0
}

; [kb-wake] The monitor typing belongs to = the monitor holding the active (foreground) window, not wherever the mouse pointer happens to sit.
GetForegroundWindowPoint(&x, &y) {
    hwnd := DllCall("GetForegroundWindow", "Ptr")
    if !hwnd {
        return false
    }
    rc := Buffer(16, 0)
    if !DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc.Ptr) {
        return false
    }
    l := NumGet(rc, 0, "Int"), t := NumGet(rc, 4, "Int"), r := NumGet(rc, 8, "Int"), b := NumGet(rc, 12, "Int")
    if (r <= l || b <= t) {
        return false
    }
    x := (l + r) // 2
    y := (t + b) // 2
    return true
}

TriggerInstantWake(evX := -99999, evY := -99999, isInput := false, isKeyboard := false) {
    global isSessionLocked, isTestingPrimaryDim, isTestingExtraDim
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet
    global manualPrimaryStartTick, manualExtraStartTick, manualExtraMonStartTick, MANUAL_WAKE_GRACE_MS
    global lastPrimaryActiveTick, lastExtraActiveTick, lastCursorInputTick, lastDesktopIconActiveTick
    global lastCursorMoveTick, cursorAnchorX, cursorAnchorY
    global lastPrimaryRealInputTick, extraMonLastActiveTick, lastMouseX, lastMouseY, wasOnExtraMonitor
    global isCursorIdleHidden, areDesktopIconsHidden

    if (isSessionLocked || isTestingPrimaryDim || isTestingExtraDim) {
        return
    }

    now := A_TickCount
    global lastMonitorHotkeyTick, MONITOR_HOTKEY_QUIET_MS
    if (isKeyboard && (now - lastMonitorHotkeyTick) < MONITOR_HOTKEY_QUIET_MS) {
        SyncWakeHooks()    ; typing the monitor hotkey itself must not wake the other (dimmed) monitor
        return
    }
    curX := evX
    curY := evY
    if (curX = -99999 || curY = -99999) {
        pt := Buffer(8, 0)
        if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
            curX := NumGet(pt, 0, "Int")
            curY := NumGet(pt, 4, "Int")
        } else {
            curX := lastMouseX
            curY := lastMouseY
        }
    }

    onExtraNow := IsPointOnExtraMonitor(curX, curY)
    activeExtraMon := onExtraNow ? GetExtraMonitorAtPoint(curX, curY) : 0

    lastMouseX           := curX
    lastMouseY           := curY
    wasOnExtraMonitor    := onExtraNow
    lastCursorInputTick  := now

    ; [kb-wake] typing wakes the monitor that holds the active window, even when the mouse pointer is on another monitor
    if (isKeyboard && GetForegroundWindowPoint(&kbX, &kbY)) {
        onExtraNow := IsPointOnExtraMonitor(kbX, kbY)
        activeExtraMon := onExtraNow ? GetExtraMonitorAtPoint(kbX, kbY) : 0
    }

    ; Only the mouse brings the cursor back. Typing leaves it hidden (no more popping in and out while you type).
    if !isKeyboard {
        lastCursorMoveTick := now
        cursorAnchorX := curX
        cursorAnchorY := curY
        if isCursorIdleHidden {
            SetCursorIdleHidden(false)
        }
    }

        ; Wake mode: this monitor may only wake from the event types chosen in its Wake dropdown
    wakeMon := activeExtraMon ? activeExtraMon : MonitorGetPrimary()
    if isKeyboard {
        ; [kb-wake] typing always wakes (it used to need the Move + Click wake mode, so on Move or Click it never woke)
    } else if !WakeEventAllowed(wakeMon, isInput, !isInput) {
        SyncWakeHooks()
        return
    }

if onExtraNow {
        ; [kb-wake] keyboard now wakes a dimmed secondary monitor too. Releasing the dim hotkey itself is covered by the manual-wake grace time.
        ; Ignore idle-drop triggers when cursor is stationary on secondary monitor unless a mouse button was actually clicked
        ; FastWakePoll already confirmed a rising-edge button press when isInput is true
        lastExtraActiveTick := now
        if (activeExtraMon > 0) {
            extraMonLastActiveTick[activeExtraMon] := now
            if (isManualExtraDimOn || manualExtraMonSet.Has(activeExtraMon)) {
                startTick := manualExtraMonStartTick.Has(activeExtraMon) ? manualExtraMonStartTick[activeExtraMon] : manualExtraStartTick
                if (now - startTick > MANUAL_WAKE_GRACE_MS) {
                    WakeManualExtraMon(activeExtraMon, now)
                }
            } else if (isAutoExtraDimmed && extraMonDimmedSet.Has(activeExtraMon)) {
                extraMonDimmedSet.Delete(activeExtraMon)
                if (extraMonDimmedSet.Count = 0) {
                    isAutoExtraDimmed := false
                    StartExtraFade(0)
                    NotifyWakeEvent()
                    DebugLogEvent("Activity - other monitors woke up")
                } else {
                    StartExtraFade(GetActiveExtraDimAlpha())
                }
                SetupTrayMenu()
            }
        }
    } else {
        lastPrimaryActiveTick    := now
        lastPrimaryRealInputTick := now
        if (isManualBlackoutOn || isManualPrimaryDimOn) {
            if (now - manualPrimaryStartTick > MANUAL_WAKE_GRACE_MS) {
                if isManualBlackoutOn {
                    SetManualBlackout(false)
                }
                isManualPrimaryDimOn := false
                isAutoPrimaryDimmed  := false
                StartPrimaryOverlayFade(0)
                UpdateCursorVisibility()
                NotifyWakeEvent()
                LogPrimaryWake(isKeyboard ? "keyboard input" : (isInput ? "mouse click / scroll" : "mouse moved on Monitor 1"))
                ResetPrimaryIdleTimers(now)
                SetupTrayMenu()
            }
        } else if isAutoPrimaryDimmed {
            isAutoPrimaryDimmed := false
            StartPrimaryOverlayFade(0)
            UpdateCursorVisibility()
            NotifyWakeEvent()
            LogPrimaryWake(isKeyboard ? "keyboard input" : (isInput ? "mouse click / scroll" : "mouse moved on Monitor 1"))
            SetupTrayMenu()
        } else {
            ClearPrimaryPreDim()    ; [gentle] activity during the heads-up: nothing was lost
        }
    }

    ; [wake-all] a mouse wake on any monitor wakes every dimmed monitor when the toggle is on
    if !isKeyboard {
        WakeAllMonitorsNow(now)
    }
    SyncWakeHooks()
}

; [wake-all] Wakes Monitor 1 and every extra monitor at once (only when "Wake all monitors" is ticked).
; Manual dims still respect their short grace window so the hotkey press itself does not undo them.
WakeAllMonitorsNow(now := 0) {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isManualExtraDimOn, isAutoExtraDimmed, manualExtraMonSet, extraMonDimmedSet
    global manualPrimaryStartTick, manualExtraStartTick, manualExtraMonStartTick, manualExtraMonAnchorPt
    global extraMonLastActiveTick, lastExtraActiveTick, MANUAL_WAKE_GRACE_MS
    static busy := false
    if (busy || !GetWakeAllMonitors()) {
        return
    }
    if (now = 0) {
        now := A_TickCount
    }
    busy := true
    try {
        woke := false
        if (isManualBlackoutOn || isManualPrimaryDimOn) {
            if (now - manualPrimaryStartTick > MANUAL_WAKE_GRACE_MS) {
                if isManualBlackoutOn {
                    SetManualBlackout(false)
                }
                isManualPrimaryDimOn := false
                isAutoPrimaryDimmed  := false
                StartPrimaryOverlayFade(0)
                ResetPrimaryIdleTimers(now)
                woke := true
            }
        } else if isAutoPrimaryDimmed {
            isAutoPrimaryDimmed := false
            StartPrimaryOverlayFade(0)
            ResetPrimaryIdleTimers(now)
            woke := true
        }
        manualExtra := (isManualExtraDimOn || manualExtraMonSet.Count > 0)
        if (manualExtra || isAutoExtraDimmed) {
            if (!manualExtra || (now - manualExtraStartTick > MANUAL_WAKE_GRACE_MS)) {
                isManualExtraDimOn := false
                isAutoExtraDimmed  := false
                manualExtraMonSet  := Map()
                extraMonDimmedSet  := Map()
                manualExtraMonStartTick.Clear()
                manualExtraMonAnchorPt.Clear()
                Loop GetDetectedMonitorCount() {
                    extraMonLastActiveTick[A_Index] := now
                }
                lastExtraActiveTick := now
                StartExtraFade(0)
                ResetExtraIdleTimers(now)
                woke := true
            }
        }
        if woke {
            UpdateCursorVisibility()
            NotifyWakeEvent()
            DebugLogEvent("Wake all monitors - mouse activity on one monitor")
            SetupTrayMenu()
        }
    } finally {
        busy := false
    }
}

; Records the toggle timestamp + cursor anchor for a manual Monitor 1 dim / blackout
ArmManualPrimaryWake() {
    global manualPrimaryStartTick, manualPrimaryAnchorX, manualPrimaryAnchorY
    manualPrimaryStartTick := A_TickCount
    pt := Buffer(8, 0)
    if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        manualPrimaryAnchorX := NumGet(pt, 0, "Int")
        manualPrimaryAnchorY := NumGet(pt, 4, "Int")
    } else {
        manualPrimaryAnchorX := -99999
        manualPrimaryAnchorY := -99999
    }
}

; Records the toggle timestamp + cursor anchor for one manually dimmed Monitor 2-5
ArmManualExtraMonWake(monIdx) {
    global manualExtraMonStartTick, manualExtraMonAnchorPt
    manualExtraMonStartTick[monIdx] := A_TickCount
    pt := Buffer(8, 0)
    if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        manualExtraMonAnchorPt[monIdx] := { x: NumGet(pt, 0, "Int"), y: NumGet(pt, 4, "Int") }
    } else {
        manualExtraMonAnchorPt[monIdx] := { x: -99999, y: -99999 }
    }
}

; Re-arms the grace window + anchors after display topology changes (cursor may have been repositioned)
RearmManualWakeAnchors() {
    global isManualBlackoutOn, isManualPrimaryDimOn, isManualExtraDimOn, manualExtraMonSet, manualExtraStartTick
    if (isManualBlackoutOn || isManualPrimaryDimOn) {
        ArmManualPrimaryWake()
    }
    if (isManualExtraDimOn || manualExtraMonSet.Count > 0) {
        manualExtraStartTick := A_TickCount
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            m := A_Index
            if (m != priIdx && (isManualExtraDimOn || manualExtraMonSet.Has(m))) {
                ArmManualExtraMonWake(m)
            }
        }
    }
}

; Wakes a single manually dimmed extra monitor. The "all extras" flag is expanded into per-monitor
; entries so the remaining monitors stay dimmed until they see their own activity.
WakeManualExtraMon(monIdx, now := 0) {
    global isManualExtraDimOn, manualExtraMonSet, extraMonDimmedSet, manualExtraStartTick
    global manualExtraMonStartTick, manualExtraMonAnchorPt, extraMonLastActiveTick, lastExtraActiveTick
    if (now = 0) {
        now := A_TickCount
    }

    if isManualExtraDimOn {
        isManualExtraDimOn := false
        newSet := Map()
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            m := A_Index
            if (m = priIdx || m = monIdx || GetEffectiveExtraMonAlpha(m) <= 0) {
                continue
            }
            newSet[m] := true
            if !manualExtraMonStartTick.Has(m) {
                manualExtraMonStartTick[m] := manualExtraStartTick
            }
        }
        manualExtraMonSet := newSet
        extraMonDimmedSet := Map()
    } else if manualExtraMonSet.Has(monIdx) {
        manualExtraMonSet.Delete(monIdx)
    } else {
        return false
    }

    if manualExtraMonStartTick.Has(monIdx) {
        manualExtraMonStartTick.Delete(monIdx)
    }
    if manualExtraMonAnchorPt.Has(monIdx) {
        manualExtraMonAnchorPt.Delete(monIdx)
    }
    extraMonLastActiveTick[monIdx] := now
    lastExtraActiveTick := now
    DebugLogEvent("Monitor " monIdx " woke up - activity on it")

    if (manualExtraMonSet.Count = 0) {
        StartExtraFade(0)
        NotifyWakeEvent()
        ResetExtraIdleTimers(now)
    } else {
        StartExtraFade(GetActiveExtraDimAlpha())
    }
    SetupTrayMenu()
    return true
}

; Activity on a dimmed extra monitor wakes only that monitor (after the post-toggle grace window)
ProcessManualExtraWake(now, hasCursorPos, curX, curY, activeExtraMon, inputHappened, mouseMoved) {
    global isManualExtraDimOn, manualExtraMonSet, manualExtraStartTick, manualExtraMonStartTick, manualExtraMonAnchorPt
    global MANUAL_WAKE_GRACE_MS, MANUAL_WAKE_MOVE_PX, lastDisplayChangeTick, DISPLAY_SETTLE_MS

    if (!isManualExtraDimOn && manualExtraMonSet.Count = 0) {
        return false
    }
    if (activeExtraMon <= 0) {
        return false
    }
    if (!isManualExtraDimOn && !manualExtraMonSet.Has(activeExtraMon)) {
        return false
    }

    ; Mouse movement on the dimmed monitor wakes it too (not only clicks): it has to travel past a small threshold from the toggle anchor
    moved := false
    if (mouseMoved && hasCursorPos) {
        if manualExtraMonAnchorPt.Has(activeExtraMon) {
            a := manualExtraMonAnchorPt[activeExtraMon]
            moved := (Max(Abs(curX - a.x), Abs(curY - a.y)) > MANUAL_WAKE_MOVE_PX)
        } else {
            manualExtraMonAnchorPt[activeExtraMon] := { x: curX, y: curY }
        }
    }
    if ((now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS) {
        moved := false    ; a display change can reposition the cursor
    }
       if !WakeEventAllowed(activeExtraMon, inputHappened, moved) {
        return false
    }

    woke := WakeManualExtraMon(activeExtraMon, now)
    if woke {
        WakeAllMonitorsNow(now)    ; [wake-all]
    }
    return woke
}

; Manual Monitor 1 dim / blackout wakes only from interaction with Monitor 1 (after the grace window)
ProcessManualPrimaryWake(now, hasCursorPos, curX, curY, onExtraNow, inputHappened, clicked := false) {
    global isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global manualPrimaryStartTick, manualPrimaryAnchorX, manualPrimaryAnchorY
    global MANUAL_WAKE_GRACE_MS, MANUAL_WAKE_MOVE_PX, lastDisplayChangeTick, DISPLAY_SETTLE_MS
    global lastMonitorHotkeyTick, MONITOR_HOTKEY_QUIET_MS

    if !(isManualBlackoutOn || isManualPrimaryDimOn) {
        return false
    }
    if (now - manualPrimaryStartTick <= MANUAL_WAKE_GRACE_MS) {
        return false
    }
    if ((now - lastMonitorHotkeyTick) < MONITOR_HOTKEY_QUIET_MS) {    ; a Monitor hotkey was just pressed: that keystroke is not a wake-up for Monitor 1
        return false
    }
    if onExtraNow {
        return false
    }

    movedDist := hasCursorPos ? Max(Abs(curX - manualPrimaryAnchorX), Abs(curY - manualPrimaryAnchorY)) : 0
    moved := (movedDist > MANUAL_WAKE_MOVE_PX)
    if ((now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS) {
        moved := false    ; topology change may have repositioned the cursor
    }
        if (GetWakeMode(MonitorGetPrimary()) != 3) {
        if !WakeEventAllowed(MonitorGetPrimary(), clicked, moved) {
            return false
        }
    } else if !(inputHappened || moved) {
        return false
    }

    if isManualBlackoutOn {
        SetManualBlackout(false)
    }
    isManualPrimaryDimOn := false
    isAutoPrimaryDimmed  := false
    StartPrimaryOverlayFade(0)
    UpdateCursorVisibility()
    NotifyWakeEvent()
    LogPrimaryWake(inputHappened ? "keyboard / mouse / controller input" : "mouse moved on Monitor 1")
    ResetPrimaryIdleTimers(now)
    SetupTrayMenu()
    if (!inputHappened || clicked) {
        WakeAllMonitorsNow(now)    ; [wake-all] mouse move / click only, not typing
    }
    return true
}

IsGamepadActive(&lastPackets) {
    static xinputDll := LoadXInputLibrary()
    static nextProbe := [0, 0, 0, 0]
    if !xinputDll {
        return false
    }
    stateBuf := Buffer(16, 0)
    active := false
    now := A_TickCount
    Loop 4 {
        i := A_Index
        if (now < nextProbe[i]) {
            continue
        }
        res := DllCall(xinputDll "\XInputGetState", "UInt", i - 1, "Ptr", stateBuf.Ptr, "UInt")
        if (res = 0) {
            pkt := NumGet(stateBuf, 0, "UInt")
            if (pkt != lastPackets[i]) {
                lastPackets[i] := pkt
                active := true
            }
        } else {
            nextProbe[i] := now + 3000   ; empty slot: ask again in 3 s
        }
    }
    return active
}

LoadXInputLibrary() {
    for dllName in ["xinput1_4.dll", "xinput9_1_0.dll", "xinput1_3.dll"] {
        if DllCall("LoadLibrary", "Str", dllName, "Ptr") {
            return dllName
        }
    }
    return ""
}