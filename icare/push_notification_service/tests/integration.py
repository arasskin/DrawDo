#!/usr/bin/env python3
"""Exercise the actual C HTTP server, signed requests, LBS6 reads and FCM payloads.
The two upstreams are local protocol fixtures; no real user receives a push.
"""
import base64
import ctypes
import ctypes.util
import http.client
import json
import os
from pathlib import Path
import socket
import socketserver
import struct
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import parse_qs
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

SODIUM = ctypes.CDLL(ctypes.util.find_library('sodium') or str(Path(subprocess.check_output(['pkg-config','--variable=libdir','libsodium'], text=True).strip())/'libsodium.dylib'))
SODIUM.sodium_init()
SODIUM.crypto_sign_detached.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_ulonglong, ctypes.c_void_p]
XX = ctypes.CDLL(str(Path(__file__).resolve().parents[1]/'build/test_hash.so'))
XX.pns_test_hash.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_ulonglong]
XX.pns_test_hash.restype = ctypes.c_ulonglong

def blob(v): return struct.pack('!I', len(v)) + v

def exact(peer, size):
    b = bytearray()
    while len(b) < size:
        chunk = peer.recv(size - len(b))
        if not chunk: raise EOFError()
        b.extend(chunk)
    return bytes(b)

class Identity:
    def __init__(self):
        p, self.secret = ctypes.create_string_buffer(32), ctypes.create_string_buffer(64)
        assert SODIUM.crypto_sign_keypair(p, self.secret) == 0
        self.owner = p.raw.hex()
    def sign(self, path, data):
        message = b'DFM1' + blob(('icare.push.v1.POST' + path).encode()) + blob(data)
        sig = ctypes.create_string_buffer(64)
        assert SODIUM.crypto_sign_detached(sig, None, message, len(message), self.secret) == 0
        return sig.raw.hex()

STATE = {}
READS = []
FAULT = None
REVISION = 7
class Littlebear(socketserver.BaseRequestHandler):
    def handle(self):
        global FAULT
        try:
            while True:
                size, = struct.unpack('!I', exact(self.request, 4))
                packet = exact(self.request, size)
                assert packet[:4] == b'LBS\6'
                rid, channel = struct.unpack('!II', packet[4:12])
                op = packet[12]
                n, = struct.unpack('!I', packet[13:17]); assert n == 32
                owner = packet[17:49].hex()
                epoch, revision, n = struct.unpack('!QQI', packet[49:69])
                payload = packet[69:]; assert len(payload) == n
                status, result = 0, b''
                if owner not in STATE: status = 3
                elif op == 8:
                    assert payload == b'\0'
                    result = b'LBR\3\1\0\0'
                elif op == 2:
                    assert epoch == 10 and revision == REVISION
                    count, = struct.unpack('!I', payload[:4])
                    keys = struct.unpack('!' + 'Q' * count, payload[4:])
                    READS.append((owner, keys))
                    if FAULT == 'retry': status = 1
                    elif FAULT == 'wrong_revision': pass
                    elif any(k not in STATE[owner] for k in keys): status = 2
                    else:
                        result = struct.pack('!I', count)
                        for k in sorted(keys):
                            value = STATE[owner][k]
                            hashed = struct.pack('!Q', k) + value
                            record = struct.pack('!Q', XX.pns_test_hash(hashed, len(hashed), 0)) + value
                            if FAULT == 'bad_hash': record = bytes([record[0] ^ 1]) + record[1:]
                            result += struct.pack('!Q', k) + blob(record)
                    # Subscribers can receive an update before the requested reply.
                    if FAULT == 'unsolicited':
                        self.request.sendall(blob(struct.pack('!IIBQQ', 0, channel, 4, 10, REVISION) + b'LBR\3\1\0\0'))
                else: raise AssertionError(op)
                rev = REVISION + 1 if FAULT == 'wrong_revision' and op == 2 else REVISION
                self.request.sendall(blob(struct.pack('!IIBQQ', rid, channel, status, 10, rev) + result))
        except (EOFError, ConnectionError): pass

