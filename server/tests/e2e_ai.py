# End-to-end test of the local-AI settings (Settings › Local AI): the owner sets the AI server's address, model and
# key in the app (an OpenAI-compatible server: llama.cpp / Lotus, 5 Dec 2026); only local/private addresses; tried
# before saving; kept in the database (the key sealed); logged without patient data or the key.
# Needs a running server with an EMPTY database, started with AI_URL=http://127.0.0.1:11999 AI_MODEL=gemma3:12b
# (this test runs stand-ins: 11999 = "the server's", 11998 = "another clinic computer", 11996 = busy, 11995 = keyed,
# 11994 = no vision). PSQL_URL adds database checks.
# Run: PSQL_URL=postgres://… python3 server/tests/e2e_ai.py
import os, sys, json, threading, subprocess, requests, pyotp
from http.server import BaseHTTPRequestHandler, HTTPServer

# Phase 3: every request carries the app's device key; the clinic's first computer is approved at setup.
DEVICE_KEY = os.environ.get('DEVICE_KEY', 'a1' * 32)
B = os.environ.get('BASE', 'http://127.0.0.1:8080') + '/api'
PSQL = os.environ.get('PSQL_URL')
H = {'X-Device': 'Gabinete-1', 'X-Device-Key': DEVICE_KEY}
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

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fake_llama
srv = fake_llama.start(11999, ['gemma3:12b'], lambda b: {'content': 'Rascunho do servidor.'})
pc = fake_llama.start(11998, ['gemma4:12b', 'qwen3:14b'], lambda b: {'content': '<think>a pensar</think>Rascunho do PC da IA.'})
on_server, on_pc = srv.seen, pc.seen
busy = fake_llama.start(11996, ['m'], lambda b: {'content': 'x'}, status=503)
keyed = fake_llama.start(11995, ['gemma-4-e4b'], lambda b: {'content': 'Rascunho com chave.'}, key='s3cret')
blind = fake_llama.start(11994, ['text-only'], lambda b: {'content': '{}'}, vision=False)

r = call('POST', '/setup', json={'clinic_name': 'Clínica Teste', 'name': 'Filipe Sousa', 'email': 'filipe@clinica.pt', 'password': 'correct horse battery'})
if r.status_code != 200: sys.exit('needs an EMPTY database: ' + r.text)
e = r.json(); owner = call('POST', '/auth/verify', json={'challenge': e['challenge'], 'code': pyotp.TOTP(e['secret']).now()}).json()['token']
def join(role, email):
    code = call('POST', '/invites', owner, {'role': role}).json()['code']
    e = call('POST', '/auth/signup', json={'invite': code, 'name': email.split('@')[0].title(), 'email': email, 'password': 'another long password'}).json()
    return call('POST', '/auth/verify', json={'challenge': e['challenge'], 'code': pyotp.TOTP(e['secret']).now()}).json()['token']
ther = join('therapist', 'ana@clinica.pt')
recep = join('reception', 'rita@clinica.pt')

# ── defaults come from the server's environment ──
s = call('GET', '/ai/settings', owner).json()
ok(s['url'] == 'http://127.0.0.1:11999' and s['model'] == 'gemma3:12b' and not s['url_in_app'] and not s['model_in_app'], f'defaults from AI_URL/AI_MODEL: {s}')
st = call('GET', '/ai/status', owner).json()
ok(st['available'] and st['models'] == ['gemma3:12b'], f'status lists the models: {st}')

# ── only the owner ──
for tok, who in ((ther, 'therapist'), (recep, 'reception')):
    ok(call('GET', '/ai/settings', tok).status_code == 403, f'{who} can’t read AI settings')
    ok(call('PUT', '/ai/settings', tok, {'url': '100.86.97.21'}).status_code == 403, f'{who} can’t change AI settings')
    ok(call('POST', '/ai/test', tok, {'url': '127.0.0.1:11998'}).status_code == 403, f'{who} can’t test an address')

# ── never an internet address ──
for bad in ('8.8.8.8', 'https://100.86.97.21', 'api.openai.com', 'http://example.com:11434', '100.128.0.1', '127.0.0.1:11998/api', 'pc-ia', 'ollama'):
    r = call('PUT', '/ai/settings', owner, {'url': bad})
    ok(r.status_code == 400, f'refuses {bad!r} ({r.status_code})')
