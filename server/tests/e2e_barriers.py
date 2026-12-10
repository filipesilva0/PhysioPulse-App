# End-to-end test of the editing barriers removed on 10 Dec 2026 (claude/BARRIERS.md): "Por sessão" plans
# (30 € each home visit), packages for home visits, forgiving or re-pricing what's owed (sessions, classes, package
# balances, past months), correcting a sold plan, moving a payment to what it paid for or to someone else, changing
# an appointment's type or patient, discharging and reactivating, prescriptions ended or deleted, corrected tests,
# note corrections, salary corrections and A tratar snoozes. Needs a running server with an EMPTY database.
# Run: pip install requests pyotp && python3 server/tests/e2e_barriers.py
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

def owed(pid, tok=None): return money(pid, tok or owner)['owed']
def due(pid): return money(pid, owner)['due_cents']
def p(method, path, body=None, tok=None): return call(method, path, tok or owner, body)

# ── "Por sessão": 30 € each home visit ──
casa = patient('Dona Casa')
r = p('POST', f'/patients/{casa}/plans', {'kind': 'per_visit', 'applies_to': 'home'}, recep); ok(r.status_code == 400, 'a per-session plan needs a price')
r = p('POST', f'/patients/{casa}/plans', {'kind': 'per_visit', 'applies_to': 'nowhere', 'price_cents': 3000}, recep); ok(r.status_code == 400, 'and a known kind of visit')
r = p('POST', f'/patients/{casa}/plans', {'kind': 'per_visit', 'applies_to': 'home', 'price_cents': 3000}, recep); ok(r.status_code == 200, 'reception puts a patient on 30 € per home visit')
pv = r.json()['id']
pl = [x for x in money(casa)['plans'] if x['id'] == pv][0]
ok(pl['kind'] == 'per_visit' and pl['price_cents'] == 3000 and pl['applies_to'] == 'home' and pl['status'] == 'active', 'the plan is in the file, with its price')
h1 = appt(casa, 'home', days_ago=2); done(h1)
o = owed(casa); ok(len(o) == 1 and o[0]['due_cents'] == 3000, 'a done home visit is owed at 30 €, not the usual 40 €')
s1 = appt(casa, 'session', days_ago=2, hour=15); done(s1)
o = owed(casa); ok(sorted(x['due_cents'] for x in o) == [2000, 3000], 'a clinic session still uses the usual price (the plan is for home visits)')
ok(not any(x['type'] == 'plan' for x in o), 'a per-session plan is never owed as a whole')
r = p('PATCH', f'/plans/{pv}', {'price_cents': 2500}, recep); ok(r.status_code == 403, 'reception can’t change a sold plan’s price')
r = p('PATCH', f'/plans/{pv}', {'price_cents': 2500}); ok(r.status_code == 200 and r.json()['repriced'] == 1, 'owner changes it to 25 €: the unpaid home visit follows')
ok(sorted(x['due_cents'] for x in owed(casa)) == [2000, 2500], 'what is owed shows the new price')
r = p('POST', f'/patients/{casa}/plans', {'kind': 'per_visit', 'applies_to': 'all', 'price_cents': 1800}, recep); ok(r.status_code == 200, 'a second per-session price for every visit')
ok(sorted(x['due_cents'] for x in owed(casa)) == [1800, 2500], 'the clinic session uses the price for every visit; home keeps its own')
r = p('POST', f'/patients/{casa}/plans', {'kind': 'per_visit', 'applies_to': 'home', 'price_cents': 3500}, recep)
plans = [x for x in money(casa)['plans'] if x['kind'] == 'per_visit']
ok(sum(1 for x in plans if x['status'] == 'active' and x['applies_to'] == 'home') == 1, 'a new home price ends the old one (one at a time)')
# Ending the plan keeps the price for visits it covered.
cur_home = [x for x in plans if x['status'] == 'active' and x['applies_to'] == 'home'][0]
r = p('PATCH', f'/plans/{cur_home["id"]}', {'status': 'ended'}, recep); ok(r.status_code == 200, 'end the per-session plan')
ok(sorted(x['due_cents'] for x in owed(casa)) == [1800, 2500], 'ending a price keeps what it charged for its visits')

