# A stand-in for an OpenAI-compatible chat server (llama.cpp's llama-server, Lotus's shared server, Ollama's /v1)
# for the end-to-end tests. Serves GET /v1/models, GET /props and POST /v1/chat/completions (streamed as Server-Sent
# Events, like llama-server, when the request asks for `stream`).
#
#   fake = fake_llama.start(11999, ['gemma-4-e4b'], lambda body: {'content': 'Olá.'}, key='s3cret')
#   fake.seen     -> [(method, path, body)]
#   fake.headers  -> [{lower-cased header: value}]
#
# `script(body)` returns {'content': str} or {'tool_calls': [{'name': str, 'arguments': dict}]} (both allowed), or
# {'status': int, 'error': {...}} for an error answer. `key`: answer 401 unless the bearer token matches (except
# /health and /v1/models, which llama-server leaves open).
# `vision`: what /props says (and whether pictures are refused with llama-server's mmproj message).
# `status`: answer every request with this status (e.g. 503 = loading / busy).
import json, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class Fake:
    def __init__(self):
        self.seen = []
        self.headers = []
        self.server = None

    def stop(self):
        self.server.shutdown()

    # Like http.server's, so older tests can switch the stand-in off to play "offline".
    def shutdown(self):
        self.server.shutdown()

    def server_close(self):
        self.server.server_close()


def _has_images(body):
    for m in body.get('messages', []):
        c = m.get('content')
        if isinstance(c, list) and any(p.get('type') == 'image_url' for p in c):
            return True
    return False


