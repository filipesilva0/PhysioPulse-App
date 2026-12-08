# End-to-end test of institutions (8 Dec 2026): a school or care home that sends several children. An institution is
# a file of its own (kind = institution) with no clinical record and no bookings; its children keep their own
# files and notes, and their visits are owed by (and can use the packages of) the institution that pays for them.
# Needs a running server with an EMPTY database.
# Run: pip install requests pyotp && python3 server/tests/e2e_institutions.py
import base64, io, os, subprocess, sys, zipfile, requests, pyotp
from datetime import datetime, timedelta, date

# Phase 3: every request carries the app's device key; the clinic's first computer is approved at setup.
DEVICE_KEY = os.environ.get('DEVICE_KEY', 'a1' * 32)
B = os.environ.get('BASE', 'http://127.0.0.1:8080') + '/api'
H = {'X-Device': 'Rececao-PC', 'X-Device-Key': DEVICE_KEY}
fails = 0
def valid_nif(n):
    """A different valid Portuguese NIF for each n (the server checks the check digit and refuses repeats)."""
    d = [2] + [int(c) for c in f'{n:07d}']
    s = sum(x * (9 - i) for i, x in enumerate(d)) % 11
    return ''.join(map(str, d)) + str(0 if s < 2 else 11 - s)
_nifs = iter(range(1, 10_000))

def ok(c, m):
    global fails
    print(('PASS ' if c else 'FAIL ') + m)
    if not c: fails += 1
def call(method, path, tok=None, json=None):
    h = dict(H)
    if tok: h['Authorization'] = 'Bearer ' + tok
    return requests.request(method, B + path, json=json, headers=h)

# ── accounts ──
r = call('POST', '/setup', json={'clinic_name': 'Clínica Teste', 'name': 'Filipe', 'email': 'filipe@clinica.pt', 'password': 'correct horse battery'})
if r.status_code != 200: sys.exit('needs an EMPTY database: ' + r.text)
e = r.json(); owner = call('POST', '/auth/verify', json={'challenge': e['challenge'], 'code': pyotp.TOTP(e['secret']).now()}).json()['token']
def join(role, email):
    code = call('POST', '/invites', owner, {'role': role}).json()['code']
    e = call('POST', '/auth/signup', json={'invite': code, 'name': email.split('@')[0].title(), 'email': email, 'password': 'another long password'}).json()
    v = call('POST', '/auth/verify', json={'challenge': e['challenge'], 'code': pyotp.TOTP(e['secret']).now()}).json()
    return v['token'], v['staff']['id']
ther, ther_id = join('therapist', 'ana@clinica.pt')
recep, recep_id = join('reception', 'rita@clinica.pt')
owner_id = call('GET', '/me', owner).json()['id']

today = date.today()
this_month = today.strftime('%Y-%m')
last_month_day = (today.replace(day=1) - timedelta(days=1))
last_month = last_month_day.strftime('%Y-%m')

r = call('GET', '/products', recep); prods = {p['code']: p for p in r.json()}
def appt(pid, kind='session', days_ago=1, hour=10, **kw):
    s = (datetime.now() - timedelta(days=days_ago)).replace(hour=hour, minute=0, second=0, microsecond=0).astimezone()
    body = {'kind': kind, 'starts_at': s.isoformat(), 'ends_at': (s + timedelta(minutes=45)).isoformat(), 'therapist_id': ther_id,
            'patient_id': pid, 'allow_overlap': True, **kw}
    return call('POST', '/appointments', recep, body)
def done(aid): return call('PATCH', f'/appointments/{aid}', recep, {'status': 'done'})
def money(pid, tok=None): return call('GET', f'/patients/{pid}/money', tok or recep).json()

