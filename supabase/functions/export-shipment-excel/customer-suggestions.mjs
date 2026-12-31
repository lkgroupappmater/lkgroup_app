// Only add ASCII to the original workbook module. The existing source can
// contain CP949 bytes and must never be transcoded through a UTF-8 decoder.
const marker = 'LK_CUSTOMER_SUGGESTIONS_V1';
const reviewMarker = 'LK_RECEIPT_REVIEW_V1';
const literal = s => [...s.matchAll(/[ -~]+|[^ -~]/gu)].map(([c]) =>
  c.charCodeAt(0) < 128 ? '"' + c.replaceAll('"','""') + '"' :
  'ChrW(&H' + c.charCodeAt(0).toString(16).toUpperCase() + ')').join(' & ');

const helpers = `
Private Function LKCSName(ByVal v As String) As String
    v = Replace(Replace(Replace(v, vbTab, ""), ChrW(160), ""), ChrW(&H3000), "")
    LKCSName = LCase$(Replace(Replace(Replace(v, vbCr, ""), vbLf, ""), " ", ""))
End Function

Private Function LKCSPhone(ByVal v As String) As String
    Dim i As Long, ch As String, d As String
    For i = 1 To Len(v)
        ch = Mid$(v, i, 1)
        If ch Like "#" Then d = d & ch
    Next i
    Select Case True
        Case Left$(d, 5) = "00856" And Len(d) >= 13 And Len(d) <= 15
            d = "0" & Mid$(d, 6)
        Case Left$(d, 3) = "856" And Len(d) >= 11 And Len(d) <= 13
            d = "0" & Mid$(d, 4)
        Case Left$(d, 4) = "0082" And Len(d) >= 12 And Len(d) <= 15
            d = "0" & Mid$(d, 5)
        Case Left$(d, 2) = "82" And Len(d) >= 10 And Len(d) <= 13
            d = "0" & Mid$(d, 3)
    End Select
    LKCSPhone = d
End Function

Private Function LKCSDropped(ByVal entered As String, ByVal known As String) As Boolean
    Dim i As Long, pos As Long, gap As Long
    gap = Len(known) - Len(entered)
    If Len(entered) < 6 Or gap < 1 Or gap > 2 Then Exit Function
    For i = 1 To Len(entered)
        pos = InStr(pos + 1, known, Mid$(entered, i, 1), vbBinaryCompare)
        If pos = 0 Then Exit Function
    Next i
    LKCSDropped = True
End Function

Private Function LKCSBucket(ByVal idx As Collection, ByVal k As String) As Collection
    On Error Resume Next
    Set LKCSBucket = idx.Item(k)
    On Error GoTo 0
End Function

Private Sub LKCSIndex(ByVal idx As Collection, ByVal k As String, ByVal i As Long)
    Dim bucket As Collection
    Set bucket = LKCSBucket(idx, k)
    If bucket Is Nothing Then
        Set bucket = New Collection
        idx.Add bucket, k
    End If
    bucket.Add i
End Sub

Private Sub LKCSCheck(ByRef records As Variant, ByVal i As Long, ByRef firstId As String, ByRef caution As Boolean)
    If Len(firstId) = 0 Then firstId = CStr(records(i, 3))
    If firstId <> CStr(records(i, 3)) Or CStr(records(i, 4)) = "1" Then caution = True
End Sub

Private Sub LKCSOption(ByRef csvItems As String, ByVal item As String, ByVal sep As String)
    item = Trim$(item)
    If Len(item) = 0 Or Len(csvItems) + Len(item) + Len(sep) > 255 Then Exit Sub
    If AscW(Left$(item, 1)) >= 0 And AscW(Left$(item, 1)) < 32 Then Exit Sub
    If InStr(item, sep) Or InStr(item, ",") Or InStr(item, ";") Or InStr(item, Chr$(34)) Then Exit Sub
    If InStr(item, vbLf) Or InStr(item, vbCr) Or InStr("=-@", Left$(item, 1)) Then Exit Sub
    If Left$(item, 1) = "+" Then
        If Not (Mid$(item, 2, 1) Like "#") Then Exit Sub
        If item Like "*[!0-9+() /-]*" Then Exit Sub
        ' Literal lists must not start with a formula sign. Preserve other phone tokens.
        item = Mid$(item, 2)
    End If
    If InStr(1, sep & csvItems & sep, sep & item & sep, vbTextCompare) > 0 Then Exit Sub
    If Len(csvItems) > 0 Then csvItems = csvItems & sep
    csvItems = csvItems & item
End Sub

Private Function LKCSList(ByVal cell As Range, ByVal choices As String, ByVal reason As String, ByVal caution As Boolean) As Boolean
    Dim helpTitle As String, ruleType As Long, hasRule As Boolean
    On Error Resume Next
    Err.Clear
    ruleType = cell.Validation.Type
    hasRule = (Err.Number = 0)
    On Error GoTo 0
    On Error GoTo SkipList
    helpTitle = «LK 고객 확인»
    If hasRule Then
        If cell.Validation.InputTitle <> helpTitle Then Exit Function
        cell.Validation.Delete
    End If
    If Len(choices) = 0 Then Exit Function
    If cell.HasFormula Then Exit Function
    If caution Then reason = reason & vbLf & «지불처 구분, 동명이인 또는 공용 번호를 확인하세요.»
    With cell.Validation
        .Add Type:=xlValidateList, Formula1:=choices
        .ShowError = False
        .InputTitle = helpTitle
        .InputMessage = reason & vbLf & «목록에서 선택하거나 직접 입력하세요.»
        .InCellDropdown = True
        .ShowInput = True
    End With
    LKCSList = True
SkipList:
End Function

Private Sub LKCSAddress(ByRef sample As String, ByRef n As Long, ByVal location As String)
    If n >= 8 Then Exit Sub
    If n > 0 Then sample = sample & ", "
    sample = sample & location
    n = n + 1
End Sub

Private Sub LKCSRow(ByVal ws As Worksheet, ByVal r As Long, ByRef records As Variant, ByVal idx As Collection, ByVal sep As String, _
                    ByRef candidateRows As Long, ByRef sample As String, ByRef listed As Long)
    Dim nm As String, keptPrefix As String, raw As String, part As Variant, parts As Variant
    Dim p As String, phones As String, nameList As String, preferred As String, why As String
    Dim i As Variant, j As Variant, k As Long, slash As Long, firstId As String, caution As Boolean
    Dim byName As Collection, byPhone As Collection, others As Collection
    Dim nameAdded As Boolean, phoneAdded As Boolean
    Dim matched As Boolean, hasPair As Boolean, candidate As String, saved As String
    On Error GoTo SkipRow
    If IsError(ws.Cells(r, 5).Value2) Or IsError(ws.Cells(r, 6).Value2) Then GoTo Render
    nm = Trim$(CStr(ws.Cells(r, 5).Value2))
    raw = Trim$(CStr(ws.Cells(r, 6).Value2))
    slash = InStr(Replace(nm, ChrW(&HFF0F), "/"), "/")
    If slash > 0 Then
        Select Case LKCSName(Left$(nm, slash - 1))
            Case «수취인불명», «히수취인불명», «비엔티엔픽업», «시내픽업», «운임따로지불»
                keptPrefix = Left$(nm, slash) & " "
                nm = Trim$(Mid$(nm, slash + 1))
        End Select
    End If
    nm = LKCSName(nm)
    Select Case nm
        Case «수취인불명», «미상», «불명», "unknown"
            GoTo Render
    End Select
    If InStr(nm, "?") Or InStr(nm, "*") Or InStr(nm, ChrW(&HFF1F)) Or InStr(nm, ChrW(&HFF0A)) Then GoTo Render
    Set byName = LKCSBucket(idx, "n" & nm)
    For Each part In Array(",", ";", "|", vbCr, vbLf, ChrW(&HFF0F))
        raw = Replace(raw, CStr(part), "/")
    Next part
    Do While InStr(raw, "//") > 0
        raw = Replace(raw, "//", "/")
    Loop
    ' Split("") is an empty array. Keep one slot for an absent phone.
    If Len(raw) = 0 Then raw = " "
    parts = Split(raw, "/")
    For k = 0 To UBound(parts)
        parts(k) = Trim$(parts(k))
    Next k
    For k = 0 To UBound(parts)
        saved = parts(k)
        If Len(saved) = 0 And UBound(parts) > 0 Then GoTo NextPhone
        p = LKCSPhone(saved)
        matched = False
        Set byPhone = LKCSBucket(idx, "p" & p)
        If Not byPhone Is Nothing Then
            For Each i In byPhone
                If LKCSName(CStr(records(i, 1))) = nm Then matched = True
            Next i
            If matched Then
                hasPair = True
                GoTo NextPhone
            End If
            For Each i In byPhone
                LKCSCheck records, CLng(i), firstId, caution
                LKCSOption nameList, keptPrefix & CStr(records(i, 1)), sep
            Next i
        End If
        If Not byName Is Nothing Then
            For Each i In byName
                LKCSCheck records, CLng(i), firstId, caution
                candidate = LKCSPhone(CStr(records(i, 2)))
                If Len(candidate) >= 8 And Len(candidate) <= 15 Then
                    Set others = LKCSBucket(idx, "p" & candidate)
                    If Not others Is Nothing Then
                        For Each j In others
                            LKCSCheck records, CLng(j), firstId, caution
                        Next j
                    End If
                    For Each part In parts
                        If LKCSPhone(CStr(part)) = candidate Then GoTo NextCandidate
                    Next part
                    parts(k) = CStr(records(i, 2))
                    If LKCSDropped(p, candidate) Then
                        LKCSOption preferred, Join(parts, " / "), sep
                    Else
                        LKCSOption phones, Join(parts, " / "), sep
                    End If
                    parts(k) = saved
                End If
NextCandidate:
            Next i
        End If
NextPhone:
    Next k
Render:
    If hasPair Then nameList = ""
    why = «같은 이름의 등록 번호입니다. 이전 번호나 현지 번호인지 확인하세요.»
    If Len(preferred) > 0 Then
        phones = preferred
        why = «같은 이름의 등록 번호에서 한두 자리가 빠졌을 수 있습니다.»
    End If
    nameAdded = LKCSList(ws.Cells(r, 5), nameList, «같은 번호로 등록된 고객명입니다.», caution)
    phoneAdded = LKCSList(ws.Cells(r, 6), phones, why, caution)
    If nameAdded Or phoneAdded Then candidateRows = candidateRows + 1
    If nameAdded Then LKCSAddress sample, listed, "E" & CStr(r)
    If phoneAdded Then LKCSAddress sample, listed, "F" & CStr(r)
SkipRow:
End Sub

Private Sub LKCustomerSuggestions(ByVal sh As Object, ByVal target As Range)
    Dim changed As Range, area As Range, registry As Worksheet, pastedPhones As Range
    Dim idx As New Collection, registryLast As Long, records As Variant, i As Long, k As String
    Dim candidateRows As Long, sample As String, listed As Long, bulkPaste As Boolean, phoneCell As Range
    Dim oldEvents As Boolean, sep As String, seen(6 To 1005) As Boolean
    On Error GoTo SafeExit
    oldEvents = Application.EnableEvents
    If Not TypeOf sh Is Worksheet Then Exit Sub
    If sh.Name <> «물품 입고 내역» Then Exit Sub
    Set changed = Application.Intersect(target, sh.Range("E6:F1005"))
    If changed Is Nothing Then Exit Sub
    bulkPaste = (target.Areas.Count = 1 And changed.Rows.Count > 1 And target.Column <= 2 And target.Column + target.Columns.Count - 1 >= 13)
    If Not Application.ActiveWindow Is Nothing Then
        If Application.ActiveWindow.SelectedSheets.Count > 1 Then Exit Sub
    End If
    Set registry = Me.Worksheets(«고객 ID»)
    registryLast = registry.Cells(registry.Rows.Count, 7).End(xlUp).Row
    If registryLast < 6 Then Exit Sub
    records = registry.Range("G6:J" & registryLast).Value2
    For i = 1 To UBound(records, 1)
        If IsError(records(i, 1)) Or IsError(records(i, 2)) Or IsError(records(i, 3)) Or IsError(records(i, 4)) Then GoTo NextRecord
        If Len(Trim$(CStr(records(i, 3)))) = 0 Then GoTo NextRecord
        k = LKCSName(CStr(records(i, 1)))
        If Len(k) = 0 Or Len(k) > 240 Then GoTo NextRecord
        LKCSIndex idx, "n" & k, i
        k = LKCSPhone(CStr(records(i, 2)))
        If Len(k) >= 8 And Len(k) <= 15 Then LKCSIndex idx, "p" & k, i
NextRecord:
    Next i
    sep = Application.International(xlListSeparator)
    Application.EnableEvents = False
    ' A block paste can replace both input validation and the phone text format.
    ' No assignment to Value or Formula: an already-truncated number stays manual.
    Set pastedPhones = Application.Intersect(changed, sh.Range("F6:F1005"))
    If Not pastedPhones Is Nothing Then
        On Error Resume Next
        If IsNull(pastedPhones.NumberFormat) Then
            For Each phoneCell In pastedPhones.Cells
                If phoneCell.NumberFormat = "General" And Not phoneCell.HasFormula Then phoneCell.NumberFormat = "@"
            Next phoneCell
        ElseIf pastedPhones.NumberFormat = "General" And Not pastedPhones.HasFormula Then
            pastedPhones.NumberFormat = "@"
        End If
        On Error GoTo SafeExit
    End If
    For Each area In changed.Areas
        For i = area.Row To area.Row + area.Rows.Count - 1
            If Not seen(i) Then
                seen(i) = True
                LKCSRow sh, i, records, idx, sep, candidateRows, sample, listed
            End If
        Next i
    Next area
    If bulkPaste And candidateRows > 0 And Application.Interactive And Application.DisplayAlerts Then
        Application.EnableEvents = oldEvents
        MsgBox «추천이 있는 행 » & CStr(candidateRows) & «개  » & sample & vbLf & _
            «셀 클릭 후 ▼로 선택하거나 직접 수정하세요. 접수일은 Q열입니다.», vbInformation, «LK 고객 확인»
        Exit Sub
    End If
SafeExit:
    Application.EnableEvents = oldEvents
End Sub
`.replace(/«([^»]+)»/g, (_,s) => literal(s)).replace(/\n/g, '\r\n');

