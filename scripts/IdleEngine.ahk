; ==============================================================================
; IdleEngine.ahk  -  The main idle loop (CheckIdleActivity) that decides when each monitor dims / blacks out, and the idle timer resets
;
; Part of OLED Engine. Included by OLED_Engine.ahk (see its "FEATURE MODULES" block);
; do not run this file on its own. The code below was moved out of OLED_Engine.ahk unchanged.
;
; Functions (5):
;   ResetDimOnlyIdleTimers, CheckIdleActivity, ResetAllIdleTimers, ResetPrimaryIdleTimers,
;   ResetExtraIdleTimers
; ==============================================================================

; Like ResetAllIdleTimers, but leaves the cursor / desktop-icon hide timers alone
ResetDimOnlyIdleTimers(now := 0) {
    global lastPrimaryActiveTick, lastExtraActiveTick, prevTimeIdle, extraMonLastActiveTick, lastCursorInputTick
    if (now = 0) {
        now := A_TickCount
    }
    lastPrimaryActiveTick := now
    lastCursorInputTick   := now
    lastExtraActiveTick   := now
    prevTimeIdle          := A_TimeIdlePhysical
    Loop GetDetectedMonitorCount() {
        extraMonLastActiveTick[A_Index] := now
    }
}

; Like IsGamepadActive, but a change in the controller's packet number only counts when a button, a trigger or a stick is
; really in use. The packet number alone also changes with stick noise and wireless polling, which kept Monitor 1 awake
; for a controller lying untouched on the desk.
IsGamepadDeliberate(&lastPackets) {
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
                btn := NumGet(stateBuf, 4, "UShort")
                lt := NumGet(stateBuf, 6, "UChar")
                rt := NumGet(stateBuf, 7, "UChar")
                lx := NumGet(stateBuf, 8, "Short")
                ly := NumGet(stateBuf, 10, "Short")
                rx := NumGet(stateBuf, 12, "Short")
                ry := NumGet(stateBuf, 14, "Short")
                if (btn != 0 || lt > 40 || rt > 40 || Abs(lx) > 12000 || Abs(ly) > 12000 || Abs(rx) > 12000 || Abs(ry) > 12000) {
                    active := true
                }
            }
        } else {
            nextProbe[i] := now + 3000   ; empty slot: ask again in 3 s
        }
    }
    return active
}

