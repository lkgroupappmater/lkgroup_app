Private Function LKUidPos(ByVal ident As Variant) As Long
    If IsError(ident) Then Exit Function
    On Error Resume Next
    LKUidPos = CLng(mLUIds("i" & CStr(ident)))
End Function

Private Function LKUPhones(ByVal value As String) As Variant
    Dim sep As Variant
    For Each sep In Array(",", ";", "|", vbCr, vbLf, "／")
        value = Replace(value, CStr(sep), "/")
    Next sep
    If Len(value) = 0 Then value = " "
    LKUPhones = Split(value, "/")
End Function

Private Function LKUPhoneInfo(ByVal raw As String, ByRef normalized As String, ByRef masked As Boolean) As Long
    Dim token As Variant, digitKey As String, fixed As Long
    normalized = "": masked = False
    For Each token In LKUPhones(raw)
        digitKey = LKPPhone(Trim$(CStr(token)))
        If Len(digitKey) > 0 Then
            normalized = normalized & "|" & digitKey
            fixed = Len(Replace(digitKey, "?", ""))
            If fixed > LKUPhoneInfo Then LKUPhoneInfo = fixed
            If InStr(digitKey, "?") > 0 Then masked = True
        End If
    Next token
End Function

Private Function LKURegisteredPhones(ByVal raw As String, ByRef hasMask As Boolean) As String
    Dim token As Variant, phone As String
    For Each token In LKUPhones(raw)
        phone = LKPPhone(Trim$(CStr(token)))
        If InStr(phone, "?") > 0 Then
            hasMask = True
        ElseIf Len(phone) > 0 Then
            LKURegisteredPhones = LKURegisteredPhones & phone & "|"
        End If
    Next token
End Function

Private Function LKUCurrentMatch(ByVal registered As String, ByRef parts As Variant) As Boolean
    Dim candidate As Variant, part As Variant, raw As String
    For Each candidate In Split(registered, "|")
        If Len(candidate) > 0 Then
            For Each part In parts
                raw = CStr(part)
                If Len(raw) = Len(candidate) And Len(Replace(raw, "?", "")) >= 6 Then
                    If CStr(candidate) Like raw Then LKUCurrentMatch = True: Exit Function
                End If
            Next part
        End If
    Next candidate
End Function

Private Function LKUExactKey(ByVal nm As String, ByVal raw As String) As String
    ' Match BA/BB, including the joined digits of a multi-phone registry string.
    Dim ch As Variant, cleanName As String
    For Each ch In Array(" ", "-", "(", ")", "+", "/", ".", ",", ";", "|", "'", ChrW(160), vbTab, vbLf, vbCr)
        raw = Replace(raw, CStr(ch), "")
    Next ch
    If Len(raw) > 0 And Not (raw Like "*[!0-9]*") Then raw = LKCSPhone(raw)
    cleanName = LCase$(nm)
    For Each ch In Array(" ", ChrW(160), vbTab, vbLf, vbCr)
        cleanName = Replace(cleanName, CStr(ch), "")
    Next ch
    LKUExactKey = "m" & cleanName & "|p" & raw
End Function

Private Function LKUOwner(ByVal key As String) As String
    On Error Resume Next
    LKUOwner = CStr(mLUOwners(key))
End Function

