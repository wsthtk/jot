#Requires AutoHotkey v2.0
#SingleInstance Force
SetWinDelay(-1)

; ===== v1 顶部配置常量（改热键 / Python 路径只需改这里）=====
HOTKEY_SPEC := "!Space"             ; Alt+Space（如冲突可改为 ^!Space 即 Ctrl+Alt+Space）
HOTKEY_LABEL := "Alt+Space"
SOURCE_NAME := "win_ahk"
PYTHON_EXE := "python.exe"          ; 可改为绝对路径，如 "C:\Python314\python.exe"
HANDLER_SCRIPT := A_ScriptDir "\handler.py"
INBOX_FILE := A_ScriptDir "\data\inbox.md"
TOAST_OK_MS := 1200
TOAST_ERR_MS := 2800
RUN_TIMEOUT_MS := 5000
SPINNER_DELAY_MS := 120          ; 快于 120ms（如本地规则 / #记）时不闪烁动画
SPINNER_STEP_MS := 180           ; 动画帧间隔
EDIT_MIN_ROWS := 4
EDIT_MAX_ROWS := 8
DEFAULT_HINT := "Enter 保存  ·  Shift+Enter 换行  ·  Tab 提醒"
COLOR_BORDER_DEFAULT := 0x00413732 ; #323741 (BGR)
COLOR_BORDER_BUSY := 0x00FD8B38    ; #388BFD (BGR)
; ================================================================

isSubmitting := false
isShown := false
pendingJob := ""
spinnerActive := false
spinnerFrame := 0
lastSpinnerTick := 0

; --- 托盘菜单 ---
A_IconTip := "jot (" HOTKEY_LABEL ")"
A_TrayMenu.Delete()
A_TrayMenu.Add("记录 (&J)", (*) => ShowJot())
A_TrayMenu.Add("打开 inbox.md (&O)", (*) => OpenInbox())
A_TrayMenu.Add()
A_TrayMenu.Add("退出 (&X)", (*) => ExitApp())
A_TrayMenu.Default := "记录 (&J)"

; --- 主捕获小窗（Win11 圆角深色极简卡片：Enter 提交，Shift+Enter 换行，Alt+Space/Esc/失焦保留草稿）---
jotGui := Gui("+AlwaysOnTop +ToolWindow -Caption", "jot")
jotGui.BackColor := "181A1F"
jotGui.MarginX := 22
jotGui.MarginY := 18
jotGui.SetFont("s12 cECEFF4", "Microsoft YaHei UI")

