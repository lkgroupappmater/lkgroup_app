// Read the two source ranges once for the bulk/special button. Worksheet reads
// used for invoice-specific overrides and the original qualification rules stay in VBA.
const binary=bytes=>Array.from(bytes,b=>String.fromCharCode(b)).join('');
const encode=source=>Uint8Array.from(source,c=>c.charCodeAt(0));
const crlf=s=>s.replace(/\r?\n/g,'\r\n');
const declarations=crlf(`' LK_BULK_INDEX_V1
Private lkBulkRunning As Boolean
Private lkBulkIndex As Collection
Private lkBulkCounts() As Long
Private lkBulkExtras() As Long
Private lkBulkSpecial() As Boolean
Private lkBulkTax() As Boolean

`);
const helpers=crlf(`
Private Function LKBulkSlot(ByVal bill As String) As Long
    If lkBulkIndex Is Nothing Then Exit Function
    If Len(bill) = 0 Or Len(bill) > 31 Then Exit Function
    On Error Resume Next
    LKBulkSlot = CLng(lkBulkIndex.Item("B" & LCase$(bill)))
    On Error GoTo 0
End Function

Private Sub LKBuildBulkIndex()
    Dim cargo As Worksheet, fees As Worksheet, values As Variant, feeValues As Variant
    Dim r As Long, last As Long, slot As Long, col As Variant, nm As String
    CARGO_SHEET
    Set lkBulkIndex = New Collection
    values = cargo.Range("N6:T" & SourceLastRow).Value2
    ReDim lkBulkCounts(1 To UBound(values, 1))
    ReDim lkBulkExtras(1 To UBound(values, 1))
    ReDim lkBulkSpecial(1 To UBound(values, 1))
    ReDim lkBulkTax(1 To UBound(values, 1))
    For r = 1 To UBound(values, 1)
        If Not IsError(values(r, 1)) Then
            nm = Trim$(CStr(values(r, 1)))
            If Len(nm) > 0 And Len(nm) <= 31 Then
                slot = LKBulkSlot(nm)
                If slot = 0 Then
                    slot = lkBulkIndex.Count + 1
                    lkBulkIndex.Add slot, "B" & LCase$(nm)
                End If
                lkBulkCounts(slot) = lkBulkCounts(slot) + 1
                If Not lkBulkTax(slot) Then lkBulkTax(slot) = LKTaxText(values(r, 3))
                If Not lkBulkSpecial(slot) Then
                    For Each col In Array(3, 5, 6, 7)
                        If LKHasSpecialRemark(values(r, CLng(col))) Then
                            lkBulkSpecial(slot) = True
                            Exit For
                        End If
                    Next col
                End If
            End If
        End If
    Next r
    On Error Resume Next
    FEES_SHEET
    On Error GoTo 0
    If fees Is Nothing Then Exit Sub
    last = fees.Cells(fees.Rows.Count, 1).End(xlUp).Row
    If last < 5 Then Exit Sub
    feeValues = fees.Range("A5:C" & last).Value2
    For r = 1 To UBound(feeValues, 1)
        If Not IsError(feeValues(r, 1)) Then
            slot = LKBulkSlot(Trim$(CStr(feeValues(r, 1))))
            If slot > 0 Then
                If Len(LKCompact(feeValues(r, 3))) > 0 Then
                    lkBulkExtras(slot) = lkBulkExtras(slot) + 1
                    lkBulkSpecial(slot) = True
                End If
            End If
        End If
    Next r
End Sub
`);

