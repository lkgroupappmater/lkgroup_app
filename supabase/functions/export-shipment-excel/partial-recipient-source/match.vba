' LK_PARTIAL_RECIPIENT_V4
Private Function LKPUnknown(ByVal raw As String) As Boolean
    Dim k As String
    k = LKCSName(raw)
    k = Replace(Replace(Replace(Replace(k, "？", "?"), "＊", "*"), "?", ""), "*", "")
    Select Case k
        Case "", "-", "미상", "불명", "수취인불명", "unknown", "none", "n/a", "na"
            LKPUnknown = True
    End Select
End Function

Private Function LKPAlias(ByVal raw As String) As String
    Dim k As String, suffix As Variant
    k = LKCSName(raw)
    If LKPUnknown(k) Then Exit Function
    For Each suffix In Array("대표님", "사장님", "선생님", "대표", "사장", "님")
        If Len(k) >= Len(suffix) + 2 Then
            If Right$(k, Len(suffix)) = suffix Then k = Left$(k, Len(k) - Len(suffix)): Exit For
        End If
    Next suffix
    LKPAlias = k
End Function

Private Function LKPAliases(ByVal raw As String) As String
    Dim s As String, piece As Variant, token As String
    s = Replace(Replace(Replace(Replace(Replace(raw, "／", "/"), "（", "("), "）", ")"), "(", "/"), ")", "/")
    LKPAliases = "|"
    For Each piece In Split(s, "/")
        token = LKPAlias(CStr(piece))
        If Len(token) > 1 And InStr(token, "|") = 0 Then
            If InStr(LKPAliases, "|" & token & "|") = 0 Then LKPAliases = LKPAliases & token & "|"
        End If
    Next piece
End Function

Private Function LKPInputName(ByVal raw As String, ByRef prefix As String) As String
    Dim s As String, cut As Long
    s = Replace(raw, "／", "/")
    cut = InStr(s, "/")
    If cut Then
        Select Case LKCSName(Left$(s, cut - 1))
            Case "수취인불명", "히수취인불명", "비엔티엔픽업", "시내픽업", "운임따로지불"
                prefix = Left$(s, cut) & " "
                s = Mid$(s, cut + 1)
        End Select
    End If
    LKPInputName = LKPAlias(s)
End Function

Private Function LKPPhone(ByVal raw As String) As String
    Dim s As String, ch As String, i As Long, u As Long
    raw = Replace(Replace(raw, "？", "?"), "＊", "*")
    For i = 1 To Len(raw)
        ch = Mid$(raw, i, 1)
        u = AscW(ch) And &HFFFF&
        If u >= 65296 And u <= 65305 Then ch = Chr$(48 + u - 65296)
        Select Case ch
            Case "0" To "9": s = s & ch
            Case "*", "?": s = s & "?"
            Case "+", "-", "(", ")", " ", ".", "　", vbTab, ChrW(160)
            Case Else: Exit Function
        End Select
    Next i
    If Left$(s, 5) = "00856" Then s = Mid$(s, 6)
    If Left$(s, 3) = "856" And Len(s) >= 11 Then s = Mid$(s, 4)
    If Left$(s, 4) = "0082" Then s = "0" & Mid$(s, 5)
    If Left$(s, 2) = "82" And Len(s) >= 10 Then s = "0" & Mid$(s, 3)
    If Left$(s, 3) = "020" And Len(s) >= 10 Then s = Mid$(s, 2)
    If Len(s) >= 8 And Len(s) <= 15 Then LKPPhone = s
End Function

Private Function LKPOnePhone(ByVal a As String, ByVal b As String) As Boolean
    Dim i As Long, j As Long, first As Long, second As Long, misses As Long, tmp As String
    If Len(a) < 8 Or Len(b) < 8 Or Abs(Len(a) - Len(b)) > 1 Then Exit Function
    If Len(a) = Len(b) Then
        For i = 1 To Len(a)
            If Mid$(a, i, 1) <> Mid$(b, i, 1) Then
                misses = misses + 1
                If misses = 1 Then first = i Else second = i
                If misses > 2 Then Exit Function
            End If
        Next i
        If misses = 1 Then LKPOnePhone = True
        If misses = 2 And second = first + 1 Then LKPOnePhone = (Mid$(a, first, 1) = Mid$(b, second, 1) And Mid$(a, second, 1) = Mid$(b, first, 1))
    Else
        If Len(a) < Len(b) Then tmp = a: a = b: b = tmp
        i = 1: j = 1
        Do While i <= Len(a) And j <= Len(b)
            If Mid$(a, i, 1) = Mid$(b, j, 1) Then
                j = j + 1
            Else
                misses = misses + 1
                If misses > 1 Then Exit Function
            End If
            i = i + 1
        Loop
        LKPOnePhone = True
    End If
End Function

