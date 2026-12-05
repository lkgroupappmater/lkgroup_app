// Edit only the account routines installed by statement-features. Keep all other
// VBA bytes in their original code page, including Korean sheet names.
const crlf = text => text.replace(/\r?\n/g, '\r\n');
const linkCheck = crlf(`
Private Function LKAccountLinked(ByVal formula As String, ByVal sheetName As String) As Boolean
    Dim address As String
    address = Replace(formula, "$", "")
    If Left$(address, 1) = "=" Then address = Mid$(address, 2)
    LKAccountLinked = (StrComp(address, "W14", vbTextCompare) = 0 Or _
        StrComp(address, sheetName & "!W14", vbTextCompare) = 0 Or _
        StrComp(address, "'" & Replace(sheetName, "'", "''") & "'!W14", vbTextCompare) = 0)
End Function
`);

export function optimizeStatementSave(bytes, workbookEvents) {
  const original = Array.from(bytes, byte => String.fromCharCode(byte)).join('');
  const marker = workbookEvents ? 'LK_SAVE_EVENTS_V1' : 'LK_SAVE_ACCOUNT_V1';
  if (original.includes(marker)) return null;
  let source = original;
  if (workbookEvents) {
    if (!source.includes('LK_STATEMENT_EVENTS_V2')) return null;
    source = source.replace(/Private Sub Workbook_(?:Open|BeforeSave|BeforePrint|SheetCalculate|SheetActivate)\([^\r\n]*\)[\s\S]*?End Sub/g, procedure => {
      if (procedure.includes('    LKRefreshAllInvoiceAccounts\r\n') &&
          procedure.includes('    RefreshAllKrwAccounts\r\n')) {
        // These two legacy calls duplicate the linked-account update above.
        procedure = procedure.replace(/^    Application\.Calculate\r?\n/m, '')
          .replace(/^    RefreshAllKrwAccounts\r?\n/m, '');
      }
      procedure = procedure.replace(/^    If TypeOf Sh Is Worksheet Then RefreshKrwAccount Sh\r?\n/m, '')
        .replace(crlf('    If TypeOf Sh Is Worksheet Then\n        If IsInvoiceSheet(Sh) Then\n            Sh.Calculate\n            RefreshKrwAccount Sh\n        End If\n    End If\n'), '');
      if (procedure.startsWith('Private Sub Workbook_SheetCalculate(')) {
        procedure = procedure.replace('Then LKRefreshInvoiceAccount Sh\r\n', 'Then LKRefreshInvoiceAccount Sh, False\r\n');
      }
      return procedure;
    });
  } else {
    if (!source.includes('LK_STATEMENT_FEATURES_V2')) return null;
    const proc = /Public Sub LKRefreshInvoiceAccount\(ByVal s As Worksheet\)[\s\S]*?End Sub/;
    const old = source.match(proc)?.[0];
    if (!old) throw Error('Unrecognized statement account procedure');
    let body = old.replace('ByVal s As Worksheet)', 'ByVal s As Worksheet, Optional ByVal recalcAccount As Boolean = True)')
      .replace('    Dim failNumber As Long', '    Dim fontSize As Double, fontBold As Boolean, horizontalAlign As Long, verticalAlign As Long\r\n    Dim failNumber As Long');
    const calc = /    If lkBulkRunning Then\r?\n        s\.Range\("W14"\)\.Calculate\r?\n    Else\r?\n        s\.Calculate\r?\n    End If/;
    if (!calc.test(body)) throw Error('Unrecognized statement calculation');
    body = body.replace(calc, '    If recalcAccount Then s.Range("W14").Calculate');
    const appearance = /                fontName = box\.TextFrame\.Characters\(1, 1\)\.Font\.Name[\s\S]*?                box\.TextFrame\.VerticalAlignment = xlVAlignCenter/;
    if (!appearance.test(body)) throw Error('Unrecognized account textbox');
    body = body.replace(appearance, () => crlf(`                link = "='" & Replace(s.Name, "'", "''") & "'!$W$14"
                If Replace(Replace(existing, vbCrLf, vbLf), vbCr, vbLf) <> expected Or Not LKAccountLinked(box.DrawingObject.Formula, s.Name) Then
                    With box.TextFrame.Characters(1, 1).Font
                        fontName = .Name
                        fontSize = .Size
                        fontBold = .Bold
                        fontColor = .Color
                    End With
                    horizontalAlign = box.TextFrame.HorizontalAlignment
                    verticalAlign = box.TextFrame.VerticalAlignment
                    box.DrawingObject.Formula = ""
                    box.DrawingObject.Formula = link
                    With box.TextFrame.Characters.Font
                        .Name = fontName
                        .Size = fontSize
                        .Bold = fontBold
                        .Color = fontColor
                    End With
                    box.TextFrame.HorizontalAlignment = horizontalAlign
                    box.TextFrame.VerticalAlignment = verticalAlign
                End If`));
    source = source.replace(proc, () => body) + linkCheck;
  }
  return Uint8Array.from(source + "\r\n' " + marker + "\r\n", char => char.charCodeAt(0));
}
