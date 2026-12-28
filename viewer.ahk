; ===== jot 回顾小窗（独立模块：提醒排序/勾选/Ctrl+Z 撤销 + 纯日记时间轴）=====
; 由 jot.ahk 通过 #Include 引入，复用 ApplyWin11Chrome / GetWindowSizePx / INBOX_FILE。
; 所有全局状态在 InitViewerGui() 中懒初始化，避免放在 Return 之后触发 #Warn 警告。

InitViewerGui() {
    global viewerGui, viewerTabDiary, viewerTabActions, viewerSortBtn
    global viewerBody, viewerList, viewerStatus, viewerOpenBtn, viewerBgBrush
    global VIEWER_WIDTH, VIEWER_LINES, ACTIONS_FILE
    global viewerTab, viewerNewestFirst, viewerShown, viewerActionRows, viewerUndoStack, viewerLastSelectedRow
    global viewerDetailGui, viewerDetailShown, viewerDiaryPageIdx, viewerDiaryTotalDays

    if IsSet(viewerGui) && IsObject(viewerGui)
        return

    VIEWER_WIDTH := 540
    VIEWER_LINES := 16
    ACTIONS_FILE := A_ScriptDir "\data\actions.md"
    viewerTab := "actions"
    viewerNewestFirst := true
    viewerShown := false
    viewerActionRows := []
    viewerUndoStack := []
    viewerLastSelectedRow := 0
    viewerDetailGui := ""
    viewerDetailShown := false
    viewerDiaryPageIdx := 1
    viewerDiaryTotalDays := 0
    viewerBgBrush := DllCall("gdi32\CreateSolidBrush", "UInt", 0x001F1A18, "Ptr") ; #181A1F (BGR)

    viewerGui := Gui("+AlwaysOnTop +ToolWindow -Caption", "jot-review")
    viewerGui.BackColor := "181A1F"
    viewerGui.MarginX := 22
    viewerGui.MarginY := 16

    ; 顶部栏：标题 + 标签页（提醒在前，日记在后）+ 排序切换
    viewerGui.SetFont("s10 Bold cECEFF4", "Microsoft YaHei UI")
    viewerGui.Add("Text", "xm ym w56 cECEFF4", "回顾")

    viewerGui.SetFont("s9 cECEFF4", "Microsoft YaHei UI")
    viewerTabActions := viewerGui.Add("Text", "x+4 yp+2 w84 Center cECEFF4", "提醒")
    viewerTabActions.OnEvent("Click", (*) => SwitchViewerTab("actions"))

    viewerGui.SetFont("s9 c636B78", "Microsoft YaHei UI")
    viewerGui.Add("Text", "x+2 yp w10 Center c3E4451", "·")
    viewerTabDiary := viewerGui.Add("Text", "x+2 yp w46 Center c636B78", "日记")
    viewerTabDiary.OnEvent("Click", (*) => SwitchViewerTab("diary"))

    sortX := VIEWER_WIDTH - 108
    viewerSortBtn := viewerGui.Add("Text", "x" (viewerGui.MarginX + sortX) " yp w108 Right c8B949E", "↓ 最新在前")
    viewerSortBtn.OnEvent("Click", (*) => ToggleViewerSort())

    viewerGui.Add("Text", "xm y+12 w" VIEWER_WIDTH " h1 Background282C34")

    ; 提醒页：原生深色单行 ListBox（支持 ↑/↓ 选行 + Enter/Space/双击 勾选 + Ctrl+Z 撤销）
    viewerGui.SetFont("s10 cD8DEE9", "Microsoft YaHei UI")
    viewerList := viewerGui.Add(
        "ListBox",
        "xm y+12 w" VIEWER_WIDTH " r" VIEWER_LINES " -E0x200 Background181A1F cD8DEE9"
    )
    try DllCall("uxtheme\SetWindowTheme", "Ptr", viewerList.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)
    viewerList.OnEvent("Change", OnViewerListChange)
    viewerList.OnEvent("DoubleClick", OnViewerListDoubleClick)

    ; 日记页：重叠放置的原生只读多行 Edit（支持滚轮、自动换行、选字复制）
    viewerBody := viewerGui.Add(
        "Edit",
        "xm yp w" VIEWER_WIDTH " r" VIEWER_LINES " +Multi +ReadOnly +VScroll -E0x200 Background181A1F cD8DEE9 Hidden"
    )
    SendMessage(0x00D3, 0x3, (2 << 16) | 2, viewerBody.Hwnd) ; EM_SETMARGINS
    try DllCall("uxtheme\SetWindowTheme", "Ptr", viewerBody.Hwnd, "Str", "DarkMode_Explorer", "Ptr", 0)

    ; 底部栏：状态/计数 + 操作提示
    viewerGui.Add("Text", "xm y+12 w" VIEWER_WIDTH " h1 Background282C34")
    viewerGui.SetFont("s9 c636B78", "Microsoft YaHei UI")
    viewerStatus := viewerGui.Add("Text", "xm y+10 w326 c636B78", "")
    viewerOpenBtn := viewerGui.Add("Text", "x+0 yp w" (VIEWER_WIDTH - 326) " Right c8B949E", "打开源文件  ·  Tab 切页  ·  ←/→")
    viewerOpenBtn.OnEvent("Click", (*) => OpenViewerSource())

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
    Hotkey("$^z", (*) => UndoCheckAction())
    HotIf (*) => WinActive("ahk_id " viewerGui.Hwnd) && viewerTab = "diary"
    Hotkey("$PgDn", (*) => StepDiaryPage(1))
    Hotkey("$PgUp", (*) => StepDiaryPage(-1))
    HotIf()

    ; 深色背景画刷：同时覆盖只读 Edit (WM_CTLCOLORSTATIC) 与 ListBox (WM_CTLCOLORLISTBOX)
    OnMessage(0x0138, OnViewerCtlColorStatic)
    OnMessage(0x0134, OnViewerCtlColorListBox)
    OnMessage(0x0006, OnViewerActivate)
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
    global viewerGui, viewerShown
    if IsSet(viewerGui) && IsObject(viewerGui) && (hwnd = viewerGui.Hwnd) && ((wParam & 0xFFFF) = 0) && viewerShown {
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
        }
    }
}

