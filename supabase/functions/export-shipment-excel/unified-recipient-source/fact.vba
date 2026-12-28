Private Sub LKPFact(ByRef facts As Variant, ByRef used As Long, ByVal position As Long, ByVal nm As String, ByVal raw As String)
    Dim aliases As String, known As String, masked As Boolean
    aliases = LKPAliases(nm)
    known = LKURegisteredPhones(raw, masked)
    If aliases = "|" And Len(known) = 0 Then Exit Sub
    used = used + 1
    facts(used, 1) = position
    facts(used, 2) = aliases
    facts(used, 3) = Split(known, "|")
End Sub
