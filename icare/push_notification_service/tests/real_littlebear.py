#!/usr/bin/env python3
"""Cross-language test using the real Linux Littlebear server and Dart client.
Requires Docker, a Linux Littlebear binary, and the macOS/Linux native library.
"""
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from http.server import ThreadingHTTPServer
from integration import FCM, MESSAGES, available_port

app = Path(__file__).resolve().parents[2]
service = app/'push_notification_service/build/test_service'
image = os.environ.get('PNS_LINUX_IMAGE', 'icare-numeric-tests')
lb_binary = Path(os.environ['PNS_LINUX_LITTLEBEAR']).resolve()
library = os.environ['DATAFRIEND_LIBRARY']
dart = os.environ.get('DART', 'dart')
fcm = ThreadingHTTPServer(('127.0.0.1', 0), FCM)
threading.Thread(target=fcm.serve_forever, daemon=True).start()
name = 'icare-push-test-' + uuid.uuid4().hex
with tempfile.TemporaryDirectory(prefix='push-real-') as directory:
    d = Path(directory)
    lb_port, push_port = available_port(), available_port()
    log = open(d/'test.log','w+')
    lb = subprocess.Popen(['docker','run','--rm','--name',name,'--cpus=1','--memory=256m',
        '--security-opt','seccomp=unconfined','-p',f'127.0.0.1:{lb_port}:{lb_port}',
        '-v',f'{lb_binary}:/server:ro','-v',f'{d}:/test',image,
        '/server','--bind','0.0.0.0','--port',str(lb_port),'--values','/test/values'],stdout=log,stderr=log)
    process = None
    try:
        for _ in range(200):
            if lb.poll() is not None: raise RuntimeError('Littlebear exited')
            try:
                with socket.create_connection(('127.0.0.1',lb_port), timeout=.1): break
            except OSError: time.sleep(.05)
        else: raise RuntimeError('Littlebear startup timed out')
        subprocess.run([str(service),'--generate-key',str(d/'address.key')],check=True)
        env = dict(os.environ,PNS_PORT=str(push_port),PNS_LITTLEBEAR_PORT=str(lb_port),
            PNS_ADDRESS_KEY=str(d/'address.key'),PNS_STATE=str(d/'state.sqlite'),
            PNS_TEST_FCM_URL=f'http://127.0.0.1:{fcm.server_port}/messages')
        process = subprocess.Popen([str(service)],env=env,stdout=log,stderr=log)
        for _ in range(100):
            if process.poll() is not None: raise RuntimeError('push service exited')
            try:
                with socket.create_connection(('127.0.0.1',push_port), timeout=.1): break
            except OSError: time.sleep(.02)
        subprocess.run([dart,'run','tool/push_notification_smoke.dart',f'http://127.0.0.1:{push_port}',str(lb_port),library],cwd=app,check=True,timeout=90)
        assert len(MESSAGES) == 1, MESSAGES
        assert MESSAGES[0]['message']['fid'] == 'native-smoke-token'
        assert MESSAGES[0]['message']['notification'] == {'title':'Native signed completion 🌳','body':'My friend'}
        assert MESSAGES[0]['message']['apns']['payload']['aps']['alert']['subtitle'] == 'My friend'
    except Exception:
        log.flush(); log.seek(0); print(log.read()); raise
    finally:
        if process: process.terminate(); process.wait(timeout=20)
        subprocess.run(['docker','stop','-t','2',name],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        lb.wait(timeout=10); log.close()
fcm.shutdown()
