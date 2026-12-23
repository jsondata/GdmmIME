"""Exercise install.sh on disposable applications without calling any input source API.

Only file utilities are forwarded through PATH. Codesign, pkill, xcrun, and
the input-source helper are replaced with local fixtures.
"""
import plistlib
import subprocess
import tempfile
import zipfile
import shutil
from pathlib import Path
project_root = Path(__file__).resolve().parents[1]
build = project_root / ".build"
build.mkdir(exist_ok=True)
workspace = tempfile.TemporaryDirectory(dir=build)
root = Path(workspace.name)
installer = (project_root / "install.sh").read_text()
assert '/Users/' not in installer and '/usr/bin/' not in installer
bin = root / "bin"
bin.mkdir()
for name in ['dirname', 'mv', 'rm', 'mkdir', 'mktemp', 'date', 'ditto', 'plutil', 'unzip']:
    (bin/name).symlink_to(shutil.which(name))

new = "com.gdmm.inputmethod.gdmm"
old = "com.guangdianmao.inputmethod.Cat"
older = "com.guangdianmao.inputmethod.Maomao"
def script(file, body):
    file.write_text('#!/bin/bash\nset -eu\n' + body + '\n')
    file.chmod(0o700)
script(bin/'codesign', 'echo "codesign $*" >> "$MOCK_LOG"')
script(bin/'pkill', 'echo "mock-pkill $*" >> "$MOCK_LOG"')
script(bin/'id', 'echo 7911')
script(bin/'getconf', 'echo "$MOCK_CACHE"')
script(bin/'sleep', ':')
script(bin/'xcrun', '''
[[ "$1" == swiftc && "$5" == "-o" && "$6" == "$HOME/Library/Input Methods/"* ]]
echo "fake-compile" >> "$MOCK_LOG"
/bin/cp "$MOCK_BIN/helper" "$6"
''')
script(bin/'helper', '''
echo "$1 $2" >> "$MOCK_LOG"
file="$MOCK_STORE/$2"
case "$1" in
state) printf '%s\n' "$(<"$file")" ;;
disable) echo disabled > "$file" ;;
discover|verify)
  if [[ "$2" == "$MOCK_NEW" && "$1" == verify && "$MOCK_FAIL" == late && ! -f "$MOCK_STORE/fired" ]]; then
    if [[ -f "$MOCK_STORE/checked" ]]; then
      : > "$MOCK_STORE/fired"
      exit 1
    fi
    : > "$MOCK_STORE/checked"
  fi
  if [[ "$2" == "$MOCK_NEW" && "$MOCK_FAIL" == "$1" && ! -f "$MOCK_STORE/fired" ]]; then
    : > "$MOCK_STORE/fired"
    exit 1
  fi
  count=0
  for package in "$HOME/Library/Input Methods/"*.app; do
    if [[ "$(plutil -extract CFBundleIdentifier raw -o - "$package/Contents/Info.plist")" == "$2" ]]; then
       count=$((count+1))
    fi
  done
  [[ "$count" == 1 ]] ;;
select) [[ "$(<"$file")" != disabled ]]
        echo selected > "$file" ;;
*) exit 42 ;;
esac
''')
def app(directory, ident, version):
    files = directory / "Contents"
    binary = files / 'MacOS'
    binary.mkdir(parents=True)
    (files / 'Info.plist').write_bytes(plistlib.dumps(dict(CFBundleIdentifier=ident, CFBundleVersion=version)))
    (files / 'version').write_text(version)
    executable = {old:'GuangdianCatIME', older:'Maomao'}.get(ident, 'GdmmIME')
    script(binary/executable, 'source_id='+ident+'\nversion='+version+'\n' + '''
file="$MOCK_STORE/$source_id"
echo "$1 $source_id $version" >> "$MOCK_LOG"
case "$1" in
    --check) [[ -f "$file" && "$(<"$file")" != disabled ]] ;;
    --register)
        if [[ "$version" == replacement && "$MOCK_FAIL" == register ]]; then exit 1; fi
        if [[ "$version" == replacement && "$MOCK_FAIL" == timeout ]]; then exit 2; fi
        if [[ ! -f "$file" || "$(<"$file")" != selected ]]; then echo enabled > "$file"; fi ;;
    *) exit 44 ;;
esac
''')