# Change plan: from a per-session price to a package and back.
pk = patient('Pacote Casa')
r = p('POST', f'/patients/{pk}/plans', {'kind': 'per_visit', 'applies_to': 'all', 'price_cents': 2200}, recep); pv2 = r.json()['id']
a1 = appt(pk, days_ago=3); done(a1)
ok(owed(pk)[0]['due_cents'] == 2200, 'per-session price for a session')
r = p('POST', f'/plans/{pv2}/change', {'product_id': prods['pack5']['id'], 'starts_on': (today - timedelta(days=5)).isoformat()}, recep)
ok(r.status_code == 200, 'change from per-session to a pack of 5 (backdated)')
o = owed(pk); ok(len(o) == 1 and o[0]['type'] == 'plan', 'the unpaid session moves onto the new package')
r = p('POST', f'/plans/{r.json()["id"]}/change', {'kind': 'per_visit', 'applies_to': 'session', 'price_cents': 2000}, recep)
ok(r.status_code == 200, 'and back to a per-session price')

# ── packages for home visits ──
r = p('POST', '/products', {'kind': 'pack', 'code': 'home10', 'name_pt': '10 domicílios', 'name_en': '10 home visits', 'price_cents': 27000, 'applies_to': 'home', 'sessions': 10, 'valid_months': 6})
ok(r.status_code == 200, 'owner adds a package of 10 home visits'); home10 = r.json().get('id')
hp = patient('Casa Pacote')
r = p('POST', f'/patients/{hp}/plans', {'product_id': home10, 'price_cents': 25000, 'starts_on': (today - timedelta(days=7)).isoformat()}, recep); ok(r.status_code == 200, 'sold with its own price (a discount)')
hpl = r.json()['id']
h2 = appt(hp, 'home', days_ago=1); done(h2)
m = money(hp); pl = [x for x in m['plans'] if x['id'] == hpl][0]
ok(pl['used'] == 1 and pl['price_cents'] == 25000, 'a home visit uses the home package; the sale price was kept')
s2 = appt(hp, 'session', days_ago=1, hour=16); done(s2)
ok(any(x['type'] == 'appointment' and x['due_cents'] == 2000 for x in owed(hp)), 'a clinic session doesn’t use the home package')

# ── forgiving and re-pricing what's owed ──
fp = patient('Perdoa')
a2 = appt(fp, days_ago=4); done(a2)
r = p('PATCH', f'/appointments/{a2}', {'charge_waived': True}, recep); ok(r.status_code == 403, 'reception can’t forgive a charge')
r = p('PATCH', f'/appointments/{a2}', {'charge_waived': True}); ok(r.status_code == 200 and due(fp) == 0, 'owner: Não cobrar removes it from Por receber')
r = p('PATCH', f'/appointments/{a2}', {'charge_waived': False}); ok(due(fp) == 2000, 'Voltar a cobrar brings it back')
r = p('PATCH', f'/appointments/{a2}', {'charge_cents': 1500}); ok(r.status_code == 200 and due(fp) == 1500, 'owner sets this visit’s price to 15 €')
a3 = appt(fp, days_ago=-2)
r = p('PATCH', f'/appointments/{a3}', {'charge_cents': 1500}); ok(r.status_code == 400, 'a visit not done yet has no price to change')
r = p('PATCH', f'/appointments/{a2}', {'charge_cents': 1500, 'scope': 'all'}); ok(r.status_code == 400, 'one appointment at a time')
# classes
cl_s = (datetime.now() - timedelta(days=1)).replace(hour=18, minute=0, second=0, microsecond=0).astimezone()
r = call('POST', '/appointments', recep, {'kind': 'class', 'title': 'Pilates', 'capacity': 6, 'starts_at': cl_s.isoformat(), 'ends_at': (cl_s + timedelta(hours=1)).isoformat(), 'therapist_id': ther_id, 'allow_overlap': True})
cls = r.json()['ids'][0]
call('POST', f'/appointments/{cls}/attendees', recep, {'patient_id': fp})
call('PATCH', f'/appointments/{cls}/attendees/{fp}', recep, {'attended': True})
ok(due(fp) == 2500, 'the class drop-in is owed')
r = p('PATCH', f'/appointments/{cls}/attendees/{fp}', {'charge_waived': True}, recep); ok(r.status_code == 403, 'reception can’t forgive a class')
r = p('PATCH', f'/appointments/{cls}/attendees/{fp}', {'charge_waived': True}); ok(r.status_code == 200 and due(fp) == 1500, 'owner forgives the class')
att = [x for x in call('GET', f'/appointments?from={(today - timedelta(days=2)).isoformat()}&to={today.isoformat()}', owner).json() if x['id'] == cls][0]['attendees'][0]
ok(att['attended'] is True, 'forgiving doesn’t change the attendance')
r = p('PATCH', f'/appointments/{cls}/attendees/{fp}', {'charge_waived': False, 'charge_cents': 800}); ok(due(fp) == 2300, 'or charges another amount')
# package balance
r = p('POST', f'/patients/{fp}/plans', {'product_id': prods['pack10']['id']}, recep); p10 = r.json()['id']
call('POST', '/payments', recep, {'patient_id': fp, 'method': 'cash', 'items': [{'plan_id': p10, 'amount_cents': 15000}]})
ok(any(x['type'] == 'plan' and x['due_cents'] == 2000 for x in owed(fp)), '20 € left to pay on the pack of 10')
r = p('PATCH', f'/plans/{p10}', {'waive_rest': True}, recep); ok(r.status_code == 403, 'reception can’t forgive a balance')
r = p('PATCH', f'/plans/{p10}', {'waive_rest': True}); ok(r.status_code == 200 and not any(x['type'] == 'plan' for x in owed(fp)), 'Perdoar o resto: the balance leaves Por receber')
ok([x for x in money(fp)['plans'] if x['id'] == p10][0]['waived_cents'] == 2000, 'the plan says how much was forgiven')
p('PATCH', f'/plans/{p10}', {'waive_rest': False}); ok(any(x['type'] == 'plan' for x in owed(fp)), 'and it can be owed again')
# monthly: a past month
mp = patient('Mensal')
r = p('POST', f'/patients/{mp}/plans', {'product_id': prods['cc4']['id'], 'starts_on': last_month_day.replace(day=1).isoformat()}, recep); cc = r.json()['id']
months = [x['month'] for x in owed(mp) if x['type'] == 'month']
ok(len(months) == 2, 'two months owed on the monthly plan')
r = p('PATCH', f'/plans/{cc}', {'skip_month': last_month}); ok(r.status_code == 200, 'owner: Não cobrar este mês, for last month')
ok([x['month'][:7] for x in owed(mp) if x['type'] == 'month'] == [this_month], 'only this month is owed now')
p('PATCH', f'/plans/{cc}', {'unskip_month': last_month}); ok(len([x for x in owed(mp) if x['type'] == 'month']) == 2, 'Voltar a cobrar o mês')
r = p('PATCH', f'/plans/{p10}', {'skip_month': last_month}); ok(r.status_code == 400, 'a package has no months')