Private Function LKPNearName(ByVal name As String, ByVal aliases As String, ByRef matchedAlias As String) As Boolean
    Dim n As Variant, i As Long, misses As Long, u As Long
    If Len(name) < 3 Or Len(name) > 4 Then Exit Function
    For i = 1 To Len(name)
        u = AscW(Mid$(name, i, 1)) And &HFFFF&
        If u < 44032 Or u > 55203 Then Exit Function
    Next i
    For Each n In Split(aliases, "|")
        If Len(n) = Len(name) And Left$(n, 1) = Left$(name, 1) Then
            misses = 0
            For i = 2 To Len(name)
                u = AscW(Mid$(n, i, 1)) And &HFFFF&
                If u < 44032 Or u > 55203 Then misses = 5: Exit For
                If Mid$(n, i, 1) <> Mid$(name, i, 1) Then misses = misses + 1
            Next i
            If misses = 1 Then matchedAlias = CStr(n): LKPNearName = True: Exit Function
        End If
    Next n
End Function

Private Sub LKPFact(ByRef facts As Variant, ByRef used As Long, ByVal position As Long, ByVal n As String, ByVal p As String)
    Dim aliases As String, phone As String
    aliases = LKPAliases(n): phone = LKPPhone(p)
    If InStr(phone, "?") > 0 Then phone = ""
    If aliases = "|" And Len(phone) = 0 Then Exit Sub
    used = used + 1
    facts(used, 1) = position: facts(used, 2) = aliases: facts(used, 3) = phone
End Sub

Private Sub LKPPrepare(ByRef records As Variant, ByVal registry As Worksheet)
    Dim evidence As Variant, last As Long, k As String, i As Long, pos As Long, ids As New Collection, pair As String
    last = registry.Cells(registry.Rows.Count, 4).End(xlUp).Row
    If last < 6 Then last = 6
    evidence = registry.Range("A6:E" & last).Value2
    ReDim mLPFacts(1 To UBound(records, 1) + UBound(evidence, 1), 1 To 3)
    Set mLPCache = New Collection: Set mLPCollisions = New Collection
    Dim firstIds As New Collection, prior As String, keyRows As New Collection, storedKey As String, kValues As Variant, verified As Boolean
    kValues = registry.Range("K6:L" & (UBound(records, 1) + 5)).Value2
    Set mLPVerified = New Collection
    mLPCount = 0
    For i = 1 To UBound(records, 1)
        If Not IsError(records(i, 1)) And Not IsError(records(i, 2)) And Not IsError(records(i, 3)) Then
            k = CStr(records(i, 3))
            If Len(k) > 0 And Len(CStr(records(i, 1))) > 0 Then
                On Error Resume Next
                ids.Add i, "i" & k
                On Error GoTo 0
                LKPFact mLPFacts, mLPCount, i, CStr(records(i, 1)), CStr(records(i, 2))
                pair = "k" & LKCSName(CStr(records(i, 1))) & "|" & LKCSPhone(CStr(records(i, 2)))
                If Len(pair) < 250 Then
                    prior = ""
                    On Error Resume Next
                    prior = CStr(firstIds(pair))
                    If Len(prior) = 0 Then firstIds.Add k, pair
                    If Len(prior) > 0 And prior <> k Then mLPCollisions.Add True, pair
                    On Error GoTo 0
                End If
            End If
        End If
    Next i
    For i = 1 To UBound(evidence, 1)
        If Not IsError(evidence(i, 2)) And Not IsError(evidence(i, 3)) And Not IsError(evidence(i, 4)) Then
            pos = 0
            On Error Resume Next
            pos = CLng(ids("i" & CStr(evidence(i, 4))))
            On Error GoTo 0
            If pos > 0 Then LKPFact mLPFacts, mLPCount, pos, CStr(evidence(i, 2)), CStr(evidence(i, 3))
            If Not IsError(evidence(i, 1)) Then
                storedKey = "m" & CStr(evidence(i, 1))
                If Len(storedKey) > 1 And Len(storedKey) < 250 Then
                    prior = ""
                    On Error Resume Next
                    prior = CStr(keyRows(storedKey))
                    If Len(prior) = 0 Then
                        keyRows.Add CStr(evidence(i, 4)), storedKey
                    Else
                        keyRows.Remove storedKey
                        keyRows.Add "#", storedKey
                    End If
                    On Error GoTo 0
                End If
            End If
        End If
    Next i
    For i = 1 To UBound(records, 1)
        If Not IsError(kValues(i, 1)) And Not IsError(kValues(i, 2)) And Not IsError(records(i, 3)) Then
            verified = False
            storedKey = "m" & CStr(kValues(i, 1)) & "|" & CStr(kValues(i, 2))
            On Error Resume Next
            verified = (CStr(keyRows(storedKey)) = CStr(records(i, 3)))
            If verified Then mLPVerified.Add True, "r" & CStr(i)
            On Error GoTo 0
        End If
    Next i
End Sub

Private Function LKPCollision(ByRef records As Variant, ByVal pos As Long) As Boolean
    Dim k As String, verified As Boolean
    On Error Resume Next
    verified = CBool(mLPVerified("r" & CStr(pos)))
    On Error GoTo 0
    If Not verified Then LKPCollision = True: Exit Function
    k = "k" & LKCSName(CStr(records(pos, 1))) & "|" & LKCSPhone(CStr(records(pos, 2)))
    If Len(k) >= 250 Then LKPCollision = True: Exit Function
    On Error Resume Next
    LKPCollision = CBool(mLPCollisions(k))
