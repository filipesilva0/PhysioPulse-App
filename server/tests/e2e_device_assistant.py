# End-to-end test of the assistant with the model on the person's computer (8 Dec 2026): the app asks for the brief
# and the tools (POST /ai/assistant/brief), its own model picks tools, and each one runs on the server
# (POST /ai/assistant/tool) as the person — same role checks, same access log, changes wait for Apply.
# Needs a running server with an EMPTY database (no AI server needed: the model is the app's).
# Run: PSQL_URL=postgres://… python3 server/tests/e2e_device_assistant.py
import os, sys, json, subprocess, requests, pyotp

DEVICE_KEY = os.environ.get('DEVICE_KEY', 'a1' * 32)
B = os.environ.get('BASE', 'http://127.0.0.1:8080') + '/api'
PSQL = os.environ.get('PSQL_URL')
H = {'X-Device': 'MacBook-Filipe', 'X-Device-Key': DEVICE_KEY}
fails = 0
def ok(c, m):
    global fails
    print(('PASS ' if c else 'FAIL ') + m)
    if not c: fails += 1
def call(method, path, tok=None, json=None):
    h = dict(H)
    if tok: h['Authorization'] = 'Bearer ' + tok
    return requests.request(method, B + path, json=json, headers=h, timeout=60)
def sql(q):
    return subprocess.run(['psql', PSQL, '-tAc', q], capture_output=True, text=True).stdout.strip()

r = call('POST', '/setup', json={'clinic_name': 'Clínica Teste', 'name': 'Filipe Sousa', 'email': 'filipe@clinica.pt', 'password': 'correct horse battery'})
if r.status_code != 200: sys.exit('needs an EMPTY database: ' + r.text)
e = r.json(); owner = call('POST', '/auth/verify', json={'challenge': e['challenge'], 'code': pyotp.TOTP(e['secret']).now()}).json()['token']
def join(role, email, name):
    code = call('POST', '/invites', owner, {'role': role}).json()['code']
    e = call('POST', '/auth/signup', json={'invite': code, 'name': name, 'email': email, 'password': 'another long password'}).json()
    return call('POST', '/auth/verify', json={'challenge': e['challenge'], 'code': pyotp.TOTP(e['secret']).now()}).json()['token']
ther = join('therapist', 'ana@clinica.pt', 'Ana Rocha')
recep = join('reception', 'rita@clinica.pt', 'Rita Lopes')
staff = {s['name']: s for s in call('GET', '/staff', owner).json()}
ana, rita = staff['Ana Rocha']['id'], staff['Rita Lopes']['id']

celes = call('POST', '/patients', owner, {'name': 'Celestina Marques', 'therapist_id': ana, 'phone': '912 345 678'}).json()['id']
call('PUT', f'/patients/{celes}/anamnesis', owner, {'main_complaint': 'Dor lombar há 3 semanas', 'goals': 'Voltar a caminhar 30 min'})
n = call('POST', f'/patients/{celes}/notes', owner, {'text': 'Sessão com terapia manual lombar; dor desceu de 6 para 4.', 'blocks': []}).json()['id']
call('POST', f'/notes/{n}/sign', owner)

# ── who may use it: like the clinic assistant (owner; others only with their AI switched on) ──
ok(call('POST', '/ai/assistant/brief', ther, {'lang': 'pt'}).status_code == 403, 'therapist with AI off: no brief')
ok(call('POST', '/ai/assistant/tool', ther, {'name': 'search_patients', 'arguments': {'query': 'Celestina'}}).status_code == 403, 'therapist with AI off: no tools')
ok(call('POST', '/ai/assistant/brief', None, {'lang': 'pt'}).status_code == 401, 'not signed in: refused')
for who in (ana, rita):
    call('PATCH', f'/staff/{who}', owner, {'ai_enabled': True})

# ── the brief and the tools, per role ──
r = call('POST', '/ai/assistant/brief', owner, {'lang': 'pt'})
b = r.json() if r.status_code == 200 else {}
names = [t['function']['name'] for t in b.get('tools', [])]
ok(r.status_code == 200 and 'Filipe Sousa' in b.get('system', '') and 'European Portuguese' in b['system'], 'owner gets the brief, in Portuguese')
ok({'search_patients', 'open_patient', 'agenda', 'update_anamnesis', 'write_note', 'month_summary'} <= set(names), f'owner gets every tool ({len(names)})')
size = len(b.get('system', '')) + len(json.dumps(b.get('tools', [])))
ok(size < 60000, f'brief + tools fit the computer’s model ({size} characters, about {size // 3} tokens)')
r = call('POST', '/ai/assistant/brief', recep, {'lang': 'en'}); rn = [t['function']['name'] for t in r.json()['tools']]
ok('update_anamnesis' not in rn and 'write_note' not in rn and 'month_summary' not in rn and 'NEVER clinical information' in r.json()['system'], 'reception: no clinical or owner tools, and told so')

