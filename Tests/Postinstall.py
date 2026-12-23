"""Offline fixtures for the actual .pkg scripts. Never touches TIS, real apps or signing services."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

project = Path(__file__).resolve().parents[1]
scripts = project / "Packaging/Scripts"
helper = project / "Packaging/重新启用猫猫输入法.command"
identifier = "com.gdmm.inputmethod.gdmm"


def executable(path, body):
    path.write_text("#!/bin/bash\nset -eu\n" + body + "\n")
    path.chmod(0o700)


def run(path, *args, **extra):
    output = subprocess.run([str(path)] + list(args), cwd=str(root), env=dict(env, **extra),
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=15,
                            universal_newlines=True)
    return output.returncode, output.stdout


def bundle(app, bundle_id):
    contents = app / 'Contents'
    binary = contents / 'MacOS'
    binary.mkdir(parents=True, exist_ok=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps(dict(CFBundleIdentifier=bundle_id)))
    executable(binary / 'GdmmIME', '''
echo "$1" >> "$LOG"
case "$1" in
--register) exit "${REGISTRATION:-0}" ;;
--check) [[ "$(grep -c '^--check' "$LOG")" -ge "${READY:-1}" ]] ;;
*) exit 90 ;;
esac''')


def events():
    result = log.read_text().splitlines()
    log.write_text("")
    return result


with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    tools = root / 'bin'
    tools.mkdir()
    home = root / 'user with spaces'
    methods = home / 'Library/Input Methods'
    methods.mkdir(parents=True)
    app = methods / 'GdmmIME.app'
    log = root / 'events'
    log.touch()
    env = dict(HOME=str(home), PATH=str(tools), LOG=str(log), TMPDIR=str(root))
    for command in ['cat', 'awk', 'grep', 'plutil', 'dirname', 'mktemp', 'rm', 'cmp', 'cp', 'mv', 'ditto', 'shasum']:
        (tools / command).symlink_to(shutil.which(command))
    executable(tools / 'id', 'echo "${TEST_UID:-501}"')
    executable(tools / 'dscacheutil', 'echo "dir: $HOME"')
    executable(tools / 'getconf', 'echo "$DARWIN_CACHE"')
    executable(tools / 'sleep', ':')
    executable(tools / 'open', 'echo "open $*" >> "$LOG"')
    executable(tools / 'ps', '''
echo "12345  $HOME/Library/Input Methods/GdmmIME.app/Contents/MacOS/GdmmIME"
echo "23456  $HOME/Library/Input Methods/GdmmIME.app/Contents/MacOS/GdmmIME.other"''')
    executable(tools / 'logkill', 'echo "kill $*" >> "$LOG"')
    executable(tools / 'codesign', 'exit "${SIGNATURE:-0}"')
    darwin_cache = root / 'darwin-cache'
    app_cache = darwin_cache / 'com.tencent.xinWeChat'
    app_cache.mkdir(parents=True)
    stale_le = app_cache / 'com.apple.IntlDataCache.le'
    stale_kbdx = app_cache / 'com.apple.IntlDataCache.le.kbdx'
    unrelated = app_cache / 'keep.dat'
    stale_le.write_text('stale')
    stale_kbdx.write_text('stale')
    unrelated.write_text('keep')
    env['DARWIN_CACHE'] = str(darwin_cache)
    pre, post, retry = root / 'pre', root / 'post', root / 'retry'
    for original, target in [(scripts/'preinstall', pre), (scripts/'postinstall', post), (helper, retry)]:
        body = original.read_text()
        for cmd in ['id', 'dscacheutil', 'codesign', 'open', 'getconf']:
            body = body.replace('/usr/bin/' + cmd, cmd)
        body = body.replace('/bin/sleep', 'sleep').replace('/bin/ps', 'ps').replace('/bin/kill', 'logkill').replace('/bin/rm', 'rm')
        assert '/bin/kill' not in body and '/usr/bin/open' not in body and '/usr/bin/getconf' not in body
        target.write_text(body)
        target.chmod(0o700)

    assert run(pre)[0] == 0 and run(pre, TEST_UID='0')[0] == 1
    assert run(retry)[0] == 1
    app.symlink_to(home)
    assert run(pre)[0] == 1
    app.unlink()
    bundle(app, 'org.example.other')
    assert run(pre)[0] == 1
    assert run(post)[0] == 0 and run(retry)[0] == 1 and events() == []
    bundle(app, identifier)
    assert run(pre)[0] == 0
    bundle(methods / 'gdmm.app', identifier)
    assert run(pre)[0] == 1
    bundle(methods / 'gdmm.app', 'org.example.other')
    assert run(pre)[0] == 0
    assert run(post, READY='3')[0] == 0
    assert events() == ['kill -TERM 12345', '--register'] + ['--check']*3
    assert not stale_le.exists() and not stale_kbdx.exists() and unrelated.exists()
    assert run(post, TEST_UID='0')[0] == 0 and events() == []
    status, message = run(post, READY='100', REGISTRATION='2')
    assert status == 0 and '未确认启用' in message and events().count('--check') == 4
    assert run(retry, SIGNATURE='1')[0] == 1 and events() == []
    assert run(retry, READY='2')[0] == 0 and events() == ['--register', '--check', '--check']
    assert run(retry, READY='99', REGISTRATION='2')[0] == 2
    pending = events()
    assert pending.count('--register') == 1 and pending.count('--check') == 12
    assert pending[-1].startswith('open x-apple.systempreferences:')
    print('Package scripts passed: install, upgrade, collision, exact process, delayed activation and retry')

    # Only hermetic mock commands are on PATH. Never call the real package builder,
    # signing tools, Keychain, notarytool, or launch any UI.
    release = root / "release.sh"
    shutil.copy2(project / 'release.sh', release)
    (root / 'Resources').mkdir()
    (root / 'Packaging').mkdir()
    (root / 'dist').mkdir()
    shutil.copy2(helper, root / 'Packaging')
    copy = root / '.build/gdmm.app/Contents'
    copy.mkdir(parents=True)
    plist = plistlib.dumps(dict(CFBundleShortVersionString="1.0.0"))
    (copy / 'Info.plist').write_bytes(plist)
    (root / 'Resources/Info.plist').write_bytes(plist)
    executable(root / 'package.sh', '[[ "$1" == --release-stage ]] && echo package > "$2/unsigned.pkg"')
    executable(tools/'security', '''echo '"Developer ID Application: Example (TEST)"'
echo '"Developer ID Installer: Example (TEST)"' ''')
    executable(tools/'productsign', 'cp "$4" "$5"')
    executable(tools/'pkgutil', ':')
    executable(tools/'spctl', ':')
    executable(tools/'xcrun', '''
case "$1" in
--find) exit 0 ;;
notarytool) echo 'submit' >> "$LOG"; echo "<?xml version=\\"1.0\\"?><plist version=\\"1.0\\"><dict><key>status</key><string>${RESULT:-Accepted}</string></dict></plist>" ;;
stapler) echo "$2" >> "$LOG" ;;
*) exit 98 ;;
esac''')
    args = ['--notarize', 'Developer ID Application: Example (TEST)', 'Developer ID Installer: Example (TEST)', 'mock']
    assert run(release)[0] == 0 and run(release, *args[:-1])[0] != 0 and events() == []
    assert run(release, *args, RESULT="Invalid")[0] != 0 and events() == ['submit']
    assert not list((root/'dist').glob('*.pkg'))
    status, output = run(release, *args)
    assert status == 0, output
    assert events() == ['submit', 'staple', 'validate']
    assert len(list((root/'dist').glob('*-Notarized.pkg'))) == 1
    print('Distribution mock passed: explicit opt-in, rejected submission and stapled release')