End Function

Private Function LKPCandidates(ByRef records As Variant, ByVal registry As Worksheet, ByVal enteredName As String, ByVal enteredPhone As String) As Collection
    Dim cached As Collection, answer As New Collection, names() As Long, phones() As Long, ranks() As Long
    Dim key As String, n As String, p As String, aliasSet As String, candidate As String, prefix As String
    Dim nearAliases() As String, witness As String
    Dim i As Long, pos As Long, tier As Long, fixed As Long, masked As Boolean, phoneMatches As Long
    Dim reason As String, mode As String, ident As String, rowKey As String
    n = LKPInputName(enteredName, prefix): p = LKPPhone(enteredPhone)
    masked = (InStr(p, "?") > 0): fixed = Len(Replace(p, "?", ""))
    If Len(n) = 0 And fixed < 6 Then Set LKPCandidates = answer: Exit Function
    If mLPCache Is Nothing Then LKPPrepare records, registry
    key = "k" & Len(n) & ":" & n & "|" & p
    If Len(key) < 250 Then
        On Error Resume Next
        Set cached = mLPCache(key)
        On Error GoTo 0
        If Not cached Is Nothing Then Set LKPCandidates = cached: Exit Function
    End If
    ReDim names(1 To UBound(records, 1)): ReDim phones(1 To UBound(records, 1)): ReDim ranks(1 To UBound(records, 1))
    ReDim nearAliases(1 To UBound(records, 1))
    For i = 1 To mLPCount
        pos = mLPFacts(i, 1): aliasSet = mLPFacts(i, 2): candidate = mLPFacts(i, 3)
        If Len(n) > 1 And names(pos) < 2 Then
            If InStr(1, aliasSet, "|" & n & "|", vbTextCompare) > 0 Or LKCSName(CStr(records(pos, 1))) = LKCSName(enteredName) Then
                names(pos) = 2
            ElseIf (masked Or fixed = 0) And names(pos) = 0 Then
                If LKPNearName(n, aliasSet, witness) Then names(pos) = 1: nearAliases(pos) = witness
            End If
        End If
        If Len(candidate) > 0 And fixed >= 6 Then
            If masked Then
                If Len(p) = Len(candidate) And candidate Like p Then phones(pos) = 2
            ElseIf candidate = p Then
                phones(pos) = 3
            ElseIf Len(n) = 0 And phones(pos) = 0 Then
                If LKPOnePhone(p, candidate) Then phones(pos) = 1
            End If
        End If
    Next i
    For i = 1 To UBound(ranks)
        If phones(i) > 0 Then phoneMatches = phoneMatches + 1
        If names(i) = 2 And phones(i) >= 2 Then
            ranks(i) = 5
        ElseIf names(i) = 1 And phones(i) >= 2 Then
            ranks(i) = 4
        ElseIf names(i) = 2 Then
            ranks(i) = 3
        ElseIf Len(n) = 0 And phones(i) > 0 Then
            ranks(i) = IIf(phones(i) >= 2, 4, 2)
        ElseIf names(i) = 1 And (masked Or fixed = 0) Then
            ranks(i) = 1
        End If
    Next i
    For tier = 5 To 1 Step -1
      For i = 1 To UBound(ranks)
        If ranks(i) = tier Then
          If Not (Len(n) = 0 And masked And phoneMatches > 5) Then
            mode = "P"
            If tier = 5 Then reason = "이름·번호 일치"
            If tier = 4 Then reason = IIf(names(i) = 1, "이름 유사·번호 일치", "등록 번호 일치")
            If phones(i) >= 2 And Len(p) Then
                candidate = LKPPhone(CStr(records(i, 2)))
                If Not (candidate Like p) Then reason = reason & "·번호는 별칭 이력"
            End If
            If tier = 3 Then reason = IIf(masked And fixed > 0, "이름 일치·번호 불일치", "이름 일치")
            If tier = 2 Then reason = "번호 한 자리 차이·확인 필요"
            If tier = 1 Then reason = IIf(fixed = 0, "이름만 제안·번호 근거 없음", "이름만 제안·번호 불일치") & " (" & nearAliases(i) & ")": mode = "N"
            If Len(LKPPhone(CStr(records(i, 2)))) = 0 Or InStr(LKPPhone(CStr(records(i, 2))), "?") > 0 Then mode = "N": reason = reason & "·등록 연락처 확인"
            If LKPCollision(records, i) Then
                If mode <> "N" Then mode = "C"
                reason = reason & "·같은 이름/번호, 지불처 수동 확인"
            End If
            ident = CStr(records(i, 3))
            rowKey = "[고객 " & ident & "] " & CStr(records(i, 1)) & " | " & CStr(records(i, 2)) & " [" & reason & "]"
            answer.Add Array(i, mode, rowKey)
          End If
        End If
      Next i
    Next tier
    If Len(key) < 250 Then mLPCache.Add answer, key
    Set LKPCandidates = answer
End Function