def start(port, models, script, key=None, vision=True, status=200):
    """`models`: a list, or a function returning one (read at each request)."""
    fake = Fake()
    served = models if callable(models) else (lambda: models)

    class H(BaseHTTPRequestHandler):
        protocol_version = 'HTTP/1.1'

        def log_message(self, *a):
            pass

        def send_json(self, code, out):
            data = json.dumps(out).encode()
            self.send_response(code)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(data)))
            self.send_header('Connection', 'close')
            self.end_headers()
            self.wfile.write(data)

        def send_stream(self, content, calls):
            events = []
            if content:
                # In two pieces, like a real stream.
                half = len(content) // 2
                for piece in (content[:half], content[half:]):
                    if piece:
                        events.append({'choices': [{'index': 0, 'delta': {'content': piece}, 'finish_reason': None}]})
            for i, c in enumerate(calls):
                args = json.dumps(c.get('arguments', {}), ensure_ascii=False)
                cut = len(args) // 2
                events.append({'choices': [{'index': 0, 'delta': {'tool_calls': [{'index': i, 'id': f'fake_{i}', 'type': 'function', 'function': {'name': c['name'], 'arguments': args[:cut]}}]}, 'finish_reason': None}]})
                events.append({'choices': [{'index': 0, 'delta': {'tool_calls': [{'index': i, 'function': {'arguments': args[cut:]}}]}, 'finish_reason': None}]})
            events.append({'choices': [{'index': 0, 'delta': {}, 'finish_reason': 'tool_calls' if calls else 'stop'}]})
            data = ''.join(f'data: {json.dumps(e, ensure_ascii=False)}\n\n' for e in events) + 'data: [DONE]\n\n'
            # Chunked, as llama-server sends a stream.
            self.send_response(200)
            self.send_header('Content-Type', 'text/event-stream')
            self.send_header('Transfer-Encoding', 'chunked')
            self.send_header('Connection', 'close')
            self.end_headers()
            for line in data.encode().split(b'\n\n'):
                if not line:
                    continue
                chunk = line + b'\n\n'
                self.wfile.write(b'%x\r\n%s\r\n' % (len(chunk), chunk))
            self.wfile.write(b'0\r\n\r\n')

        def gate(self):
            fake.headers.append({k.lower(): v for k, v in self.headers.items()})
            # Like llama-server: /health and /v1/models answer without the key; everything else needs it.
            public = self.command == 'GET' and self.path in ('/health', '/v1/health', '/models', '/v1/models')
            if key is not None and not public and self.headers.get('Authorization') != f'Bearer {key}':
                self.send_json(401, {'error': {'code': 401, 'message': 'Invalid API Key', 'type': 'authentication_error'}})
                return False
            if status != 200:
                self.send_json(status, {'error': {'code': status, 'message': 'Loading model', 'type': 'unavailable_error'}})
                return False
            return True

        def do_GET(self):
            fake.seen.append(('GET', self.path, None))
            if not self.gate():
                return
            if self.path == '/v1/models':
                self.send_json(200, {'object': 'list', 'data': [{'id': m, 'object': 'model'} for m in served()]})
            elif self.path == '/props':
                self.send_json(200, {'modalities': {'vision': vision, 'audio': False}})
            else:
                self.send_json(404, {'error': {'code': 404, 'message': 'File Not Found', 'type': 'not_found_error'}})

        def do_POST(self):
            body = json.loads(self.rfile.read(int(self.headers['Content-Length'])) or b'{}')
            fake.seen.append(('POST', self.path, body))
            if not self.gate():
                return
            if self.path != '/v1/chat/completions':
                return self.send_json(404, {'error': {'code': 404, 'message': 'File Not Found', 'type': 'not_found_error'}})
            if body.get('model') and served() and body['model'] not in served():
                return self.send_json(404, {'error': {'code': 404, 'message': f'model "{body["model"]}" not found', 'type': 'not_found_error'}})
            if _has_images(body) and not vision:
                return self.send_json(500, {'error': {'code': 500, 'message': 'image input is not supported - hint: if this is unexpected, you may need to provide the mmproj', 'type': 'server_error'}})
            # The connection check's tiny tool request.
            if [t.get('function', {}).get('name') for t in body.get('tools', [])] == ['ping']:
                return self.send_stream('', [{'name': 'ping', 'arguments': {}}])
            out = script(body) or {}
            if 'status' in out:
                return self.send_json(out['status'], {'error': out.get('error', {'message': 'error'})})
            if body.get('stream'):
                return self.send_stream(out.get('content', ''), out.get('tool_calls', []))
            msg = {'role': 'assistant', 'content': out.get('content', '')}
            if out.get('tool_calls'):
                msg['tool_calls'] = [{'id': f'fake_{i}', 'type': 'function', 'function': {'name': c['name'], 'arguments': json.dumps(c.get('arguments', {}))}} for i, c in enumerate(out['tool_calls'])]
            self.send_json(200, {'choices': [{'index': 0, 'message': msg, 'finish_reason': 'stop'}]})

    fake.server = ThreadingHTTPServer(('127.0.0.1', port), H)
    threading.Thread(target=fake.server.serve_forever, daemon=True).start()
    return fake


def last_user(body):
    """The last user message's text (joins text parts)."""
    for m in reversed(body.get('messages', [])):
        if m.get('role') == 'user':
            c = m.get('content')
            return c if isinstance(c, str) else ' '.join(p.get('text', '') for p in c if p.get('type') == 'text')
    return ''


def system(body):
    for m in body.get('messages', []):
        if m.get('role') == 'system':
            return m.get('content', '')
    return ''


def as_ollama(body):
    """The request as the older tests read it (Ollama's /api/generate shape): system, prompt, images (base64),
    format (the JSON schema), think, stream, model; messages and tools as they are."""
    out = dict(body)
    out['system'] = system(body)
    out['prompt'] = last_user(body)
    imgs = []
    for m in body.get('messages', []):
        c = m.get('content')
        if isinstance(c, list):
            imgs += [p['image_url']['url'].split(',', 1)[1] for p in c if p.get('type') == 'image_url']
    if imgs:
        out['images'] = imgs
    rf = body.get('response_format') or {}
    if rf.get('type') == 'json_schema':
        out['format'] = rf['json_schema']['schema']
    if (body.get('chat_template_kwargs') or {}).get('enable_thinking') is False:
        out['think'] = False
    return out