# ── correcting a sold plan ──
r = p('PATCH', f'/plans/{p10}', {'sessions': 0}); ok(r.status_code == 400, 'sessions must be a number')
a4 = appt(fp, days_ago=1, hour=11); call('PATCH', f'/appointments/{a4}', recep, {'status': 'done', 'plan_id': p10})
r = p('PATCH', f'/plans/{p10}', {'sessions': 12, 'expires_on': (today + timedelta(days=400)).isoformat(), 'note': 'Oferta de 2', 'starts_on': (today - timedelta(days=10)).isoformat()})
ok(r.status_code == 200, 'owner changes sessions, validity, start and note')
pl = [x for x in money(fp)['plans'] if x['id'] == p10][0]
ok(pl['sessions'] == 12 and pl['note'] == 'Oferta de 2' and pl['remaining'] == 12 - pl['used'], 'the package shows it')
r = p('PATCH', f'/plans/{p10}', {'expires_on': (today - timedelta(days=30)).isoformat()}); ok(r.status_code == 400, 'the end can’t be before the start')
r = p('PATCH', f'/plans/{p10}', {'note': 'só a nota'}, recep); ok(r.status_code == 200, 'reception can change the note')

# ── moving a payment ──
lp = patient('Liga Pagamento')
a5 = appt(lp, days_ago=2); done(a5)
r = call('POST', '/payments', recep, {'patient_id': lp, 'method': 'cash', 'items': [{'amount_cents': 2000, 'description': 'Sessão'}]}); py = r.json()['ids'][0]
ok(due(lp) == 2000, 'a payment recorded as “Outro” leaves the session owed')
r = p('PATCH', f'/payments/{py}', {'link': {'appointment_id': a5}}, recep); ok(r.status_code == 200 and due(lp) == 0, 'reception (same day) links it to the session')
other = patient('Outra Pessoa')
r = p('PATCH', f'/payments/{py}', {'link': {'appointment_id': a5}, 'patient_id': other}); ok(r.status_code == 400, 'it can’t point at someone else’s session')
r = p('PATCH', f'/payments/{py}', {'patient_id': other, 'link': {}}); ok(r.status_code == 200 and due(lp) == 2000, 'moved to another patient (not linked)')
r = p('PATCH', f'/payments/{py}', {'patient_id': lp, 'link': {'appointment_id': a5}}); ok(r.status_code == 200 and due(lp) == 0, 'and back')
call('PATCH', f'/payments/{py}', owner, {'invoice_number': 'FT 2026/9'})
r = p('PATCH', f'/payments/{py}', {'patient_id': other, 'link': {}}); ok(r.status_code == 409, 'an invoiced payment can’t move to someone else')
r = p('PATCH', f'/payments/{py}', {'link': {}}); ok(r.status_code == 200 and due(lp) == 2000, '…but what it pays for can still be corrected')
p('PATCH', f'/payments/{py}', {'link': {'appointment_id': a5}})

