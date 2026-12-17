"""Keep iCare Native's wire identifiers identical to iCare."""
import json
import re
from pathlib import Path
app = Path(__file__).resolve().parents[1]
schema = json.loads((app.parent/'icare/schema/attributes.json').read_text())
lines = ['// Generated from icare/schema/attributes.json by tools/attributes.py',
         '#ifndef ICARE_ATTRIBUTES_H', '#define ICARE_ATTRIBUTES_H', 'enum {']
for field in schema['attributes']:
    name = re.sub(r'([a-z])([A-Z])', r'\1_\2', field['symbol']).upper()
    lines.append(f"  DF_ATTR_{name} = {field['id']},")
(app/'src/attributes.h').write_text('\n'.join(lines + ['};', '#endif', '']))