// Upgrade workbooks that already contain the original suggestion module. Keep
// the original CP949 bytes and all existing Workbook_SheetChange handlers.
function addReviewCapture(source) {
  const anchor=/^(    phoneAdded = LKCSList\(ws\.Cells\(r, 6\), phones, why, caution\))[ \t]*\r?$/m;
  if(!anchor.test(source))throw Error('Cannot locate the customer suggestion decision.');
  const capture=[
    '    \' '+reviewMarker,
    '    If Not IsError(ws.Cells(r, 5).Value2) And Not IsError(ws.Cells(r, 6).Value2) Then',
    '        Dim snapshot As String',
    '        snapshot = Len(CStr(ws.Cells(r, 5).Value2)) & "|" & CStr(ws.Cells(r, 5).Value2) & "|" & CStr(ws.Cells(r, 6).Value2)',
    '        If Len(nameList) > 0 Or Len(phones) > 0 Then',
    '            snapshot = "Y" & snapshot',
    '        ElseIf Len(nm) > 0 Or Len(Trim$(raw)) > 0 Then',
    '            snapshot = "N" & snapshot',
    '        Else',
    '            snapshot = ""',
    '        End If',
    '        If CStr(ws.Cells(r, 68).Value2) <> snapshot Then ws.Cells(r, 68).Value2 = snapshot',
    '    End If',
  ].join('\r\n');
  const pasted='    Set registry = Me.Worksheets(';
  const start=source.indexOf(pasted,source.indexOf('Private Sub LKCustomerSuggestions('));
  if(start<0)throw Error('Cannot locate the receipt paste handler.');
  // Ordinary Excel paste can shrink a CF rule's AppliesTo in B:M. A6 is
  // outside the operator's paste range and retains references to our rules.
  const restore=[
    'Private Sub LKCSRestoreFills(ByVal sh As Worksheet)',
    '    Dim rule As Object, area As Range, last As Long',
    '    On Error GoTo Done',
    '    last = sh.Cells(sh.Rows.Count, 66).End(xlUp).Row',
    '    If last < 6 Then Exit Sub',
    '    Set area = sh.Range("A6:BM" & last)',
    '    For Each rule In sh.Range("A6").FormatConditions',
    '        If rule.Type = xlExpression Then',
    '            If InStr(1, rule.Formula1, "LKBoxReview", vbBinaryCompare) > 0 Then',
    '                If rule.AppliesTo.Address <> area.Address Then',
    '                    rule.ModifyAppliesToRange area',
        '                End If',
    '            End If',
    '        End If',
    '    Next rule',
    'Done:',
    'End Sub',
  ].join('\r\n');
  source=source.slice(0,start)+'    If target.CountLarge > 1 Then LKCSRestoreFills sh\r\n'+source.slice(start);
  return source.replace(anchor,(_,line)=>line+'\r\n'+capture+'\r')+'\r\n'+restore+'\r\n';
}