inputEdit := jotGui.Add("Edit", "w500 r" EDIT_MIN_ROWS " +Multi +WantReturn -VScroll -E0x200 Background181A1F cECEFF4")
SendMessage(0x00D3, 0x3, (2 << 16) | 2, inputEdit.Hwnd) ; EM_SETMARGINS: 左右各 2px 呼吸感
try DllCall("uxtheme\SetWindowTheme", "Ptr", inputEdit.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
inputEdit.OnEvent("Change", (*) => UpdateEditorLayout())

inputEdit.GetPos(&editX, &editY, &editW, &editBaseH)

divider := jotGui.Add("Text", "xm y+14 w500 h1 Background282C34")
jotGui.SetFont("s9 c636B78", "Microsoft YaHei UI")
brandText := jotGui.Add("Text", "xm y+10 w28 c636B78", "jot")
dotSep := jotGui.Add("Text", "x+2 yp w10 Center c3E4451", "·")
reviewLink := jotGui.Add("Text", "x+2 yp w40 c8B949E", "回顾")
reviewLink.OnEvent("Click", (*) => !isSubmitting && OpenViewer())
hintText := jotGui.Add("Text", "x+0 yp w416 Right c636B78", DEFAULT_HINT)

scrollThumbX := editX + editW + 8
scrollThumb := jotGui.Add("Text", "x" scrollThumbX " y" editY " w3 h24 Hidden Background4B5362")

divider.GetPos(&divX, &divBaseY)
brandText.GetPos(&brandX, &footBaseY)
dotSep.GetPos(&dotX)
reviewLink.GetPos(&reviewX)
hintText.GetPos(&hintX)
editLineH := MeasureEditLineHeight(inputEdit.Hwnd)
currentEditRows := EDIT_MIN_ROWS
lastThumbY := -1
lastThumbH := -1
lastFirstVis := -1

ApplyWin11Chrome(jotGui.Hwnd, COLOR_BORDER_DEFAULT)
jotGui.OnEvent("Escape", (*) => !isSubmitting && HideJot())
jotGui.OnEvent("Close", (*) => !isSubmitting && HideJot())

; 仅在 jot 小窗激活时生效的按键（$ 防递归，兼容中文输入法组字）
HotIf (*) => WinActive("ahk_id " jotGui.Hwnd)
Hotkey("$Enter", (*) => HandleEnterKey())
Hotkey("$NumpadEnter", (*) => HandleEnterKey())
Hotkey("+Enter", (*) => InsertNewline())
Hotkey("+NumpadEnter", (*) => InsertNewline())
Hotkey("$Up", (*) => HandleVerticalArrow("up"))
Hotkey("$Down", (*) => HandleVerticalArrow("down"))
Hotkey("$Tab", (*) => HandleTabKey())
HotIf()

; 监听窗口失焦（WM_ACTIVATE = 0x0006）、滚轮（WM_MOUSEWHEEL = 0x020A）、按键抬起（WM_KEYUP = 0x0101）与系统菜单（WM_SYSCOMMAND = 0x0112）
OnMessage(0x0006, OnGuiActivate)
OnMessage(0x020A, OnEditWheel)
OnMessage(0x0101, OnEditKeyUp)
OnMessage(0x0112, OnSysCommand)

; --- 极简无焦点 Toast（圆角深色胶囊）---
toastGui := Gui("+AlwaysOnTop +ToolWindow -Caption +E0x08000000", "jot-toast")
toastGui.BackColor := "181A1F"
toastGui.MarginX := 16
toastGui.MarginY := 9
toastGui.SetFont("s10 c7EE787", "Microsoft YaHei UI")
toastText := toastGui.Add("Text", "w140 Center", "")
ApplyWin11Chrome(toastGui.Hwnd, 0x00413732)

; --- 注册全局热键（被占用时明确报错退出，不静默假装运行）---
try {
    Hotkey(HOTKEY_SPEC, (*) => ToggleJot(), "On")
} catch as err {
    MsgBox(
        "无法注册热键 " HOTKEY_LABEL "（可能已被系统或其他程序占用）。`n"
        "请编辑 jot.ahk 顶部的 HOTKEY_SPEC 后重试。`n`n"
        "详情：" err.Message,
        "jot 启动失败",
        "Icon!"
    )
    ExitApp(1)
}

ShowToast("jot 就绪 · " HOTKEY_LABEL, "neutral", 1200)
return

; ===================== 核心交互函数 =====================

ToggleJot() {
    global jotGui, viewerGui, isShown, viewerShown, isSubmitting
    if (isSubmitting)
        return
    jotActive := isShown && WinActive("ahk_id " jotGui.Hwnd)
    viewerActive := IsSet(viewerGui) && IsObject(viewerGui) && IsSet(viewerShown) && viewerShown && WinActive("ahk_id " viewerGui.Hwnd)
    if (jotActive || viewerActive) {
        HideJot()
        HideViewer()
    } else {
        ShowJot()
    }
}

HandleEnterKey() {
    global inputEdit
    ; 若中文输入法正在组字，将回车交给输入法上屏，不误提交
    if (IsImeComposing(inputEdit.Hwnd)) {
        Send("{Enter}")
        return
    }
    SubmitJot()
}

InsertNewline() {
    global inputEdit
    SendMessage(0x00C2, 1, StrPtr("`r`n"), inputEdit.Hwnd) ; EM_REPLACESEL，支持撤销
}

HandleVerticalArrow(dir) {
    global inputEdit
    hwnd := inputEdit.Hwnd
    ; 若中文输入法正在组字，把上下键交回给候选框，不抢按键
    if (IsImeComposing(hwnd)) {
        Send(dir = "up" ? "{Up}" : "{Down}")
        return
    }
    curLine := SendMessage(0x00C9, -1, 0, hwnd)   ; EM_LINEFROMCHAR（视觉行号，含自动换行）
    lineCount := SendMessage(0x00BA, 0, 0, hwnd)  ; EM_GETLINECOUNT
    if (dir = "up" && curLine = 0) {
        SendMessage(0x00B1, 0, 0, hwnd)           ; EM_SETSEL -> 文本开头
        SendMessage(0x00B7, 0, 0, hwnd)           ; EM_SCROLLCARET
    } else if (dir = "down" && curLine >= lineCount - 1) {
        endPos := SendMessage(0x000E, 0, 0, hwnd) ; WM_GETTEXTLENGTH（含 \r\n）
        SendMessage(0x00B1, endPos, endPos, hwnd) ; EM_SETSEL -> 文本末尾
        SendMessage(0x00B7, 0, 0, hwnd)           ; EM_SCROLLCARET
    } else {
        Send(dir = "up" ? "{Up}" : "{Down}")
    }
}

HandleTabKey() {
    global inputEdit, isSubmitting
    if (isSubmitting)
        return
    if (IsImeComposing(inputEdit.Hwnd)) {
        Send("{Tab}")
        return
    }
    OpenViewer()
}

IsImeComposing(hwnd) {
    hImc := DllCall("imm32\ImmGetContext", "Ptr", hwnd, "Ptr")
    if !hImc
        return false
    compLen := DllCall("imm32\ImmGetCompositionStringW", "Ptr", hImc, "UInt", 0x0008, "Ptr", 0, "UInt", 0, "Int")
    DllCall("imm32\ImmReleaseContext", "Ptr", hwnd, "Ptr", hImc)
    return (compLen > 0)
}

ForceActivateWindow(hwnd, focusHwnd := 0, logTag := "") {
    if !hwnd
        return false
    if (DllCall("user32\GetForegroundWindow", "Ptr") = hwnd) {
        if (focusHwnd)
            try DllCall("user32\SetFocus", "Ptr", focusHwnd)
        return true
    }

    ; 1. 先走常规激活
    try WinActivate("ahk_id " hwnd)
    if (DllCall("user32\GetForegroundWindow", "Ptr") = hwnd) {
        if (focusHwnd)
            try DllCall("user32\SetFocus", "Ptr", focusHwnd)
        return true
    }

    ; 2. 兜底：临时挂载到当前前台线程后强切前台（应对 Alt+Space 前台锁竞态）
    fgHwnd := DllCall("user32\GetForegroundWindow", "Ptr")
    fgTid := fgHwnd ? DllCall("user32\GetWindowThreadProcessId", "Ptr", fgHwnd, "Ptr", 0, "UInt") : 0
    myTid := DllCall("kernel32\GetCurrentThreadId", "UInt")
    attached := false
    if (fgTid && fgTid != myTid)
        attached := DllCall("user32\AttachThreadInput", "UInt", myTid, "UInt", fgTid, "Int", 1, "Int") != 0

    try {
        ; 确保置于 Z 序最前并显式请求前台 + 控件焦点
        DllCall("user32\SetWindowPos", "Ptr", hwnd, "Ptr", -1, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x0003) ; HWND_TOPMOST, NOSIZE|NOMOVE
        DllCall("user32\BringWindowToTop", "Ptr", hwnd)
        DllCall("user32\SetForegroundWindow", "Ptr", hwnd)
        if (focusHwnd)
            DllCall("user32\SetFocus", "Ptr", focusHwnd)
    } finally {
        if (attached)
            DllCall("user32\AttachThreadInput", "UInt", myTid, "UInt", fgTid, "Int", 0)
    }

    ok := (DllCall("user32\GetForegroundWindow", "Ptr") = hwnd)
    if (!ok) {
        ; 3. 再尝试一次无副作用虚拟键解锁（vkE8，不触发菜单栏）+ SetForegroundWindow
        DllCall("user32\keybd_event", "UChar", 0xE8, "UChar", 0, "UInt", 0, "UPtr", 0)
        DllCall("user32\keybd_event", "UChar", 0xE8, "UChar", 0, "UInt", 0x0002, "UPtr", 0)
        DllCall("user32\SetForegroundWindow", "Ptr", hwnd)
        if (focusHwnd)
            try DllCall("user32\SetFocus", "Ptr", focusHwnd)
        ok := (WinWaitActive("ahk_id " hwnd, , 0.12) != 0)
    }

    if (!ok && logTag != "") {
        lastErr := A_LastError
        LogFocusFailure(logTag, fgHwnd, attached, lastErr)
    }
    return ok
}

LogFocusFailure(tag, fgHwnd, attached, lastErr) {
    procName := "unknown"
    if (fgHwnd) {
        try procName := WinGetProcessName("ahk_id " fgHwnd)
        catch
            procName := "unavailable"
    }
    logPath := A_ScriptDir "\data\focus.log"
    line := FormatTime(, "yyyy-MM-dd HH:mm:ss") " | " tag " | fg=" procName " | attached=" (attached ? 1 : 0) " | err=" lastErr "`n"
    try {
        dir := A_ScriptDir "\data"
        if !DirExist(dir)
            DirCreate(dir)
        FileAppend(line, logPath, "UTF-8")
    }
}

RetryJotFocus() {
    global jotGui, inputEdit, isShown
    if (!isShown)
        return
    if (DllCall("user32\GetForegroundWindow", "Ptr") != jotGui.Hwnd) {
        ForceActivateWindow(jotGui.Hwnd, inputEdit.Hwnd, "ShowJot_retry")
        inputEdit.Focus()
    }
}

ShowJot() {
    global jotGui, inputEdit, isShown
    HideViewer()
    SetTimer(RetryJotFocus, 0)
    UpdateEditorLayout(false)
    ; 按主屏幕工作区真实物理像素居中偏上弹出（兼容 125%-200% DPI）
    MonitorGetWorkArea(MonitorGetPrimary(), &wl, &wt, &wr, &wb)
    jotGui.Show("Hide AutoSize")
    GetWindowSizePx(jotGui.Hwnd, &gw, &gh)
    x := wl + (wr - wl - gw) // 2
    y := wt + Round((wb - wt) * 0.24)
    isShown := true
    jotGui.Show("NoActivate x" x " y" y)
    ok := ForceActivateWindow(jotGui.Hwnd, inputEdit.Hwnd, "ShowJot")
    inputEdit.Focus()
    ; 将光标放到末尾，避免误覆盖保留的草稿
    len := StrLen(inputEdit.Value)
    SendMessage(0x00B1, len, len, inputEdit.Hwnd) ; EM_SETSEL
    SendMessage(0x00B7, 0, 0, inputEdit.Hwnd)     ; EM_SCROLLCARET
    UpdateScrollThumb()
    ; Alt 键抬起后再复核一次（避免 Alt+Space 释放瞬间被原窗口抢回焦点）
    SetTimer(RetryJotFocus, ok ? -80 : -50)
}

HideJot() {
    global jotGui, isShown
    SetTimer(RetryJotFocus, 0)
    isShown := false
    jotGui.Hide()
}

OnGuiActivate(wParam, lParam, msg, hwnd) {
    global jotGui, isShown, isSubmitting
    if (hwnd = jotGui.Hwnd && (wParam & 0xFFFF) = 0 && isShown && !isSubmitting) {
        HideJot()
    }
}

OnSysCommand(wParam, lParam, msg, hwnd) {
    global jotGui, viewerGui
    cmd := wParam & 0xFFF0
    if (cmd = 0xF100) { ; SC_KEYMENU: 拦截 Alt+Space 残留触发的隐藏菜单循环
        isJot := (IsSet(jotGui) && IsObject(jotGui) && hwnd = jotGui.Hwnd)
        isViewer := (IsSet(viewerGui) && IsObject(viewerGui) && hwnd = viewerGui.Hwnd)
        if (isJot || isViewer)
            return 0
    }
}

OnEditWheel(wParam, lParam, msg, hwnd) {
    global inputEdit
    static wheelAcc := 0
    if (hwnd != inputEdit.Hwnd)
        return
    delta := (wParam >> 16) & 0xFFFF
    if (delta >= 0x8000)
        delta -= 0x10000
    wheelAcc += delta
    if (Abs(wheelAcc) >= 120) {
        steps := Integer(wheelAcc / 120)
        wheelAcc -= steps * 120
        SendMessage(0x00B6, 0, -steps, hwnd) ; EM_LINESCROLL：向上为负、向下为正
        UpdateScrollThumb()
    }
    return 0
}

OnEditKeyUp(wParam, lParam, msg, hwnd) {
    global inputEdit
    if (hwnd = inputEdit.Hwnd)
        UpdateScrollThumb()
}

MeasureEditLineHeight(hwnd) {
    hdc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
    if !hdc
        return 20
    hFont := SendMessage(0x0031, 0, 0, hwnd) ; WM_GETFONT
    oldFont := hFont ? DllCall("SelectObject", "Ptr", hdc, "Ptr", hFont, "Ptr") : 0
    tm := Buffer(60, 0) ; TEXTMETRICW
    ok := DllCall("GetTextMetricsW", "Ptr", hdc, "Ptr", tm)
    if (oldFont)
        DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont, "Ptr")
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", hdc)
    if !ok
        return 20
    pxH := NumGet(tm, 0, "Int") + NumGet(tm, 16, "Int") ; tmHeight + tmExternalLeading
    return Max(14, Round(pxH * 96 / A_ScreenDPI))
}

