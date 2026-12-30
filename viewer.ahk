; ===== jot 回顾小窗（独立模块：提醒排序/勾选/Ctrl+Z 撤销 + 纯日记时间轴）=====
; 由 jot.ahk 通过 #Include 引入，复用 ApplyWin11Chrome / GetWindowSizePx / INBOX_FILE。
; 所有全局状态在 InitViewerGui() 中懒初始化，避免放在 Return 之后触发 #Warn 警告。

InitViewerGui() {
    global viewerGui, viewerTabDiary, viewerTabActions, viewerSortBtn
    global viewerBody, viewerList, viewerStatus, viewerOpenBtn, viewerBgBrush
    global VIEWER_WIDTH, VIEWER_LINES, ACTIONS_FILE
    global viewerTab, viewerNewestFirst, viewerShown, viewerActionRows, viewerUndoStack, viewerLastSelectedRow
    global viewerDetailGui, viewerDetailShown, viewerDiaryPageIdx, viewerDiaryTotalDays
    global EDIT_ACTION_SCRIPT, viewerEditGui, viewerEditInput, viewerEditStatus
    global viewerEditShown, viewerEditPending, viewerEditJob, viewerEditTargetSuffix, viewerEditTargetTitle
    global viewerEditSpinnerActive, viewerEditSpinnerFrame, viewerEditLastSpinnerTick
    global viewerActionVisuals, viewerRowHeightPx, viewerSelBrush, viewerAccentBrush, viewerNullPen
    global viewerFontMain, viewerFontSmall, viewerFontHeader
    global viewerScrollThumb, viewerBodyY, viewerBodyH, viewerBodyLineH, viewerBodyThumbX

    if IsSet(viewerGui) && IsObject(viewerGui)
        return

    VIEWER_WIDTH := 470
    VIEWER_LINES := 16
    ACTIONS_FILE := A_ScriptDir "\data\actions.md"
    EDIT_ACTION_SCRIPT := A_ScriptDir "\edit_action.py"
    viewerTab := "actions"
    viewerNewestFirst := true
    viewerShown := false
    viewerActionRows := []
    viewerActionVisuals := []
    viewerUndoStack := []
    viewerLastSelectedRow := 0
    viewerDetailGui := ""
    viewerDetailShown := false
    viewerEditGui := ""
    viewerEditInput := ""
    viewerEditStatus := ""
    viewerEditShown := false
    viewerEditPending := false
    viewerEditJob := ""
    viewerEditTargetSuffix := ""
    viewerEditTargetTitle := ""
    viewerEditSpinnerActive := false
    viewerEditSpinnerFrame := 0
    viewerEditLastSpinnerTick := 0
    viewerDiaryPageIdx := 1
    viewerDiaryTotalDays := 0

    viewerRowHeightPx := Round(27 * A_ScreenDPI / 96)
    viewerBgBrush := DllCall("gdi32\CreateSolidBrush", "UInt", 0x001F1A18, "Ptr")     ; #181A1F (BGR)
    viewerSelBrush := DllCall("gdi32\CreateSolidBrush", "UInt", 0x00342A25, "Ptr")    ; #252A34 (BGR)
    viewerAccentBrush := DllCall("gdi32\CreateSolidBrush", "UInt", 0x00FFA658, "Ptr") ; #58A6FF (BGR)
    viewerNullPen := DllCall("gdi32\GetStockObject", "Int", 8, "Ptr")                 ; NULL_PEN
    viewerFontMain := CreateViewerFont(10, 400)
    viewerFontSmall := CreateViewerFont(8.5, 400)
    viewerFontHeader := CreateViewerFont(8.5, 600)

    ; 必须在创建自绘 ListBox 之前注册 WM_MEASUREITEM / WM_DRAWITEM
    OnMessage(0x002C, OnViewerMeasureItem)
    OnMessage(0x002B, OnViewerDrawItem)

    viewerGui := Gui("+AlwaysOnTop +ToolWindow -Caption", "jot-review")
    viewerGui.BackColor := "181A1F"
    viewerGui.MarginX := 22
    viewerGui.MarginY := 16

    ; 顶部栏：标题 + 标签页（提醒在前，日记在后）+ 排序切换（显式 Norm 防止继承粗体）
    viewerGui.SetFont("s10 Bold cECEFF4", "Microsoft YaHei UI")
    viewerGui.Add("Text", "xm ym w48 cECEFF4", "回顾")

    viewerGui.SetFont("s9 Norm cECEFF4", "Microsoft YaHei UI")
    viewerTabActions := viewerGui.Add("Text", "x+6 yp+2 w76 Center cECEFF4", "提醒")
    viewerTabActions.OnEvent("Click", (*) => SwitchViewerTab("actions"))

    viewerGui.SetFont("s9 Norm c3E4451", "Microsoft YaHei UI")
    viewerGui.Add("Text", "x+2 yp w10 Center c3E4451", "·")
    viewerTabDiary := viewerGui.Add("Text", "x+2 yp w42 Center c636B78", "日记")
    viewerTabDiary.OnEvent("Click", (*) => SwitchViewerTab("diary"))

    sortX := VIEWER_WIDTH - 108
    viewerSortBtn := viewerGui.Add("Text", "x" (viewerGui.MarginX + sortX) " yp w108 Right c8B949E", "↓ 最新在前")
    viewerSortBtn.OnEvent("Click", (*) => ToggleViewerSort())

    viewerGui.Add("Text", "xm y+12 w" VIEWER_WIDTH " h1 Background252A32")

    ; 提醒页：自绘极简 ListBox（LBS_OWNERDRAWFIXED 0x0010 | LBS_HASSTRINGS 0x0040）
    viewerGui.SetFont("s10 Norm cE6EDF3", "Microsoft YaHei UI")
    viewerList := viewerGui.Add(
        "ListBox",
        "xm y+10 w" VIEWER_WIDTH " h380 +0x0010 +0x0040 -E0x200 Background181A1F"
    )
    SendMessage(0x01A0, 0, viewerRowHeightPx, viewerList.Hwnd) ; LB_SETITEMHEIGHT
    try DllCall("uxtheme\SetWindowTheme", "Ptr", viewerList.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    viewerList.OnEvent("Change", OnViewerListChange)
    viewerList.OnEvent("DoubleClick", OnViewerListDoubleClick)

    ; 日记页：Windows 原生 RichEdit（RICHEDIT50W，零依赖，支持彩色/字号/1.4×行距/悬挂缩进/划选复制）
    DllCall("LoadLibrary", "Str", "Msftedit.dll", "Ptr")
    viewerBody := viewerGui.Add(
        "Custom",
        "ClassRICHEDIT50W xm yp w" VIEWER_WIDTH " h380 +0x40000844 -E0x200 Hidden"
    )
    SendMessage(0x0443, 0, 0x001F1A18, viewerBody.Hwnd) ; EM_SETBKGNDCOLOR #181A1F (BGR)
    SendMessage(0x00D3, 0x3, (4 << 16) | 4, viewerBody.Hwnd) ; EM_SETMARGINS
    viewerBody.GetPos(&bodyX, &viewerBodyY, &bodyW, &viewerBodyH)
    viewerBodyThumbX := bodyX + bodyW + 8
    viewerBodyLineH := 26 ; RichEdit 10pt × 1.4 行距估算（用于 3px 细进度条比例）

    ; 底部栏：简洁计数/快捷键 + 源文件（必须在 viewerScrollThumb 之前添加，避免破坏 y+10 锚点）
    viewerGui.Add("Text", "xm y+10 w" VIEWER_WIDTH " h1 Background252A32")
    viewerGui.SetFont("s8.5 Norm c636B78", "Microsoft YaHei UI")
    viewerStatus := viewerGui.Add("Text", "xm y+10 w360 c636B78", "")
    viewerOpenBtn := viewerGui.Add("Text", "x+0 yp w" (VIEWER_WIDTH - 360) " Right c8B949E", "源文件  ·  Tab")
    viewerOpenBtn.OnEvent("Click", (*) => OpenViewerSource())

    ; 绝对定位细进度条（放在底栏后，不干扰主布局流）
    viewerScrollThumb := viewerGui.Add("Text", "x" viewerBodyThumbX " y" viewerBodyY " w3 h24 Hidden Background4B5362")

    ApplyWin11Chrome(viewerGui.Hwnd, COLOR_BORDER_DEFAULT)
    viewerGui.OnEvent("Escape", (*) => HandleViewerEscape())
    viewerGui.OnEvent("Close", (*) => HideViewer())

    ; 仅在回顾窗口激活时绑定快捷键
    HotIf (*) => WinActive("ahk_id " viewerGui.Hwnd)
    Hotkey("$Tab", (*) => CycleViewerTab())
    Hotkey("$Left", (*) => SwitchViewerTab("actions"))
    Hotkey("$Right", (*) => SwitchViewerTab("diary"))
    HotIf (*) => WinActive("ahk_id " viewerGui.Hwnd) && viewerTab = "actions"
    Hotkey("$Up", (*) => MoveActionSelection(-1))
    Hotkey("$Down", (*) => MoveActionSelection(1))
    Hotkey("$Home", (*) => JumpActionSelectionEdge(true))
    Hotkey("$End", (*) => JumpActionSelectionEdge(false))
    Hotkey("$Enter", (*) => ToggleCheckSelectedAction())
    Hotkey("$NumpadEnter", (*) => ToggleCheckSelectedAction())
    Hotkey("$Space", (*) => ToggleActionDetail())
    Hotkey("$e", (*) => OpenActionEdit())
    Hotkey("$^z", (*) => UndoCheckAction())
    HotIf (*) => IsSet(viewerEditShown) && viewerEditShown && IsSet(viewerEditGui) && IsObject(viewerEditGui) && WinActive("ahk_id " viewerEditGui.Hwnd)
    Hotkey("$Enter", (*) => HandleActionEditEnter())
    Hotkey("$NumpadEnter", (*) => HandleActionEditEnter())
    HotIf (*) => WinActive("ahk_id " viewerGui.Hwnd) && viewerTab = "diary"
    Hotkey("$PgDn", (*) => StepDiaryPage(1))
    Hotkey("$PgUp", (*) => StepDiaryPage(-1))
    HotIf()

    ; 深色背景画刷：同时覆盖只读 Edit (WM_CTLCOLORSTATIC) 与 ListBox (WM_CTLCOLORLISTBOX)
    OnMessage(0x0138, OnViewerCtlColorStatic)
    OnMessage(0x0134, OnViewerCtlColorListBox)
    OnMessage(0x0006, OnViewerActivate)
    OnMessage(0x020A, OnViewerBodyWheel)
    OnMessage(0x0101, OnViewerBodyKeyUp)
    OnMessage(0x0202, OnViewerBodyMouseUp)
}

OnViewerBodyMouseUp(wParam, lParam, msg, hwnd) {
    global viewerBody
    if IsSet(viewerBody) && IsObject(viewerBody) && (hwnd = viewerBody.Hwnd)
        DllCall("user32\HideCaret", "Ptr", hwnd)
}

OnViewerBodyWheel(wParam, lParam, msg, hwnd) {
    global viewerBody
    static wheelAcc := 0
    if !(IsSet(viewerBody) && IsObject(viewerBody)) || (hwnd != viewerBody.Hwnd)
        return
    delta := (wParam >> 16) & 0xFFFF
    if (delta >= 0x8000)
        delta -= 0x10000
    wheelAcc += delta
    if (Abs(wheelAcc) >= 120) {
        steps := Integer(wheelAcc / 120)
        wheelAcc -= steps * 120
        SendMessage(0x00B6, 0, -steps, hwnd) ; EM_LINESCROLL
        UpdateViewerScrollThumb()
    }
    return 0
}

OnViewerBodyKeyUp(wParam, lParam, msg, hwnd) {
    global viewerBody
    if IsSet(viewerBody) && IsObject(viewerBody) && (hwnd = viewerBody.Hwnd) {
        DllCall("user32\HideCaret", "Ptr", hwnd)
        UpdateViewerScrollThumb()
    }
}

UpdateViewerScrollThumb() {
    global viewerTab, viewerBody, viewerScrollThumb
    global viewerBodyY, viewerBodyH, viewerBodyLineH, viewerBodyThumbX
    if !(IsSet(viewerScrollThumb) && IsObject(viewerScrollThumb)) || !(IsSet(viewerBody) && IsObject(viewerBody))
        return
    if (viewerTab != "diary") {
        if (viewerScrollThumb.Visible)
            viewerScrollThumb.Visible := false
        return
    }
    hwnd := viewerBody.Hwnd
    lineCount := SendMessage(0x00BA, 0, 0, hwnd) ; EM_GETLINECOUNT
    visLines := Max(1, Floor(viewerBodyH / Max(1, viewerBodyLineH)))
    if (lineCount <= visLines) {
        if (viewerScrollThumb.Visible)
            viewerScrollThumb.Visible := false
        return
    }
    firstVis := SendMessage(0x00CE, 0, 0, hwnd) ; EM_GETFIRSTVISIBLELINE
    trackH := viewerBodyH - 4
    trackY := viewerBodyY + 2
    thumbH := Max(20, Round(trackH * visLines / lineCount))
    maxFirst := Max(1, lineCount - visLines)
    ratio := Min(1.0, Max(0.0, firstVis / maxFirst))
    thumbY := trackY + Round((trackH - thumbH) * ratio)
    viewerScrollThumb.Move(viewerBodyThumbX, thumbY, 3, thumbH)
    viewerScrollThumb.Visible := true
}

RichEditAppendRun(hwnd, text, ptSize, colorBgr, isBold := false) {
    ; CHARFORMATW (92 bytes, #pragma pack(4) in richedit.h)
    cf := Buffer(92, 0)
    NumPut("UInt", 92, cf, 0)                         ; cbSize
    NumPut("UInt", 0xE0000001, cf, 4)                 ; CFM_SIZE|CFM_COLOR|CFM_FACE|CFM_BOLD
    NumPut("UInt", isBold ? 1 : 0, cf, 8)             ; dwEffects
    NumPut("Int", Round(ptSize * 20), cf, 12)         ; yHeight (twips)
    NumPut("UInt", colorBgr, cf, 20)                  ; crTextColor (BGR)
    StrPut("Microsoft YaHei UI", cf.Ptr + 26, 32, "UTF-16")
    SendMessage(0x00B1, -1, -1, hwnd)                 ; EM_SETSEL -> end
    SendMessage(0x0444, 1, cf.Ptr, hwnd)              ; EM_SETCHARFORMAT (SCF_SELECTION)
    SendMessage(0x00C2, 0, StrPtr(text), hwnd)        ; EM_REPLACESEL
}

RichEditSetParaFormat(hwnd, startIndent, offset, tabStop, spaceBefore, spaceAfter, lineSpacingMult) {
    ; PARAFORMAT2 (188 bytes, #pragma pack(4) in richedit.h)
    pf := Buffer(188, 0)
    mask := 0x00000001 | 0x00000004 | 0x00000040 | 0x00000080 | 0x00000100 ; STARTINDENT|OFFSET|SPACEBEFORE|SPACEAFTER|LINESPACING
    if (tabStop > 0)
        mask |= 0x00000010 ; PFM_TABSTOPS
    NumPut("UInt", 188, pf, 0)                        ; cbSize
    NumPut("UInt", mask, pf, 4)                       ; dwMask
    NumPut("Int", startIndent, pf, 12)                ; dxStartIndent (twips)
    NumPut("Int", offset, pf, 20)                     ; dxOffset (positive = hanging indent)
    if (tabStop > 0) {
        NumPut("Short", 1, pf, 26)                    ; cTabCount
        NumPut("Int", tabStop, pf, 28)                ; rgxTabs[0]
    }
    NumPut("Int", spaceBefore, pf, 156)               ; dySpaceBefore (twips)
    NumPut("Int", spaceAfter, pf, 160)                ; dySpaceAfter (twips)
    NumPut("Int", Round(lineSpacingMult * 20), pf, 164) ; dyLineSpacing (rule 5: /20 = multiple)
    NumPut("UChar", 5, pf, 170)                       ; bLineSpacingRule = 5 (multiple)
    SendMessage(0x0447, 0, pf.Ptr, hwnd)              ; EM_SETPARAFORMAT
}

RenderDiaryRichEdit(data) {
    global viewerBody
    if !(IsSet(viewerBody) && IsObject(viewerBody))
        return
    hwnd := viewerBody.Hwnd
    SendMessage(0x000B, 0, 0, hwnd) ; WM_SETREDRAW = FALSE（避免闪烁）
    try {
        ; 临时取消只读以写入富文本
        SendMessage(0x00CF, 0, 0, hwnd) ; EM_SETREADONLY = 0
        SendMessage(0x00B1, 0, -1, hwnd)
        SendMessage(0x00C2, 0, StrPtr(""), hwnd)

        if (!data.HasOwnProp("header") || data.header = "") {
            RichEditSetParaFormat(hwnd, 0, 0, 0, 40, 0, 1.35)
            RichEditAppendRun(hwnd, data.text, 9.5, 0x00786B63, false)
        } else {
            ; 日期标题：大一号粗体柔白 + 弱化 ── 锚点 + 适度留白
            RichEditSetParaFormat(hwnd, 0, 0, 0, 20, 140, 1.05)
            RichEditAppendRun(hwnd, "──  ", 9, 0x006A5D52, false)
            RichEditAppendRun(hwnd, data.dateOnly, 10.5, 0x00F4EFEA, true)
            if (data.dateSuffix != "")
                RichEditAppendRun(hwnd, "  ·  " data.dateSuffix, 9, 0x00C8A082, false)
            RichEditAppendRun(hwnd, "  ──", 9, 0x006A5D52, false)
            RichEditAppendRun(hwnd, "`r`n", 9, 0x006A5D52, false)

            ; 条目：雅黑自带较宽行盒，1.08× 行距实际观感约 1.35×；时间列缩进 600 twips（≈40px @96DPI）
            indentTwips := 600
            loop data.entries.Length {
                e := data.entries[A_Index]
                isLast := (A_Index = data.entries.Length)
                RichEditSetParaFormat(hwnd, 0, indentTwips, indentTwips, 0, isLast ? 30 : 150, 1.08)
                RichEditAppendRun(hwnd, e.hm "`t", 9, 0x0081766E, false)
                cleanBody := StrReplace(StrReplace(e.body, "`r`n", "`n"), "`n", "`v") ; 软换行保持同一段落悬挂缩进
                RichEditAppendRun(hwnd, cleanBody, 10, 0x00EDE6DF, false)
                if (!isLast)
                    RichEditAppendRun(hwnd, "`r`n", 10, 0x00EDE6DF, false)
            }
        }
        SendMessage(0x00CF, 1, 0, hwnd) ; EM_SETREADONLY = 1
        SendMessage(0x00B1, 0, 0, hwnd) ; 光标回开头
        SendMessage(0x00B7, 0, 0, hwnd) ; EM_SCROLLCARET
        DllCall("user32\HideCaret", "Ptr", hwnd)
    } finally {
        SendMessage(0x000B, 1, 0, hwnd) ; WM_SETREDRAW = TRUE
        DllCall("user32\InvalidateRect", "Ptr", hwnd, "Ptr", 0, "Int", 1)
    }
}

CreateViewerFont(ptSize, weight := 400) {
    h := -Round(ptSize * A_ScreenDPI / 72)
    return DllCall(
        "gdi32\CreateFontW",
        "Int", h, "Int", 0, "Int", 0, "Int", 0, "Int", weight,
        "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, ; DEFAULT_CHARSET
        "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0, ; CLEARTYPE_QUALITY
        "Str", "Microsoft YaHei UI", "Ptr"
    )
}

OnViewerMeasureItem(wParam, lParam, msg, hwnd) {
    global viewerRowHeightPx
    if !IsSet(viewerRowHeightPx)
        return
    if (NumGet(lParam, 0, "UInt") = 2) { ; ODT_LISTBOX
        NumPut("UInt", viewerRowHeightPx, lParam, 16)
        return true
    }
}

OnViewerDrawItem(wParam, lParam, msg, hwnd) {
    global viewerList, viewerActionVisuals, viewerBgBrush, viewerSelBrush, viewerAccentBrush, viewerNullPen
    global viewerFontMain, viewerFontSmall, viewerFontHeader
    if !(IsSet(viewerList) && IsObject(viewerList))
        return
    is64 := (A_PtrSize = 8)
    hwndItem := NumGet(lParam, is64 ? 24 : 20, "Ptr")
    if (hwndItem != viewerList.Hwnd)
        return

    itemId := NumGet(lParam, 8, "UInt")
    itemState := NumGet(lParam, 16, "UInt")
    hdc := NumGet(lParam, is64 ? 32 : 24, "Ptr")
    rcOff := is64 ? 40 : 28
    left := NumGet(lParam, rcOff, "Int")
    top := NumGet(lParam, rcOff + 4, "Int")
    right := NumGet(lParam, rcOff + 8, "Int")
    bottom := NumGet(lParam, rcOff + 12, "Int")

    rowRect := Buffer(16, 0)
    NumPut("Int", left, "Int", top, "Int", right, "Int", bottom, rowRect)
    DllCall("user32\FillRect", "Ptr", hdc, "Ptr", rowRect, "Ptr", viewerBgBrush)

    if (itemId = 0xFFFFFFFF || itemId + 1 > viewerActionVisuals.Length)
        return true

    vis := viewerActionVisuals[itemId + 1]
    if (!IsObject(vis) || vis.kind = "blank")
        return true

    scale := A_ScreenDPI / 96
    DllCall("gdi32\SetBkMode", "Ptr", hdc, "Int", 1) ; TRANSPARENT

    ; 分组标题（极简小灰字，无 ── 装饰线）
    if (vis.kind = "header") {
        oldFont := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", viewerFontHeader, "Ptr")
        DllCall("gdi32\SetTextColor", "Ptr", hdc, "UInt", 0x00786B63) ; #636B78 (BGR)
        r := Buffer(16, 0)
        NumPut("Int", left + Round(8 * scale), "Int", top + Round(6 * scale), "Int", right - Round(8 * scale), "Int", bottom, r)
        DllCall("user32\DrawTextW", "Ptr", hdc, "Str", vis.text, "Int", -1, "Ptr", r, "UInt", 0x0024) ; DT_SINGLELINE|DT_VCENTER
        DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", oldFont, "Ptr")
        return true
    }

    ; 静音说明行（已完成计数 / 空状态）
    if (vis.kind = "muted") {
        oldFont := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", viewerFontSmall, "Ptr")
        DllCall("gdi32\SetTextColor", "Ptr", hdc, "UInt", 0x0070635C) ; #5C6370 (BGR)
        r := Buffer(16, 0)
        NumPut("Int", left + Round(8 * scale), "Int", top + Round(6 * scale), "Int", right - Round(8 * scale), "Int", bottom, r)
        DllCall("user32\DrawTextW", "Ptr", hdc, "Str", vis.text, "Int", -1, "Ptr", r, "UInt", 0x0024 | 0x8000) ; +DT_END_ELLIPSIS
        DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", oldFont, "Ptr")
        return true
    }

    ; 普通条目：柔和深灰圆角选中底 + 左侧 3px 细蓝竖线
    isSel := (itemState & 0x0001) != 0
    item := vis.item
    if (isSel) {
        oldBrush := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", viewerSelBrush, "Ptr")
        oldPen := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", viewerNullPen, "Ptr")
        rad := Round(6 * scale)
        DllCall("gdi32\RoundRect", "Ptr", hdc, "Int", left, "Int", top + Round(1 * scale), "Int", right, "Int", bottom - Round(1 * scale), "Int", rad, "Int", rad)
        DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", oldPen, "Ptr")
        DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", oldBrush, "Ptr")

        barRect := Buffer(16, 0)
        NumPut("Int", left + Round(2 * scale), "Int", top + Round(7 * scale), "Int", left + Round(5 * scale), "Int", bottom - Round(7 * scale), barRect)
        DllCall("user32\FillRect", "Ptr", hdc, "Ptr", barRect, "Ptr", viewerAccentBrush)
    }

    ; 左侧极简空心圆
    oldFont := DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", viewerFontSmall, "Ptr")
    DllCall("gdi32\SetTextColor", "Ptr", hdc, "UInt", isSel ? 0x00FFA658 : 0x0062534B) ; #58A6FF / #4B5362
    rDot := Buffer(16, 0)
    NumPut("Int", left + Round(12 * scale), "Int", top, "Int", left + Round(28 * scale), "Int", bottom, rDot)
    DllCall("user32\DrawTextW", "Ptr", hdc, "Str", "○", "Int", -1, "Ptr", rDot, "UInt", 0x0024)

    ; 右侧时间标签（无括号、按紧急程度温和着色）
    rightLimit := right - Round(10 * scale)
    if (item.label != "") {
        badgeColor := 0x0081766E ; #6E7681 default muted tag
        if (item.tone = "overdue")
            badgeColor := 0x007880F0 ; #F08078 soft coral
        else if (item.tone = "today")
            badgeColor := 0x007BC0E5 ; #E5C07B warm amber
        else if (item.tone = "soon")
            badgeColor := 0x00C8A082 ; #82A0C8 soft slate blue
        DllCall("gdi32\SetTextColor", "Ptr", hdc, "UInt", badgeColor)
        rMeasure := Buffer(16, 0)
        NumPut("Int", 0, "Int", 0, "Int", Round(180 * scale), "Int", bottom - top, rMeasure)
        DllCall("user32\DrawTextW", "Ptr", hdc, "Str", item.label, "Int", -1, "Ptr", rMeasure, "UInt", 0x0420) ; DT_CALCRECT|DT_SINGLELINE
        badgeW := NumGet(rMeasure, 8, "Int") - NumGet(rMeasure, 0, "Int")
        rBadge := Buffer(16, 0)
        NumPut("Int", rightLimit - badgeW, "Int", top, "Int", rightLimit, "Int", bottom, rBadge)
        DllCall("user32\DrawTextW", "Ptr", hdc, "Str", item.label, "Int", -1, "Ptr", rBadge, "UInt", 0x0026) ; DT_SINGLELINE|DT_VCENTER|DT_RIGHT
        rightLimit := rightLimit - badgeW - Round(14 * scale)
    }

    ; 标题（正常字重，超长省略不压右侧时间标签）
    DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", viewerFontMain, "Ptr")
    DllCall("gdi32\SetTextColor", "Ptr", hdc, "UInt", isSel ? 0x00FFFFFF : 0x00EDE6DF) ; #FFFFFF / #DFE6ED
    rTitle := Buffer(16, 0)
    NumPut("Int", left + Round(30 * scale), "Int", top, "Int", rightLimit, "Int", bottom, rTitle)
    DllCall("user32\DrawTextW", "Ptr", hdc, "Str", item.title, "Int", -1, "Ptr", rTitle, "UInt", 0x0024 | 0x8000)

    DllCall("gdi32\SelectObject", "Ptr", hdc, "Ptr", oldFont, "Ptr")
    return true
}

OnViewerCtlColorStatic(wParam, lParam, msg, hwnd) {
    global viewerBody, viewerBgBrush
    if IsSet(viewerBody) && IsObject(viewerBody) && (lParam = viewerBody.Hwnd) {
        DllCall("gdi32\SetTextColor", "Ptr", wParam, "UInt", 0x00E9DED8) ; #D8DEE9 (BGR)
        DllCall("gdi32\SetBkColor", "Ptr", wParam, "UInt", 0x001F1A18)   ; #181A1F (BGR)
        return viewerBgBrush
    }
}

OnViewerCtlColorListBox(wParam, lParam, msg, hwnd) {
    global viewerList, viewerBgBrush
    if IsSet(viewerList) && IsObject(viewerList) && (lParam = viewerList.Hwnd) {
        DllCall("gdi32\SetTextColor", "Ptr", wParam, "UInt", 0x00E9DED8) ; #D8DEE9 (BGR)
        DllCall("gdi32\SetBkColor", "Ptr", wParam, "UInt", 0x001F1A18)   ; #181A1F (BGR)
        return viewerBgBrush
    }
}

OnViewerActivate(wParam, lParam, msg, hwnd) {
    global viewerGui, viewerShown, viewerEditGui, viewerEditShown, viewerEditPending
    if !IsSet(viewerGui) || !IsObject(viewerGui)
        return
    if (hwnd = viewerGui.Hwnd) && ((wParam & 0xFFFF) = 0) && viewerShown {
        if (IsSet(viewerEditPending) && viewerEditPending)
            return
        if (IsSet(viewerEditShown) && viewerEditShown) {
            if (IsSet(viewerEditGui) && IsObject(viewerEditGui) && lParam = viewerEditGui.Hwnd)
                return
            HideActionEdit()
        }
        HideViewer()
        return
    }
    if IsSet(viewerEditGui) && IsObject(viewerEditGui) && (hwnd = viewerEditGui.Hwnd) && ((wParam & 0xFFFF) = 0) && viewerEditShown {
        if (IsSet(viewerEditPending) && viewerEditPending)
            return
        if (lParam = viewerGui.Hwnd)
            return
        HideActionEdit()
        HideViewer()
    }
}

OpenViewer(tab := "actions") {
    global viewerGui, viewerTab, viewerShown, viewerDiaryPageIdx
    InitViewerGui()
    viewerTab := tab
    viewerDiaryPageIdx := 1
    HideJot()
    RefreshViewer()

    MonitorGetWorkArea(MonitorGetPrimary(), &wl, &wt, &wr, &wb)
    viewerGui.Show("Hide AutoSize")
    GetWindowSizePx(viewerGui.Hwnd, &gw, &gh)
    x := wl + (wr - wl - gw) // 2
    y := wt + Max(Round(24 * A_ScreenDPI / 96), (wb - wt - gh) // 3)
    viewerShown := true
    viewerGui.Show("x" x " y" y)
    ForceActivateWindow(viewerGui.Hwnd)
    FocusActiveViewerControl()
}

FocusActiveViewerControl() {
    global viewerTab, viewerList, viewerBody
    if (viewerTab = "actions") {
        if IsSet(viewerList) && IsObject(viewerList)
            viewerList.Focus()
    } else {
        if IsSet(viewerBody) && IsObject(viewerBody) {
            viewerBody.Focus()
            SendMessage(0x00B1, 0, 0, viewerBody.Hwnd)
            SendMessage(0x00B7, 0, 0, viewerBody.Hwnd)
            DllCall("user32\HideCaret", "Ptr", viewerBody.Hwnd)
        }
    }
}

HandleViewerEscape() {
    global viewerDetailShown, viewerEditShown, viewerEditPending
    if IsSet(viewerEditPending) && viewerEditPending
        return
    if IsSet(viewerEditShown) && viewerEditShown {
        HideActionEdit()
        return
    }
    if IsSet(viewerDetailShown) && viewerDetailShown {
        HideActionDetail()
        return
    }
    HideViewer()
}

GetWindowRectPx(hwnd, &x, &y, &w, &h) {
    rc := Buffer(16, 0)
    DllCall("user32\GetWindowRect", "Ptr", hwnd, "Ptr", rc)
    x := NumGet(rc, 0, "Int")
    y := NumGet(rc, 4, "Int")
    w := NumGet(rc, 8, "Int") - x
    h := NumGet(rc, 12, "Int") - y
}

HideActionDetail() {
    global viewerDetailGui, viewerDetailShown
    viewerDetailShown := false
    if IsSet(viewerDetailGui) && IsObject(viewerDetailGui) {
        viewerDetailGui.Destroy()
        viewerDetailGui := ""
    }
}

ShowActionDetail(item) {
    global viewerGui, viewerDetailGui, viewerDetailShown
    if !(IsSet(viewerGui) && IsObject(viewerGui)) || !IsObject(item)
        return
    HideActionDetail()

    rawText := StrReplace(item.rawBody, "\n", "`n")
    cardW := 426
    g := Gui("+AlwaysOnTop +ToolWindow -Caption +E0x08000000 +Owner" viewerGui.Hwnd, "jot-detail")
    g.BackColor := "1F242C"
    g.MarginX := 20
    g.MarginY := 14

    g.SetFont("s8.5 Norm c8B949E", "Microsoft YaHei UI")
    metaLabel := "原文  ·  " item.ts
    metaCtrl := g.Add("Text", "xm ym w" (cardW - 110) " c8B949E", metaLabel)
    closeHint := g.Add("Text", "x+0 yp w110 Right c5C6370", "Space / Esc")
    div := g.Add("Text", "xm y+8 w" cardW " h1 Background2F3642")

    g.SetFont("s10 Norm cE6EDF3", "Microsoft YaHei UI")
    bodyCtrl := g.Add("Text", "xm y+10 w" cardW " cE6EDF3", rawText)

    metaCtrl.OnEvent("Click", (*) => HideActionDetail())
    closeHint.OnEvent("Click", (*) => HideActionDetail())
    div.OnEvent("Click", (*) => HideActionDetail())
    bodyCtrl.OnEvent("Click", (*) => HideActionDetail())
    g.OnEvent("Close", (*) => HideActionDetail())

    ApplyWin11Chrome(g.Hwnd, 0x0051443E) ; #3E4451 (BGR)
    viewerDetailGui := g
    viewerDetailGui.Show("Hide AutoSize")
    GetWindowRectPx(viewerGui.Hwnd, &vx, &vy, &vw, &vh)
    GetWindowSizePx(viewerDetailGui.Hwnd, &dw, &dh)
    dx := vx + (vw - dw) // 2
    dy := vy + vh - dh - Round(48 * A_ScreenDPI / 96)
    minY := vy + Round(48 * A_ScreenDPI / 96)
    if (dy < minY)
        dy := vy + Max(0, (vh - dh) // 2)
    viewerDetailShown := true
    viewerDetailGui.Show("NoActivate x" dx " y" dy)
}

ToggleActionDetail() {
    global viewerList, viewerActionRows, viewerDetailShown
    if IsSet(viewerDetailShown) && viewerDetailShown {
        HideActionDetail()
        return
    }
    if !(IsSet(viewerList) && IsObject(viewerList))
        return
    idx := viewerList.Value
    if (!idx || idx > viewerActionRows.Length || !IsObject(viewerActionRows[idx]))
        return
    ShowActionDetail(viewerActionRows[idx])
}

UpdateActionDetailIfShown() {
    global viewerList, viewerActionRows, viewerDetailShown
    if !(IsSet(viewerDetailShown) && viewerDetailShown)
        return
    if !(IsSet(viewerList) && IsObject(viewerList))
        return
    idx := viewerList.Value
    if (!idx || idx > viewerActionRows.Length || !IsObject(viewerActionRows[idx])) {
        HideActionDetail()
        return
    }
    ShowActionDetail(viewerActionRows[idx])
}

HideViewer() {
    global viewerGui, viewerShown, viewerEditPending
    if !(IsSet(viewerGui) && IsObject(viewerGui))
        return
    if (IsSet(viewerEditPending) && viewerEditPending)
        return
    HideActionEdit()
    HideActionDetail()
    SetTimer(ResetViewerStatus, 0)
    viewerShown := false
    viewerGui.Hide()
}

; ===================== 自然语言原地编辑（E 键）=====================

HideActionEdit() {
    global viewerEditGui, viewerEditInput, viewerEditStatus, viewerEditShown
    global viewerEditPending, viewerEditJob, viewerEditSpinnerActive
    if (IsSet(viewerEditPending) && viewerEditPending)
        return
    SetTimer(PollActionEdit, 0)
    viewerEditShown := false
    viewerEditJob := ""
    viewerEditSpinnerActive := false
    viewerEditInput := ""
    viewerEditStatus := ""
    if IsSet(viewerEditGui) && IsObject(viewerEditGui) {
        viewerEditGui.Destroy()
        viewerEditGui := ""
    }
}

OpenActionEdit() {
    global viewerGui, viewerList, viewerActionRows, VIEWER_WIDTH
    global viewerEditGui, viewerEditInput, viewerEditStatus, viewerEditShown
    global viewerEditPending, viewerEditTargetSuffix, viewerEditTargetTitle
    global COLOR_BORDER_DEFAULT

    if (IsSet(viewerEditPending) && viewerEditPending)
        return
    if !(IsSet(viewerGui) && IsObject(viewerGui)) || !(IsSet(viewerList) && IsObject(viewerList))
        return
    idx := viewerList.Value
    if (!idx || idx > viewerActionRows.Length || !IsObject(viewerActionRows[idx]))
        return

    item := viewerActionRows[idx]
    HideActionDetail()
    HideActionEdit()

    viewerEditTargetSuffix := item.suffix
    viewerEditTargetTitle := item.title

    ; 贴近选中行的极简单行内联命令条（不重复标题、零视线跳跃、无盒中盒）
    scale := A_ScreenDPI / 96
    cardW := VIEWER_WIDTH - 28
    g := Gui("+AlwaysOnTop +ToolWindow -Caption +Owner" viewerGui.Hwnd, "jot-edit")
    g.BackColor := "222730"
    g.MarginX := 14
    g.MarginY := 9

    g.SetFont("s12 Norm c58A6FF", "Microsoft YaHei UI")
    g.Add("Text", "xm ym-2 w14 c58A6FF", "›")
    g.SetFont("s10 Norm cECEFF4", "Microsoft YaHei UI")
    editCtrl := g.Add("Edit", "x+4 yp+2 w" (cardW - 114) " r1 -E0x200 Background222730 cECEFF4")
    SendMessage(0x00D3, 0x3, (2 << 16) | 2, editCtrl.Hwnd) ; EM_SETMARGINS
    SendMessage(0x1501, 1, StrPtr("输入修改指令，如「改到明天下午」"), editCtrl.Hwnd) ; EM_SETCUEBANNER
    try DllCall("uxtheme\SetWindowTheme", "Ptr", editCtrl.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)

    g.SetFont("s8.5 Norm c6E7681", "Microsoft YaHei UI")
    statusCtrl := g.Add("Text", "x+8 yp+2 w88 Right c6E7681", "Enter · Esc")

    g.OnEvent("Escape", (*) => CloseActionEditToViewer())
    g.OnEvent("Close", (*) => CloseActionEditToViewer())

    ApplyWin11Chrome(g.Hwnd, 0x00A56E3B) ; #3B6EA5 calm focus border (BGR)
    viewerEditGui := g
    viewerEditInput := editCtrl
    viewerEditStatus := statusCtrl

    ; 通过 LB_GETITEMRECT 精确锚定在当前选中行正下方（靠底时自动翻转到正上方）
    viewerEditGui.Show("Hide AutoSize")
    GetWindowRectPx(viewerGui.Hwnd, &vx, &vy, &vw, &vh)
    GetWindowSizePx(viewerEditGui.Hwnd, &dw, &dh)
    itemRect := Buffer(16, 0)
    gotRect := SendMessage(0x0198, idx - 1, itemRect.Ptr, viewerList.Hwnd) != -1 ; LB_GETITEMRECT
    if (gotRect) {
        ptTL := Buffer(8, 0), ptBR := Buffer(8, 0)
        NumPut("Int", NumGet(itemRect, 0, "Int"), "Int", NumGet(itemRect, 4, "Int"), ptTL)
        NumPut("Int", NumGet(itemRect, 8, "Int"), "Int", NumGet(itemRect, 12, "Int"), ptBR)
        DllCall("user32\ClientToScreen", "Ptr", viewerList.Hwnd, "Ptr", ptTL)
        DllCall("user32\ClientToScreen", "Ptr", viewerList.Hwnd, "Ptr", ptBR)
        rowLeft := NumGet(ptTL, 0, "Int")
        rowTop := NumGet(ptTL, 4, "Int")
        rowRight := NumGet(ptBR, 0, "Int")
        rowBottom := NumGet(ptBR, 4, "Int")
        dx := rowLeft + ((rowRight - rowLeft) - dw) // 2
        gap := Round(3 * scale)
        dy := rowBottom + gap
        if (dy + dh > vy + vh - Round(28 * scale))
            dy := rowTop - dh - gap
    } else {
        dx := vx + (vw - dw) // 2
        dy := vy + (vh - dh) // 2
    }
    viewerEditShown := true
    viewerEditGui.Show("x" dx " y" dy)
    ForceActivateWindow(viewerEditGui.Hwnd)
    editCtrl.Focus()
}

CloseActionEditToViewer() {
    global viewerGui, viewerEditPending
    if (IsSet(viewerEditPending) && viewerEditPending)
        return
    HideActionEdit()
    if IsSet(viewerGui) && IsObject(viewerGui) {
        ForceActivateWindow(viewerGui.Hwnd)
        FocusActiveViewerControl()
    }
}

HandleActionEditEnter() {
    global viewerEditInput, viewerEditPending
    if (IsSet(viewerEditPending) && viewerEditPending)
        return
    if !(IsSet(viewerEditInput) && IsObject(viewerEditInput))
        return
    if (IsImeComposing(viewerEditInput.Hwnd)) {
        Send("{Enter}")
        return
    }
    SubmitActionEdit()
}

SubmitActionEdit() {
    global viewerEditInput, viewerEditStatus, viewerEditPending, viewerEditJob
    global viewerEditTargetSuffix, viewerEditSpinnerActive, viewerEditSpinnerFrame, viewerEditLastSpinnerTick
    global PYTHON_EXE, EDIT_ACTION_SCRIPT

    if (viewerEditPending || !IsObject(viewerEditInput))
        return
    instr := Trim(viewerEditInput.Value, " `t`r`n")
    if (instr = "") {
        CloseActionEditToViewer()
        return
    }

    viewerEditPending := true
    viewerEditSpinnerActive := false
    viewerEditSpinnerFrame := 0
    viewerEditLastSpinnerTick := 0
    viewerEditInput.Enabled := false

    stdinPayload := viewerEditTargetSuffix "`n" instr
    cmdLine := QuoteArg(PYTHON_EXE) " " QuoteArg(EDIT_ACTION_SCRIPT) " --stdin"
    job := StartProcessUtf8(cmdLine, stdinPayload, A_ScriptDir)
    if (!job.started) {
        RestoreActionEditIdle(job.error, true)
        return
    }
    viewerEditJob := job
    SetTimer(PollActionEdit, 50)
}

PollActionEdit() {
    global viewerEditJob, viewerEditGui, viewerEditStatus, viewerEditPending
    global viewerEditSpinnerActive, viewerEditSpinnerFrame, viewerEditLastSpinnerTick
    global viewerEditTargetSuffix, viewerEditTargetTitle, viewerUndoStack, viewerGui
    global RUN_TIMEOUT_MS, COLOR_BORDER_BUSY
    static WAIT_OBJECT_0 := 0
    static frames := ["修改中 ● ○ ○", "修改中 ○ ● ○", "修改中 ○ ○ ●"]

    if !IsObject(viewerEditJob) {
        SetTimer(PollActionEdit, 0)
        RestoreActionEditIdle("任务中断", true)
        return
    }

    elapsed := A_TickCount - viewerEditJob.startTick
    waitRes := DllCall("WaitForSingleObject", "Ptr", viewerEditJob.hProcess, "UInt", 0, "UInt")

    if (waitRes = WAIT_OBJECT_0) {
        SetTimer(PollActionEdit, 0)
        job := viewerEditJob
        viewerEditJob := ""
        res := FinishProcessUtf8(job, false)

        if (res.ok && res.exitCode = 0) {
            outLines := StrSplit(Trim(res.stdout, "`r`n"), "`n", "`r")
            if (outLines.Length >= 3 && Trim(outLines[1]) != "") {
                newSuffix := Trim(outLines[1])
                receipt := Trim(outLines[3])
                oldSuffix := viewerEditTargetSuffix
                oldTitle := viewerEditTargetTitle
                viewerEditPending := false
                viewerEditSpinnerActive := false
                if (newSuffix != oldSuffix) {
                    viewerUndoStack.Push({
                        type: "edit",
                        oldSuffix: oldSuffix,
                        newSuffix: newSuffix,
                        title: oldTitle
                    })
                }
                HideActionEdit()
                if IsSet(viewerGui) && IsObject(viewerGui) {
                    ForceActivateWindow(viewerGui.Hwnd)
                }
                RefreshViewer(0, newSuffix)
                FocusActiveViewerControl()
                ShowTransientStatus(newSuffix != oldSuffix ? (receipt "（Ctrl+Z 撤销）") : receipt)
                return
            }
            RestoreActionEditIdle("模型返回格式异常", true)
            return
        }

        reason := Trim(res.stderr, " `t`r`n")
        if (reason = "")
            reason := (res.error != "") ? res.error : ("退出码 " res.exitCode)
        RestoreActionEditIdle("✗ " reason, true)
        return
    }

    if (elapsed >= RUN_TIMEOUT_MS) {
        SetTimer(PollActionEdit, 0)
        job := viewerEditJob
        viewerEditJob := ""
        res := FinishProcessUtf8(job, true)
        RestoreActionEditIdle("✗ " res.error, true)
        return
    }

    if (elapsed >= 120 && IsSet(viewerEditGui) && IsObject(viewerEditGui) && IsSet(viewerEditStatus) && IsObject(viewerEditStatus)) {
        if (!viewerEditSpinnerActive) {
            viewerEditSpinnerActive := true
            viewerEditLastSpinnerTick := A_TickCount
            viewerEditSpinnerFrame := 1
            viewerEditStatus.SetFont("s8.5 Norm c58A6FF", "Microsoft YaHei UI")
            viewerEditStatus.Value := frames[1]
            ApplyWin11Chrome(viewerEditGui.Hwnd, COLOR_BORDER_BUSY)
        } else if (A_TickCount - viewerEditLastSpinnerTick >= 180) {
            viewerEditLastSpinnerTick := A_TickCount
            viewerEditSpinnerFrame := Mod(viewerEditSpinnerFrame, frames.Length) + 1
            viewerEditStatus.Value := frames[viewerEditSpinnerFrame]
        }
    }
}

RestoreActionEditIdle(msg := "", isError := false) {
    global viewerEditGui, viewerEditInput, viewerEditStatus, viewerEditPending, viewerEditSpinnerActive
    viewerEditPending := false
    viewerEditSpinnerActive := false
    if IsSet(viewerEditGui) && IsObject(viewerEditGui)
        ApplyWin11Chrome(viewerEditGui.Hwnd, isError ? 0x003336DA : 0x00A56E3B)
    if IsSet(viewerEditStatus) && IsObject(viewerEditStatus) {
        viewerEditStatus.SetFont("s8.5 Norm " (isError ? "cFF7B72" : "c6E7681"), "Microsoft YaHei UI")
        viewerEditStatus.Value := (msg != "") ? msg : "Enter · Esc"
    }
    if IsSet(viewerEditInput) && IsObject(viewerEditInput) {
        viewerEditInput.Enabled := true
        viewerEditInput.Focus()
        len := StrLen(viewerEditInput.Value)
        SendMessage(0x00B1, 0, len, viewerEditInput.Hwnd) ; EM_SETSEL
    }
}

ReturnToCapture() {
    HideViewer()
    ShowJot()
}

CycleViewerTab() {
    global viewerTab
    if (viewerTab = "actions") {
        SwitchViewerTab("diary")
    } else {
        ReturnToCapture()
    }
}

SwitchViewerTab(tab) {
    global viewerTab
    HideActionDetail()
    SetTimer(ResetViewerStatus, 0)
    viewerTab := tab
    RefreshViewer()
    FocusActiveViewerControl()
}

ToggleViewerSort() {
    global viewerNewestFirst
    viewerNewestFirst := !viewerNewestFirst
    RefreshViewer()
    FocusActiveViewerControl()
}

OpenViewerSource() {
    global viewerTab, ACTIONS_FILE
    if (viewerTab = "actions") {
        if FileExist(ACTIONS_FILE) {
            Run(ACTIONS_FILE)
        } else {
            dir := A_ScriptDir "\data"
            if !DirExist(dir)
                DirCreate(dir)
            Run(dir)
        }
    } else {
        OpenInbox()
    }
}

ShowTransientStatus(msg) {
    global viewerStatus
    if !(IsSet(viewerStatus) && IsObject(viewerStatus))
        return
    viewerStatus.SetFont("s8.5 Norm c7EE787", "Microsoft YaHei UI")
    viewerStatus.Value := msg
    SetTimer(ResetViewerStatus, -2400)
}

FormatDiaryStatus(data) {
    if (data.count <= 0)
        return "暂无日记"
    if (data.days <= 1)
        return data.count " 条  ·  共 1 天"
    hint := ""
    if (data.pageIdx <= 1)
        hint := "PgDn 更早"
    else if (data.pageIdx >= data.days)
        hint := "PgUp 更新"
    else
        hint := "PgUp 更新 / PgDn 更早"
    return data.count " 条  ·  第 " data.pageIdx "/" data.days " 天  ·  " hint
}

StepDiaryPage(delta) {
    global viewerDiaryPageIdx, viewerDiaryTotalDays, viewerBody
    if (viewerDiaryTotalDays <= 1)
        return
    nextIdx := Max(1, Min(viewerDiaryTotalDays, viewerDiaryPageIdx + delta))
    if (nextIdx = viewerDiaryPageIdx)
        return
    viewerDiaryPageIdx := nextIdx
    RefreshViewer()
    if IsSet(viewerBody) && IsObject(viewerBody) {
        SendMessage(0x00B1, 0, 0, viewerBody.Hwnd)
        SendMessage(0x00B7, 0, 0, viewerBody.Hwnd)
        UpdateViewerScrollThumb()
    }
}

ResetViewerStatus() {
    global viewerTab, viewerStatus, viewerActionRows, viewerDiaryPageIdx, INBOX_FILE, ACTIONS_FILE
    if !(IsSet(viewerStatus) && IsObject(viewerStatus))
        return
    viewerStatus.SetFont("s8.5 Norm c636B78", "Microsoft YaHei UI")
    if (viewerTab = "actions") {
        cnt := CountOpenActions(ACTIONS_FILE)
        viewerStatus.Value := cnt > 0 ? (cnt " 条  ·  E 改  ·  Space 原文  ·  Enter 完成  ·  Ctrl+Z") : "暂无提醒或待办"
    } else {
        data := BuildDiaryView(INBOX_FILE, ACTIONS_FILE, true, viewerDiaryPageIdx)
        viewerStatus.Value := FormatDiaryStatus(data)
    }
}

RefreshViewer(preferredRow := 0, preferredSuffix := "") {
    global viewerTab, viewerNewestFirst, viewerTabDiary, viewerTabActions
    global viewerSortBtn, viewerBody, viewerList, viewerStatus, viewerActionRows, viewerActionVisuals, viewerLastSelectedRow
    global viewerDiaryPageIdx, viewerDiaryTotalDays
    global INBOX_FILE, ACTIONS_FILE

    openActionCount := CountOpenActions(ACTIONS_FILE)
    viewerTabActions.Value := openActionCount > 0 ? ("提醒 (" openActionCount ")") : "提醒"

    if (viewerTab = "diary") {
        viewerTabDiary.SetFont("s9 Norm cECEFF4", "Microsoft YaHei UI")
        viewerTabActions.SetFont("s9 Norm c636B78", "Microsoft YaHei UI")
        viewerSortBtn.Visible := true
        viewerSortBtn.Value := viewerNewestFirst ? "↓ 最新在前" : "↑ 天内正序"
        viewerList.Visible := false
        viewerBody.Visible := true
        data := BuildDiaryView(INBOX_FILE, ACTIONS_FILE, viewerNewestFirst, viewerDiaryPageIdx)
        viewerDiaryPageIdx := data.pageIdx
        viewerDiaryTotalDays := data.days
        RenderDiaryRichEdit(data)
        viewerStatus.SetFont("s8.5 Norm c636B78", "Microsoft YaHei UI")
        viewerStatus.Value := FormatDiaryStatus(data)
        UpdateViewerScrollThumb()
    } else {
        viewerTabDiary.SetFont("s9 Norm c636B78", "Microsoft YaHei UI")
        viewerTabActions.SetFont("s9 Norm cECEFF4", "Microsoft YaHei UI")
        viewerSortBtn.Visible := false
        viewerBody.Visible := false
        UpdateViewerScrollThumb()
        viewerList.Visible := true
        data := BuildActionRows(ACTIONS_FILE)
        viewerActionRows := data.meta
        viewerActionVisuals := data.visuals
        viewerList.Delete()
        viewerLastSelectedRow := 0
        if (data.display.Length > 0) {
            viewerList.Add(data.display)
            if (preferredSuffix != "") {
                for i, meta in viewerActionRows {
                    if IsObject(meta) && (meta.suffix = preferredSuffix) {
                        preferredRow := i
                        break
                    }
                }
            }
            targetIdx := PickSelectableRow(viewerActionRows, preferredRow)
            if (targetIdx > 0) {
                viewerList.Choose(targetIdx)
                viewerLastSelectedRow := targetIdx
            }
        }
        viewerStatus.SetFont("s8.5 Norm c636B78", "Microsoft YaHei UI")
        viewerStatus.Value := data.count > 0 ? (data.count " 条  ·  E 改  ·  Space 原文  ·  Enter 完成  ·  Ctrl+Z") : "暂无提醒或待办"
    }
}

PickSelectableRow(meta, preferred := 0) {
    if (meta.Length = 0)
        return 0
    if (preferred >= 1 && preferred <= meta.Length && IsObject(meta[preferred]))
        return preferred
    ; 向后找最近的可选条目
    i := Max(1, preferred)
    while (i <= meta.Length) {
        if IsObject(meta[i])
            return i
        i += 1
    }
    ; 向前找
    i := Min(meta.Length, Max(1, preferred - 1))
    while (i >= 1) {
        if IsObject(meta[i])
            return i
        i -= 1
    }
    return 0
}

FindAdjacentSelectableRow(meta, currentIdx, step) {
    i := currentIdx + step
    while (i >= 1 && i <= meta.Length) {
        if IsObject(meta[i])
            return i
        i += step
    }
    return 0
}

MoveActionSelection(step) {
    global viewerList, viewerActionRows, viewerLastSelectedRow
    if !(IsSet(viewerList) && IsObject(viewerList)) || viewerActionRows.Length = 0
        return
    cur := viewerList.Value
    if (cur < 1 || cur > viewerActionRows.Length || !IsObject(viewerActionRows[cur])) {
        cur := (viewerLastSelectedRow >= 1 && viewerLastSelectedRow <= viewerActionRows.Length && IsObject(viewerActionRows[viewerLastSelectedRow]))
            ? viewerLastSelectedRow
            : PickSelectableRow(viewerActionRows, 1)
        if (cur > 0) {
            viewerList.Choose(cur)
            viewerLastSelectedRow := cur
        }
        return
    }
    nextIdx := FindAdjacentSelectableRow(viewerActionRows, cur, step)
    if (nextIdx > 0) {
        viewerList.Choose(nextIdx)
        viewerLastSelectedRow := nextIdx
        if (step < 0 && FindAdjacentSelectableRow(viewerActionRows, nextIdx, -1) = 0)
            SendMessage(0x0197, 0, 0, viewerList.Hwnd) ; LB_SETTOPINDEX
        UpdateActionDetailIfShown()
    } else if (step < 0) {
        SendMessage(0x0197, 0, 0, viewerList.Hwnd)
    }
}

JumpActionSelectionEdge(toFirst := true) {
    global viewerList, viewerActionRows, viewerLastSelectedRow
    if !(IsSet(viewerList) && IsObject(viewerList)) || viewerActionRows.Length = 0
        return
    target := toFirst
        ? PickSelectableRow(viewerActionRows, 1)
        : PickSelectableRow(viewerActionRows, viewerActionRows.Length)
    if (target > 0) {
        viewerList.Choose(target)
        viewerLastSelectedRow := target
        if (toFirst)
            SendMessage(0x0197, 0, 0, viewerList.Hwnd)
        UpdateActionDetailIfShown()
    }
}

OnViewerListChange(*) {
    global viewerList, viewerActionRows, viewerLastSelectedRow
    if !(IsSet(viewerList) && IsObject(viewerList)) || viewerActionRows.Length = 0
        return
    idx := viewerList.Value
    if (idx >= 1 && idx <= viewerActionRows.Length && IsObject(viewerActionRows[idx])) {
        viewerLastSelectedRow := idx
        UpdateActionDetailIfShown()
        return
    }
    fallback := (viewerLastSelectedRow >= 1 && viewerLastSelectedRow <= viewerActionRows.Length && IsObject(viewerActionRows[viewerLastSelectedRow]))
        ? viewerLastSelectedRow
        : PickSelectableRow(viewerActionRows, idx)
    if (fallback > 0) {
        viewerList.Choose(fallback)
        changed := (fallback != viewerLastSelectedRow)
        viewerLastSelectedRow := fallback
        if (changed)
            UpdateActionDetailIfShown()
    }
}

OnViewerListDoubleClick(*) {
    global viewerList, viewerActionRows
    pt := Buffer(8, 0)
    DllCall("user32\GetCursorPos", "Ptr", pt)
    DllCall("user32\ScreenToClient", "Ptr", viewerList.Hwnd, "Ptr", pt)
    cx := NumGet(pt, 0, "Int"), cy := NumGet(pt, 4, "Int")
    res := SendMessage(0x01A9, 0, ((cy & 0xFFFF) << 16) | (cx & 0xFFFF), viewerList.Hwnd) ; LB_ITEMFROMPOINT
    if ((res >> 16) != 0)
        return
    idx := (res & 0xFFFF) + 1
    if (idx < 1 || idx > viewerActionRows.Length || !IsObject(viewerActionRows[idx]))
        return
    ToggleCheckSelectedAction()
}

ToggleCheckSelectedAction() {
    global viewerList, viewerActionRows, viewerUndoStack, ACTIONS_FILE
    if !(IsSet(viewerList) && IsObject(viewerList))
        return
    idx := viewerList.Value
    if (!idx || idx > viewerActionRows.Length || !IsObject(viewerActionRows[idx]))
        return
    item := viewerActionRows[idx]
    HideActionDetail()
    if SetActionCheckState(ACTIONS_FILE, item.suffix, true) {
        viewerUndoStack.Push({ type: "check", suffix: item.suffix, title: item.title })
        RefreshViewer(idx)
        ShowTransientStatus("已消除：" item.title "（Ctrl+Z 撤销）")
    }
}

UndoCheckAction() {
    global viewerUndoStack, ACTIONS_FILE
    if !(IsSet(viewerUndoStack) && IsObject(viewerUndoStack)) || viewerUndoStack.Length = 0 {
        ShowTransientStatus("没有可撤销的操作")
        return
    }
    last := viewerUndoStack.Pop()
    if (last.HasOwnProp("type") && last.type = "edit") {
        if ReplaceActionSuffix(ACTIONS_FILE, last.newSuffix, last.oldSuffix) {
            RefreshViewer(0, last.oldSuffix)
            ShowTransientStatus("已撤销修改：" last.title)
        } else {
            ShowTransientStatus("未找到可撤销修改")
        }
        return
    }
    if SetActionCheckState(ACTIONS_FILE, last.suffix, false) {
        RefreshViewer(0, last.suffix)
        ShowTransientStatus("已撤销：" last.title)
    } else {
        ShowTransientStatus("未找到可撤销记录")
    }
}

ReplaceActionSuffix(filePath, oldSuffix, newSuffix) {
    if !FileExist(filePath)
        return false
    raw := FileRead(filePath, "UTF-8")
    lines := StrSplit(raw, "`n", "`r")
    changed := false
    out := ""

    for line in lines {
        if (Trim(line) = "")
            continue
        if (!changed && SubStr(line, 1, 6) = "- [ ] ") {
            suffix := SubStr(line, 7)
            if (suffix = oldSuffix) {
                line := "- [ ] " newSuffix
                changed := true
            }
        }
        out .= line "`n"
    }

    if (!changed)
        return false

    f := FileOpen(filePath, "w", "UTF-8-RAW")
    if !IsObject(f)
        return false
    f.Write(out)
    f.Close()
    return true
}

SetActionCheckState(filePath, targetSuffix, checked := true) {
    if !FileExist(filePath)
        return false
    raw := FileRead(filePath, "UTF-8")
    lines := StrSplit(raw, "`n", "`r")
    changed := false
    out := ""

    for line in lines {
        if (Trim(line) = "")
            continue
        prefix := SubStr(line, 1, 6)
        if (!changed && (prefix = "- [ ] " || prefix = "- [x] " || prefix = "- [X] ")) {
            suffix := SubStr(line, 7)
            if (suffix = targetSuffix) {
                line := (checked ? "- [x] " : "- [ ] ") suffix
                changed := true
            }
        }
        out .= line "`n"
    }

    if (!changed)
        return false

    f := FileOpen(filePath, "w", "UTF-8-RAW")
    if !IsObject(f)
        return false
    f.Write(out)
    f.Close()
    return true
}

; ===================== 数据解析与排序 =====================

BuildActionKeySet(actionsPath) {
    keys := Map()
    if !FileExist(actionsPath)
        return keys
    for line in StrSplit(FileRead(actionsPath, "UTF-8"), "`n", "`r") {
        prefix := SubStr(line, 1, 6)
        if (prefix != "- [ ] " && prefix != "- [x] " && prefix != "- [X] ")
            continue
        rest := SubStr(line, 7)
        parts := StrSplit(rest, " | ", , 5)
        if (parts.Length < 4)
            continue
        ts := Trim(parts[3])
        body := Trim(parts[4])
        keys[ts " | " body] := true
    }
    return keys
}

StripActionTag(text) {
    static tags := ["#提醒", "/提醒", "#待办", "/待办", "#todo"]
    s := Trim(text)
    sl := StrLower(s)
    for tag in tags {
        tl := StrLower(tag)
        if (SubStr(sl, 1, StrLen(tl)) = tl) {
            if (StrLen(s) = StrLen(tag))
                return s
            nextCh := SubStr(s, StrLen(tag) + 1, 1)
            if (nextCh = " " || nextCh = "`t")
                return Trim(SubStr(s, StrLen(tag) + 1))
            if (SubStr(s, StrLen(tag) + 1, 2) = "\n")
                return Trim(SubStr(s, StrLen(tag) + 3))
        }
    }
    return s
}

BuildDiaryView(filePath, actionsPath := "", newestFirst := true, pageIdx := 1) {
    result := { text: "", count: 0, totalCount: 0, days: 0, pageIdx: 1, dateKey: "" }
    if !FileExist(filePath) {
        result.text := "还没有日记记录。`r`n按 Tab 回到输入框，随手记第一条吧。"
        return result
    }

    actionKeys := actionsPath != "" ? BuildActionKeySet(actionsPath) : Map()
    raw := FileRead(filePath, "UTF-8")
    dayMap := Map()
    dayOrder := []

    for line in StrSplit(raw, "`n", "`r") {
        if (Trim(line) = "")
            continue
        p1 := InStr(line, " | ")
        if !p1
            continue
        p2 := InStr(line, " | ", , p1 + 3)
        if !p2
            continue
        ts := SubStr(line, 1, p1 - 1)
        rawBody := SubStr(line, p2 + 3)
        if (StrLen(ts) < 16)
            continue
        if actionKeys.Has(ts " | " Trim(rawBody)) || actionKeys.Has(ts " | " StripActionTag(rawBody))
            continue
        dateKey := SubStr(ts, 1, 10)
        hm := SubStr(ts, 12, 5)
        body := StrReplace(rawBody, "\n", "`r`n          ")
        if !dayMap.Has(dateKey) {
            dayMap[dateKey] := []
            dayOrder.Push(dateKey)
        }
        dayMap[dateKey].Push({ hm: hm, body: body })
        result.totalCount += 1
    }

    if (result.totalCount = 0) {
        result.text := "暂无纯日记记录（提醒与待办请切到「提醒」页查看）。"
        return result
    }

    dayOrder := SortStringsDesc(dayOrder)
    result.days := dayOrder.Length
    result.pageIdx := Max(1, Min(dayOrder.Length, pageIdx))
    dateKey := dayOrder[result.pageIdx]
    result.dateKey := dateKey

    todayStr := A_YYYY "-" A_MM "-" A_DD
    yestTs := DateAdd(A_Now, -1, "Days")
    yestStr := SubStr(yestTs, 1, 4) "-" SubStr(yestTs, 5, 2) "-" SubStr(yestTs, 7, 2)

    label := dateKey
    dateSuffix := ""
    if (dateKey = todayStr) {
        dateSuffix := "今天"
        label .= "  ·  今天"
    } else if (dateKey = yestStr) {
        dateSuffix := "昨天"
        label .= "  ·  昨天"
    }
    result.header := label
    result.dateOnly := dateKey
    result.dateSuffix := dateSuffix
    result.entries := []
    out := "── " label " ──`r`n`r`n"

    items := dayMap[dateKey]
    result.count := items.Length
    if (newestFirst) {
        loop items.Length {
            item := items[items.Length - A_Index + 1]
            result.entries.Push({ hm: item.hm, body: item.body })
            out .= item.hm "    " item.body "`r`n`r`n"
        }
    } else {
        for item in items {
            result.entries.Push({ hm: item.hm, body: item.body })
            out .= item.hm "    " item.body "`r`n`r`n"
        }
    }

    result.text := RTrim(out, "`r`n")
    return result
}

CountOpenActions(filePath) {
    if !FileExist(filePath)
        return 0
    count := 0
    for line in StrSplit(FileRead(filePath, "UTF-8"), "`n", "`r") {
        if (SubStr(line, 1, 6) = "- [ ] ")
            count += 1
    }
    return count
}

FormatDueInfo(due, todayCompact) {
    info := { sortKey: "99999999_9", label: "提醒", tone: "soon" }
    d := Trim(due)
    if (d = "" || d = "-")
        return info

    datePart := ""
    periodPart := ""
    if RegExMatch(d, "^(\d{4})-(\d{2})-(\d{2})(?:\s+(.*))?$", &m) {
        datePart := m[1] m[2] m[3]
        periodPart := Trim(m[4])
        mmdd := m[2] "-" m[3]
    } else {
        info.sortKey := "99999998_0_" d
        info.label := d
        info.tone := "tag"
        return info
    }

    pRank := "0"
    pShort := ""
    if InStr(periodPart, "早") {
        pRank := "1", pShort := " 早"
    } else if InStr(periodPart, "上午") {
        pRank := "2", pShort := " 上午"
    } else if InStr(periodPart, "中午") {
        pRank := "3", pShort := " 中午"
    } else if InStr(periodPart, "下午") {
        pRank := "4", pShort := " 下午"
    } else if InStr(periodPart, "晚") {
        pRank := "5", pShort := " 晚"
    } else if (periodPart != "") {
        pRank := "6", pShort := " " periodPart
    }

    diff := DateDiff(datePart "000000", todayCompact "000000", "Days")
    if (diff < 0) {
        info.label := "已过 " mmdd pShort
        info.tone := "overdue"
    } else if (diff = 0) {
        info.label := "今天" pShort
        info.tone := "today"
    } else if (diff = 1) {
        info.label := "明天" pShort
        info.tone := "soon"
    } else if (diff = 2) {
        info.label := "后天" pShort
        info.tone := "soon"
    } else {
        info.label := diff "天后 " mmdd pShort
        info.tone := "soon"
    }

    info.sortKey := datePart "_" pRank
    return info
}

ShortenFallbackTitle(rawText) {
    s := Trim(StrReplace(rawText, "\n", " "))
    return StrLen(s) > 18 ? (SubStr(s, 1, 17) "…") : s
}

BuildActionRows(filePath, refDate := "") {
    result := { display: [], meta: [], visuals: [], count: 0, doneCount: 0 }
    if !FileExist(filePath) {
        msg := "暂无提醒或待办。记下带日期或要去办的事会自动出现在这里。"
        result.display.Push(msg)
        result.meta.Push("")
        result.visuals.Push({ kind: "muted", text: msg, item: "" })
        return result
    }

    todayCompact := (refDate != "") ? refDate : (A_YYYY A_MM A_DD)
    reminds := []
    pendings := []

    for line in StrSplit(FileRead(filePath, "UTF-8"), "`n", "`r") {
        if (Trim(line) = "")
            continue
        prefix := SubStr(line, 1, 6)
        if (prefix = "- [x] " || prefix = "- [X] ") {
            result.doneCount += 1
            continue
        }
        if (prefix != "- [ ] ")
            continue
        suffix := SubStr(line, 7)
        parts := StrSplit(suffix, " | ", , 5)
        if (parts.Length < 4)
            continue

        kind := Trim(parts[1])
        dueRaw := Trim(parts[2])
        due := (SubStr(dueRaw, 1, 4) = "due:") ? SubStr(dueRaw, 5) : dueRaw
        ts := Trim(parts[3])
        rawBody := Trim(parts[4])
        title := (parts.Length >= 5 && Trim(parts[5]) != "") ? Trim(parts[5]) : ShortenFallbackTitle(rawBody)

        if (kind = "remind") {
            di := FormatDueInfo(due, todayCompact)
            reminds.Push({
                sortKey: di.sortKey "_" ts,
                label: di.label,
                tone: di.tone,
                title: title,
                rawBody: rawBody,
                ts: ts,
                suffix: suffix
            })
        } else {
            cleanDue := Trim(due)
            pendings.Push({
                sortKey: ts,
                label: (cleanDue != "" && cleanDue != "-") ? cleanDue : "",
                tone: "tag",
                title: title,
                rawBody: rawBody,
                ts: ts,
                suffix: suffix
            })
        }
        result.count += 1
    }

    if (result.count = 0) {
        msg := "目前没有未处理的提醒或待办"
        if (result.doneCount > 0)
            msg .= "  ·  已完成 " result.doneCount " 条"
        result.display.Push(msg)
        result.meta.Push("")
        result.visuals.Push({ kind: "muted", text: msg, item: "" })
        return result
    }

    ; 提醒：按到期时间升序（已过 → 今天 → 未来）；待办：按记录时间倒序（最新在前）
    reminds := SortObjectsByKey(reminds, true)
    pendings := SortObjectsByKey(pendings, false)

    if (reminds.Length > 0) {
        result.display.Push("提醒")
        result.meta.Push("")
        result.visuals.Push({ kind: "header", text: "提醒", item: "" })
        for item in reminds {
            result.display.Push(item.title)
            result.meta.Push(item)
            result.visuals.Push({ kind: "item", text: item.title, item: item })
        }
    }

    if (pendings.Length > 0) {
        result.display.Push("待办")
        result.meta.Push("")
        result.visuals.Push({ kind: "header", text: "待办", item: "" })
        for item in pendings {
            result.display.Push(item.title)
            result.meta.Push(item)
            result.visuals.Push({ kind: "item", text: item.title, item: item })
        }
    }

    if (result.doneCount > 0) {
        doneMsg := "已完成 " result.doneCount " 条"
        result.display.Push(doneMsg)
        result.meta.Push("")
        result.visuals.Push({ kind: "muted", text: doneMsg, item: "" })
    }

    return result
}

SortObjectsByKey(arr, ascending := true) {
    res := arr.Clone()
    n := res.Length
    loop n {
        i := A_Index
        best := i
        j := i + 1
        while (j <= n) {
            cmp := StrCompare(res[j].sortKey, res[best].sortKey)
            if (ascending ? (cmp < 0) : (cmp > 0))
                best := j
            j += 1
        }
        if (best != i) {
            tmp := res[i]
            res[i] := res[best]
            res[best] := tmp
        }
    }
    return res
}

SortStringsDesc(arr) {
    res := arr.Clone()
    n := res.Length
    loop n {
        i := A_Index
        best := i
        j := i + 1
        while (j <= n) {
            if (StrCompare(res[j], res[best]) > 0)
                best := j
            j += 1
        }
        if (best != i) {
            tmp := res[i]
            res[i] := res[best]
            res[best] := tmp
        }
    }
    return res
}
