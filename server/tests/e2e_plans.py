# End-to-end test of plan changes (critique of 2 Dec 2026): change a plan in one step, sessions carried from one
# package to the next, a package kept alongside a monthly plan, a monthly plan ending before the next starts,
# plans in the patient file (everyone, reception included) and in the patient list, and no "done" before a visit starts.
# Needs a running server with an EMPTY database.
# Run: pip install requests pyotp && python3 server/tests/e2e_plans.py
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
def appt(pid, kind='session', days_ago=1, hour=10, th=None, **kw):
    s = (datetime.now() - timedelta(days=days_ago)).replace(hour=hour, minute=0, second=0, microsecond=0).astimezone()
    body = {'kind': kind, 'starts_at': s.isoformat(), 'ends_at': (s + timedelta(minutes=45)).isoformat(), 'therapist_id': th or ther_id,
            'patient_id': pid, 'allow_overlap': True, **kw}
    if kind == 'home': body['address'] = 'Rua A'
    r = call('POST', '/appointments', recep, body); assert r.status_code == 200, r.text
    return r.json()['ids'][0]
def done(aid, tok=None): return call('PATCH', f'/appointments/{aid}', tok or recep, {'status': 'done'})
def money(pid, tok=None): return call('GET', f'/patients/{pid}/money', tok or recep).json()

def patient(name):
    return call('POST', '/patients', recep, {'name': name, 'therapist_id': ther_id, 'nif': valid_nif(next(_nifs))}).json()['id']
def plan(pid, plan_id): return next(p for p in money(pid)['plans'] if p['id'] == plan_id)
maria, joao, ines = patient('Maria Santos'), patient('João Pires'), patient('Inês Costa')

# ── a new patient can start on a plan; the file and the list show it ──
p5 = call('POST', f'/patients/{maria}/plans', recep, {'product_id': prods['pack5']['id'], 'starts_on': (today - timedelta(days=10)).isoformat()}).json()['id']
f = call('GET', f'/patients/{maria}', recep).json()
ok([p['id'] for p in f.get('plans', [])] == [p5] and f['plans'][0]['remaining'] == 5, 'reception sees the active package in the file (5 left)')
f = call('GET', f'/patients/{maria}', ther).json()
ok(len(f['plans']) == 1, 'therapist sees it too')
lst = {p['id']: p for p in call('GET', '/patients', recep).json()}
ok(lst[maria]['plan'] and lst[maria]['plan']['name_pt'] == prods['pack5']['name_pt'] and lst[joao]['plan'] is None, 'patient list names the plan (or none)')

# ── pack → bigger pack, carrying the sessions left ──
for d in (3, 2): done(appt(maria, days_ago=d))
ok(plan(maria, p5)['remaining'] == 3, 'two sessions used: 3 left')
r = call('POST', f'/plans/{p5}/change', recep, {'product_id': prods['pack10']['id'], 'carry': True})
ok(r.status_code == 200 and r.json()['carried'] == 3, 'change to the pack of 10, carrying 3 sessions'); p10 = r.json()['id']
old, new = plan(maria, p5), plan(maria, p10)
ok(old['status'] == 'ended' and new['status'] == 'active', 'old pack ended, new one active')
ok(new['sessions'] == 13 and new['remaining'] == 13 and 'Inclui 3' in new['note'], 'new pack has 10 + 3 sessions, with a note')
ok(any(o.get('plan_id') == p10 and o['due_cents'] == prods['pack10']['price_cents'] for o in money(maria)['owed']), 'the new pack is owed at its price')
f = call('GET', f'/patients/{maria}', recep).json()
ok([p['id'] for p in f['plans']] == [p10], 'only the new plan shows in the file')
ok(call('POST', f'/plans/{p5}/change', recep, {'product_id': prods['pack10']['id']}).status_code == 409, 'an ended plan can’t be changed again')
a = appt(maria, days_ago=0, hour=0); done(a)
ok(plan(maria, p10)['remaining'] == 12, 'next session uses the new pack')
log = call('GET', f'/access-log?subject_type=patient&subject_id={maria}&limit=100', owner).json()
ok(any(l['action'] == 'plan.changed' for l in log), 'the change is in the access log')