UpdateEditorLayout(autoSizeIfVisible := true) {
    global jotGui, inputEdit, divider, brandText, dotSep, reviewLink, hintText
    global EDIT_MIN_ROWS, EDIT_MAX_ROWS, isShown
    global editX, editY, editW, editBaseH, divX, divBaseY, brandX, dotX, reviewX, hintX, footBaseY
    global editLineH, currentEditRows

    hwnd := inputEdit.Hwnd
    lineCount := SendMessage(0x00BA, 0, 0, hwnd) ; EM_GETLINECOUNT
    targetRows := Min(EDIT_MAX_ROWS, Max(EDIT_MIN_ROWS, lineCount))

    if (targetRows != currentEditRows) {
        currentEditRows := targetRows
        deltaH := (targetRows - EDIT_MIN_ROWS) * editLineH
        inputEdit.Move(editX, editY, editW, editBaseH + deltaH)
        divider.Move(divX, divBaseY + deltaH)
        brandText.Move(brandX, footBaseY + deltaH)
        dotSep.Move(dotX, footBaseY + deltaH)
        reviewLink.Move(reviewX, footBaseY + deltaH)
        hintText.Move(hintX, footBaseY + deltaH)
        if (lineCount <= targetRows)
            SendMessage(0x00B6, 0, -9999, hwnd) ; 展开后滚回顶部，避免顶部留空行
        else
            SendMessage(0x00B7, 0, 0, hwnd)     ; EM_SCROLLCARET
        if (autoSizeIfVisible && isShown)
            jotGui.Show("AutoSize NoActivate")
    }
    UpdateScrollThumb(lineCount)
}