Private Sub LKPPrepare(ByRef records As Variant, ByVal registry As Worksheet)
    Dim evidence As Variant, last As Long, pos As Long, i As Long, key As String, ident As String
    Set mLPCache = New Collection
    Set mLUIds = New Collection
    Set mLUOwners = New Collection
    mLUCanon = Empty: Erase mLUEligible: Erase mLUPhones: Erase mLUMasked
    mLPCount = 0
    If CStr(registry.Range("O5").Value2) <> "원장 고객 번호" Then Exit Sub
    last = registry.Cells(registry.Rows.Count, 15).End(xlUp).Row
    If last < 6 Then Exit Sub
    mLUCanon = registry.Range("O6:Q" & last).Value2
    ReDim mLUEligible(1 To UBound(mLUCanon, 1))
    ReDim mLUPhones(1 To UBound(mLUCanon, 1)): ReDim mLUMasked(1 To UBound(mLUCanon, 1))
    For i = 1 To UBound(mLUCanon, 1)
        If Not IsError(mLUCanon(i, 1)) And Not IsError(mLUCanon(i, 2)) And Not IsError(mLUCanon(i, 3)) Then
            ident = CStr(mLUCanon(i, 1))
            mLUPhones(i) = LKURegisteredPhones(CStr(mLUCanon(i, 3)), mLUMasked(i))
            If Len(ident) > 0 And Len(Trim$(CStr(mLUCanon(i, 2)))) > 0 Then mLUIds.Add i, "i" & ident
        End If
    Next i
    last = registry.Cells(registry.Rows.Count, 1).End(xlUp).Row
    If last < 6 Then Exit Sub
    evidence = registry.Range("A6:E" & last).Value2
    ReDim mLPFacts(1 To UBound(records, 1) + UBound(evidence, 1) + UBound(mLUCanon, 1), 1 To 3)
    ' G:J contains individually valid, current contact tokens. It defines eligibility.
    For i = 1 To UBound(records, 1)
        pos = LKUidPos(records(i, 3))
        If pos > 0 And Not IsError(records(i, 1)) And Not IsError(records(i, 2)) Then
            mLUEligible(pos) = True
            LKPFact mLPFacts, mLPCount, pos, CStr(records(i, 1)), CStr(records(i, 2))
        End If
    Next i
    For pos = 1 To UBound(mLUCanon, 1)
        If mLUEligible(pos) Then LKPFact mLPFacts, mLPCount, pos, CStr(mLUCanon(pos, 2)), CStr(mLUCanon(pos, 3))
    Next pos
    ' Historical pairs are searchable evidence; A:E is also the exact ID resolver in BC.
    For i = 1 To UBound(evidence, 1)
        If Not IsError(evidence(i, 1)) And Not IsError(evidence(i, 4)) Then
            key = "m" & CStr(evidence(i, 1))
            If Len(key) > 1 And Len(key) <= 255 Then
                If Len(LKUOwner(key)) > 0 Then
                    mLUOwners.Remove key
                    mLUOwners.Add "#", key
                Else
                    mLUOwners.Add CStr(evidence(i, 4)), key
                End If
            End If
            pos = LKUidPos(evidence(i, 4))
            If pos > 0 And Not IsError(evidence(i, 2)) And Not IsError(evidence(i, 3)) Then
                If mLUEligible(pos) Then LKPFact mLPFacts, mLPCount, pos, CStr(evidence(i, 2)), CStr(evidence(i, 3))
            End If
        End If
    Next i
End Sub

Private Function LKUNameScore(ByVal rawKey As String, ByVal wanted As String, ByVal aliases As String, ByVal allowNear As Boolean, ByRef witness As String) As Long
    Dim item As Variant, hadToken As Boolean
    If Len(rawKey) < 2 Or wanted = "|" Then Exit Function
    For Each item In Split(wanted, "|")
        If Len(item) > 0 Then
            hadToken = True
            If InStr(1, aliases, "|" & item & "|", vbTextCompare) = 0 Then
                If allowNear Then
                    If LKPNearName(rawKey, aliases, witness) Then LKUNameScore = 1
                End If
                Exit Function
            End If
        End If
    Next item
    If hadToken Then LKUNameScore = 2
End Function