# ── changing an appointment's type and patient ──
cp = patient('Tipo Errado')
a6 = appt(cp, days_ago=1, hour=12); done(a6)
r = p('PATCH', f'/appointments/{a6}', {'kind': 'home'}, recep); ok(r.status_code == 400, 'a home visit needs an address')
r = p('PATCH', f'/appointments/{a6}', {'kind': 'home', 'address': 'Rua B, 1'}, recep); ok(r.status_code == 200, 'a session becomes a home visit')
ok(owed(cp)[0]['due_cents'] == 4000 and owed(cp)[0]['what'] == 'home', 'its charge follows (home visit price)')
right = patient('Pessoa Certa')
r = p('PATCH', f'/appointments/{a6}', {'patient_id': right}, recep); ok(r.status_code == 200, 'booked on the wrong person: moved to the right one')
ok(due(cp) == 0 and due(right) == 4000, 'the charge moves with it')
r = p('PATCH', f'/appointments/{cls}', {'kind': 'session'}, recep); ok(r.status_code == 400, 'a class can’t become a session')

# ── discharge and reactivate ──
dp = patient('Alta Teste')
r = p('PATCH', f'/patients/{dp}', {'active': False}, recep); ok(r.status_code == 200, 'Dar alta without a letter')
f = call('GET', f'/patients/{dp}', owner).json()['patient']; ok(f['active'] is False and f['discharged_on'] == today.isoformat(), 'the file says since when')
lst = call('GET', '/patients', recep).json(); ok(not any(x['id'] == dp for x in lst), 'not in the usual list')
lst = call('GET', '/patients?status=discharged', recep).json(); ok([x['id'] for x in lst] == [dp], 'Com alta shows only them')
lst = call('GET', '/patients?q=alta%20teste', recep).json(); ok(any(x['id'] == dp and x['active'] is False for x in lst), 'search finds them, marked')
appt(dp, days_ago=-3)
f = call('GET', f'/patients/{dp}', owner).json()['patient']; ok(f['active'] is True and f['discharged_on'] is None, 'booking them again reactivates the file')
p('PATCH', f'/patients/{dp}', {'active': False}); p('PATCH', f'/patients/{dp}', {'active': True})
ok(call('GET', f'/patients/{dp}', owner).json()['patient']['discharged_on'] is None, 'Reativar clears the date')
r = p('PATCH', f'/patients/{dp}', {'seen_at_home': True}, recep); ok(r.status_code == 200 and call('GET', f'/patients/{dp}', owner).json()['patient']['seen_at_home'] is True, 'Atendido em casa is saved')

# ── prescriptions ──
rp = patient('Credencial')
r = call('POST', f'/patients/{rp}/prescriptions', ther, {'doctor': 'Dr. Erro', 'issued_on': today.isoformat(), 'sessions_total': 3}); rx = r.json()['id']
r = call('PATCH', f'/prescriptions/{rx}', ther, {'doctor': 'Dr. Certo', 'sessions_total': 4}); ok(r.status_code == 200, 'a prescription is corrected')
a7 = appt(rp, days_ago=1, hour=9, prescription_id=rx); a8 = appt(rp, days_ago=-4, prescription_id=rx)
done(a7); done(a7)
al = call('GET', '/alerts', owner).json()['prescriptions']
# 3 left: not yet low. Make it low.
call('PATCH', f'/prescriptions/{rx}', ther, {'sessions_total': 2})
ok(any(x['prescription_id'] == rx for x in call('GET', '/alerts', owner).json()['prescriptions']), 'one session left: it warns')
r = call('PATCH', f'/prescriptions/{rx}', ther, {'ended_on': today.isoformat()}); ok(r.status_code == 200, 'Dar por terminada')
ok(not any(x['prescription_id'] == rx for x in call('GET', '/alerts', owner).json()['prescriptions']), 'an ended prescription stops warning')
r = call('DELETE', f'/prescriptions/{rx}', ther); ok(r.status_code == 409, 'one with sessions done can’t be deleted')
r = call('POST', f'/patients/{rp}/prescriptions', ther, {'doctor': 'Engano', 'issued_on': today.isoformat(), 'sessions_total': 5}); rx2 = r.json()['id']
a9 = appt(rp, days_ago=-5, prescription_id=rx2)
r = call('DELETE', f'/prescriptions/{rx2}', recep); ok(r.status_code == 403, 'reception can’t delete one')
r = call('DELETE', f'/prescriptions/{rx2}', ther); ok(r.status_code == 200, 'a mistaken one is deleted')
f = call('GET', f'/patients/{rp}', owner).json(); ok(not any(x['id'] == rx2 for x in f['prescriptions']) and any(x['id'] == a9 and x['status'] == 'booked' for x in f['appointments']), 'its booking stays')