UpdateScrollThumb(lineCount := -1) {
    global inputEdit, scrollThumb, EDIT_MIN_ROWS, EDIT_MAX_ROWS
    global editY, editBaseH, editLineH, currentEditRows, scrollThumbX
    global lastThumbY, lastThumbH, lastFirstVis

    hwnd := inputEdit.Hwnd
    if (lineCount < 0)
        lineCount := SendMessage(0x00BA, 0, 0, hwnd) ; EM_GETLINECOUNT

    if (lineCount <= EDIT_MAX_ROWS) {
        if (scrollThumb.Visible)
            scrollThumb.Visible := false
        lastThumbY := -1
        lastThumbH := -1
        lastFirstVis := -1
        return
    }

    firstVis := SendMessage(0x00CE, 0, 0, hwnd) ; EM_GETFIRSTVISIBLELINE
    trackH := editBaseH + (currentEditRows - EDIT_MIN_ROWS) * editLineH - 4
    trackY := editY + 2
    thumbH := Max(20, Round(trackH * EDIT_MAX_ROWS / lineCount))
    maxFirst := Max(1, lineCount - EDIT_MAX_ROWS)
    ratio := Min(1.0, Max(0.0, firstVis / maxFirst))
    thumbY := trackY + Round((trackH - thumbH) * ratio)

    if (thumbY != lastThumbY || thumbH != lastThumbH || firstVis != lastFirstVis || !scrollThumb.Visible) {
        lastThumbY := thumbY
        lastThumbH := thumbH
        lastFirstVis := firstVis
        scrollThumb.Move(scrollThumbX, thumbY, 3, thumbH)
        scrollThumb.Visible := true
    }
}