ok(call('PUT', '/ai/settings', owner, {'url': '127.0.0.1:11998', 'model': 'a b; rm'}).status_code == 400, 'refuses a bad model name')
ok(call('GET', '/ai/settings', owner).json()['url'] == 'http://127.0.0.1:11999', 'nothing changed after refusals')

# ── try before saving: nothing is stored ──
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11998', 'model': 'gemma4:12b'}).json()
ok(t['available'] and t['url'] == 'http://127.0.0.1:11998' and set(t['models']) == {'gemma4:12b', 'qwen3:14b'}, f'test reaches the other computer: {t}')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11998', 'model': 'gemma3:12b'}).json()
ok(not t['available'] and t['reason'] == 'no_model' and 'gemma4:12b' in t['models'], 'test says when the model isn’t there, and lists what is')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11997'}).json()
ok(not t['available'] and t['reason'] == 'offline', 'test says when nothing answers')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11998', 'model': 'gemma4:12b'}).json()
ok(t['vision'] is True and t['tools'] is True, f'test reports pictures and tools: {t}')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11994', 'model': 'text-only'}).json()
ok(t['available'] and t['vision'] is False, 'test says when the model can’t read pictures')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11996'}).json()
ok(not t['available'] and t['reason'] == 'busy', f'busy is told apart from offline: {t}')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11995'}).json()
ok(not t['available'] and t['reason'] == 'bad_key', f'a missing key is told apart from offline: {t}')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11995', 'key': 'wrong'}).json()
ok(t['reason'] == 'bad_key', 'a wrong key too')
t = call('POST', '/ai/test', owner, {'url': '127.0.0.1:11995', 'model': 'gemma-4-e4b', 'key': 's3cret'}).json()
ok(t['available'] and t['models'] == ['gemma-4-e4b'], f'the right key works: {t}')
ok(call('POST', '/ai/test', owner, {'url': '127.0.0.1:11995', 'key': 'has space'}).status_code == 400, 'refuses a key with spaces')
ok(not call('GET', '/ai/settings', owner).json()['key_set'], 'testing a key saved nothing')
ok(call('GET', '/ai/settings', owner).json()['url'] == 'http://127.0.0.1:11999', 'testing saved nothing')

# ── save: used straight away, kept in the database, logged ──
r = call('PUT', '/ai/settings', owner, {'url': ' http://127.0.0.1:11998/ ', 'model': 'gemma4:12b'})
ok(r.status_code == 200 and r.json()['available'], f'saved and reachable: {r.text}')
s = call('GET', '/ai/settings', owner).json()
ok(s['url'] == 'http://127.0.0.1:11998' and s['model'] == 'gemma4:12b' and s['url_in_app'] and s['model_in_app'] and s['server_url'] == 'http://127.0.0.1:11999', f'settings show the app’s choice: {s}')
if PSQL:
    ok(sql("SELECT ai_url || ' ' || ai_model FROM clinic") == 'http://127.0.0.1:11998 gemma4:12b', 'kept in the database')
    ok(sql("SELECT count(*) FROM access_log WHERE action = 'ai.settings_changed' AND detail = 'http://127.0.0.1:11998 · gemma4:12b'") == '1', 'the change is in the access log')

pid = call('POST', '/patients', recep, {'name': 'Joana Ribeiro'}).json()['id']
call('PUT', f'/patients/{pid}/anamnesis', ther, {'main_complaint': 'Cervicalgia', 'goals': '', 'regions': [], 'red_flags': []})
n_server, n_pc = len(on_server), len(on_pc)
d = call('POST', f'/patients/{pid}/letters/ai-draft', owner, {'lang': 'pt'})
ok(d.status_code == 200 and d.json()['text'] == 'Rascunho do PC da IA.' and d.json()['model'] == 'gemma4:12b', f'the draft comes from the new computer and model, thinking removed: {d.text}')
ok(len(on_server) == n_server and any(p == '/v1/chat/completions' and b['model'] == 'gemma4:12b' and b['stream'] for (_, p, b) in on_pc[n_pc:]), 'the old address was not used')

