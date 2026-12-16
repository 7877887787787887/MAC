"""One-use encrypted transfer for an authorized alternate GitHub Mac runner.

The public branch contains this transport, public keys and ciphertext only.
RSA-OAEP wraps fresh AES-256-GCM keys. RSA-PSS authenticates the sender and
binds each message to the workflow run and direction. Never print plaintext.
"""
import base64
import hashlib
import io
import json
import os
import signal
from pathlib import Path, PurePosixPath
import subprocess
import sys
import time
import urllib.error
import urllib.request
import zipfile

from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.hazmat.primitives.ciphers.aead import AESGCM


def canon(value):
    return json.dumps(value, sort_keys=True, separators=(',', ':')).encode()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def private(path):
    return serialization.load_pem_private_key(Path(path).read_bytes(), password=None)


def public(path):
    return serialization.load_pem_public_key(Path(path).read_bytes())


def keygen(folder):
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    key = rsa.generate_private_key(public_exponent=65537, key_size=3072)
    with (folder / 'private.pem').open('xb') as stream:
        os.chmod(stream.name, 0o600)
        stream.write(key.private_bytes(serialization.Encoding.PEM,
                     serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    (folder / 'public.pem').write_bytes(key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo))


def seal(data, recipient, sender, context):
    key = AESGCM.generate_key(bit_length=256)
    nonce = os.urandom(12)
    wrapped = recipient.encrypt(key, padding.OAEP(mgf=padding.MGF1(hashes.SHA256()),
                                                  algorithm=hashes.SHA256(), label=None))
    envelope = {'version': 1, 'context': context, 'nonce': base64.b64encode(nonce).decode(),
                'key': base64.b64encode(wrapped).decode()}
    cipher = AESGCM(key).encrypt(nonce, data, canon(envelope))
    envelope['sha256'] = sha(cipher)
    signature = sender.sign(canon(envelope), padding.PSS(mgf=padding.MGF1(hashes.SHA256()),
                            salt_length=padding.PSS.MAX_LENGTH), hashes.SHA256())
    return {'envelope': envelope, 'signature': base64.b64encode(signature).decode()}, cipher


def unseal(meta, cipher, recipient, sender, context):
    envelope = dict(meta['envelope'])
    if envelope['version'] != 1 or envelope['context'] != context or envelope['sha256'] != sha(cipher):
        raise ValueError('Transfer context or ciphertext digest mismatch')
    sender.verify(base64.b64decode(meta['signature'], validate=True), canon(envelope),
                  padding.PSS(mgf=padding.MGF1(hashes.SHA256()), salt_length=padding.PSS.MAX_LENGTH),
                  hashes.SHA256())
    envelope.pop('sha256')
    key = recipient.decrypt(base64.b64decode(envelope['key'], validate=True),
                            padding.OAEP(mgf=padding.MGF1(hashes.SHA256()), algorithm=hashes.SHA256(), label=None))
    return AESGCM(key).decrypt(base64.b64decode(envelope['nonce'], validate=True), cipher, canon(envelope))


def extract(data, dest):
    dest = Path(dest).resolve()
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        names = set()
        if sum(x.file_size for x in archive.infolist()) > 450_000_000:
            raise ValueError('Unpacked size exceeds transfer budget')
        for info in archive.infolist():
            path = PurePosixPath(info.filename)
            if (info.orig_filename != info.filename or not path.parts or path.is_absolute() or '..' in path.parts or '\\' in info.filename
                    or ':' in info.filename or info.filename in names or (info.external_attr >> 16) & 0o170000 == 0o120000):
                raise ValueError('Unsafe archive entry')
            names.add(info.filename)
            target = dest.joinpath(*path.parts)
            if info.is_dir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(archive.read(info))


def fetch(url):
    request = urllib.request.Request(url, headers={'User-Agent': 'MeridianBuildTransfer'})
    with urllib.request.urlopen(request, timeout=30) as response:
        data = response.read(80_000_001)
    if len(data) > 80_000_000:
        raise ValueError('Transfer exceeds size budget')
    return data


def run_build(command, work, env, log, timeout=1200, heartbeat=30):
    """Keep compiler output private while reporting liveness and a real exit status."""
    started = time.monotonic()
    with subprocess.Popen(command, cwd=work, env=env, stdout=log,
                          stderr=subprocess.STDOUT, start_new_session=os.name == 'posix') as process:
        while True:
            remaining = timeout - (time.monotonic() - started)
            try:
                return process.wait(timeout=max(0, min(heartbeat, remaining)))
            except subprocess.TimeoutExpired:
                if time.monotonic() - started >= timeout:
                    # Stop the compiler/simulator children too, before collecting outputs.
                    if os.name == 'posix':
                        os.killpg(process.pid, signal.SIGKILL)
                    else:
                        process.kill()
                    process.wait()
                    print('Private build timed out.', flush=True)
                    return 124
                print('Private build running.', flush=True)


def verify_result(folder):
    folder = Path(folder)
    status = json.loads((folder / 'build-status.json').read_text())['status']
    if status != 0:
        raise RuntimeError('Private build failed; inspect the encrypted receipt and log')
    for name in ['result.json', 'result.bin']:
        if not (folder / 'encrypted-result' / name).is_file():
            raise RuntimeError('Encrypted result missing')
    print('Private build completed successfully; device verification is still separate.')


def run_worker(folder, client_key):
    folder = Path(folder).resolve()
    run_id = os.environ['GITHUB_RUN_ID']
    branch = os.environ['GITHUB_REF_NAME']
    repo = os.environ['GITHUB_REPOSITORY']
    base = f'https://raw.githubusercontent.com/{repo}/{branch}/transfer/{run_id}/'
    deadline = time.monotonic() + 900
    while True:
        try:
            meta = json.loads(fetch(base + 'request.json?t=' + str(int(time.time()))))
            break
        except urllib.error.HTTPError as error:
            if error.code != 404 or time.monotonic() >= deadline:
                raise RuntimeError('Encrypted input unavailable') from None
            time.sleep(10)
    count = meta['parts']
    if not isinstance(count, int) or count < 1 or count > 120:
        raise ValueError('Invalid part count')
    cipher = b''.join(fetch(base + f'part-{i:03}') for i in range(count))
    data = unseal(meta, cipher, private(folder / 'private.pem'), public(client_key), run_id + '/request')
    work = folder / 'work'
    extract(data, work)
    info = json.loads((work / 'build-input.json').read_text())
    for name, expected in info['files'].items():
        if sha((work / name).read_bytes()) != expected:
            raise ValueError('Build input digest mismatch')
    print('Encrypted input authenticated. Starting private build.', flush=True)
    # No GitHub token or action service credentials enter the private build.
    env = {k: v for k, v in os.environ.items() if k in {
        'PATH', 'HOME', 'TMPDIR', 'USER', 'LOGNAME', 'DEVELOPER_DIR', 'LANG', 'LC_ALL'}}
    env['GITHUB_RUN_NUMBER'] = info['nativeBuild']
    output = folder / 'result'
    output.mkdir()
    with (output / 'build.log').open('wb') as log:
        status = run_build(['bash', 'build.sh'], work, env, log)
    (folder / 'build-status.json').write_bytes(canon({'status': status}))
    print('Private build finished. Encrypting diagnostics and outputs.', flush=True)
    for name in ['ios/Overdrive-iOS27-unsigned.ipa', 'ios/Overdrive-shell.zip', 'ios/shell.json',
                 'ios/Overdrive.swift', 'ios/MetalRenderer.swift']:
        src = work / name
        if src.is_file():
            dst = output / name
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_bytes(src.read_bytes())
    for src in (work / 'ios').glob('Swift-*.png'):
        (output / src.name).write_bytes(src.read_bytes())
    receipt = {'sourceCommit': info['sourceCommit'], 'inputs': info['files'],
               'gameRevision': info['gameRevision'], 'nativeBuild': info['nativeBuild'],
               'runId': run_id, 'status': status, 'physicalDeviceVerified': False,
               'outputs': {str(p.relative_to(output)).replace('\\', '/'): sha(p.read_bytes())
                           for p in output.rglob('*') if p.is_file()}}
    (output / 'receipt.json').write_bytes(canon(receipt))
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, 'w', compression=zipfile.ZIP_DEFLATED, compresslevel=4) as archive:
        for item in output.rglob('*'):
            if item.is_file():
                archive.write(item, item.relative_to(output).as_posix())
    meta, cipher = seal(buffer.getvalue(), public(client_key), private(folder / 'private.pem'), run_id + '/result')
    result = folder / 'encrypted-result'
    result.mkdir()
    (result / 'result.json').write_bytes(canon(meta))
    (result / 'result.bin').write_bytes(cipher)
    print('Encrypted build result ready. Read the private receipt for verification status.', flush=True)