SubmitJot() {
    global inputEdit, isSubmitting, pendingJob, spinnerActive, spinnerFrame, lastSpinnerTick
    global PYTHON_EXE, HANDLER_SCRIPT, SOURCE_NAME, TOAST_ERR_MS
    if (isSubmitting)
        return

    rawText := inputEdit.Value
    ; 空输入或纯空白：静默关窗、清空草稿、不落盘
    if (Trim(rawText, " `t`r`n") = "") {
        inputEdit.Value := ""
        HideJot()
        return
    }

    isSubmitting := true
    spinnerActive := false
    spinnerFrame := 0
    lastSpinnerTick := 0

    cmdLine := QuoteArg(PYTHON_EXE) " " QuoteArg(HANDLER_SCRIPT) " --stdin --source " QuoteArg(SOURCE_NAME)
    job := StartProcessUtf8(cmdLine, rawText, A_ScriptDir)
    if (!job.started) {
        isSubmitting := false
        RestoreIdleHint()
        ; 失败时保留草稿、不覆盖剪贴板
        ShowToast("✗ " job.error, false, TOAST_ERR_MS)
        return
    }

    pendingJob := job
    SetTimer(PollSubmit, 50)
}

PollSubmit() {
    global pendingJob, isSubmitting, spinnerActive, spinnerFrame, lastSpinnerTick
    global inputEdit, RUN_TIMEOUT_MS, TOAST_OK_MS, TOAST_ERR_MS
    static WAIT_OBJECT_0 := 0
    static frames := ["正在归类  ● ○ ○", "正在归类  ○ ● ○", "正在归类  ○ ○ ●"]

    if !IsObject(pendingJob) {
        SetTimer(PollSubmit, 0)
        isSubmitting := false
        RestoreIdleHint()
        return
    }

    elapsed := A_TickCount - pendingJob.startTick
    waitRes := DllCall("WaitForSingleObject", "Ptr", pendingJob.hProcess, "UInt", 0, "UInt")

    if (waitRes = WAIT_OBJECT_0) {
        SetTimer(PollSubmit, 0)
        job := pendingJob
        pendingJob := ""
        res := FinishProcessUtf8(job, false)
        isSubmitting := false
        RestoreIdleHint()

        if (res.ok && res.exitCode = 0) {
            receipt := Trim(res.stdout, " `t`r`n")
            if (receipt = "")
                receipt := "✓ 已记"
            inputEdit.Value := ""
            HideJot()
            ShowToast(receipt, true, TOAST_OK_MS)
        } else {
            reason := Trim(res.stderr, " `t`r`n")
            if (reason = "")
                reason := res.error != "" ? res.error : ("退出码 " res.exitCode)
            ShowToast("✗ " reason, false, TOAST_ERR_MS)
        }
        return
    }

    if (elapsed >= RUN_TIMEOUT_MS) {
        SetTimer(PollSubmit, 0)
        job := pendingJob
        pendingJob := ""
        res := FinishProcessUtf8(job, true)
        isSubmitting := false
        RestoreIdleHint()
        ShowToast("✗ " res.error, false, TOAST_ERR_MS)
        return
    }

    ; 超过 SPINNER_DELAY_MS 才显示呼吸边框与流动点，快操作零闪烁
    if (elapsed >= SPINNER_DELAY_MS) {
        if (!spinnerActive) {
            spinnerActive := true
            lastSpinnerTick := A_TickCount
            spinnerFrame := 1
            SetBusyHint(frames[1])
        } else if (A_TickCount - lastSpinnerTick >= SPINNER_STEP_MS) {
            lastSpinnerTick := A_TickCount
            spinnerFrame := Mod(spinnerFrame, frames.Length) + 1
            hintText.Value := frames[spinnerFrame]
        }
    }
}