HandleViewerEscape() {
    global viewerDetailShown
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
    cardW := 468
    g := Gui("+AlwaysOnTop +ToolWindow -Caption +E0x08000000 +Owner" viewerGui.Hwnd, "jot-detail")
    g.BackColor := "21252B"
    g.MarginX := 18
    g.MarginY := 14

    g.SetFont("s9 c8B949E", "Microsoft YaHei UI")
    metaLabel := "原文  ·  " item.ts
    metaCtrl := g.Add("Text", "xm ym w" (cardW - 110) " c8B949E", metaLabel)
    closeHint := g.Add("Text", "x+0 yp w110 Right c636B78", "Space / Esc 关闭")
    div := g.Add("Text", "xm y+8 w" cardW " h1 Background343A46")

    g.SetFont("s10 cECEFF4", "Microsoft YaHei UI")
    bodyCtrl := g.Add("Text", "xm y+10 w" cardW " cECEFF4", rawText)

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
    global viewerGui, viewerShown
    if !(IsSet(viewerGui) && IsObject(viewerGui))
        return
    HideActionDetail()
    SetTimer(ResetViewerStatus, 0)
    viewerShown := false
    viewerGui.Hide()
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
    viewerStatus.SetFont("s9 c7EE787", "Microsoft YaHei UI")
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
    }
}

ResetViewerStatus() {
    global viewerTab, viewerStatus, viewerActionRows, viewerDiaryPageIdx, INBOX_FILE, ACTIONS_FILE
    if !(IsSet(viewerStatus) && IsObject(viewerStatus))
        return
    viewerStatus.SetFont("s9 c636B78", "Microsoft YaHei UI")
    if (viewerTab = "actions") {
        cnt := CountOpenActions(ACTIONS_FILE)
        viewerStatus.Value := cnt > 0 ? ("待处理 " cnt " 条  ·  Space 原文 / Enter 消除 / Ctrl+Z 撤销") : "暂无提醒或待办"
    } else {
        data := BuildDiaryView(INBOX_FILE, ACTIONS_FILE, true, viewerDiaryPageIdx)
        viewerStatus.Value := FormatDiaryStatus(data)
    }
}

RefreshViewer(preferredRow := 0) {
    global viewerTab, viewerNewestFirst, viewerTabDiary, viewerTabActions
    global viewerSortBtn, viewerBody, viewerList, viewerStatus, viewerActionRows, viewerLastSelectedRow
    global viewerDiaryPageIdx, viewerDiaryTotalDays
    global INBOX_FILE, ACTIONS_FILE

    openActionCount := CountOpenActions(ACTIONS_FILE)
    viewerTabActions.Value := openActionCount > 0 ? ("提醒 (" openActionCount ")") : "提醒"

    if (viewerTab = "diary") {
        viewerTabDiary.SetFont("s9 cECEFF4", "Microsoft YaHei UI")
        viewerTabActions.SetFont("s9 c636B78", "Microsoft YaHei UI")
        viewerSortBtn.Visible := true
        viewerSortBtn.Value := viewerNewestFirst ? "↓ 最新在前" : "↑ 天内正序"
        viewerList.Visible := false
        viewerBody.Visible := true
        data := BuildDiaryView(INBOX_FILE, ACTIONS_FILE, viewerNewestFirst, viewerDiaryPageIdx)
        viewerDiaryPageIdx := data.pageIdx
        viewerDiaryTotalDays := data.days
        viewerBody.Value := data.text
        viewerStatus.SetFont("s9 c636B78", "Microsoft YaHei UI")
        viewerStatus.Value := FormatDiaryStatus(data)
    } else {
        viewerTabDiary.SetFont("s9 c636B78", "Microsoft YaHei UI")
        viewerTabActions.SetFont("s9 cECEFF4", "Microsoft YaHei UI")
        viewerSortBtn.Visible := false
        viewerBody.Visible := false
        viewerList.Visible := true
        data := BuildActionRows(ACTIONS_FILE)
        viewerActionRows := data.meta
        viewerList.Delete()
        viewerLastSelectedRow := 0
        if (data.display.Length > 0) {
            viewerList.Add(data.display)
            targetIdx := PickSelectableRow(viewerActionRows, preferredRow)
            if (targetIdx > 0) {
                viewerList.Choose(targetIdx)
                viewerLastSelectedRow := targetIdx
            }
        }
        viewerStatus.SetFont("s9 c636B78", "Microsoft YaHei UI")
        viewerStatus.Value := data.count > 0 ? ("待处理 " data.count " 条  ·  Space 原文 / Enter 消除 / Ctrl+Z 撤销") : "暂无提醒或待办"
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
        viewerUndoStack.Push({ suffix: item.suffix, title: item.title })
        RefreshViewer(idx)
        ShowTransientStatus("已消除：" item.title "（Ctrl+Z 撤销）")
    }
}