export function bindCustomerSuggestions(bytes) {
  let source = Array.from(bytes, b => String.fromCharCode(b)).join('');
  if (source.includes(reviewMarker) || /^\s*'\s*LK_RECEIPT_REVIEW_V2\s*$/m.test(source)) return null;
  if (source.includes(marker)) return Uint8Array.from(addReviewCapture(source), c=>c.charCodeAt(0));
  const event = /^[ \t]*(?:(?:Private|Public)\s+)?Sub\s+Workbook_SheetChange\s*\(/gim;
  const matches = [...source.matchAll(event)];
  if (!matches.length) {
    source += '\r\nPrivate Sub Workbook_SheetChange(ByVal Sh As Object, ByVal Target As Range)\r\n    LKCustomerSuggestions Sh, Target\r\nEnd Sub\r\n';
  } else {
    const start = matches[0].index + matches[0][0].length;
    const args = source.slice(start).match(/^\s*(?:ByVal\s+)?(\w+)\s+As\s+Object\s*,\s*(?:ByVal\s+)?(\w+)\s+As\s+(?:Excel\.)?Range\s*\)[ \t]*(?:'[^\r\n]*)?\r?\n/i);
    if (matches.length !== 1 || !args) throw Error('Unrecognized Workbook_SheetChange event');
    const at = start + args[0].length;
    source = source.slice(0, at) + '    LKCustomerSuggestions ' + args[1] + ', ' + args[2] + '\r\n' + source.slice(at);
  }
  return Uint8Array.from(addReviewCapture(source + "\r\n' " + marker + "\r\n" + helpers), c => c.charCodeAt(0));
}
