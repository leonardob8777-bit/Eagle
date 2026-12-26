#!/usr/bin/env python3
"""Check direct Battery result admission and Restore copy against readback semantics."""
from pathlib import Path
import subprocess
import tempfile
from eagle_project_paths import app_source_path
from verify_eagle_core_module_build import declaration
repo=Path(__file__).resolve().parents[1]
view=(repo/app_source_path('views/new/BatteryAuraView.swift')).read_text()
adapter=(repo/app_source_path('EagleAdapters/Access/EagleBatteryAuraAccess.swift')).read_text()
header=(repo/app_source_path('views/new/EagleBatteryDirectRenderer.h')).read_text()
report=declaration(view,'nonisolated enum BatteryAuraRestoreFeedback')
result=declaration(view,'nonisolated enum BatteryAuraNativeResult')
assert 'return eagle_set_battery_aura_direct(' in adapter and 'eagle_set_battery_aura(process' not in adapter
assert 'manager.prepareFreshRemoteCall(' in adapter and 'manager.rcinit(' not in adapter
assert 'eagle_battery_direct_restore_state(proc, original[index])' in header
assert 'return eagle_battery_direct_state_matches(proc, state);' in header
assert view.index('self.access.endExclusive(label: label)') < view.index('let currentPID = EagleBatteryAuraAccess.currentSpringBoardPID()',view.index('self.access.endExclusive(label: label)')) < view.index('self.activeStyleRaw = style;')
assert '.onChange(of: scenePhase)' in view and 'activeSpringBoardPID' in view
assert 'self.access.quarantine(reason: reason)' in view and 'self.lastVerified = false' in view
assert 'BatteryAuraNativeResult.moreSaved' in view
fixture=(repo/'scripts/verify_battery_aura_restore_feedback.swift').read_text()
with tempfile.TemporaryDirectory(prefix='eagle-battery-direct-feedback-') as directory:
    work=Path(directory)
    def run(source,label,optimization='-Onone'):
        code=work/(label+'.swift');code.write_text('import Foundation\n'+source+'\n'+result+'\n'+fixture)
        binary=work/label
        compiled=subprocess.run(['xcrun','swiftc','-swift-version','6','-strict-concurrency=complete','-warnings-as-errors','-parse-as-library',optimization,str(code),'-o',str(binary)],capture_output=True,timeout=55)
        assert compiled.returncode==0,compiled.stderr[-5000:]
        return subprocess.run([str(binary)],capture_output=True,text=True,timeout=20)
    for label,opt in [('debug','-Onone'),('release','-O')]:
        r=run(report,label,opt);assert r.returncode==0,r.stderr[-3000:];print(r.stdout.strip())
    for name,old,new in [('zero-as-success','restoredViews > 0','restoredViews >= 0'),('loss-of-count',r'\(restoredViews) SpringBoard',r'0 SpringBoard'),('unverified-copy','restored and read back','processed without readback')]:
        assert report.count(old)==1
        r=run(report.replace(old,new,1),name);assert r.returncode!=0,name
print('PASS: direct-only fresh/exclusive/main admission, respring invalidation, scoped Restore progress and3rejected success-copy mutations')
