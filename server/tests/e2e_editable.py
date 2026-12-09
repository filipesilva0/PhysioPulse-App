# End-to-end test of "everything editable" (owner, 8 Dec 2026): payments corrected or deleted while not invoiced
# (invoiced ones voided, a void undone), several per-visit prices with one usual price and a patient's own price
# ("Como paga"), deleting a product added by mistake, a package started before it was in the app ("the next session
# is number N"), and quick recordings linked to a patient later. Needs a running server with an EMPTY database.
# Start it with AUDIO_DIR set. Run: pip install requests pyotp && python3 server/tests/e2e_editable.py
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

# ── payments: correct, delete, void, undo ──
p1 = patient('Ana Duarte')
r = call('POST', '/payments', recep, {'patient_id': p1, 'method': 'cash', 'items': [{'amount_cents': 2000, 'description': 'Sessão'}]})
ok(r.status_code == 200, 'reception records a payment')
r2 = call('POST', '/payments', recep, {'patient_id': p1, 'method': 'cash', 'items': [{'amount_cents': 2000, 'description': 'Sessão'}]})
pays = money(p1)['payments']; ok(len(pays) == 2, 'the duplicate is there too')
a, b = pays[0]['id'], pays[1]['id']
r = call('PATCH', f'/payments/{a}', recep, {'amount_cents': 2500, 'method': 'mbway', 'description': 'Sessão de hoje'})
ok(r.status_code == 200, 'whoever recorded it corrects amount, method and description the same day: ' + r.text)
pa = [x for x in money(p1)['payments'] if x['id'] == a][0]
ok(pa['amount_cents'] == 2500 and pa['method'] == 'mbway' and pa['description'] == 'Sessão de hoje', 'the correction is saved')
r = call('PATCH', f'/payments/{a}', ther, {'amount_cents': 100})
ok(r.status_code == 403, 'someone else (not the owner) can’t correct it')
r = call('PATCH', f'/payments/{a}', owner, {'received_on': (today + timedelta(days=2)).isoformat()})
ok(r.status_code == 400, 'no future date')
r = call('PATCH', f'/payments/{a}', owner, {'amount_cents': 0})
ok(r.status_code == 400, 'no zero amount')
r = call('DELETE', f'/payments/{b}', ther)
ok(r.status_code == 403, 'someone else can’t delete it')
r = call('DELETE', f'/payments/{b}', owner)
ok(r.status_code == 200, 'the owner deletes the duplicate')
ok(len(money(p1)['payments']) == 1, 'it’s gone')
r = call('PATCH', f'/payments/{a}', recep, {'invoice_number': 'FR 2026/1'})
ok(r.status_code == 200, 'invoice number added')
r = call('PATCH', f'/payments/{a}', owner, {'amount_cents': 3000})
ok(r.status_code == 409, 'an invoiced payment can’t be changed')
r = call('DELETE', f'/payments/{a}', owner)
ok(r.status_code == 409, 'an invoiced payment can’t be deleted')
r = call('POST', f'/payments/{a}/void', owner, {'reason': 'Valor errado'})
ok(r.status_code == 200, 'it is voided instead')
r = call('POST', f'/payments/{a}/unvoid', owner)
ok(r.status_code == 200 and not [x for x in money(p1)['payments'] if x['id'] == a][0]['voided_at'], 'the void is undone')
log = call('GET', '/access-log?limit=200', owner).json()
acts = {x.get('action') for x in (log.get('rows') if isinstance(log, dict) else log)}
ok({'payment.corrected', 'payment.deleted', 'payment.unvoided'} <= acts, 'corrections, deletes and undos are in the access log')
if os.environ.get('PSQL_URL'):
    out = subprocess.run(['psql', os.environ['PSQL_URL'], '-tAc', f"DELETE FROM payments WHERE id = '{a}'"], capture_output=True, text=True)
    ok('invoiced payment' in out.stderr, 'the database itself refuses to delete an invoiced payment')

# ── per-visit prices ──
r = call('POST', '/products', owner, {'kind': 'visit', 'visit_kind': 'session', 'name_pt': 'Sessão institucional', 'name_en': 'Institution session',
                                       'price_cents': 1500, 'active': True, 'vat_exempt': True, 'shareable': False, 'instalments': 1, 'includes_assessment': False, 'sort': 5, 'applies_to': 'session'})
ok(r.status_code == 200, 'a second price for a session is accepted: ' + r.text)
inst = r.json()['id']
prods = {p['id']: p for p in call('GET', '/products', recep).json()}
ok(prods[inst]['is_default'] is False and any(p['is_default'] and p['visit_kind'] == 'session' for p in prods.values()), 'the first stays the usual price')
p2 = patient('Escola Azul')
r = call('PATCH', f'/patients/{p2}', recep, {'price_product_id': inst})
ok(r.status_code == 200, 'reception sets the patient’s price (Como paga)')
r = call('PATCH', f'/patients/{p2}', recep, {'price_product_id': [p for p in prods.values() if p['kind'] == 'pack'][0]['id']})
ok(r.status_code == 400, 'only a per-visit price can be someone’s price')
aid = appt(p2); done(aid)
owed = money(p2)['owed']
ok(owed and owed[0]['due_cents'] == 1500, 'a done session costs the patient’s own price (15 €): ' + str(owed))
aid1 = appt(p1, days_ago=2); done(aid1)
ok(any(o['due_cents'] == 2000 for o in money(p1)['owed']), 'others still pay the usual price')
r = call('PATCH', f'/products/{inst}', owner, {'is_default': True})
prods = {p['id']: p for p in call('GET', '/products', recep).json()}
ok(prods[inst]['is_default'] and sum(1 for p in prods.values() if p['is_default'] and p['visit_kind'] == 'session') == 1, 'another price becomes the usual one, alone')
r = call('DELETE', f'/products/{inst}', owner)
ok(r.status_code == 409, 'a price that is someone’s price can’t be deleted (retire it)')
r = call('POST', '/products', owner, {'kind': 'pack', 'name_pt': 'Engano', 'name_en': 'Mistake', 'price_cents': 100, 'sessions': 2, 'active': True,
                                       'vat_exempt': True, 'shareable': False, 'instalments': 1, 'includes_assessment': False, 'sort': 1, 'applies_to': 'session'})
