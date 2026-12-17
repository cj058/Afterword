#!/usr/bin/python3 -I
"""固定入口。只接受一份校验过的发布包，绝不执行上传的部署脚本。"""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time

STATE = Path('/var/lib/afterword-release')
LIVE = Path('/opt/afterword')
PREV = Path('/opt/afterword-previous')
MYSQL = '--defaults-file=/etc/afterword-release.cnf'


def check(ok, message):
    if not ok:
        raise RuntimeError(message)

def inventory(folder):
    return {str(p.relative_to(folder)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in folder.rglob('*') if p.is_file() and not p.is_symlink()}


def reuse(work):
    # 只复制服务端枚举出的文件。新清单未列出的旧依赖不能混入发布目录。
    manifest = work / 'manifest.json'
    if not manifest.exists():
        return
    expected = json.loads(manifest.read_text())
    app = work / 'app'
    for name, digest in inventory(LIVE).items():
        dest = app / name
        if expected.get(name) == digest and not dest.exists():
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(LIVE / name, dest)
            dest.chmod(0o755 if name == 'Afterword.Api' else 0o644)
    check(inventory(app) == expected, 'Reconstructed version differs from build')


def receive(work):
    stream = sys.stdin.buffer
    header = stream.readline(160).decode('ascii').strip()
    if header == 'inventory':
        print(json.dumps(inventory(LIVE)))
        sys.exit(0)
    check(re.fullmatch('[a-f0-9]{40} [a-f0-9]{64}', header), 'Invalid header')
    commit, digest = header.split()
    package = work / 'release.tgz'
    with package.open('wb') as out:
        for _ in range(129):
            chunk = stream.read(1024 * 1024)
            if not chunk:
                break
            out.write(chunk)
        check(out.tell() <= 128 * 1024**2, 'Package too large')
    check(hashlib.sha256(package.read_bytes()).hexdigest() == digest, 'Checksum mismatch')
    # 手工复制普通文件，禁止绝对路径、链接、设备节点和归档内权限。
    size = 0
    with tarfile.open(package, 'r:gz') as bundle:
        for i, item in enumerate(bundle):
            path = Path(item.name)
            check(i < 3000 and path.parts and (path.parts[0] in ('app', 'migrations') or
                  path == Path('manifest.json'))
                  and '..' not in path.parts and len(item.name) < 256, 'Invalid path')
            if item.isdir():
                continue
            size += item.size
            check(item.isfile() and 0 <= item.size and size < 384 * 1024**2, 'Invalid file')
            dst = work / path
            dst.parent.mkdir(parents=True, exist_ok=True)
            with bundle.extractfile(item) as src, dst.open('xb') as out:
                shutil.copyfileobj(src, out)
            dst.chmod(0o755 if path.name == 'Afterword.Api' else 0o644)
    reuse(work)
    for name in ('Afterword.Api', 'Afterword.Api.dll', 'Afterword.Api.deps.json'):
        check((work / 'app' / name).is_file(), 'Incomplete app')
    return commit


def migrations(folder):
    files = {}
    for path in sorted(folder.iterdir()):
        check(re.fullmatch(r'\d{3}_[A-Za-z0-9_-]+\.sql', path.name) and path.is_file(),
              'Invalid migration filename')
        number = int(path.name[:3])
        check(number == len(files) + 2, 'Duplicate or missing migration')
        files[path.name] = hashlib.sha256(path.read_bytes().replace(b'\r\n', b'\n')).hexdigest()
    return files


def migrate(work, label):
    ledger = STATE / 'applied'
    pending = STATE / 'pending'
    check(not pending.exists(), 'Review interrupted migration before retry')
    files = migrations(work / 'migrations')
    for old in ledger.iterdir():
        check(files.get(old.name) == old.read_text().strip(), 'Historical SQL changed: ' + old.name)
    backup = STATE / (label + '.sql')
    with backup.open('xb') as out:
        subprocess.run(['mysqldump', MYSQL, '--single-transaction', '--no-tablespaces',
                        '--set-gtid-purged=OFF', '--skip-triggers', 'afterword'],
                       stdout=out, check=True, timeout=180)
    check(backup.stat().st_size > 256, 'Empty backup')
    for name, digest in files.items():
        if (ledger / name).exists():
            continue
        # MySQL DDL 可能部分提交。中断后保留标记，不能盲目重跑或覆盖用户数据。
        pending.write_text(name)
        with (work / 'migrations' / name).open('rb') as src:
            subprocess.run(['mysql', MYSQL, '--binary-mode', '--local-infile=0', 'afterword'],
                           stdin=src, stdout=subprocess.DEVNULL, check=True, timeout=180)
        (ledger / name).write_text(digest)
        pending.unlink()
    for old in sorted(STATE.glob('*.sql'), key=lambda p: p.stat().st_mtime)[:-7]:
        old.unlink()


def service(action):
    subprocess.run(['systemctl', action, 'afterword.service'], check=True, timeout=75)


def healthy():
    for _ in range(30):
        if subprocess.run(['curl', '-fs', '--max-time', '2', '-o', '/dev/null',
                           'http://127.0.0.1:5187/health/ready']).returncode == 0:
            return True
        time.sleep(1)
    return False


def activate(work):
    if PREV.exists():
        shutil.rmtree(PREV)
    service('stop')
    try:
        LIVE.rename(PREV)
        (work / 'app').rename(LIVE)
        service('start')
        check(healthy(), 'Readiness failed')
    except BaseException:
        if PREV.exists():
            service('stop')
            if LIVE.exists():
                LIVE.rename(work / 'failed')
            PREV.rename(LIVE)
        service('start')
        check(healthy(), 'Rollback needs attention')
        print('Previous application restored', flush=True)
        raise


def main():
    os.umask(0o077)
    with (STATE / 'lock').open('w') as lock, tempfile.TemporaryDirectory(dir='/opt') as tmp:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        work = Path(tmp)
        os.umask(0o022)
        commit = receive(work)
        os.umask(0o077)
        label = str(time.time_ns()) + '-' + commit[:12]
        print('Verified', commit, flush=True)
        migrate(work, label)
        activate(work)
        (STATE / 'current').write_text(commit + '\n')
        print('Ready', commit, flush=True)


if __name__ == '__main__':
    main()