# ── tests ──
r = call('POST', f'/patients/{rp}/tests', ther, {'test_code': 'nprs', 'score': 8, 'taken_on': today.isoformat()}); t1 = r.json()['id']
r = call('POST', f'/patients/{rp}/tests', ther, {'test_code': 'nprs', 'score': 6, 'taken_on': today.isoformat(), 'replaces': t1}); ok(r.status_code == 200, 'a result is corrected')
ts = call('GET', f'/patients/{rp}', owner).json()['tests']; ok(len(ts) == 1 and float(ts[0]['score']) == 6, 'only the corrected one is kept')

# ── note corrections ──
r = call('POST', f'/patients/{rp}/notes', ther, {'text': 'Dor 6/10 no joelho esquerdo.'}); n1 = r.json()['id']
r = call('POST', f'/patients/{rp}/notes', ther, {'text': 'x', 'amends_id': n1}); ok(r.status_code == 400, 'only a signed note can be corrected')
call('POST', f'/notes/{n1}/sign', ther)
r = call('POST', f'/patients/{rp}/notes', ther, {'text': 'Retificação: era o joelho direito.', 'amends_id': n1}); ok(r.status_code == 200, 'a correction to a signed note')
n2 = r.json()['id']
ns = call('GET', f'/patients/{rp}', owner).json()['notes']; ok([x['amends_id'] for x in ns if x['id'] == n2] == [n1], 'it points at the note it corrects')
r = call('POST', f'/patients/{cp}/notes', ther, {'text': 'x', 'amends_id': n1}); ok(r.status_code == 400, 'not another patient’s note')

# ── salary corrections ──
r = call('POST', '/finance/salaries', owner, {'staff_id': ther_id, 'month': this_month, 'gross_cents': 100000, 'method': 'transfer'}); sal = r.json()['id']; ss0 = r.json()['employer_ss_cents']
r = call('PATCH', f'/finance/salaries/{sal}', recep, {'gross_cents': 120000}); ok(r.status_code == 403, 'only the owner corrects salaries')
r = call('PATCH', f'/finance/salaries/{sal}', owner, {'gross_cents': 120000, 'note': 'acerto'}); ok(r.status_code == 200 and r.json()['employer_ss_cents'] == round(ss0 * 1.2), 'owner corrects the amount; Social Security follows')

# ── A tratar ──
r = call('POST', '/attention/snoozes', recep, {'key': 'rx:abc', 'until': (today + timedelta(days=7)).isoformat()}); ok(r.status_code == 200, 'Adiar 1 semana')
call('POST', '/attention/snoozes', recep, {'key': 'plan:xyz'})
ks = {x['key']: x['until'] for x in call('GET', '/attention/snoozes', recep).json()}
ok(ks.get('rx:abc') and 'plan:xyz' in ks and ks['plan:xyz'] is None, 'put off and hidden items are listed for that person')
ok(call('GET', '/attention/snoozes', ther).json() == [], 'not for anyone else')
call('POST', '/attention/snoozes', recep, {'key': 'plan:xyz', 'clear': True}); ok(len(call('GET', '/attention/snoozes', recep).json()) == 1, 'and can be brought back')
call('POST', '/attention/snoozes', recep, {'key': 'old', 'until': (today - timedelta(days=1)).isoformat()})
ok(len(call('GET', '/attention/snoozes', recep).json()) == 1, 'a day that has passed brings it back by itself')

print('\nALL PASSED' if fails == 0 else f'\n{fails} FAILED')
sys.exit(1 if fails else 0)