CheckIdleActivity() {
    global isPeekActive
    if isPeekActive {    ; [peek] the Peek key is held: nothing may wake, dim or reset a timer meanwhile (Hotkeys.ahk)
        return
    }
    if IsScriptWindowDrag() {    ; [smooth-2]
        return
    }
    global isAutomationPaused, isSessionLocked, isManualBlackoutOn, isManualPrimaryDimOn, isAutoPrimaryDimmed
    global isCursorIdleHidden, areDesktopIconsHidden, isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet
    global extraMonDimmedSet, extraMonLastActiveTick, manualExtraStartTick
    global extraMonPreDimSet, primaryPreDimAlpha
    global manualPrimaryStartTick, manualPrimaryAnchorX, manualPrimaryAnchorY
    static isCompTimerThrottled := false
    ; [click-wake] anything dimmed or blacked out (Monitor 1 too): the slow competitive-game timer is only for when nothing is dimmed
    anyDimmed := isManualExtraDimOn || isAutoExtraDimmed || manualExtraMonSet.Count > 0 || isManualBlackoutOn || isManualPrimaryDimOn || isAutoPrimaryDimmed
        || primaryPreDimAlpha > 0 || extraMonPreDimSet.Count > 0    ; [gentle-game-fix] a showing heads-up counts too

    if (IsCompGameRunning() && !anyDimmed) {
        if (!isCompTimerThrottled) {
            isCompTimerThrottled := true
            SetTimer(CheckIdleActivity, 250)
        }
    } else if (isCompTimerThrottled) {
        isCompTimerThrottled := false
        SetTimer(CheckIdleActivity, 120)
    }
    global lastPrimaryActiveTick, lastDesktopIconActiveTick, lastExtraActiveTick
    global wasOnExtraMonitor, prevTimeIdle, prevLButtonDown, prevRButtonDown
    global lastMouseX, lastMouseY, lastGamepadPackets, lastWheelTick
    static seenWheelTick := 0
    global Primary_Auto_Enabled, Comp_Game_Auto_SDR_Enabled, Extra_Auto_Enabled, Extra_Comp_Game_Auto_SDR, Desktop_Hide_Enabled, Desktop_Idle_Sec
    global switchedToSdrForCompGame, lastDebugStateSig, Debug_Log_Enabled
    static wasCompGameRunning := false
    global lastCursorInputTick, lastPrimaryRealInputTick, primaryAutoDimTick, lastDisplayChangeTick
    global lastCursorMoveTick, cursorAnchorX, cursorAnchorY
    global PRIMARY_POSTDIM_MS, DISPLAY_SETTLE_MS, PRIMARY_REDIM_MS, primaryLastWakeTick

    if isSessionLocked {
        ; If the unlock message was missed, the whole idle loop would stay off forever. The input desktop is only reachable when really unlocked.
        static unlockedChecks := 0
        hDesk := DllCall("OpenInputDesktop", "UInt", 0, "Int", 0, "UInt", 0x100, "Ptr")
        if hDesk {
            DllCall("CloseDesktop", "Ptr", hDesk)
            unlockedChecks += 1
        } else {
            unlockedChecks := 0
        }
        if (unlockedChecks >= 4 && A_TimeIdlePhysical < 1500) {
            unlockedChecks := 0
            isSessionLocked := false
            ResetAllIdleTimers()
            RestoreSystemCursors()
            DebugLogEvent("Session looked unlocked while still marked locked - recovered (missed unlock message)")
        } else {
            return
        }
    }

    now := A_TickCount

    ; Keep desktop icons hidden even if Explorer / WorkerW refreshes and resets their layered alpha
        SafeRun(EnforceDesktopIconAlpha.Bind(now), "icon enforce")
    SafeRun(ExtraOverlayFailsafe.Bind(now), "overlay failsafe")

 static extraSwitchedToSdr := Map()
    compRunningNow := IsCompGameRunning()
    SyncCompGameDebugLog(compRunningNow)
    if (compRunningNow && !wasCompGameRunning) {
        DebugLogEvent("Competitive game detected" (Comp_Game_Auto_SDR_Enabled ? " - switching to SDR if Monitor 1 is in HDR" : ""))
        switchedToSdrForCompGame := false
        extraSwitchedToSdr := Map()
        if (Comp_Game_Auto_SDR_Enabled && IsPrimaryDisplayHdrEnabled()) {
            SetWindowsPrimaryHdrState(false)
            switchedToSdrForCompGame := true
            SetupTrayMenu()
            SyncLiveHdrIndicators()
        }
        priIdx := MonitorGetPrimary()
        Loop GetDetectedMonitorCount() {
            if (A_Index != priIdx && GetExtraMonSetting(A_Index, "CompAutoSdr") && GetMonitorHdrInfo(A_Index).enabled) {
                SetMonitorHdrState(A_Index, false)
                extraSwitchedToSdr[A_Index] := true
            }
        }
        SyncLiveHdrIndicators()
    } else if (!compRunningNow && wasCompGameRunning) {
        DebugLogEvent("Competitive game closed")
        restoredAnyHdr := false
        if switchedToSdrForCompGame {
            switchedToSdrForCompGame := false
            SetWindowsPrimaryHdrState(true)
            restoredAnyHdr := true
        }
        if (extraSwitchedToSdr.Count > 0) {
            for mIdx, _ in extraSwitchedToSdr {
                SetMonitorHdrState(mIdx, true)
            }
            extraSwitchedToSdr := Map()
            restoredAnyHdr := true
        }
        if restoredAnyHdr {
            SetupTrayMenu()
            SyncLiveHdrIndicators()
        }
    }
    wasCompGameRunning := compRunningNow

    curX := lastMouseX
    curY := lastMouseY
    hasCursorPos := false
    pt := Buffer(8, 0)
    if DllCall("GetCursorPos", "Ptr", pt.Ptr) {
        curX := NumGet(pt, 0, "Int")
        curY := NumGet(pt, 4, "Int")
        hasCursorPos := true
    }

 static prevExtraBtnsDown := false
    lBtnDown := GetKeyState("LButton", "P")
    rBtnDown := GetKeyState("RButton", "P")
    extraBtnsDown := GetKeyState("MButton", "P") || GetKeyState("XButton1", "P") || GetKeyState("XButton2", "P")
    lJustPressed := lBtnDown && !prevLButtonDown
    rJustPressed := rBtnDown && !prevRButtonDown
    wheelNow := (lastWheelTick != seenWheelTick)    ; [wheel-wake] scrolling counts like a click: resets the timers and wakes
    seenWheelTick := lastWheelTick
    mouseClicked := lJustPressed || rJustPressed || (extraBtnsDown && !prevExtraBtnsDown) || wheelNow
    prevLButtonDown := lBtnDown
    prevRButtonDown := rBtnDown
    prevExtraBtnsDown := extraBtnsDown

    static prevIdleCheckTick := 0
    idleCheckDt := prevIdleCheckTick ? (now - prevIdleCheckTick) : 0
    prevIdleCheckTick := now
    curTimeIdle := A_TimeIdlePhysical
    inputHappened := (curTimeIdle < prevTimeIdle) || (idleCheckDt > 30 && curTimeIdle < prevTimeIdle + idleCheckDt - 25) || mouseClicked
    prevTimeIdle := curTimeIdle

    if (!inputHappened && IsGamepadDeliberate(&lastGamepadPackets)) {
        inputHappened := true
    }

    mouseMoved := hasCursorPos && (curX != lastMouseX || curY != lastMouseY)
    onExtraNow := hasCursorPos ? IsPointOnExtraMonitor(curX, curY) : false
    activeExtraMon := hasCursorPos ? GetExtraMonitorAtPoint(curX, curY) : 0

    ; Display / HDR topology changes can nudge the cursor without any user input -> ignore those moves
    displaySettling := (now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS
    spuriousMove    := mouseMoved && !inputHappened && displaySettling
    activity        := inputHappened || (mouseMoved && !spuriousMove)
    if (activity && Debug_Log_Enabled) {
        DebugLogEvent("RESET primary timer: input=" inputHappened " physIdle=" A_TimeIdlePhysical " (prev=" prevTimeIdle ") click=" mouseClicked " move=" (mouseMoved && !spuriousMove) " pos=" curX "," curY " (was " lastMouseX "," lastMouseY ")")
    }

    ; Cursor-hide timer: only a real mouse move (more than 2 px from where it last counted) or a click keeps the cursor on screen.
    ; Typing, controllers, sensor jitter and background programs that poke the idle timer no longer bring it back.
    realMouseMove := false
    if (hasCursorPos && (Abs(curX - cursorAnchorX) > 6 || Abs(curY - cursorAnchorY) > 6)) {
        cursorAnchorX := curX
        cursorAnchorY := curY
        if !spuriousMove {
            lastCursorMoveTick := now
            realMouseMove := true
        }
    }
    if mouseClicked {
        lastCursorMoveTick := now
    }

    if isManualBlackoutOn {
        ; Activity on Monitors 2-5 is tracked per monitor and never wakes the Monitor 1 blackout
        if (activity && onExtraNow) {
            lastCursorInputTick := now
            lastExtraActiveTick := now
            if (activeExtraMon >= 2) {
                extraMonLastActiveTick[activeExtraMon] := now
            }
        }
ProcessManualExtraWake(now, hasCursorPos, curX, curY, activeExtraMon, mouseClicked, mouseMoved && !spuriousMove)
        ProcessManualPrimaryWake(now, hasCursorPos, curX, curY, onExtraNow, inputHappened, mouseClicked)
        if hasCursorPos {
            lastMouseX := curX
            lastMouseY := curY
        }
        wasOnExtraMonitor := onExtraNow
        ; [hide-fix-4] This branch used to return before the idle hide ran, so the desktop icons (and the idle cursor hide)
        ; were never handled during a manual blackout. Run it here too, unless automation is paused.
        if !isAutomationPaused {
            RunDesktopHideLogic(now)
        }
        ; [blackout-fix] Monitors 2+ keep their own auto-dim (and gentle heads-up) while Monitor 1 is blacked out
        if (!isAutomationPaused && !IsExcludedProcessRunning()) {
            blkSnap := GetForegroundWindowSnapshot()
            blkCtx  := GetAllMonitorContexts(blkSnap)
            for blkMon, _ in GetMoviePlayingMonitorsCached() {    ; a playing video keeps its own monitor awake, same as the normal path
                if (blkMon != MonitorGetPrimary() && !(blkCtx.Has(blkMon) && blkCtx[blkMon].ctx = "movie_paused")) {
                    lastExtraActiveTick := now
                    extraMonLastActiveTick[blkMon] := now
                }
            }
            RunExtraAutoDim(now, blkSnap, compRunningNow, displaySettling)
        }
        UpdateCursorVisibility()
        return
    }

    desktopClickedNow := hasCursorPos && IsDesktopClick(lJustPressed, false, rJustPressed, false, curX, curY)
    if (desktopClickedNow && areDesktopIconsHidden) {
        lastDesktopIconActiveTick := now
        RestoreDesktopIconsImmediate()
    } else if (realMouseMove && Desktop_Hide_Enabled && IsDesktopFocused()) {
        lastDesktopIconActiveTick := now
        if areDesktopIconsHidden {
            RestoreDesktopIconsImmediate()
        }
    }

    kbOnly := inputHappened && !mouseMoved && !mouseClicked
    kbPoint := (kbOnly && GetForegroundWindowPoint(&kbPx, &kbPy))
    if activity {
        lastCursorInputTick  := now

        if kbPoint {
            ; [kb-wake] typing counts for the monitor holding the active window, not the one under the mouse pointer
            if IsPointOnExtraMonitor(kbPx, kbPy) {
                lastExtraActiveTick := now
                kbMon := GetExtraMonitorAtPoint(kbPx, kbPy)
                if (kbMon >= 2) {
                    extraMonLastActiveTick[kbMon] := now
                }
            } else {
                lastPrimaryActiveTick    := now
                lastPrimaryRealInputTick := now
            }
        } else if (onExtraNow || wasOnExtraMonitor) {
            lastExtraActiveTick := now
                        if (activeExtraMon >= 2) {
                ; A dimmed monitor only counts input of the type its Wake dropdown allows
                if (!extraMonDimmedSet.Has(activeExtraMon) || WakeEventAllowed(activeExtraMon, mouseClicked, mouseMoved && !spuriousMove)) {
                    extraMonLastActiveTick[activeExtraMon] := now
                }
            }
            if (!onExtraNow && wasOnExtraMonitor && !inputHappened) {
                lastPrimaryActiveTick    := now
                lastPrimaryRealInputTick := now
            }
        } else {
            lastPrimaryActiveTick    := now
            lastPrimaryRealInputTick := now
        }
    }

    if hasCursorPos {
        lastMouseX := curX
        lastMouseY := curY
    }
    wasOnExtraMonitor := onExtraNow
    UpdateCursorVisibility()

; Per-monitor manual wake: each dimmed monitor only wakes from mouse move/click on that monitor
    ProcessManualExtraWake(now, hasCursorPos, curX, curY, activeExtraMon, mouseClicked, mouseMoved && !spuriousMove)
    manualPrimaryBlocking := ProcessManualPrimaryWake(now, hasCursorPos, curX, curY, onExtraNow, inputHappened, mouseClicked)
    if (manualPrimaryBlocking && (isAutomationPaused || IsExcludedProcessRunning())) {
        return
    }

    if isAutomationPaused {
        return
    }

    if IsExcludedProcessRunning() {
        ; Never dim keeps the SCREENS from dimming. Hiding the cursor / desktop icons on idle keeps running.
        ; [never-dim-hide] Presets AND Never Dim apps only keep the screens from dimming. They no longer stop the idle
        ; cursor / desktop-icon hide (ResetAllIdleTimers used to reset the icon timer every tick, so icons never hid).
        ResetDimOnlyIdleTimers(now)
        RunDesktopHideLogic(now)
        ClearPrimaryPreDim()
        if isAutoPrimaryDimmed {
            isAutoPrimaryDimmed := false
            if (!isManualBlackoutOn && !isManualPrimaryDimOn) {
                StartPrimaryOverlayFade(0)
            }
            UpdateCursorVisibility()
        }
        if (isAutoExtraDimmed || extraMonDimmedSet.Count > 0 || extraMonPreDimSet.Count > 0) {
            isAutoExtraDimmed := false
            extraMonDimmedSet := Map()
            extraMonPreDimSet := Map()
            if (!isManualExtraDimOn && manualExtraMonSet.Count = 0) {
                StartExtraFade(0)
            }
        }
        return
    }

    snap := GetForegroundWindowSnapshot()
    monCtxMap := GetAllMonitorContexts(snap)
    priCtx := GetPrimaryContext(snap)
    extSummary := MonCtxSummary()

    hdrNow := IsPrimaryDisplayHdrEnabled()
    stateSig := priCtx "/" extSummary "/" (hdrNow ? "1" : "0")
    if (stateSig != lastDebugStateSig) {
        lastDebugStateSig := stateSig
        DebugLogEvent("Activity changed - Monitor 1: " FriendlyCtx(priCtx) " | other monitors: " extSummary " | HDR: " OnOff(hdrNow) " | foreground app: " (snap.exe != "" ? snap.exe : "none"))
    }

    movieMons := GetMoviePlayingMonitorsCached()
    priIdx := MonitorGetPrimary()

    if (priCtx = "movie_playing" || (movieMons.Has(priIdx) && priCtx != "movie_paused")) {
        lastPrimaryActiveTick     := now
        ; [video-icon-fix] a playing video no longer holds the desktop icons visible (it kept resetting their idle timer every tick)
    }
    for monIdx, _ in movieMons {
        ; A monitor whose own window is a PAUSED video must not be kept awake by a stale "playing" reading
        if (monCtxMap.Has(monIdx) && monCtxMap[monIdx].ctx = "movie_paused") {
            continue
        }
        if (monIdx = priIdx) {
            lastPrimaryActiveTick     := now
            ; [video-icon-fix] same as above for the other-monitor loop: video must not hold the desktop icons visible
        } else {
            lastExtraActiveTick := now
            extraMonLastActiveTick[monIdx] := now
        }
    }

    RunDesktopHideLogic(now)

  if !manualPrimaryBlocking {
    ; Windows native taskbar auto-hide is controlled via SyncWindowsTaskbarAutoHide()
    activePrimaryAlphaCap := GetActivePrimaryDimAlpha()
    priTimeoutSec := GetPrimaryTimeoutSeconds(priCtx)
    if (!Primary_Auto_Enabled || activePrimaryAlphaCap = 0 || priTimeoutSec <= 0) {
        ClearPrimaryPreDim()
        if isAutoPrimaryDimmed {
            isAutoPrimaryDimmed := false
            if (!isManualBlackoutOn && !isManualPrimaryDimOn) {
                StartPrimaryOverlayFade(0)
            }
            UpdateCursorVisibility()
            SetupTrayMenu()
        }
    } else if !isManualPrimaryDimOn {
        primaryIdleLimitMs := priTimeoutSec * 1000
        primaryIdleElapsed := now - lastPrimaryActiveTick
        displaySettling    := (now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS

        if (primaryIdleElapsed >= primaryIdleLimitMs) {
            ; Do not start a dim in the middle of a display / HDR transition
            if (!isAutoPrimaryDimmed && !displaySettling && (now - primaryLastWakeTick) > PRIMARY_REDIM_MS) {
                isAutoPrimaryDimmed := true
                primaryPreDimAlpha  := 0
                primaryAutoDimTick  := now
                StartPrimaryOverlayFade(activePrimaryAlphaCap)
                UpdateCursorVisibility()
                NotifyDimEvent()
                LogPrimaryDim("no activity for " Round(primaryIdleElapsed / 1000) "s (" FriendlyCtx(priCtx) ")", true)
                SetupTrayMenu()
            }
        } else if isAutoPrimaryDimmed {
            ; Wake only on activity that happened AFTER the dim. A longer timeout after a context change,
            ; a stale timer, or a display / HDR transition alone must not wake (or bounce) Monitor 1.
            postDimSettling := (now - primaryAutoDimTick) < PRIMARY_POSTDIM_MS
            realWake        := (lastPrimaryRealInputTick > primaryAutoDimTick)
            mediaWake       := (priCtx = "movie_playing")
            timerWake       := (lastPrimaryActiveTick > primaryAutoDimTick) && !displaySettling
            ; Move / Click modes are handled by the 40 ms wake poll (TriggerInstantWake); only Both wakes here from any input
            inputWakeOk := (GetWakeMode(MonitorGetPrimary()) = 3) && (realWake || timerWake)
            if (!postDimSettling && (inputWakeOk || mediaWake)) {
                isAutoPrimaryDimmed := false
                StartPrimaryOverlayFade(0)
                UpdateCursorVisibility()
                NotifyWakeEvent()
                LogPrimaryWake(realWake ? "keyboard / mouse / controller input" : (mediaWake ? "a video started playing" : "activity on Monitor 1"))
                SetupTrayMenu()
                WakeAllMonitorsNow(now)    ; [wake-all]
            }
        } else {
            ; [gentle] heads-up: a few seconds before the full dim the screen drops partway. Any activity resets the idle timer,
            ; which takes the pre-dim straight back out (the wake poll does it within ~40 ms).
            ; [gentle-game-fix] Works in every situation, including while a competitive game is running minimized / on the desktop (it used to be skipped whenever the game process existed).
            preMs := GetGentleDim(MonitorGetPrimary()) ? Min(GENTLE_LEAD_MS, primaryIdleLimitMs // 2) : 0
            if (preMs > 0 && primaryIdleElapsed >= primaryIdleLimitMs - preMs && !displaySettling) {
                primaryPreDimAlpha := Max(1, Round(activePrimaryAlphaCap * GENTLE_LEVEL))
                StartPrimaryOverlayFade(primaryPreDimAlpha)
            } else {
                ClearPrimaryPreDim()
            }
        }
    }

    }
    snap := IsSet(snap) ? snap : GetForegroundWindowSnapshot()
    compRunningNow := IsSet(compRunningNow) ? compRunningNow : IsCompGameRunning()
    displaySettling := (now - lastDisplayChangeTick) < DISPLAY_SETTLE_MS

    RunExtraAutoDim(now, snap, compRunningNow, displaySettling)
}

; [blackout-fix] Auto-dim / gentle heads-up for Monitors 2-5. Moved out of CheckIdleActivity so it also runs while Monitor 1 is in a
; manual blackout (that branch returns early and used to skip this, so Monitors 2+ never dimmed during a blackout).
RunExtraAutoDim(now, snap, compRunningNow, displaySettling) {
    global isAutoExtraDimmed, isManualExtraDimOn, manualExtraMonSet, extraMonDimmedSet, extraMonPreDimSet
    global extraMonLastActiveTick, lastExtraActiveTick, isManualPrimaryDimOn
    monCount := GetDetectedMonitorCount()
    priIdx := MonitorGetPrimary()
    if (monCount > 1 && IsAnyExtraMonAutoEnabled() && !isManualExtraDimOn && manualExtraMonSet.Count = 0) {
        desiredDimSet := Map()
        desiredPreSet := Map()
        Loop monCount {
            mIdx := A_Index
            if (mIdx = priIdx || !GetExtraMonSetting(mIdx, "Auto")) {
                continue
            }
            if (GetEffectiveExtraMonAlpha(mIdx) <= 0) {
                continue
            }
            mTimeoutSec := GetEffectiveExtraMonTimeoutSec(mIdx, GetMonitorContext(mIdx, snap))
            if (mTimeoutSec <= 0) {
                continue
            }
            if !extraMonLastActiveTick.Has(mIdx) {
                extraMonLastActiveTick[mIdx] := lastExtraActiveTick
            }
            mTimeoutMs := mTimeoutSec * 1000
            mElapsed := now - extraMonLastActiveTick[mIdx]
            if (mElapsed >= mTimeoutMs) {
                desiredDimSet[mIdx] := true
            } else if (GetGentleDim(mIdx) && !displaySettling && GetWakeMode(mIdx) != 2    ; [gentle-game-fix] no longer skipped while a game runs
                && mElapsed >= mTimeoutMs - Min(GENTLE_LEAD_MS, mTimeoutMs // 2)) {
                ; [gentle] heads-up (skipped on click-only monitors: their overlay would swallow the click)
                desiredPreSet[mIdx] := true
            }
        }

        changedSet := (desiredDimSet.Count != extraMonDimmedSet.Count)
        if !changedSet {
            for k, _ in desiredDimSet {
                if !extraMonDimmedSet.Has(k) {
                    changedSet := true
                    break
                }
            }
        }

        preChanged := !SameKeySet(desiredPreSet, extraMonPreDimSet)
       if (changedSet || preChanged) {
            wasAnyDim := isAutoExtraDimmed
            if changedSet {
                DebugLogEvent(desiredDimSet.Count > 0 ? ("Idle - dimming " MonListText(desiredDimSet)) : "Activity - other monitors woke up")
                extraMonDimmedSet := desiredDimSet
                isAutoExtraDimmed := (desiredDimSet.Count > 0)
            }
            extraMonPreDimSet := desiredPreSet
            if (isAutoExtraDimmed || extraMonPreDimSet.Count > 0) {
                StartExtraFade(GetActiveExtraDimAlpha())
                if (isAutoExtraDimmed && !wasAnyDim) {
                    NotifyDimEvent()
                }
            } else {
                StartExtraFade(0)
                if wasAnyDim {
                    NotifyWakeEvent()
                }
            }
            if changedSet {
                SetupTrayMenu()
            }
        } else if (isManualPrimaryDimOn && (isAutoExtraDimmed || extraMonPreDimSet.Count > 0)) {
            StartExtraFade(GetActiveExtraDimAlpha())
        }
    } else {
        if (extraMonPreDimSet.Count > 0) {    ; [gentle] the auto-dim conditions ended (auto turned off, manual dim started...): drop any heads-up
            extraMonPreDimSet := Map()
            StartExtraFade((isAutoExtraDimmed || isManualExtraDimOn || manualExtraMonSet.Count > 0) ? GetActiveExtraDimAlpha() : 0)
        }
        if (isAutoExtraDimmed && (monCount <= 1 || !IsAnyExtraMonAutoEnabled())) {
            isAutoExtraDimmed := false
            extraMonDimmedSet := Map()
            if (!isManualExtraDimOn && manualExtraMonSet.Count = 0) {
                StartExtraFade(0)
            }
            SetupTrayMenu()
        }
    }
}

ResetAllIdleTimers(now := 0) {
    global lastPrimaryActiveTick, lastDesktopIconActiveTick, lastExtraActiveTick, prevTimeIdle, extraMonLastActiveTick, lastCursorInputTick, lastCursorMoveTick
    if (now = 0) {
        now := A_TickCount
    }
    lastPrimaryActiveTick     := now
    lastCursorInputTick       := now
    lastCursorMoveTick        := now
    lastDesktopIconActiveTick := now
    lastExtraActiveTick       := now
    prevTimeIdle              := A_TimeIdlePhysical
    Loop GetDetectedMonitorCount() {
        extraMonLastActiveTick[A_Index] := now
    }
}

; Resets only Monitor 1 / cursor / desktop-icon idle timers (Monitors 2-5 untouched)
ResetPrimaryIdleTimers(now := 0) {
    global lastPrimaryActiveTick, lastDesktopIconActiveTick, prevTimeIdle, lastCursorInputTick, lastCursorMoveTick
    if (now = 0) {
        now := A_TickCount
    }
    lastPrimaryActiveTick     := now
    lastCursorInputTick       := now
    lastCursorMoveTick        := now
    lastDesktopIconActiveTick := now
    prevTimeIdle              := A_TimeIdlePhysical
}

; Resets only Monitors 2-5 idle timers (Monitor 1 / icons untouched)
ResetExtraIdleTimers(now := 0) {
    global lastExtraActiveTick, extraMonLastActiveTick
    if (now = 0) {
        now := A_TickCount
    }
    lastExtraActiveTick := now
    Loop GetDetectedMonitorCount() {
        extraMonLastActiveTick[A_Index] := now
    }
}

SyncCompGameDebugLog(isCompRunning) {
    global Debug_Log_Enabled, DebugLogChkCtrl
    static wasCompGameForDebug := false
    static disabledDebugForCompGame := false
    if (isCompRunning && !wasCompGameForDebug) {
        wasCompGameForDebug := true
        disabledDebugForCompGame := false
        if Debug_Log_Enabled {
            DebugLogEvent("Competitive game started — disabling debug logging automatically")
            Debug_Log_Enabled := false
            disabledDebugForCompGame := true
            if IsObject(DebugLogChkCtrl) {
                try DebugLogChkCtrl.Value := 0
            }
            try SetupTrayMenu()
        }
    } else if (!isCompRunning && wasCompGameForDebug) {
        wasCompGameForDebug := false
        if disabledDebugForCompGame {
            disabledDebugForCompGame := false
            if !Debug_Log_Enabled {
                Debug_Log_Enabled := true
                if IsObject(DebugLogChkCtrl) {
                    try DebugLogChkCtrl.Value := 1
                }
                try SetupTrayMenu()
                DebugLogEvent("Competitive game closed — debug logging restored")
            }
        }
    }
}