SetBusyHint(text) {
    global jotGui, hintText, COLOR_BORDER_BUSY
    hintText.SetFont("s9 c58A6FF", "Microsoft YaHei UI")
    hintText.Value := text
    ApplyWin11Chrome(jotGui.Hwnd, COLOR_BORDER_BUSY)
}

RestoreIdleHint() {
    global jotGui, hintText, spinnerActive, DEFAULT_HINT, COLOR_BORDER_DEFAULT
    spinnerActive := false
    hintText.SetFont("s9 c636B78", "Microsoft YaHei UI")
    hintText.Value := DEFAULT_HINT
    ApplyWin11Chrome(jotGui.Hwnd, COLOR_BORDER_DEFAULT)
}

OpenInbox() {
    global INBOX_FILE
    if FileExist(INBOX_FILE) {
        Run(INBOX_FILE)
    } else {
        dir := A_ScriptDir "\data"
        if !DirExist(dir)
            DirCreate(dir)
        Run(dir)
    }
}

; ===================== 无焦点 Toast & Win11 外观 =====================

ApplyWin11Chrome(hwnd, borderColorBgr := 0x00413732) {
    ; DWMWA_USE_IMMERSIVE_DARK_MODE (20), DWMWA_WINDOW_CORNER_PREFERENCE (33 = ROUND), DWMWA_BORDER_COLOR (34)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 20, "Int*", 1, "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 33, "Int*", 2, "UInt", 4)
    try DllCall("dwmapi\DwmSetWindowAttribute", "Ptr", hwnd, "UInt", 34, "UInt*", borderColorBgr, "UInt", 4)
    ; 启用原生柔和阴影（对 -Caption 窗口仅延伸底边 1px，避免污染背景绘制）
    margins := Buffer(16, 0)
    NumPut("Int", 0, "Int", 0, "Int", 0, "Int", 1, margins)
    try DllCall("dwmapi\DwmExtendFrameIntoClientArea", "Ptr", hwnd, "Ptr", margins)
}