def run(name, original=None, state='disabled', failure='', repeat=False, duplicate=False):
    fixture = root/name
    project = fixture/'fake-project'
    compiled = project/'.build'
    home_fixture = fixture/'fake-user'
    methods = home_fixture/'Library'/'Input Methods'
    methods.mkdir(parents=True)
    store = fixture/'state'
    store.mkdir()
    log_file = fixture/'events.txt'
    app(compiled/'gdmm.app', new, 'replacement')
    script(project/'install.sh', installer)
    if original:
        path, ident = original
        app(methods/path, ident, 'before')
        (store/ident).write_text(state)
    if duplicate:
        app(methods/'猫猫输入法.app', old, 'duplicate')
    cache_dir = fixture/'darwin-cache'
    app_cache = cache_dir/'com.tencent.xinWeChat'
    app_cache.mkdir(parents=True)
    stale_le = app_cache/'com.apple.IntlDataCache.le'
    stale_kbdx = app_cache/'com.apple.IntlDataCache.le.kbdx'
    keep_file = app_cache/'keep.dat'
    stale_le.write_text('stale')
    stale_kbdx.write_text('stale')
    keep_file.write_text('keep')
    env = dict(PATH=str(bin), HOME=str(home_fixture), MOCK_BIN=str(bin), MOCK_LOG=str(log_file),
               MOCK_STORE=str(store), MOCK_NEW=new, MOCK_FAIL=failure, MOCK_CACHE=str(cache_dir), TMPDIR=str(fixture))
    for _ in range(2 if repeat else 1):
        result = subprocess.run(['/bin/bash','./install.sh'],cwd=project,env=env,stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT,universal_newlines=True,timeout=20)
        (fixture/'output').write_text(result.stdout)
        if result.returncode: break
    events = log_file.read_text().splitlines()
    paths = {file.name:(file/'Contents/version').read_text() for file in methods.glob('*.app')}
    status = {file.name:file.read_text().strip() for file in store.iterdir() if file.name not in ('fired','checked')}
    print(f'{name}: rc={result.returncode} files={paths} states={status}')
    assert not list(methods.glob('.GdmmIME.*')), name
    if duplicate:
        assert result.returncode == 1 and len(paths)==2 and len(events)==1
        return
    backups = list((compiled/'backups').glob('*.zip'))
    assert len(backups)==int(original is not None)+int(repeat), (name,backups,result.stdout)
    if original:
        with zipfile.ZipFile(backups[0]) as zip:
            version_file = next(name for name in zip.namelist() if name.endswith('/Contents/version'))
            assert zip.read(version_file) == b'before'
    if failure:
        assert result.returncode!=0, (name,result.stdout)
        if original:
            assert paths == {path:'before'}, (name,events)
            assert status.get(ident) == state, (name, events)
            if ident != new: assert status.get(new,'disabled')=='disabled'
        elif failure == 'timeout':
            assert paths == {'gdmm.app': 'replacement'} and result.returncode == 2
        else:
            assert not paths, (name, paths)
            assert status.get(new, 'disabled') == 'disabled'
        return
    assert result.returncode==0, (name,result.stdout)
    target = 'gdmm.app'
    if original:
        if ident==new: target=path
        elif path != 'GdmmIME.app': target='GdmmIME.app'
        if ident!=new: assert status[ident]=='disabled'
    assert paths == {target:'replacement'}, (name,result.stdout)
    assert status[new] == ('selected' if state=='selected' else 'enabled')
    assert not stale_le.exists() and not stale_kbdx.exists() and keep_file.exists()
    assert events.index('discover '+new)<events.index('verify '+new)<events.index('--check '+new+' replacement')
    if repeat: assert events.count('--register '+new+' replacement')==1

run('late-same-disabled', ('GdmmIME.app',new), 'disabled', failure='late')
run('late-cross', ('gdmm.app',old), 'selected', failure='late')
run('late-fresh', failure='late')
run('fresh')
run('repeat', repeat=True)
run('same', ('GdmmIME.app',new), 'selected')
run('same-other', ('gdmm.app',new), 'enabled')
run('migration', ('gdmm.app',old), 'selected')
run('migration-other', ('GdmmIME.app',old), 'enabled')
run('migration-chinese', ('广电猫猫输入法.app',old), 'enabled')
run('migration-oldest', ('Maomao.app',older), 'disabled')
run('duplicate', ('gdmm.app',new), 'selected', duplicate=True)
for failure in ['register','discover','verify']:
    run('migration-'+failure, ('gdmm.app',old), 'selected', failure=failure)
    run('fresh-'+failure, failure=failure)
    run('same-'+failure, ('GdmmIME.app',new), 'disabled', failure=failure)
run('same-selected-failure', ('GdmmIME.app',new), 'selected',failure='verify')
run('fresh-approval-pending', failure='timeout')
run('migration-approval-pending', ('广电猫猫输入法.app', old), 'selected', failure='timeout')
workspace.cleanup()
print('Installer tests passed')
