Private Function LKPHost(ByVal createIt As Boolean) As Worksheet
    Dim host As Worksheet, active As Object, book As Workbook
    On Error Resume Next
    Set host = Me.Worksheets("_LK_ReceiptChoices_V4")
    On Error GoTo Failed
    If host Is Nothing And createIt Then
        If Me.ProtectStructure Then Exit Function
        Set book = Application.ActiveWorkbook
        Set active = Application.ActiveSheet
        Set host = Me.Worksheets.Add(After:=Me.Sheets(Me.Sheets.Count))
        host.Name = "_LK_ReceiptChoices_V4"
        host.Range("A1").Value2 = "LK_PARTIAL_RECIPIENT_V4"
        host.Visible = xlSheetVeryHidden
        If Not book Is Nothing Then book.Activate
        If Not active Is Nothing Then active.Activate
    End If
    If host Is Nothing Then Exit Function
    If CStr(host.Range("A1").Value2) = "LK_PARTIAL_RECIPIENT_V4" Then Set LKPHost = host
Failed:
End Function

Private Function LKPOwnTitle() As String
    LKPOwnTitle = "LK 고객 확인"
End Function

Private Function LKPCanWrite(ByVal c As Range) As Boolean
    Dim t As Long
    If c.HasFormula Then Exit Function
    If c.Parent.ProtectContents And c.Locked Then Exit Function
    On Error Resume Next
    Err.Clear: t = c.Validation.Type
    If Err.Number <> 0 Then
        LKPCanWrite = True
    Else
        LKPCanWrite = (c.Validation.InputTitle = LKPOwnTitle())
    End If
    On Error GoTo 0
End Function

Private Function LKPRef(ByVal r As Long, ByVal count As Long, ByVal host As Worksheet) As String
    LKPRef = "=INDIRECT(" & Chr$(34) & "'" & host.Name & "'!" & host.Cells(r, 4).Resize(1, count).Address & Chr$(34) & ")"
End Function

Private Function LKPBind(ByVal c As Range, ByVal f As String) As Boolean
    If Not LKPCanWrite(c) Then Exit Function
    On Error Resume Next
    c.Validation.Delete
    On Error GoTo Failed
    With c.Validation
        .Add Type:=xlValidateList, Formula1:=f
        .ShowError = False
        .InputTitle = LKPOwnTitle()
        .InputMessage = "등록 이름·연락처·고객 번호를 확인하고 선택하세요. 이름만 제안된 항목은 전화번호가 유지됩니다."
        .ShowInput = True
        .InCellDropdown = True
    End With
    LKPBind = True
Failed:
End Function

Private Sub LKPClearStored(ByVal r As Long)
    Dim host As Worksheet, n As Long
    Set host = LKPHost(False)
    If host Is Nothing Then Exit Sub
    If Not IsNumeric(host.Cells(r, 3).Value2) Then Exit Sub
    n = CLng(host.Cells(r, 3).Value2)
    If n >= 1 And n <= host.Columns.Count - 3 Then host.Cells(r, 1).Resize(1, n + 3).ClearContents
End Sub

Private Function LKPPresent(ByVal ws As Worksheet, ByVal r As Long, ByVal choices As Collection, ByVal enteredName As String, ByVal enteredPhone As String) As Boolean
    Dim host As Worksheet, opts() As Variant, i As Long, pair As Variant, f As String, okE As Boolean, okF As Boolean
    If choices.Count = 0 Then Exit Function
    Set host = LKPHost(True)
    If host Is Nothing Then Exit Function
    If choices.Count > host.Columns.Count - 3 Then Exit Function
    LKPClearStored r
    ReDim opts(1 To 1, 1 To choices.Count + 3)
    opts(1, 1) = "v" & enteredName: opts(1, 2) = "v" & enteredPhone: opts(1, 3) = CStr(choices.Count)
    For i = 1 To choices.Count
        pair = choices(i)
        opts(1, 3 + i) = CStr(pair(2))
    Next i
    With host.Cells(r, 1).Resize(1, choices.Count + 3)
        .NumberFormat = "@"
        .Value2 = opts
    End With
    f = LKPRef(r, choices.Count, host)
    okE = LKPBind(ws.Cells(r, 5), f)
    okF = LKPBind(ws.Cells(r, 6), f)
    LKPPresent = okE Or okF
End Function

