"""Pack exact CP949 VBA replacements into an idempotent source-only V4 updater."""
from pathlib import Path
import json

here = Path(__file__).resolve().parent
def source(name):
    return (here / name).read_text().rstrip() + '\n\n'
def encoded(s):
    return s.replace('\n', '\r\n').encode('cp949').decode('latin1')
def single(a,b):return ['one',encoded(a),encoded(b)]
def block(a,b,s):return ['block',encoded(a),encoded(b),encoded(s)]
edits = [
    single('Private mLPCollisions As Collection\nPrivate mLPVerified As Collection',
           "' LK_UNIFIED_RECIPIENT_V5\nPrivate mLUCanon As Variant\nPrivate mLUEligible() As Boolean\nPrivate mLUPhones() As String\nPrivate mLUMasked() As Boolean\nPrivate mLUIds As Collection\nPrivate mLUOwners As Collection"),
    block('Private Sub LKPFact(', 'Private Function LKPHost(', source('fact.vba') + source('registry.vba')),
    block('Private Function LKPHandleRow(', 'Private Function LKPAccept(', source('row.vba')),
    single('LKPHandleRow(ws, r, records, idx, CStr(enteredName), CStr(enteredPhone), snapshot, candidateRows, sample, listed)',
           'LKPHandleRow(ws, r, records, idx, CStr(enteredName), CStr(enteredPhone), snapshot, candidateRows, sample, listed, cleanBlock)'),
    single('out(1, 1) = prefix & CStr(records(pos, 1))','out(1, 1) = prefix & CStr(mLUCanon(pos, 2))'),
    single('out(1, 2) = CStr(records(pos, 2))','out(1, 2) = CStr(mLUCanon(pos, 3))'),
]
js = (here/'updater.js').read_text()
(here.parent/'unified-recipient-v5.mjs').write_text('const edits = '+json.dumps(edits,ensure_ascii=True,indent=1)+';\n'+js)