mid = r.json()['id']
ok(call('DELETE', f'/products/{mid}', recep).status_code == 403, 'only the owner deletes products')
ok(call('DELETE', f'/products/{mid}', owner).status_code == 200, 'a product added by mistake is deleted')
ok(mid not in {p['id'] for p in call('GET', '/products?all=true', owner).json()}, 'it’s gone from the price list')

# ── a package already started: which session this is ──
p3 = patient('Carla Mota')
pack = [p for p in call('GET', '/products', recep).json() if p['code'] == 'pack10'][0]
r = call('POST', f'/patients/{p3}/plans', recep, {'product_id': pack['id'], 'prior_used': 3, 'starts_on': (today - timedelta(days=20)).isoformat()})
ok(r.status_code == 200, 'a package added with 3 sessions already done')
plid = r.json()['id']
pl = [x for x in money(p3)['plans'] if x['id'] == plid][0]
ok(pl['used'] == 3 and pl['remaining'] == 7 and pl['prior_used'] == 3, 'it shows 3 used, 7 left')
done(appt(p3))
pl = [x for x in money(p3)['plans'] if x['id'] == plid][0]
ok(pl['used'] == 4 and pl['remaining'] == 6, 'the next session counts as the 4th')
r = call('PATCH', f'/plans/{plid}', recep, {'prior_used': 1})
pl = [x for x in money(p3)['plans'] if x['id'] == plid][0]
ok(r.status_code == 200 and pl['used'] == 2 and pl['remaining'] == 8, 'the count is corrected later')
ok(call('PATCH', f'/plans/{plid}', recep, {'prior_used': 10}).status_code == 400, 'not more than the package has')
ok(call('POST', f'/patients/{p3}/plans', recep, {'product_id': pack['id'], 'prior_used': 10}).status_code == 400, 'nor when adding it')
r = call('POST', f'/patients/{p3}/plans', recep, {'product_id': pack['id'], 'prior_used': 9})
last = r.json()['id']
for i in range(2): done(appt(p3, days_ago=3 + i, hour=9 + i))
pls = {x['id']: x for x in money(p3)['plans']}
ok(pls[last]['remaining'] >= 0, 'a package never goes below zero')

# ── quick recordings ──
ok(call('PATCH', f'/staff/{ther_id}', owner, {'ai_enabled': True}).status_code == 200, 'AI on for the therapist')
r = call('POST', '/recordings', ther, {'template': 'progress', 'lang': 'pt'})
ok(r.status_code == 200, 'a quick recording starts without a patient: ' + r.text)
rid = r.json()['id']
ok(call('POST', '/recordings', recep, {}).status_code == 403, 'reception can’t record')
pcm = base64.b64encode(b'\x00\x01' * 16000 * 12).decode()
ok(call('PUT', f'/recordings/{rid}/chunks/0', ther, {'data': pcm}).status_code == 200, 'audio arrives')
ok(call('POST', f'/recordings/{rid}/finish', ther).status_code == 200, 'it finishes')
u = call('GET', '/recordings/unlinked', ther).json()['recordings']
ok([x['id'] for x in u] == [rid], 'it waits in Por associar')
ok(call('GET', '/recordings/unlinked', owner).json()['recordings'][0]['id'] == rid, 'the owner sees it too')
other = join('therapist', 'rui@clinica.pt')[0]
r = call('GET', '/recordings/unlinked', other)
ok(r.status_code == 403 or r.json()['recordings'] == [], 'another therapist doesn’t see it')
a3 = appt(p3, days_ago=0, hour=8)
ok(call('POST', f'/recordings/{rid}/link', ther, {'patient_id': p3, 'appointment_id': aid}).status_code == 400, 'not to another patient’s appointment')
r = call('POST', f'/recordings/{rid}/link', ther, {'patient_id': p3, 'appointment_id': a3})
ok(r.status_code == 200, 'linked to the patient and today’s session')
ok(call('GET', '/recordings/unlinked', ther).json()['recordings'] == [], 'no longer waiting')
ok(rid in [x['id'] for x in call('GET', f'/patients/{p3}/recordings', ther).json()['recordings']], 'it’s in the patient’s file')
ok(call('POST', f'/recordings/{rid}/link', ther, {'patient_id': p1}).status_code == 409, 'it can’t be moved to someone else afterwards')
ok(call('DELETE', f'/recordings/{rid}', ther).status_code == 200, 'and can be deleted')

print('\nALL PASSED' if not fails else f'\n{fails} FAILED')
sys.exit(1 if fails else 0)