function editProcedure(source,name,edit){
 const pattern=new RegExp('(?:Private|Public) (?:Sub|Function) '+name+'\\b[\\s\\S]*?End (?:Sub|Function)');
 if(!pattern.test(source))throw Error('Missing Excel bulk procedure '+name);
 return source.replace(pattern,body=>edit(body));
}
function replaceOnce(text,from,to){
 if(!text.includes(from)||text.indexOf(from)!==text.lastIndexOf(from))throw Error('Unexpected Excel bulk macro revision');
 return text.replace(from,()=>to);
}
export function optimizeStatementBatch(bytes){
 let source=binary(bytes);
 if(source.includes('LK_BULK_INDEX_V1'))return null;
 const special=source.match(/Private Function LKNeedsSpecialStatement\b[\s\S]*?End Function/)?.[0];
 if(!special)throw Error('Missing special statement criteria');
 const cargo=special.match(/Set cargo = ThisWorkbook\.Worksheets\([^\r\n]+/i)?.[0];
 const fees=special.match(/Set fees = ThisWorkbook\.Worksheets\([^\r\n]+/i)?.[0];
 if(!cargo||!fees)throw Error('Missing special statement sources');
 source=source.replace(/^(?:Private|Public) (?:Sub|Function) /m,match=>declarations+match);
 source=editProcedure(source,'LKCreateInvoiceSheets',body=>{
  body=replaceOnce(body,'    Set originalSheet = ActiveSheet',crlf(`    Dim priorCalculation As Long
    If lkBulkRunning Then Exit Sub
    Set originalSheet = ActiveSheet`));
  body=replaceOnce(body,'    Application.Calculate',crlf(`    Application.Calculate
    If onlySpecial Then
        priorCalculation = Application.Calculation
        lkBulkRunning = True
        On Error Resume Next
        Application.Calculation = xlCalculationManual
        On Error GoTo Failed
        LKBuildBulkIndex
    End If`));
  // VBA evaluates both operands of Or. The ordinary "all" button needs no filter.
  body=replaceOnce(body,'If Not onlySpecial Or LKNeedsSpecialStatement(nm) Then','If LKIncludeStatement(nm, onlySpecial) Then');
  return replaceOnce(body,'CleanUp:\r\n',crlf(`CleanUp:
    If lkBulkRunning Then
        On Error Resume Next
        Set lkBulkIndex = Nothing
        Erase lkBulkCounts
        Erase lkBulkExtras
        Erase lkBulkSpecial
        Erase lkBulkTax
        lkBulkRunning = False
        Application.Calculation = priorCalculation
        On Error GoTo 0
    End If
`));
 });
 source=editProcedure(source,'LKNeedsSpecialStatement',body=>{
  const start=body.indexOf('    '+cargo), end=body.indexOf('    If n = 0 Then Exit Function',start);
  if(start<0||end<0)throw Error('Unexpected special statement selector');
  const selection=crlf(`    Dim slot As Long
    slot = LKBulkSlot(nm)
    If slot = 0 Then Exit Function
    n = lkBulkCounts(slot)
    extra = lkBulkExtras(slot)
    special = lkBulkSpecial(slot)
`);
  body=body.slice(0,start)+selection+body.slice(end);
  body=replaceOnce(body,'    '+fees+'\r\n','');
  const fstart=body.indexOf('    If Not fees Is Nothing Then'), fend=body.indexOf('    If Not s Is Nothing Then',fstart);
  if(fstart<0||fend<0)throw Error('Unexpected special statement fees');
  return body.slice(0,fstart)+body.slice(fend);
 });
 source=editProcedure(source,'LKInvoiceIsTax',body=>replaceOnce(body,'    '+cargo,crlf(`    If lkBulkRunning Then
        Dim slot As Long
        slot = LKBulkSlot(nm)
        If slot > 0 Then LKInvoiceIsTax = lkBulkTax(slot)
        Exit Function
    End If
    `)+cargo));
 source=editProcedure(source,'FitOne',body=>replaceOnce(body,'    Application.Calculate',crlf(`    If lkBulkRunning Then
        s.Calculate
    Else
        Application.Calculate
    End If`)));
 source=editProcedure(source,'LKRefreshInvoiceAccount',body=>replaceOnce(body,'    s.Calculate',crlf(`    If lkBulkRunning Then
        s.Range("W14").Calculate
    Else
        s.Calculate
    End If`)));
 source+=helpers.replace('CARGO_SHEET',()=>cargo).replace('FEES_SHEET',()=>fees)+crlf(`
Private Function LKIncludeStatement(ByVal nm As String, ByVal onlySpecial As Boolean) As Boolean
    If onlySpecial Then
        LKIncludeStatement = LKNeedsSpecialStatement(nm)
    Else
        LKIncludeStatement = True
    End If
End Function
`);
 return encode(source);
}