# ── an institution and its children ──
r = call('POST', '/patients', recep, {'name': 'Escola Sol', 'kind': 'institution', 'nif': valid_nif(next(_nifs)), 'guardian_name': 'Dra. Paula', 'guardian_phone': '912345678', 'birth_date': '2000-01-01'})
ok(r.status_code == 200, 'reception registers an institution'); school = r.json()['id']
f = call('GET', f'/patients/{school}', recep).json()['patient']
ok(f['kind'] == 'institution' and f['birth_date'] is None and f['guardian_name'] == 'Dra. Paula', 'kind saved, no birth date, contact person kept')
r = call('POST', '/patients', recep, {'name': 'Tomás', 'birth_date': '2018-05-01', 'institution_id': school})
ok(r.status_code == 200, 'child registered with the institution'); tomas = r.json()['id']
lia = call('POST', '/patients', recep, {'name': 'Lia', 'birth_date': '2019-02-01', 'institution_id': school}).json()['id']
rui = call('POST', '/patients', recep, {'name': 'Rui', 'birth_date': '2017-02-01'}).json()['id']
ok(call('POST', '/patients', recep, {'name': 'X', 'institution_id': rui}).status_code == 400, 'a person can\'t be an institution for someone')
ok(call('POST', '/patients', recep, {'name': 'X', 'kind': 'robot'}).status_code == 400, 'unknown kind refused')
r = call('POST', '/patients', recep, {'name': 'Y', 'kind': 'institution', 'institution_id': school})
ok(r.status_code == 200 and call('GET', f'/patients/{r.json()["id"]}', recep).json()['patient']['institution_id'] is None, 'an institution never belongs to another')
other_inst = r.json()['id']
ok(call('PATCH', f'/patients/{tomas}', recep, {'institution_id': tomas}).status_code == 400, 'a child can\'t point at itself')

# list and file
lst = {p['id']: p for p in call('GET', '/patients', recep).json()}
ok(lst[school]['kind'] == 'institution' and lst[school]['members'] == 2, 'list: institution with 2 children')
ok(lst[tomas]['institution_name'] == 'Escola Sol' and lst[rui]['institution_name'] is None, 'list: child names its institution')
ok({p['id'] for p in call('GET', '/patients?kind=institution', recep).json()} == {school, other_inst}, 'list filters institutions')
ok(school in {p['id'] for p in call('GET', '/patients?q=escola', recep).json()} and tomas in {p['id'] for p in call('GET', '/patients?q=escola sol', recep).json()}, 'search by institution name finds its children')
f = call('GET', f'/patients/{school}', recep).json()
ok([m['name'] for m in f['members']] == ['Lia', 'Tomás'], 'institution file lists the children')
f = call('GET', f'/patients/{tomas}', ther).json()
ok(f['institution']['name'] == 'Escola Sol' and f['members'] == [], 'child file names the institution')

# no clinical record, no bookings for the institution
ok(call('PUT', f'/patients/{school}/anamnesis', ther, {'main_complaint': 'x'}).status_code == 400, 'no anamnesis on an institution')
ok(call('POST', f'/patients/{school}/notes', ther, {'text': 'x'}).status_code == 400, 'no notes on an institution')
r = appt(school); ok(r.status_code == 400 and 'child' in r.json()['message'], 'can\'t book the institution itself')
h = dict(H); h['Authorization'] = 'Bearer ' + recep; h['Accept-Language'] = 'pt-PT'
r = requests.post(B + '/appointments', json={'kind': 'session', 'starts_at': datetime.now().astimezone().isoformat(), 'ends_at': (datetime.now() + timedelta(minutes=45)).astimezone().isoformat(), 'therapist_id': ther_id, 'patient_id': school}, headers=h)
ok(r.status_code == 400 and 'criança' in r.json()['message'], 'message in Portuguese')
r = call('POST', f'/patients/{tomas}/notes', ther, {'text': 'Boa evolução.'}); ok(r.status_code == 200, 'notes stay on the child\'s file')

# ── billing: the children's visits are owed by the institution ──
t1 = appt(tomas, days_ago=3).json()['ids'][0]; done(t1)
l1 = appt(lia, days_ago=2).json()['ids'][0]; done(l1)
m = money(school)
ok(len(m['owed']) == 2 and {o['child_name'] for o in m['owed']} == {'Tomás', 'Lia'} and all(o['patient_id'] == school for o in m['owed']), 'institution owes both children\'s sessions')
ok(m['due_cents'] == 4000, 'due 40 €')
m = money(tomas)
ok(m['owed'] == [] and m['due_cents'] == 0 and m['billed_to']['id'] == school and m['billed_to']['due_cents'] == 2000, 'child owes nothing; shows what the institution owes for them')
allowed = call('GET', '/finance/owed', owner).json()
ok({o['patient_id'] for o in allowed} == {school}, 'Finance › To Collect lists the institution, not the children')