def main():
    command = sys.argv[1]
    if command == 'keygen':
        keygen(sys.argv[2])
    elif command == 'worker':
        run_worker(sys.argv[2], sys.argv[3])
    elif command == 'verify-result':
        verify_result(sys.argv[2])
    elif command == 'seal':
        source, recipient, sender, context, dest = sys.argv[2:]
        meta, cipher = seal(Path(source).read_bytes(), public(recipient), private(sender), context)
        folder = Path(dest)
        folder.mkdir(parents=True, exist_ok=True)
        parts = [cipher[i:i+750000] for i in range(0, len(cipher), 750000)]
        for i, data in enumerate(parts):
            (folder / f'part-{i:03}').write_bytes(data)
        meta['parts'] = len(parts)
        (folder / 'request.json').write_bytes(canon(meta))
        print('Encrypted input parts:', len(parts))
    elif command == 'open':
        source, recipient, sender, context, dest = sys.argv[2:]
        folder = Path(source)
        data = unseal(json.loads((folder / 'result.json').read_bytes()), (folder / 'result.bin').read_bytes(),
                      private(recipient), public(sender), context)
        extract(data, dest)
        print('Verified encrypted result extracted locally')
    else:
        raise ValueError('Unknown command')


if __name__ == '__main__':
    main()