Private Function LKPHandleRow(ByVal ws As Worksheet, ByVal r As Long, ByRef records As Variant, ByVal idx As Collection, _
                         ByVal enteredName As String, ByVal enteredPhone As String, ByRef snapshot As String, _
                         ByRef candidateRows As Long, ByRef sample As String, ByRef listed As Long) As Boolean
    Dim byName As Collection, byPhone As Collection, exactId As String, i As Variant, ambiguous As Boolean
    Dim exactRow As Long, partial As Boolean, names As String, phone As String, prefix As String, reg As Worksheet, choices As Collection, presented As Boolean
    names = LKPInputName(enteredName, prefix): phone = LKPPhone(enteredPhone)
    partial = (Len(names) = 0 Or Len(phone) = 0 Or InStr(phone, "?") > 0)
    Set byName = LKCSBucket(idx, "n" & LKCSName(enteredName))
    Set byPhone = LKCSBucket(idx, "p" & LKCSPhone(enteredPhone))
    If Not partial Then
        If Not byName Is Nothing Then
            For Each i In byName
                If LKCSPhone(CStr(records(i, 2))) = LKCSPhone(enteredPhone) Then
                    If Len(exactId) = 0 Then exactId = CStr(records(i, 3)): exactRow = CLng(i)
                    If CStr(records(i, 3)) <> exactId Then ambiguous = True
                End If
            Next i
        End If
        If Len(exactId) > 0 And Not ambiguous Then
            If mLPCache Is Nothing Then LKPPrepare records, Me.Worksheets("고객 ID")
            ambiguous = LKPCollision(records, exactRow)
            If Not ambiguous Then Exit Function
        End If
        If Not byName Is Nothing Then partial = (byName.Count > 1)
        If Not byPhone Is Nothing Then partial = partial Or (byPhone.Count > 1)
        partial = partial Or ambiguous
        If Not partial Then Exit Function
    End If
    Set reg = Me.Worksheets("고객 ID")
    Set choices = LKPCandidates(records, reg, enteredName, enteredPhone)
    If choices.Count = 0 Then Exit Function
    presented = LKPPresent(ws, r, choices, enteredName, enteredPhone)
    snapshot = "Y" & CStr(Len(enteredName)) & "|" & enteredName & "|" & enteredPhone
    If presented Then
        candidateRows = candidateRows + 1
        LKCSAddress sample, listed, "E/F" & CStr(r)
    End If
    LKPHandleRow = True
End Function

Private Function LKPAccept(ByVal sh As Object, ByVal target As Range) As Boolean
    Dim host As Worksheet, records As Variant, registry As Worksheet, choices As Collection, entry As Variant
    Dim originalName As String, originalPhone As String, selected As String, prefix As String, unused As String
    Dim r As Long, n As Long, i As Long, last As Long, pos As Long, oldEvents As Boolean, guarded As Boolean
    Dim ok As Boolean, matching As Boolean, out(1 To 1, 1 To 2) As Variant, mode As String
    On Error GoTo Finish
    If Not TypeOf sh Is Worksheet Then Exit Function
    If sh.Name <> "물품 입고 내역" Then Exit Function
    If target.CountLarge <> 1 Then Exit Function
    If target.Column <> 5 And target.Column <> 6 Then Exit Function
    r = target.Row
    If r < 6 Or r > 1005 Then Exit Function
    If IsError(target.Value2) Then Exit Function
    selected = CStr(target.Value2)
    If Left$(selected, 4) <> "[고객 " Then Exit Function
    If Not LKCSUngrouped() Then Exit Function
    Set host = LKPHost(False)
    If host Is Nothing Then Exit Function
    n = CLng(host.Cells(r, 3).Value2)
    If n < 1 Or n > host.Columns.Count - 3 Then Exit Function
    If target.Validation.InputTitle <> LKPOwnTitle() Then Exit Function
    If StrComp(target.Validation.Formula1, LKPRef(r, n, host), vbTextCompare) <> 0 Then Exit Function
    For i = 1 To n
        If CStr(host.Cells(r, i + 3).Value2) = selected Then ok = True: Exit For
    Next i
    If Not ok Then Exit Function
    If Left$(CStr(host.Cells(r, 1).Value2), 1) <> "v" Or Left$(CStr(host.Cells(r, 2).Value2), 1) <> "v" Then Exit Function
    originalName = Mid$(CStr(host.Cells(r, 1).Value2), 2): originalPhone = Mid$(CStr(host.Cells(r, 2).Value2), 2)
    oldEvents = Application.EnableEvents: guarded = True: Application.EnableEvents = False
    LKPAccept = True
    ' First restore the field Excel replaced with a dropdown label, even if the registry changed.
    If target.Column = 6 Then
        target.NumberFormat = "@": target.Value2 = originalPhone
        matching = (CStr(sh.Cells(r, 5).Value2) = originalName)
    Else
        If Left$(originalName, 1) Like "[=+@-]" Then
            target.Value2 = "'" & originalName
        Else
            target.Value2 = originalName
        End If
        matching = (CStr(sh.Cells(r, 6).Value2) = originalPhone)
    End If
    If Not matching Then GoTo Refresh
    If Not LKPCanWrite(sh.Cells(r, 5)) Or Not LKPCanWrite(sh.Cells(r, 6)) Then GoTo Refresh
    Set registry = Me.Worksheets("고객 ID")
    last = registry.Cells(registry.Rows.Count, 7).End(xlUp).Row
    If last < 6 Then GoTo Refresh
    records = registry.Range("G6:J" & last).Value2
    Set mLPCache = Nothing
    Set choices = LKPCandidates(records, registry, originalName, originalPhone)
    For Each entry In choices
        If selected = CStr(entry(2)) Then
            pos = CLng(entry(0)): mode = CStr(entry(1))
            If mode = "C" Then GoTo Refresh
            unused = LKPInputName(originalName, prefix)
            out(1, 1) = prefix & CStr(records(pos, 1))
            If Left$(CStr(out(1, 1)), 1) Like "[=+@-]" Then GoTo Refresh
            If mode = "N" Then
                sh.Cells(r, 5).Value2 = out(1, 1)
            Else
                sh.Cells(r, 6).NumberFormat = "@"
                out(1, 2) = CStr(records(pos, 2))
                sh.Cells(r, 5).Resize(1, 2).Value2 = out
            End If
            Exit For
        End If
    Next entry
Refresh:
    LKCustomerSuggestions sh, target
Finish:
    If guarded Then Application.EnableEvents = oldEvents
End Function