# ── look-ups run as the person ──
r = call('POST', '/ai/assistant/tool', owner, {'name': 'search_patients', 'arguments': '{"query": "Celestina"}', 'lang': 'pt'})
v = r.json()
ok(r.status_code == 200 and v['kind'] == 'read' and 'Celestina Marques' in v['text'] and v['step'].startswith('Procurou'), 'search (arguments as JSON text): read with a step')
r = call('POST', '/ai/assistant/tool', owner, {'name': 'open_patient', 'arguments': {'patient': 'Celestina'}, 'lang': 'pt'})
v = r.json()
ok(v['kind'] == 'read' and 'Dor lombar' in v['text'] and 'terapia manual' in v['text'], 'owner: the file with anamnesis and notes')
r = call('POST', '/ai/assistant/tool', recep, {'name': 'open_patient', 'arguments': {'patient': 'Celestina'}, 'lang': 'pt'})
v = r.json()
ok(v['kind'] == 'read' and '912 345 678' in v['text'] and 'Dor lombar' not in v['text'] and 'terapia manual' not in v['text'], 'reception: contacts only, no clinical information')
r = call('POST', '/ai/assistant/tool', recep, {'name': 'write_note', 'arguments': {'patient': 'Celestina', 'text': 'x'}})
ok(r.json()['kind'] == 'retry' and 'no tool' in r.json()['text'], 'reception calling a clinical tool: refused')
r = call('POST', '/ai/assistant/tool', owner, {'name': 'open_patient', 'arguments': {'patient': 'Ninguém Existe'}})
ok(r.json()['kind'] == 'retry', 'unknown patient: retry with the reason')
r = call('POST', '/ai/assistant/tool', owner, {'name': 'open_patient', 'arguments': 'not json'})
ok(r.status_code == 200 and r.json()['kind'] == 'retry', 'arguments that aren’t JSON: retry, no error')
log = call('GET', '/access-log?limit=100', owner).json()
ok(any(x['action'] == 'patient.viewed' and x.get('subject_id') == celes for x in log), 'opening a file is in the access log')
ok(any(x['action'] == 'assistant.asked' and 'on this computer' in (x.get('detail') or '') for x in log), 'each question is in the access log as “on this computer”')

# ── changes wait for Apply ──
r = call('POST', '/ai/assistant/tool', owner, {'name': 'update_patient', 'arguments': {'patient': 'Celestina', 'phone': '961 222 333'}, 'lang': 'pt'})
v = r.json()
ok(v['kind'] == 'change' and v['change']['status'] == 'pending' and 'Prepared' in v['memo'], 'a change is prepared, not made')
if PSQL:
    ok(sql(f"SELECT phone FROM patients WHERE id = '{celes}'") == '912 345 678', 'nothing changed before Apply')
ok(call('POST', f"/assistant/changes/{v['change']['id']}/apply", owner).status_code == 200, 'Apply works as for the clinic assistant')
if PSQL:
    ok(sql(f"SELECT phone FROM patients WHERE id = '{celes}'") == '961 222 333', 'Apply changes the phone')

# ── Hoje's up-next summary: written by the app's model, saved, read back by clinical roles only ──
r = call('GET', f'/patients/{celes}/summary', owner)
ok(r.status_code == 200 and r.json()['text'] is None and r.json()['stale'], 'no summary yet: none, and due')
r = call('POST', f'/patients/{celes}/summary/source', owner, {'lang': 'pt'})
src = r.json()
ok(r.status_code == 200 and 'Dor lombar' in src['text'] and 'terapia manual' in src['text'] and src['note_id'] == n, 'source: the file text and the newest signed note')
ok(call('POST', f'/patients/{celes}/summary/source', recep, {'lang': 'pt'}).status_code == 403, 'reception can’t read the source')
ok(call('PUT', f'/patients/{celes}/summary', recep, {'text': 'x'}).status_code == 403, 'reception can’t write a summary')
ok(call('PUT', f'/patients/{celes}/summary', owner, {'text': '   '}).status_code == 400, 'an empty summary is refused')
r = call('PUT', f'/patients/{celes}/summary', owner, {'text': 'Celestina, 3 semanas de dor lombar.\nMelhora com terapia manual (dor 6→4).', 'note_id': src['note_id']})
ok(r.status_code == 200 and '\n' not in r.json()['text'], 'owner saves it (one paragraph)')
r = call('GET', f'/patients/{celes}/summary', ther)
ok(r.status_code == 200 and 'dor lombar' in r.json()['text'] and r.json()['stale'] is False, 'therapist reads it, up to date')
ok(call('GET', f'/patients/{celes}/summary', recep).status_code == 403, 'reception never sees it (clinical)')
r = call('GET', f'/patients/{celes}', recep)
ok('Melhora' not in r.text, 'not in reception’s view of the file')
call('GET', f'/patients/{celes}/summary', ther)
log = call('GET', '/access-log?limit=200', owner).json()
views = [x for x in log if x['action'] == 'patient.viewed' and x.get('detail') == 'summary' and x.get('subject_id') == celes]
ok(len(views) == 1, f'reading it is logged, once an hour per person ({len(views)})')
n2 = call('POST', f'/patients/{celes}/notes', owner, {'text': 'Sessão 2: marcha 20 min sem dor.', 'blocks': []}).json()['id']
call('POST', f'/notes/{n2}/sign', owner)
ok(call('GET', f'/patients/{celes}/summary', owner).json()['stale'] is True, 'a newer signed note makes it due again')
r = call('POST', f'/patients/{celes}/anonymise', owner, {'confirm_name': 'Celestina Marques'})
ok(r.status_code == 200, 'anonymise the patient')
if PSQL:
    ok(sql(f"SELECT count(*) FROM patient_summaries WHERE patient_id = '{celes}'") == '0', 'anonymising removes the summary (it names the person)')

print(f'\n{fails} failed' if fails else '\nall passed')
sys.exit(1 if fails else 0)