MESSAGES = []
FCM_STATUS = 200
OAUTH_DIR = None
OAUTH_CALLS = 0
class FCM(BaseHTTPRequestHandler):
    def do_POST(self):
        global OAUTH_CALLS
        raw = self.rfile.read(int(self.headers['Content-Length']))
        if self.path == '/oauth':
            OAUTH_CALLS += 1
            form = parse_qs(raw.decode())
            assert form['grant_type'] == ['urn:ietf:params:oauth:grant-type:jwt-bearer']
            jwt = form['assertion'][0]; header, claims, sig = jwt.split('.')
            decode = lambda s: base64.urlsafe_b64decode(s + '=' * (-len(s) % 4))
            assert json.loads(decode(header))['alg'] == 'RS256'
            claims = json.loads(decode(claims))
            assert claims['aud'] == 'https://oauth2.googleapis.com/token'
            assert claims['scope'] == 'https://www.googleapis.com/auth/firebase.messaging'
            assert claims['iss'] == 'test@example.invalid'
            assert 3500 <= claims['exp'] - time.time() <= 3600
            signature = Path(OAUTH_DIR)/'signature.bin'; signature.write_bytes(decode(sig))
            subprocess.run(['openssl','dgst','-sha256','-verify',str(Path(OAUTH_DIR)/'public.pem'),
                            '-signature',str(signature)],input=jwt.rsplit('.',1)[0].encode(),check=True,stdout=subprocess.DEVNULL)
            self.send_response(200); self.end_headers()
            self.wfile.write(b'{"access_token":"oauth-test-token","expires_in":3600}')
            return
        body = json.loads(raw)
        if OAUTH_DIR: assert self.headers['Authorization'] == 'Bearer oauth-test-token'
        MESSAGES.append(body)
        self.send_response(FCM_STATUS); self.end_headers(); self.wfile.write(b'{"name":"test-message"}')
    def log_message(self, *args): pass

class TCP(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

def fact(owner, entity, attr, value):
    if isinstance(value, bool): encoded = b'\1' + bytes([value])
    elif isinstance(value, str): encoded = b'\2' + blob(value.encode())
    elif isinstance(value, int): encoded = b'\3' + struct.pack('!Q', value)
    else: raise TypeError(value)
    STATE.setdefault(owner, {})[(entity << 32) | attr] = encoded

def available_port():
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0)); return s.getsockname()[1]