Private Function LKPCandidates(ByRef records As Variant, ByVal registry As Worksheet, ByVal enteredName As String, ByVal enteredPhone As String) As Collection
    Dim cached As Collection, answer As New Collection, names() As Long, phones() As Long, ranks() As Long
    Dim aliases As String, wanted As String, prefix As String, n As String, digits As String, fixed As Long, masked As Boolean
    Dim parts As Variant, piece As Variant, known As Variant, candidate As String, raw As String, witness As String, witnesses() As String
    Dim i As Long, pos As Long, score As Long, tier As Long, matches As Long, key As String
    Dim reason As String, mode As String, ident As String, fullName As String, fullPhone As String
    Set LKPCandidates = answer
    If mLPCache Is Nothing Then LKPPrepare records, registry
    If mLPCount = 0 Then Exit Function
    n = LKPInputName(enteredName, prefix): wanted = LKPAliases(n)
    fixed = LKUPhoneInfo(enteredPhone, digits, masked)
    If Len(n) = 0 And fixed < 6 Then Exit Function
    key = "k" & CStr(Len(n)) & ":" & n & "|" & digits
    If Len(key) <= 255 Then
        On Error Resume Next
        Set cached = mLPCache(key)
        On Error GoTo 0
        If Not cached Is Nothing Then Set LKPCandidates = cached: Exit Function
    End If
    ReDim names(1 To UBound(mLUCanon, 1)): ReDim phones(1 To UBound(names))
    ReDim ranks(1 To UBound(names)): ReDim witnesses(1 To UBound(names))
    parts = Split(digits, "|")
    For i = 1 To mLPCount
        pos = mLPFacts(i, 1)
        If names(pos) < 2 Then
            score = LKUNameScore(n, wanted, CStr(mLPFacts(i, 2)), masked Or fixed = 0, witness)
            If score > names(pos) Then names(pos) = score: witnesses(pos) = witness
        End If
        If fixed >= 6 And phones(pos) < 3 Then
            For Each known In mLPFacts(i, 3)
              candidate = CStr(known)
              If Len(candidate) > 0 Then
                For Each piece In parts
                raw = CStr(piece)
                If Len(Replace(raw, "?", "")) >= 6 Then
                    If raw = candidate Then
                        phones(pos) = 3: Exit For
                    ElseIf InStr(raw, "?") > 0 Then
                        If Len(raw) = Len(candidate) And candidate Like raw Then
                            If phones(pos) < 2 Then phones(pos) = 2
                        End If
                    ElseIf Len(n) = 0 And phones(pos) = 0 Then
                        If LKPOnePhone(raw, candidate) Then phones(pos) = 1
                    End If
                End If
                Next piece
              End If
              If phones(pos) = 3 Then Exit For
            Next known
        End If
    Next i
    For pos = 1 To UBound(ranks)
        If phones(pos) > 0 Then matches = matches + 1
        If names(pos) = 2 And phones(pos) >= 2 Then
            ranks(pos) = 5
        ElseIf phones(pos) >= 2 And (names(pos) = 1 Or Not masked Or Len(n) = 0) Then
            ranks(pos) = 4
        ElseIf names(pos) = 2 Then
            ranks(pos) = 3
        ElseIf Len(n) = 0 And phones(pos) = 1 Then
            ranks(pos) = 2
        ElseIf names(pos) = 1 Then
            ranks(pos) = 1
        End If
    Next pos
    If Not (Len(n) = 0 And masked And matches > 5) Then
        For tier = 5 To 1 Step -1
            For pos = 1 To UBound(ranks)
                If ranks(pos) = tier Then
                    ident = CStr(mLUCanon(pos, 1))
                    fullName = CStr(mLUCanon(pos, 2)): fullPhone = CStr(mLUCanon(pos, 3))
                    mode = "P"
                    Select Case tier
                        Case 5: reason = "이름·번호 일치"
                        Case 4: reason = IIf(names(pos) = 1, "이름 유사·번호 일치", "등록 번호 일치")
                        Case 3: reason = IIf(fixed > 0, "이름 일치·번호 불일치", "이름 일치")
                        Case 2: reason = "번호 한 자리 차이·확인 필요"
                        Case 1
                            reason = IIf(fixed = 0, "이름만 제안·번호 근거 없음", "이름만 제안·번호 불일치") & " (" & witnesses(pos) & ")"
                            mode = "N"
                    End Select
                    If phones(pos) >= 2 Then
                        If Not LKUCurrentMatch(mLUPhones(pos), parts) Then reason = reason & "·번호는 별칭 이력"
                    End If
                    If Len(mLUPhones(pos)) = 0 Then
                        mode = "N": reason = reason & "·등록 연락처 확인"
                    ElseIf mLUMasked(pos) Then
                        reason = reason & "·일부 등록 번호 가림"
                    End If
                    If LKUOwner(LKUExactKey(fullName, fullPhone)) <> ident Then
                        If mode <> "N" Then mode = "C"
                        reason = reason & "·지불처 수동 확인"
                    End If
                    answer.Add Array(pos, mode, "[고객 " & ident & "] " & fullName & " | " & fullPhone & " [" & reason & "]")
                End If
            Next pos
        Next tier
    End If
    If Len(key) <= 255 Then mLPCache.Add answer, key
End Function