UndoCheckAction() {
    global viewerUndoStack, ACTIONS_FILE
    if !(IsSet(viewerUndoStack) && IsObject(viewerUndoStack)) || viewerUndoStack.Length = 0 {
        ShowTransientStatus("没有可撤销的消除")
        return
    }
    last := viewerUndoStack.Pop()
    if SetActionCheckState(ACTIONS_FILE, last.suffix, false) {
        RefreshViewer()
        ShowTransientStatus("已撤销：" last.title)
    } else {
        ShowTransientStatus("未找到可撤销记录")
    }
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
    if (dateKey = todayStr)
        label .= "  ·  今天"
    else if (dateKey = yestStr)
        label .= "  ·  昨天"
    out := "── " label " ──`r`n"

    items := dayMap[dateKey]
    result.count := items.Length
    if (newestFirst) {
        loop items.Length {
            item := items[items.Length - A_Index + 1]
            out .= item.hm "    " item.body "`r`n"
        }
    } else {
        for item in items {
            out .= item.hm "    " item.body "`r`n"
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
    info := { sortKey: "99999999_9", label: "提醒" }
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
    if (diff < 0)
        info.label := "已过 " mmdd pShort
    else if (diff = 0)
        info.label := "今天" pShort
    else if (diff = 1)
        info.label := "明天" pShort
    else if (diff = 2)
        info.label := "后天" pShort
    else
        info.label := diff "天后 " mmdd pShort

    info.sortKey := datePart "_" pRank
    return info
}

ShortenFallbackTitle(rawText) {
    s := Trim(StrReplace(rawText, "\n", " "))
    return StrLen(s) > 18 ? (SubStr(s, 1, 17) "…") : s
}

BuildActionRows(filePath, refDate := "") {
    result := { display: [], meta: [], count: 0, doneCount: 0 }
    if !FileExist(filePath) {
        result.display.Push("暂无提醒或待办。记下带日期或要去办的事会自动出现在这里。")
        result.meta.Push("")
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
                title: title,
                rawBody: rawBody,
                ts: ts,
                suffix: suffix
            })
        }
        result.count += 1
    }

    if (result.count = 0) {
        msg := "目前没有未处理的提醒或待办。"
        if (result.doneCount > 0)
            msg .= "（已完成 " result.doneCount " 条，可 Ctrl+Z 撤销或打开源文件）"
        result.display.Push(msg)
        result.meta.Push("")
        return result
    }

    ; 提醒：按到期时间升序（已过 → 今天 → 未来）；待办：按记录时间倒序（最新在前）
    reminds := SortObjectsByKey(reminds, true)
    pendings := SortObjectsByKey(pendings, false)

    if (reminds.Length > 0) {
        result.display.Push("── 提醒（按时间排序）──")
        result.meta.Push("")
        for item in reminds {
            result.display.Push("○  [" item.label "]   " item.title)
            result.meta.Push(item)
        }
    }

    if (pendings.Length > 0) {
        if (result.display.Length > 0) {
            result.display.Push("")
            result.meta.Push("")
        }
        result.display.Push("── 待办（最新在前）──")
        result.meta.Push("")
        for item in pendings {
            lineText := (item.label != "") ? ("○  [" item.label "]   " item.title) : ("○  " item.title)
            result.display.Push(lineText)
            result.meta.Push(item)
        }
    }

    if (result.doneCount > 0) {
        result.display.Push("")
        result.meta.Push("")
        result.display.Push("（另有已完成 " result.doneCount " 条，打开源文件查看）")
        result.meta.Push("")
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
