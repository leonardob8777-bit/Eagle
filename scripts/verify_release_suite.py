#!/usr/bin/env python3
"""Run self-contained regression gates; log explicit manual/artifact exclusions.

No app publication or physical-device access. Simulator-owning gates run serially.
"""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import json
import os
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/release-95-checks'
EXCLUDED = {
    'verify_release_suite.py': 'This runner.',
    'verify_eagle_visual_base.py': 'Projection helper, exercised by integration gates.',
    'verify_eagle_aura_test_ipa.py': 'Run separately against the newly built candidate.',
    'verify_eagle_interface_preview_artifacts.py': 'Requires a dedicated interface-preview artifact directory.',
    'verify_island_live.py': 'Requires explicit gallery asset directory.',
    'verify_island_live_animation.py': 'Requires explicit simulator and animation frames.',
    'verify_island_pulse.py': 'Requires explicit simulator.',
    'verify_dock_aura.py': 'Requires explicit simulator.',
}
# This gate builds 212 Swift sources twice with a cold, private module cache.
# Running it beside other compiler fixtures caused a 180-second timeout even
# though the same Debug and Release checks passed alone.
NATIVE_SHELL_GATES = {
    'verify_hotd0g_inode_scan.sh',
    'verify_hotd0g_transport.sh',
}
SERIAL_COMPILATION = {'verify_eagle_core_module_build.py', *NATIVE_SHELL_GATES}

def check(path):
    log = OUT / (path.stem + '.log')
    with log.open('w') as stream:
        try:
            # A fresh iOS 26.5 simulator can spend over three minutes in data
            # migration before UIKit tests start. Keep the product assertions
            # unchanged while allowing those two cold-boot fixtures to finish.
            timeout = 660 if path.name in {
                'verify_wallpaper_builder.py', 'verify_wallpaper_sharing.py'
            } else 360
            command = ['bash', str(path)] if path.suffix == '.sh' else [sys.executable, str(path)]
            result = subprocess.run(command, cwd=ROOT,
                                    stdout=stream, stderr=subprocess.STDOUT, timeout=timeout)
            status = 'passed' if result.returncode == 0 else 'failed'
        except subprocess.TimeoutExpired:
            status = 'timeout'
    print(f'{status.upper()}: {path.name}', flush=True)
    return {'script': path.name, 'status': status, 'log': str(log)}

def main():
    global OUT
    args = sys.argv[1:]
    if args in (['-h'], ['--help']):
        print('usage: verify_release_suite.py [--retry-failed]')
        return 0
    if args not in ([], ['--retry-failed']):
        print('usage: verify_release_suite.py [--retry-failed]', file=sys.stderr)
        return 2
    retry = args == ['--retry-failed']
    failed_names = None
    if retry:
        previous = json.loads((OUT / 'results.json').read_text())
        failed_names = {r['script'] for r in previous['results'] if r['status'] != 'passed'}
        OUT = ROOT / 'build/release-95-rechecks'
    OUT.mkdir(parents=True, exist_ok=True)
    output_root = OUT
    # Each run owns its logs. An interrupted attempt must not overwrite logs
    # referenced by the last complete results.json.
    OUT = Path(tempfile.mkdtemp(prefix='run-', dir=output_root))
    paths = sorted(
        [p for p in (ROOT / 'scripts').glob('verify_*.py') if p.name not in EXCLUDED]
        + [ROOT / 'scripts' / name for name in NATIVE_SHELL_GATES]
    )
    if failed_names is not None:
        paths = [p for p in paths if p.name in failed_names]
    simulator = [p for p in paths if '"simctl"' in p.read_text() or "'simctl'" in p.read_text()]
    serial_compilation = [p for p in paths if p.name in SERIAL_COMPILATION]
    with ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(check, [
            p for p in paths if p not in simulator and p not in serial_compilation
        ]))
    results += [check(p) for p in serial_compilation]
    results += [check(p) for p in simulator]
    report = {'results': results, 'excluded': EXCLUDED}
    (OUT / 'results.json').write_text(json.dumps(report, indent=2) + '\n')
    pending_report = output_root / ('.results-' + OUT.name + '.json')
    pending_report.write_text(json.dumps(report, indent=2) + '\n')
    os.replace(pending_report, output_root / 'results.json')
    failures = [r for r in results if r['status'] != 'passed']
    print(f"SUMMARY: {len(results) - len(failures)}/{len(results)} passed; {len(EXCLUDED)} exclusions", flush=True)
    return bool(failures)

if __name__ == '__main__':
    sys.exit(main())