# Model only: keeps the server's address.
r = call('PUT', '/ai/settings', owner, {'url': '', 'model': 'qwen3:14b'})
s = call('GET', '/ai/settings', owner).json()
ok(s['url'] == 'http://127.0.0.1:11999' and not s['url_in_app'] and s['model'] == 'qwen3:14b', f'empty address = the server’s again: {s}')
ok(not r.json()['available'] and r.json()['reason'] == 'no_model', 'and says the server’s AI doesn’t have that model')
d = call('POST', f'/patients/{pid}/letters/ai-draft', owner, {'lang': 'pt'})
ok(d.status_code == 409 and d.json()['error'] == 'ai_no_model', 'a draft then says the model is missing')

# Offline: a clear code and the address it tried.
call('PUT', '/ai/settings', owner, {'url': '127.0.0.1:11997', 'model': 'gemma4:12b'})
d = call('POST', f'/patients/{pid}/letters/ai-draft', owner, {'lang': 'pt'})
ok(d.status_code == 409 and d.json()['error'] == 'ai_offline' and d.json()['details']['url'] == 'http://127.0.0.1:11997', f'offline says which address: {d.text}')

# Busy: its own code.
call('PUT', '/ai/settings', owner, {'url': '127.0.0.1:11996', 'model': ''})
d = call('POST', f'/patients/{pid}/letters/ai-draft', owner, {'lang': 'pt'})
ok(d.status_code == 409 and d.json()['error'] == 'ai_busy', f'busy says so: {d.text}')

# A key: saved sealed, sent as a bearer token, never returned or logged.
r = call('PUT', '/ai/settings', owner, {'url': '127.0.0.1:11995', 'model': 'gemma-4-e4b', 'key': 's3cret'})
ok(r.status_code == 200 and r.json()['available'], f'saved with the key and reachable: {r.text}')
s = call('GET', '/ai/settings', owner)
ok(s.json()['key_set'] and s.json()['key_in_app'] and not s.json()['server_key_set'], 'settings say a key is set')
ok('s3cret' not in s.text and 's3cret' not in r.text, 'no route returns the key')
d = call('POST', f'/patients/{pid}/letters/ai-draft', owner, {'lang': 'pt'})
ok(d.status_code == 200 and d.json()['text'] == 'Rascunho com chave.', f'drafts work with the key: {d.text}')
ok(any(h.get('authorization') == 'Bearer s3cret' for h in keyed.headers), 'the key goes as a bearer token')
r = call('PUT', '/ai/settings', owner, {'speech_url': ''})
ok(call('GET', '/ai/settings', owner).json()['url'] == 'http://127.0.0.1:11995', 'saving only the speech address keeps the AI address')
if PSQL:
    ok(sql("SELECT ai_key FROM clinic").startswith('v1:') and 's3cret' not in sql("SELECT ai_key FROM clinic"), 'the key is stored sealed')
    ok(sql("SELECT count(*) FROM access_log WHERE detail LIKE '%s3cret%'") == '0', 'the key is never in the access log')
    ok(sql("SELECT count(*) FROM access_log WHERE action = 'ai.settings_changed' AND detail LIKE '%key changed%'") == '1', 'the access log says the key changed')
r = call('PUT', '/ai/settings', owner, {'key': ''})
ok(not call('GET', '/ai/settings', owner).json()['key_set'] and call('GET', '/ai/settings', owner).json()['url'] == 'http://127.0.0.1:11995', 'the key can be removed, keeping the address')
d = call('POST', f'/patients/{pid}/letters/ai-draft', owner, {'lang': 'pt'})
ok(d.status_code == 409 and d.json()['error'] == 'ai_bad_key', f'without it, drafts say the key was refused: {d.text}')

# Back to the server's settings.
call('PUT', '/ai/settings', owner, {'url': '', 'model': ''})
s = call('GET', '/ai/settings', owner).json()
ok(s['url'] == 'http://127.0.0.1:11999' and s['model'] == 'gemma3:12b' and not s['url_in_app'] and not s['model_in_app'], 'both empty = the server’s settings')
if PSQL:
    ok(sql("SELECT coalesce(ai_url,'-') || coalesce(ai_model,'-') FROM clinic") == '--', 'cleared in the database')

print(f'\n{fails} failed' if fails else '\nall passed')
sys.exit(1 if fails else 0)
