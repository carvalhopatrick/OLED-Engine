#Requires AutoHotkey v2.0
#SingleInstance Force

stamp := FormatTime(, "yyyy-MM-dd_HH-mm-ss")
src  := A_ScriptDir "\OLED Engine.ahk"
out  := A_ScriptDir "\OLED Engine_" stamp ".exe"
icon := A_ScriptDir "\assets\OLED Engine.ico"

if !FileExist(src) {
    MsgBox("Source script not found:`n" src, "Compile OLED Engine", "Iconx")
    ExitApp(1)
}
if !FileExist(icon) {
    MsgBox("Icon file not found:`n" icon, "Compile OLED Engine", "Iconx")
    ExitApp(1)
}

ahk2exe := FindFirstExisting([
    RegExReplace(A_AhkPath, "\\[^\\]+\\[^\\]+$", "\Compiler\Ahk2Exe.exe"),
    A_ProgramFiles "\AutoHotkey\Compiler\Ahk2Exe.exe",
    EnvGet("LOCALAPPDATA") "\Programs\AutoHotkey\Compiler\Ahk2Exe.exe"
])
if (ahk2exe = "") {
    MsgBox("Ahk2Exe.exe was not found.`nInstall AutoHotkey v2 with the Ahk2Exe compiler.", "Compile OLED Engine", "Iconx")
    ExitApp(1)
}

base := FindFirstExisting([
    (A_PtrSize = 8) ? A_AhkPath : "",
    A_ProgramFiles "\AutoHotkey\v2\AutoHotkey64.exe",
    EnvGet("LOCALAPPDATA") "\Programs\AutoHotkey\v2\AutoHotkey64.exe"
])
if (base = "") {
    MsgBox("AutoHotkey64.exe (v2 base binary) was not found.", "Compile OLED Engine", "Iconx")
    ExitApp(1)
}

cmd := Format('"{1}" /in "{2}" /out "{3}" /icon "{4}" /base "{5}" /silent verbose', ahk2exe, src, out, icon, base)
exitCode := RunWait(cmd, A_ScriptDir)

if (exitCode = 0 && FileExist(out)) {
    sizeKB := Round(FileGetSize(out) / 1024)
    MsgBox("Compiled successfully:`n" out " (" sizeKB " KB)", "Compile OLED Engine", "Iconi")
    ExitApp(0)
} else {
    MsgBox("Compilation failed (exit code " exitCode ").", "Compile OLED Engine", "Iconx")
    ExitApp(exitCode ? exitCode : 1)
}

FindFirstExisting(paths) {
    for p in paths {
        if (p != "" && FileExist(p)) {
            return p
        }
    }
    return ""
}