# pay one child's session as the institution
r = call('POST', '/payments', recep, {'patient_id': school, 'method': 'transfer', 'items': [{'amount_cents': 2000, 'appointment_id': t1, 'for_patient_id': tomas}]})
ok(r.status_code == 200, 'institution pays Tomás\'s session')
m = money(school)
ok(len(m['owed']) == 1 and m['owed'][0]['child_id'] == lia, 'only Lia\'s session left')
py = m['payments'][0]
ok(py['for_patient_id'] == tomas and py['for_patient_name'] == 'Tomás' and 'Tomás' in py['description'], 'payment names the child')
ok(call('POST', '/payments', recep, {'patient_id': school, 'method': 'cash', 'items': [{'amount_cents': 100, 'appointment_id': t1, 'for_patient_id': rui}]}).status_code == 400, 'can\'t pay for someone else\'s child')
ok(call('POST', '/payments', recep, {'patient_id': other_inst, 'method': 'cash', 'items': [{'amount_cents': 100, 'appointment_id': l1, 'for_patient_id': lia}]}).status_code == 400, 'another institution can\'t pay it')

# ── a package bought by the institution: any child uses it, and earlier unpaid visits move onto it ──
r = call('POST', f'/patients/{school}/plans', recep, {'product_id': prods['pack10']['id'], 'starts_on': (today - timedelta(days=5)).isoformat()})
ok(r.status_code == 200 and r.json()['attached'] == 1, 'institution buys a pack; Lia\'s unpaid session moves onto it'); pk = r.json()['id']
t2 = appt(tomas, days_ago=1).json()['ids'][0]; done(t2)
m = money(school)
pl = next(p for p in m['plans'] if p['id'] == pk)
ok(pl['used'] == 2 and pl['remaining'] == 8, 'both children use the institution\'s pack (2 used)')
ok([o['type'] for o in m['owed']] == ['plan'], 'owed: only the pack price')
ok(any(p['id'] == pk for p in money(tomas)['plans']), 'the child\'s Payments tab shows the institution\'s pack')
ok(any(p['id'] == pk for p in call('GET', f'/patients/{tomas}', recep).json()['plans']), 'and the child\'s file header too')

# ── a child whose parents pay ──
ok(call('PATCH', f'/patients/{lia}', recep, {'bill_to_institution': False}).status_code == 200, 'Lia: parents pay')
l2 = appt(lia, days_ago=1, hour=12).json()['ids'][0]; done(l2)
ml = money(lia)
ok(ml['billed_to'] is None and len(ml['owed']) == 1 and ml['owed'][0]['child_id'] is None, 'Lia owes her own session, no institution pack used')

# ── converting ──
ok(call('PATCH', f'/patients/{school}', recep, {'kind': 'person'}).status_code == 400, 'an institution with children can\'t become a person')
rui_next = appt(rui, days_ago=-3).json()['ids'][0]
ok(call('PATCH', f'/patients/{rui}', recep, {'kind': 'institution'}).status_code == 400, 'a file with bookings ahead can\'t become an institution')
call('PATCH', f'/appointments/{rui_next}', recep, {'status': 'cancelled'})
ok(call('PATCH', f'/patients/{rui}', recep, {'kind': 'institution'}).status_code == 200, 'then it can')
ok(call('PATCH', f'/patients/{lia}', recep, {'institution_id': None}).status_code == 200 and call('GET', f'/patients/{lia}', recep).json()['institution'] is None, 'unlink a child')
ok(call('PATCH', f'/patients/{other_inst}', recep, {'kind': 'person'}).status_code == 200, 'an institution with no children can become a person')

print('\nALL PASSED' if not fails else f'\n{fails} FAILED')
sys.exit(1 if fails else 0)