def main():
    global FAULT, FCM_STATUS, OAUTH_DIR
    binary = str(Path(sys.argv[1]).resolve())
    lb = TCP(('127.0.0.1', 0), Littlebear)
    fcm = ThreadingHTTPServer(('127.0.0.1', 0), FCM)
    for server in (lb, fcm): threading.Thread(target=server.serve_forever, daemon=True).start()
    with tempfile.TemporaryDirectory(prefix='icare-push-') as d:
        key, db = Path(d)/'address.key', Path(d)/'state.sqlite'
        OAUTH_DIR = d
        subprocess.run(['openssl','genpkey','-algorithm','RSA','-pkeyopt','rsa_keygen_bits:2048','-out',str(Path(d)/'private.pem')],check=True,stderr=subprocess.DEVNULL)
        subprocess.run(['openssl','pkey','-in',str(Path(d)/'private.pem'),'-pubout','-out',str(Path(d)/'public.pem')],check=True,stderr=subprocess.DEVNULL)
        credentials = Path(d)/'account.json'
        credentials.write_text(json.dumps({'project_id':'test-project','client_email':'test@example.invalid',
            'private_key':(Path(d)/'private.pem').read_text()}))
        subprocess.run([binary, '--generate-key', str(key)], check=True)
        port = available_port()
        env = dict(os.environ, PNS_PORT=str(port), PNS_LITTLEBEAR_PORT=str(lb.server_address[1]),
                   PNS_ADDRESS_KEY=str(key), PNS_STATE=str(db),
                   PNS_TEST_FCM_URL=f'http://127.0.0.1:{fcm.server_port}/messages',
                   PNS_TEST_OAUTH_URL=f'http://127.0.0.1:{fcm.server_port}/oauth',GOOGLE_APPLICATION_CREDENTIALS=str(credentials))
        log = open(Path(d)/'server.log', 'w+')
        process = None
        def start():
            p = subprocess.Popen([binary], env=env, stdout=log, stderr=log)
            for _ in range(100):
                if p.poll() is not None:
                    log.seek(0); raise AssertionError(log.read())
                try:
                    with socket.create_connection(('127.0.0.1', port), timeout=.1): return p
                except OSError: time.sleep(.02)
            raise AssertionError('service failed to start')
        def raw(path, body, signature):
            c = http.client.HTTPConnection('127.0.0.1', port, timeout=30)
            c.request('POST', path, body, {'Content-Type':'application/json','X-Push-Signature':signature})
            r = c.getresponse(); result = r.status, json.loads(r.read()); c.close(); return result
        def packet(who, fields, **changes):
            if 'task' in fields:
                fields = {**fields, 'title': fields.get('title', 'Walk 🌳'),
                    'recipients': [dict(subtitle='A friend', notification=fields.get('notification', fields['completion'])) | r
                                   for r in fields['recipients']]}
                fields.pop('notification', None)
            data = dict(sender=who.owner, nonce=os.urandom(16).hex(), timestamp=int(time.time()), audience='icare-push-v1', **fields)
            data.update(changes)
            return json.dumps(data, separators=(',', ':')).encode()
        def call(who, path, fields, **changes):
            b = packet(who, fields, **changes); return raw(path, b, who.sign(path, b))
        a, b, c = Identity(), Identity(), Identity()
        event = 'e'*32
        request = {'task':11,'completion':event,'recipients':[{'owner':b.owner,'preference':42}]}
        def notify(expected=200, who=a, fields=None, **changes):
            code, data = call(who, '/v1/notify', request if fields is None else fields, **changes)
            assert code == expected, (code, data, expected)
            return data
        def outcome(expected):
            data = notify(); assert data['results'][0]['status'] == expected, data
        def task(completion=event):
            for attr, v in [(1,'task'),(20,'item'),(5,'task-key'),(3,True),(2,'Walk 🌳'),(54,completion),(55,'shared-heart')]: fact(a.owner,11,attr,v)
        def grant():
            for attr, v in [(1,'preference'),(16,a.owner),(5,'shared-heart'),(52,True)]: fact(b.owner,42,attr,v)
        try:
            process = start()
            task(); grant()
            code, data = call(b, '/v1/register', {'fid':'private-token-b'})
            assert code == 200 and 'private-token' not in data['address']
            address = data['address']; fact(b.owner,0,53,address)
            # Authenticate before touching the cache.
            n = len(READS); body = packet(a, request)
            assert raw('/v1/notify', body, c.sign('/v1/notify',body))[0] == 401
            assert len(READS) == n
            assert raw('/v1/notify', body, a.sign('/v1/register',body))[0] == 401
            notify(401, timestamp=int(time.time())-301)
            notify(401, audience='another-deployment')
            # Hints cannot confer authority: owner, task, kind, liked, and destination all checked.
            for attr, bad in [(5,'task-key'),(16,c.owner),(5,'different-task'),(1,'task'),(52,False),(52,1)]:
                fact(b.owner,42,attr,bad); outcome(403); grant()
            other = call(c, '/v1/register', {'fid':'private-token-c'})[1]['address']
            fact(b.owner,0,53,other); outcome(403); fact(b.owner,0,53,address)
            fact(b.owner,0,53,address[:-1]); outcome(403); fact(b.owner,0,53,address)
            notify(400, fields={**request,'recipients':request['recipients']*2})
            outcome_count = len(MESSAGES); assert outcome_count == 0
            # Incomplete, absent, add-row, stale completion, missing fields all fail closed.
            fact(a.owner,11,3,False); notify(409); task()
            fact(a.owner,11,20,'add'); notify(409); task()
            notify(409, fields={**request, 'completion':'f'*32})
            saved = STATE.pop(b.owner); outcome(503); STATE[b.owner]=saved
            v = STATE[b.owner].pop((42<<32)|52); outcome(403); STATE[b.owner][(42<<32)|52]=v
            for fault in ['retry','wrong_revision','bad_hash']:
                FAULT=fault; notify(503)
            FAULT='unsolicited'
            outcome(200); FAULT=None
            assert len(MESSAGES) == 1 and OAUTH_CALLS == 1
            assert MESSAGES[0]['message']['fid'] == 'private-token-b'
            assert MESSAGES[0]['message']['notification'] == {'title':'Walk 🌳','body':'A friend'}
            assert MESSAGES[0]['message']['apns']['payload']['aps']['alert'] == {'title':'Walk 🌳','subtitle':'A friend','body':''}
            assert MESSAGES[0]['message']['data']['sender'] == a.owner
            # Duplicate completion suppressed even under a fresh authenticated nonce.
            outcome(208); assert len(MESSAGES) == 1
            # The caller may retry a daily ID after a recheck or regenerated
            # occurrence. Dedupe follows the shared heart, not the occurrence ID.
            task(completion='f'*32); fact(a.owner,11,5,'another-occurrence')
            retried = notify(fields={**request, 'completion':'f'*32, 'notification':event})
            assert retried['results'][0]['status'] == 208 and len(MESSAGES) == 1
            notify(400, fields={**request, 'completion':'f'*32, 'notification':'bad'})
            task()
            body = packet(a, request); sig = a.sign('/v1/notify',body)
            assert raw('/v1/notify',body,sig)[0] == 200
            assert raw('/v1/notify',body,sig)[0] == 409
            # Revocation checked even for an already-delivered event.
            fact(b.owner,42,52,False); outcome(403); grant()
            # Both replay and delivery deduplication survive a restart.
            process.terminate(); assert process.wait(timeout=10) == 0
            process=start(); assert raw('/v1/notify',body,sig)[0] == 409
            outcome(208); assert len(MESSAGES) == 1
            # New completion, definite provider failure -> retry with same completion.
            event='a'*32; request['completion']=event; task(event)
            FCM_STATUS=503; outcome(503)
            FCM_STATUS=200; outcome(200); outcome(208)
            # Batch results independent; outsider has no valid recipient-owned preference.
            fact(c.owner,42,1,'preference')
            result=notify(fields={**request,'recipients':request['recipients']+[{'owner':c.owner,'preference':42}]})
            assert [r['status'] for r in result['results']] == [208,403]
            # Display text belongs to the client. No title or nickname fact is
            # fetched; permission checks still apply independently to each peer.
            for attr, v in [(1,'preference'),(16,a.owner),(5,'shared-heart'),(52,True)]: fact(c.owner,42,attr,v)
            fact(c.owner,0,53,other)
            event='b'*32; request['completion']=event; task(event)
            STATE[a.owner].pop((11<<32)|2)
            custom={**request, 'title':'Client task title', 'recipients':[
                {'owner':b.owner,'preference':42,'subtitle':'Sam','notification':'c'*32},
                {'owner':c.owner,'preference':42,'subtitle':'Coach','notification':'d'*32}]}
            result=notify(fields=custom)
            assert [r['status'] for r in result['results']]==[200,200]
            assert [m['message']['notification'] for m in MESSAGES[-2:]] == [
                {'title':'Client task title','body':'Sam'}, {'title':'Client task title','body':'Coach'}]
            assert [m['message']['data']['notification'] for m in MESSAGES[-2:]]==['c'*32,'d'*32]
            assert all((11<<32)|2 not in keys for owner,keys in READS if owner==a.owner)
            before=len(MESSAGES); result=notify(fields=custom)
            assert [r['status'] for r in result['results']]==[208,208] and len(MESSAGES)==before
            # Strings stay bounded and UTF-8 intact; IDs must be valid.
            long_text={**request, 'title':'🌳'*300, 'recipients':[
                {'owner':b.owner,'preference':42,'subtitle':'🍃'*100,'notification':'f'*32}]}
            assert notify(fields=long_text)['results'][0]['status']==200
            assert len(MESSAGES[-1]['message']['notification']['title'].encode())<=600
            assert len(MESSAGES[-1]['message']['notification']['body'].encode())<=120
            notify(400, fields={**request,'recipients':[{'owner':b.owner,'preference':42,'subtitle':7}]})
            # Restrict request framing and resource use.
            conn=socket.create_connection(('127.0.0.1',port)); conn.sendall(b'POST /v1/notify HTTP/1.1\r\nContent-Length: 999999\r\n\r\n')
            assert b'413' in conn.recv(1024); conn.close()
            # Invalid credentials never enter the durable nonce table.
            for _ in range(65):
                code,_=call(c,'/v1/register',{'fid':'c'})
            assert code == 429
            print('PASS: signatures, domain/audience binding, hints, revocation, sealed destinations, cache revisions, fingerprints, replay, durable dedupe, OAuth RSA signatures/token cache, provider retries, batches, framing, rate limits')
        finally:
            if process and process.poll() is None: process.terminate(); process.wait(timeout=10)
            log.seek(0); output=log.read(); log.close()
            if 'ERROR: AddressSanitizer' in output or 'runtime error:' in output: raise AssertionError(output)
    lb.shutdown(); fcm.shutdown()

if __name__ == '__main__': main()