GetWindowSizePx(hwnd, &w, &h) {
    rect := Buffer(16, 0)
    DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rect)
    w := NumGet(rect, 8, "Int") - NumGet(rect, 0, "Int")
    h := NumGet(rect, 12, "Int") - NumGet(rect, 4, "Int")
}

ShowToast(message, style := true, durationMs := 1200) {
    global toastGui, toastText
    if (style = "neutral") {
        textColor := "cC9D1D9"
        borderBgr := 0x00413732 ; #323741
    } else if (style) {
        textColor := "c7EE787"
        borderBgr := 0x0043A02E ; #2EA043
    } else {
        textColor := "cFF7B72"
        borderBgr := 0x003336DA ; #DA3633
    }
    toastText.SetFont(textColor)
    toastText.Value := message
    textW := Min(380, Max(120, StrLen(message) * 14 + 32))
    toastText.Move(, , textW)
    ApplyWin11Chrome(toastGui.Hwnd, borderBgr)
    toastGui.Show("Hide AutoSize")
    ; 用 Win32 GetWindowRect 取隐藏窗口真实物理像素，兼容 200% DPI 且不触发 TargetError
    GetWindowSizePx(toastGui.Hwnd, &tw, &th)
    MonitorGetWorkArea(MonitorGetPrimary(), &wl, &wt, &wr, &wb)
    if (style = "neutral") {
        ; 启动就绪提示放右下角，不打扰视线
        x := wr - tw - Round(24 * A_ScreenDPI / 96)
        y := wb - th - Round(24 * A_ScreenDPI / 96)
    } else {
        ; 提交回执直接浮现在 jot 卡片原位置，视线零移动
        x := wl + (wr - wl - tw) // 2
        y := wt + Round((wb - wt) * 0.28)
    }
    toastGui.Show("NoActivate AutoSize x" x " y" y)
    SetTimer(HideToast, -durationMs)
}

HideToast() {
    global toastGui
    toastGui.Hide()
}

; ===================== Win32 UTF-8 无窗口进程管道 =====================

QuoteArg(arg) {
    return '"' StrReplace(arg, '"', '\"') '"'
}

