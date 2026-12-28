Private Function LKPHandleRow(ByVal ws As Worksheet, ByVal r As Long, ByRef records As Variant, ByVal idx As Collection, _
                         ByVal enteredName As String, ByVal enteredPhone As String, ByRef snapshot As String, _
                         ByRef candidateRows As Long, ByRef sample As String, ByRef listed As Long, ByVal cleanBlock As Boolean) As Boolean
    Dim reg As Worksheet, choices As Collection, simpleRows As Collection, phoneRows As Collection
    Dim pos As Long, evidenceRow As Long, ident As String, prefix As String, unused As String
    Dim namePart As String, fullName As String, fullPhone As String, oldSnapshot As String, isSettled As Boolean
    Dim signature As String, presented As Boolean
    Set reg = Me.Worksheets("고객 ID")
    If mLPCache Is Nothing Then LKPPrepare records, reg
    unused = LKPInputName(enteredName, prefix)
    If Len(prefix) > 0 Then
        namePart = Trim$(Mid$(Replace(enteredName, "／", "/"), InStr(Replace(enteredName, "／", "/"), "/") + 1))
    Else
        namePart = enteredName
    End If
    ident = LKUOwner(LKUExactKey(namePart, enteredPhone))
    pos = LKUidPos(ident)
    If pos > 0 Then
        fullName = CStr(mLUCanon(pos, 2)): fullPhone = CStr(mLUCanon(pos, 3))
        isSettled = mLUEligible(pos) And Len(mLUPhones(pos)) > 0 And (LKUExactKey(fullName, fullPhone) = LKUExactKey(namePart, enteredPhone))
    End If
    If Not isSettled And Len(prefix) = 0 And Len(LKPPhone(enteredPhone)) >= 8 And InStr(LKPPhone(enteredPhone), "?") = 0 Then
        ' The original single-number list remains available only if its sole output is canonical.
        Set simpleRows = LKCSBucket(idx, "n" & LKCSName(enteredName))
        Set phoneRows = LKCSBucket(idx, "p" & LKCSPhone(enteredPhone))
        If Not simpleRows Is Nothing And phoneRows Is Nothing Then
            If simpleRows.Count = 1 Then
                evidenceRow = CLng(simpleRows(1)): ident = CStr(records(evidenceRow, 3))
                pos = LKUidPos(ident)
                If pos > 0 Then
                    fullName = CStr(mLUCanon(pos, 2)): fullPhone = CStr(mLUCanon(pos, 3))
                    If fullName = enteredName And fullPhone = CStr(records(evidenceRow, 2)) Then
                        If LKUOwner(LKUExactKey(fullName, fullPhone)) = ident Then
                            ' Historical evidence can still match the input phone to another payer.
                            Set choices = LKPCandidates(records, reg, enteredName, enteredPhone)
                            If choices.Count = 1 Then Exit Function
                        End If
                    End If
                End If
            End If
        End If
    End If
    signature = CStr(Len(enteredName)) & "|" & enteredName & "|" & enteredPhone
    oldSnapshot = snapshot
    LKPHandleRow = True
    If Not isSettled And Len(Trim$(enteredName)) + Len(Trim$(enteredPhone)) > 0 Then
        If choices Is Nothing Then Set choices = LKPCandidates(records, reg, enteredName, enteredPhone)
        If choices.Count > 0 Then
            presented = LKPPresent(ws, r, choices, enteredName, enteredPhone)
            snapshot = "Y" & signature
            If presented Then
                candidateRows = candidateRows + 1
                LKCSAddress sample, listed, "E/F" & CStr(r)
            End If
            Exit Function
        End If
    End If
    If Left$(oldSnapshot, 1) = "Y" Then LKPClearStored r
    If Not cleanBlock Or Left$(oldSnapshot, 1) = "Y" Then
        LKCSList ws.Cells(r, 5), "", "", False
        LKCSList ws.Cells(r, 6), "", "", False
    End If
    If Len(enteredName) + Len(enteredPhone) > 0 Then snapshot = "N" & signature Else snapshot = ""
End Function