# ── pack → monthly, keeping the package for the sessions left ──
pj = call('POST', f'/patients/{joao}/plans', recep, {'product_id': prods['pack5']['id']}).json()['id']
r = call('POST', f'/plans/{pj}/change', recep, {'product_id': prods['cc4']['id'], 'keep_old': True, 'carry': True})
ok(r.status_code == 200 and r.json()['kept_old'] and r.json()['carried'] == 0, 'pack kept alongside the new monthly plan (nothing carried to a monthly plan)')
cj = r.json()['id']
ok(plan(joao, pj)['status'] == 'active' and plan(joao, cj)['status'] == 'active', 'both active')
ok(len(call('GET', f'/patients/{joao}', recep).json()['plans']) == 2, 'the file lists both')

# ── monthly → monthly from the 1st of next month ──
first_next = (today.replace(day=28) + timedelta(days=4)).replace(day=1)
r = call('POST', f'/plans/{cj}/change', recep, {'product_id': prods['cc8']['id'], 'starts_on': first_next.isoformat()})
ok(r.status_code == 200, 'monthly plan changed from the 1st of next month'); c8 = r.json()['id']
ok(plan(joao, cj)['status'] == 'ended' and plan(joao, cj)['ended_on'] == (first_next - timedelta(days=1)).isoformat(), 'old monthly plan ends the day before')
owed = money(joao)['owed']
ok(any(o.get('plan_id') == cj and o['month'] == this_month + '-01' for o in owed) and not any(o.get('plan_id') == c8 for o in owed), 'this month is charged on the old plan only')
ok(call('POST', f'/plans/{c8}/change', recep, {'product_id': prods['cc4']['id'], 'keep_old': True}).status_code == 400, 'only a package can be kept')
ok(call('POST', f'/plans/{c8}/change', recep, {'product_id': prods['single']['id']}).status_code == 400, 'a visit price is not a plan')
ok(call('POST', f'/plans/{c8}/change', recep, {'product_id': prods['cc4']['id'], 'starts_on': '2020-01-01'}).status_code == 400, 'start date must be near today')
r = call('POST', f'/plans/{c8}/change', recep, {'product_id': prods['cc4']['id'], 'starts_on': 'not-a-date'})
ok(r.status_code == 400, 'a bad date is refused cleanly')
ok(call('POST', f'/plans/{c8}/change', recep, {'product_id': prods['cc4']['id'], 'starts_on': first_next.isoformat()}).status_code == 200, '…and the server still works after it')

# ── no done/missed before the visit starts ──
fut = appt(ines, days_ago=-1)
r = done(fut); ok(r.status_code == 400 and 'started' in r.json()['message'], 'tomorrow’s session can’t be marked done')
ok(call('PATCH', f'/appointments/{fut}', recep, {'status': 'no_show'}).status_code == 400, '…or missed')
ok(call('PATCH', f'/appointments/{fut}', recep, {'status': 'cancelled'}).status_code == 200, 'but it can be cancelled')
soon = (datetime.now() + timedelta(minutes=10)).replace(second=0, microsecond=0).astimezone()
sid = call('POST', '/appointments', recep, {'kind': 'session', 'starts_at': soon.isoformat(), 'ends_at': (soon + timedelta(minutes=45)).isoformat(), 'therapist_id': ther_id, 'patient_id': ines, 'allow_overlap': True}).json()['ids'][0]
ok(done(sid).status_code == 200, 'a session starting in 10 minutes can be marked done (early finish)')
ok(call('PATCH', f'/appointments/{sid}', recep, {'status': 'done', 'starts_at': (soon + timedelta(days=1)).isoformat(), 'ends_at': (soon + timedelta(days=1, minutes=45)).isoformat()}).status_code == 400, 'moving it to tomorrow while marking it done is refused')
r = call('POST', f"/appointments", ther, {'kind': 'class', 'title': 'Pilates', 'starts_at': (soon + timedelta(days=1)).isoformat(), 'ends_at': (soon + timedelta(days=1, hours=1)).isoformat(), 'therapist_id': ther_id, 'capacity': 4, 'allow_overlap': True})
cls = r.json()['ids'][0]
call('POST', f'/appointments/{cls}/attendees', recep, {'patient_id': ines})
ok(call('PATCH', f'/appointments/{cls}/attendees/{ines}', recep, {'attended': True}).status_code == 400, 'class attendance can’t be marked before the class')

print('\n' + ('ALL PASSED' if not fails else f'{fails} FAILED'))
sys.exit(1 if fails else 0)