StartProcessUtf8(cmdLine, stdinText, workDir := "") {
    static CREATE_NO_WINDOW := 0x08000000
    static STARTF_USESTDHANDLES := 0x00000100
    static HANDLE_FLAG_INHERIT := 0x00000001

    job := { started: false, hProcess: 0, hOutR: 0, hErrR: 0, startTick: A_TickCount, error: "" }

    sa := Buffer(A_PtrSize * 3, 0)
    NumPut("UInt", sa.Size, sa, 0)
    NumPut("Int", 1, sa, A_PtrSize * 2) ; bInheritHandle = TRUE

    hInR := 0, hInW := 0, hOutR := 0, hOutW := 0, hErrR := 0, hErrW := 0
    if !DllCall("CreatePipe", "Ptr*", &hInR, "Ptr*", &hInW, "Ptr", sa, "UInt", 0)
        return (job.error := "创建 stdin 管道失败", job)
    if !DllCall("CreatePipe", "Ptr*", &hOutR, "Ptr*", &hOutW, "Ptr", sa, "UInt", 0) {
        CloseHandleSafe(hInR), CloseHandleSafe(hInW)
        return (job.error := "创建 stdout 管道失败", job)
    }
    if !DllCall("CreatePipe", "Ptr*", &hErrR, "Ptr*", &hErrW, "Ptr", sa, "UInt", 0) {
        CloseHandleSafe(hInR), CloseHandleSafe(hInW), CloseHandleSafe(hOutR), CloseHandleSafe(hOutW)
        return (job.error := "创建 stderr 管道失败", job)
    }

    ; 父进程持有的端点不继承给子进程，避免 ReadFile 无法看到 EOF
    DllCall("SetHandleInformation", "Ptr", hInW, "UInt", HANDLE_FLAG_INHERIT, "UInt", 0)
    DllCall("SetHandleInformation", "Ptr", hOutR, "UInt", HANDLE_FLAG_INHERIT, "UInt", 0)
    DllCall("SetHandleInformation", "Ptr", hErrR, "UInt", HANDLE_FLAG_INHERIT, "UInt", 0)

    is64 := (A_PtrSize = 8)
    si := Buffer(is64 ? 104 : 68, 0)
    NumPut("UInt", si.Size, si, 0)
    NumPut("UInt", STARTF_USESTDHANDLES, si, is64 ? 60 : 44)
    NumPut("UShort", 0, si, is64 ? 64 : 48) ; SW_HIDE
    NumPut("Ptr", hInR, si, is64 ? 80 : 56)
    NumPut("Ptr", hOutW, si, is64 ? 88 : 60)
    NumPut("Ptr", hErrW, si, is64 ? 96 : 64)

    pi := Buffer(is64 ? 24 : 16, 0)
    cmdBuf := Buffer((StrLen(cmdLine) + 1) * 2, 0)
    StrPut(cmdLine, cmdBuf, "UTF-16")
    workDirPtr := workDir != "" ? StrPtr(workDir) : 0

    created := DllCall(
        "CreateProcessW",
        "Ptr", 0,
        "Ptr", cmdBuf,
        "Ptr", 0,
        "Ptr", 0,
        "Int", 1,
        "UInt", CREATE_NO_WINDOW,
        "Ptr", 0,
        "Ptr", workDirPtr,
        "Ptr", si,
        "Ptr", pi
    )

    ; 子进程侧句柄立即关闭
    CloseHandleSafe(hInR)
    CloseHandleSafe(hOutW)
    CloseHandleSafe(hErrW)

    if !created {
        lastErr := A_LastError
        CloseHandleSafe(hInW), CloseHandleSafe(hOutR), CloseHandleSafe(hErrR)
        job.error := (lastErr = 2) ? "未找到 python.exe，请检查 PATH 或 jot.ahk" : ("启动失败 (错误码 " lastErr ")")
        return job
    }

    hProcess := NumGet(pi, 0, "Ptr")
    hThread := NumGet(pi, A_PtrSize, "Ptr")
    CloseHandleSafe(hThread)

    ; 写入 UTF-8 stdin 并关闭写端触发 EOF
    inBuf := Buffer(StrPut(stdinText, "UTF-8"), 0)
    inBytes := StrPut(stdinText, inBuf, "UTF-8") - 1
    if (inBytes > 0) {
        writtenTotal := 0
        while (writtenTotal < inBytes) {
            written := 0
            if !DllCall("WriteFile", "Ptr", hInW, "Ptr", inBuf.Ptr + writtenTotal, "UInt", inBytes - writtenTotal, "UInt*", &written, "Ptr", 0)
                break
            if (written = 0)
                break
            writtenTotal += written
        }
    }
    CloseHandleSafe(hInW)

    job.started := true
    job.hProcess := hProcess
    job.hOutR := hOutR
    job.hErrR := hErrR
    job.startTick := A_TickCount
    return job
}

FinishProcessUtf8(job, timedOut := false) {
    res := { ok: false, exitCode: -1, stdout: "", stderr: "", error: "" }
    if (timedOut) {
        DllCall("TerminateProcess", "Ptr", job.hProcess, "UInt", 1)
        CloseHandleSafe(job.hProcess), CloseHandleSafe(job.hOutR), CloseHandleSafe(job.hErrR)
        res.error := "写入超时，草稿已保留"
        return res
    }
    exitCode := 0
    DllCall("GetExitCodeProcess", "Ptr", job.hProcess, "UInt*", &exitCode)
    CloseHandleSafe(job.hProcess)
    res.stdout := ReadPipeUtf8(job.hOutR)
    res.stderr := ReadPipeUtf8(job.hErrR)
    CloseHandleSafe(job.hOutR)
    CloseHandleSafe(job.hErrR)
    res.exitCode := exitCode
    res.ok := true
    return res
}

ReadPipeUtf8(hPipe) {
    chunk := Buffer(4096, 0)
    chunks := []
    total := 0
    loop {
        bytesRead := 0
        ok := DllCall("ReadFile", "Ptr", hPipe, "Ptr", chunk, "UInt", chunk.Size, "UInt*", &bytesRead, "Ptr", 0)
        if (!ok || bytesRead = 0)
            break
        part := Buffer(bytesRead)
        DllCall("RtlMoveMemory", "Ptr", part, "Ptr", chunk, "UPtr", bytesRead)
        chunks.Push(part)
        total += bytesRead
    }
    if (total = 0)
        return ""
    all := Buffer(total + 1, 0)
    offset := 0
    for part in chunks {
        DllCall("RtlMoveMemory", "Ptr", all.Ptr + offset, "Ptr", part, "UPtr", part.Size)
        offset += part.Size
    }
    return StrGet(all, total, "UTF-8")
}

CloseHandleSafe(h) {
    if (h && h != -1)
        DllCall("CloseHandle", "Ptr", h)
}

#Include viewer.ahk
