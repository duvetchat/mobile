"""mobile#502's lab: breaks the plugin's stored values between starts of the app, and lists the keys left."""
import base64
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

APP = 'chat.duvet'
DATA, KEYS = 'shared_prefs/FlutterSecureStorage.xml', 'shared_prefs/FlutterSecureKeyStorage.xml'
USER = '01936d4e-8f00-7000-8000-000000000001'
WRAPPED = 'AESVGhpcyBpcyB0aGUga2V5IGZvciBhIHNlY3VyZSBzdG9yYWdlIEFFUyBLZXkK'
RECENT, DBKEY = f'duvet_recent_chats_{USER}', f'duvet_e2e_db_key.{USER}'


def adb(*args, check=True):
    return subprocess.run(['adb', *args], capture_output=True, check=check, timeout=120).stdout


def read(path):
    return adb('exec-out', 'run-as', APP, 'cat', path)


def write(path, data):
    with open('/tmp/lab.xml', 'wb') as f:
        f.write(data)
    adb('push', '/tmp/lab.xml', '/data/local/tmp/lab.xml')
    adb('shell', 'chmod', '644', '/data/local/tmp/lab.xml')
    adb('shell', 'run-as', APP, 'cp', '/data/local/tmp/lab.xml', path)


def start(steps):
    adb('shell', 'am', 'force-stop', APP)
    adb('shell', 'run-as', APP, 'mkdir', '-p', 'files')
    with open('/tmp/lab_step', 'w') as f:
        f.write(steps)
    adb('push', '/tmp/lab_step', '/data/local/tmp/lab_step')
    adb('shell', 'chmod', '644', '/data/local/tmp/lab_step')
    adb('shell', 'run-as', APP, 'cp', '/data/local/tmp/lab_step', 'files/lab_step')
    # The answer of the start before, emptied.
    adb('shell', 'run-as', APP, 'cp', '/dev/null', 'files/lab_out')
    adb('shell', 'am', 'start', '-n', f'{APP}/.MainActivity')


def run(steps):
    start(steps)
    for _ in range(120):
        time.sleep(1)
        out = adb('exec-out', 'run-as', APP, 'cat', 'files/lab_out', check=False)
        if out.endswith(b'done\n'):
            print(out.decode()[:-5].rstrip(), flush=True)
            break
    else:
        print(f'{steps}: no answer in 120 s')
        print(adb('logcat', '-d', '-t', '300', check=False).decode(errors='replace')[-8000:])
        sys.exit(1)
    time.sleep(1)  # the plugin's apply() reaches the disk
    adb('shell', 'am', 'force-stop', APP)
    keys()


def names(data):
    found = re.findall(r'name="([^"]*)"', data.decode()) if data else []
    return sorted(n.split('_', 1)[1] if n.startswith('VGhpcyBpcyB0') else n[:12] + '...' for n in found)


def keys():
    kept = ', '.join(n.replace(USER, '<user>') for n in names(read(DATA))) or 'NOTHING'
    print('  => kept:', kept, '| wrapped key:', 'there' if names(read(KEYS)) else 'gone', flush=True)


def corrupt(path, ending):
    """Flips one bit of the last byte of the value whose name ends with [ending]; gives what the file held."""
    before = read(path)
    root = ET.fromstring(before)
    hit = [s for s in root if s.get('name', '').endswith(ending)]
    assert len(hit) == 1, (ending, names(before))
    raw = bytearray(base64.b64decode(hit[0].text))
    raw[-1] ^= 1
    hit[0].text = base64.encodebytes(bytes(raw)).decode()
    write(path, b"<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n" + ET.tostring(root))
    return before


def fresh(title):
    print(f'\n### {title}', flush=True)
    adb('shell', 'pm', 'clear', APP)
    run('seed')


fresh('1. nothing broken: a start, then a sign-out')
run('start')
run('sign-out')

fresh('2. the app today: one value broken (the recent chats), then a sign-out')
corrupt(DATA, RECENT)
run('sign-out')

fresh("3. the app today: the encryption database's key broken, then a start")
corrupt(DATA, DBKEY)
run('start')

fresh('4. the app today: the wrapped key fails at one start, and is as it was at the next')
before = corrupt(KEYS, WRAPPED)
run('start')
write(KEYS, before)
run('start')

fresh('5. resetOnError off everywhere: the wrapped key fails at one start, and is as it was at the next')
before = corrupt(KEYS, WRAPPED)
run('start-keep write-keep delete-keep sign-out-keep')
write(KEYS, before)
run('start-keep')

fresh('6. resetOnError off, but a store that has it on reads first')
before = corrupt(KEYS, WRAPPED)
run('start-mixed')
write(KEYS, before)
run('start-keep')

fresh('7. resetOnError off everywhere: one value broken, a start, then a sign-out')
corrupt(DATA, RECENT)
run('start-keep')
run('sign-out-keep')

fresh('8. resetOnError off everywhere: the wrapped key broken for good, then the option on by choice')
corrupt(KEYS, WRAPPED)
run('start-keep')
run('start-keep reset start-keep seed start-keep')

fresh("9. resetOnError off everywhere: the wrapped key broken for good, then Android clears the app's data by choice")
corrupt(KEYS, WRAPPED)
run('start-keep')
start('clear')
time.sleep(8)
print('  running after the clear:', adb('shell', 'pidof', APP, check=False).decode().strip() or 'no', flush=True)
print('  its files:', adb('shell', 'run-as', APP, 'ls', '-A', '.', check=False).decode().split(), flush=True)
run('start-keep seed start-keep')
print('\nended')
