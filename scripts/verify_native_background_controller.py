#!/usr/bin/env python3
"""Compile the actual controller with inert lifecycle/provider dependencies only."""
from pathlib import Path
import argparse,subprocess,tempfile
ROOT=Path(__file__).resolve().parents[1]
def verify(out):
    src=ROOT/'EagleSources';p=src/'EagleServices/Preferences/EagleNativeBackgroundController.swift'
    code=p.read_text().replace('import Combine\n','').replace('import UIKit\n','')
    assert code.index('let snapshot = manager.fileBrowserReadSnapshot()')<code.index('manager.fileopinprogress = true')
    assert 'UserDefaults' not in code and 'EagleDockRecipes' not in code and 'respring(' not in code
    out.mkdir(parents=True,exist_ok=True);(out/'Controller.swift').write_text(code);(out/'Checks.swift').write_text(STUBS+CHECKS)
    sources=['EagleCore/AuraStudio/EagleSpringBoardAuraAccess.swift','EagleCore/Access/EagleVFSReadAccess.swift','EagleCore/Files/EagleFileBrowserReadReservation.swift','EagleServices/Files/EagleFileBrowserReadWorker.swift']
    for name,flags in [('debug',['-Onone']),('release',['-O']),('disabled',['-Onone','-D','DISABLE_REMOTECALL'])]:
        binary=out/name
        subprocess.run(['xcrun','swiftc','-swift-version','6','-strict-concurrency=complete','-warnings-as-errors','-parse-as-library',*flags,*[str(src/p) for p in sources],str(out/'Controller.swift'),str(out/'Checks.swift'),'-o',str(binary)],check=True,timeout=60)
        subprocess.run([str(binary)],check=True,timeout=60)

STUBS=r'''
import Foundation
protocol ObservableObject {}
@propertyWrapper struct Published<T>{var wrappedValue:T;init(wrappedValue:T){self.wrappedValue=wrappedValue}}
nonisolated final class State:@unchecked Sendable {
    struct Storage {
        var generation:UInt64=1;var leaseAllowed=true;var active=0;var begins=0;var ends=0
        var status:Int32=0;var pids:[Int32]=[];var calls:[String]=[];var flag=false;var captures:[Bool]=[]
        var events:[String]=[];var hold:DispatchSemaphore?;var onPID:(@Sendable()->Void)?
    }
    private let lock=NSLock();private var storage=Storage()
    func update(_ body:(inout Storage)->Void){lock.lock();defer{lock.unlock()};body(&storage)}
    func read<T>(_ body:(Storage)->T)->T{lock.lock();defer{lock.unlock()};return body(storage)}
    func pid()->Int32{
        let value:(Int32,(@Sendable()->Void)?) = {
            lock.lock();defer{lock.unlock()};precondition(storage.active==1)
            let value=storage.pids.isEmpty ? 10 : storage.pids.removeFirst()
            storage.events.append("pid:\(value)");let action=storage.onPID;storage.onPID=nil
            return(value,action)
        }();value.1?();return value.0
    }
    func native(_ surface:Int,_ hidden:Bool)->Int32{
        precondition(!Thread.isMainThread)
        update{precondition($0.active==1 && $0.flag);$0.calls.append("\(surface):\(hidden)");$0.events.append("native")}
        read{$0.hold}?.wait()
        return read{$0.status}
    }
}
nonisolated final class Access:EagleSpringBoardAuraAccess,@unchecked Sendable {
    let state:State;init(_ state:State){self.state=state}
    func setDockBackgroundHidden(_ hidden:Bool)->Int32{state.native(1,hidden)}
    func setIslandBackgroundHidden(_ hidden:Bool)->Int32{state.native(0,hidden)}
    func applySpringBoardAura(surface:Int32,x:Double,y:Double,shadowPercent:Int32,red:Int32,green:Int32,blue:Int32,mode:Int32,flags:UInt32)->Int32{preconditionFailure("No Aura Apply")}
}
nonisolated struct NoFiles:EagleVFSReadAccess {
    func fileSize(path:String)->Int64{preconditionFailure("No file IO")}
    func readFile(path:String,maxSize:Int)->Data?{preconditionFailure("No file IO")}
    func readFileChunk(path:String,count:Int,offset:Int64)->Data?{preconditionFailure("No file IO")}
    func listDirectory(path:String)->EagleVFSListResult{preconditionFailure("No file IO")}
}
@MainActor final class EagleAccessManager {
    static let shared=EagleAccessManager(State())
    let state:State;let access:Access
    var dsready=true;var hasOffsets=true;var vfsready=true;var sbxready=true
    var dsrunning=false;var vfsrunning=false;var sbxrunning=false;var rcSafetyLocked=false
    #if !DISABLE_REMOTECALL
    var rcrunning=false
    #endif
    var fileopinprogress=false{didSet{state.update{$0.flag=fileopinprogress;$0.events.append(fileopinprogress ? "flag:on":"flag:off")}}}
    var preparedEngineIdentifier:String?="lara";var accessAvailable=true;var reservationAvailable=true
    var preparedSpringBoardAuraAccess:(any EagleSpringBoardAuraAccess)?{dsready && accessAvailable ? access:nil}
    init(_ state:State){self.state=state;access=Access(state)}
    func fileBrowserReadSnapshot()->EagleFileBrowserReadSnapshot{
        state.update{$0.captures.append(fileopinprogress)}
        let captured=state.read{$0.generation};let state=state
        let reservation=reservationAvailable ? EagleFileBrowserReadReservation(generation:captured,begin:{expected in
            var success=false
            state.update{$0.begins+=1;if $0.leaseAllowed && $0.generation==expected{precondition($0.active==0);$0.active=1;$0.events.append("lease:begin");success=true}}
            return success
        },end:{state.update{precondition($0.active==1);$0.active=0;$0.ends+=1;$0.events.append("lease:end")}}):nil
        return EagleFileBrowserReadSnapshot(engine:NoFiles(),isVFSReady:vfsready && !fileopinprogress,nativeReservation:reservation)
    }
}
nonisolated final class Scheduler:@unchecked Sendable {
    private let lock=NSLock();private var jobs:[@Sendable()->Void]=[]
    func add(_ job:@escaping @Sendable()->Void){lock.lock();jobs.append(job);lock.unlock()}
    var count:Int{lock.lock();defer{lock.unlock()};return jobs.count}
    func run(duplicate:Bool=false){lock.lock();let work=jobs;jobs=[];lock.unlock();for job in work{DispatchQueue.global().async(execute:job);if duplicate{DispatchQueue.global().async(execute:job)}}}
}
struct BackgroundID:Equatable{let value:Int;static let invalid=BackgroundID(value:-1)}
typealias UIBackgroundTaskIdentifier=BackgroundID
@MainActor final class UIApplication {
    enum Status{case active,background}
    static let shared=UIApplication();static let willResignActiveNotification=Notification.Name("fixture.resign")
    var applicationState=Status.active;var assertions=0;var next=0;var expiry:[Int:@Sendable()->Void]=[:]
    func beginBackgroundTask(withName:String,expirationHandler:@escaping @Sendable()->Void)->BackgroundID{assertions+=1;next+=1;expiry[next]=expirationHandler;return BackgroundID(value:next)}
    func endBackgroundTask(_ id:BackgroundID){precondition(expiry.removeValue(forKey:id.value) != nil);assertions-=1}
    func expire(){for f in expiry.values{f()}}
}
enum EagleLocalization{static func text(en:String,es:String)->String{en}}
nonisolated enum EagleAuraStudioAccess{static func currentSpringBoardPID()->Int32{-1}}
nonisolated final class EaglePrepareDiagnosticBridge:@unchecked Sendable{static let shared=EaglePrepareDiagnosticBridge();func log(_ s:String){}}
nonisolated func eagle_diagnostic_sink_sync()->Int32{0}
@MainActor final class Fixture {
    let state=State();let scheduler=Scheduler();let manager:EagleAccessManager
    var major=27;var controller:EagleNativeBackgroundController!
    init(){precondition(UIApplication.shared.assertions==0);UIApplication.shared.applicationState = .active;manager=EagleAccessManager(state)
        let state=state,scheduler=scheduler
        controller=EagleNativeBackgroundController(manager:manager,runtimeMajor:{[unowned self] in self.major},isForeground:{UIApplication.shared.applicationState == .active},currentPID:{state.pid()},schedule:{scheduler.add($0)},log:{line in state.update{$0.events.append(line)}})
    }
    func start(_ hidden:Bool=true,_ surface:EagleNativeBackgroundController.Surface = .dock,owner:UUID=UUID())->Task<EagleNativeBackgroundController.Result,Never>{Task{@MainActor in await controller.setHidden(hidden,for:surface,ownerID:owner)}}
    func waitQueued() async {await until{self.scheduler.count>0}}
    func finish(_ task:Task<EagleNativeBackgroundController.Result,Never>,duplicate:Bool=false) async ->EagleNativeBackgroundController.Result{await waitQueued();scheduler.run(duplicate:duplicate);let result=await task.value;precondition(!controller.isOperating && !manager.fileopinprogress && UIApplication.shared.assertions==0 && state.read{$0.active}==0);return result}
}
@MainActor func until(_ body:()->Bool) async{let limit=Date().addingTimeInterval(10);while !body(){precondition(Date()<limit,"Fixture timeout");await Task.yield()}}
'''

CHECKS=r'''
@main struct Checks {
    @MainActor static func main() async {
        typealias Surface=EagleNativeBackgroundController.Surface
        var groups=0
        do{let f=Fixture();precondition(f.controller.hidden.isEmpty && f.controller.needsRecovery.isEmpty);f.controller.reconcile(knownPID:-2);precondition(f.state.read{$0.calls.isEmpty} && f.scheduler.count==0);groups+=1}
        for surface in Surface.allCases {
            let f=Fixture();let a=await f.finish(f.start(true,surface));precondition(a.succeeded && a.shouldNotify && f.controller.hidden[surface]==true)
            let b=await f.finish(f.start(false,surface));precondition(b.succeeded && f.controller.hidden[surface]==false && !f.controller.needsRecovery.contains(surface))
            let c=await f.finish(f.start(false,surface));precondition(c.succeeded && f.state.read{$0.calls.count}==3,"OFF must not be suppressed by cachedfalse")
            precondition(f.state.read{$0.captures.first}==false,"Snapshot captured before file flag")
            precondition(f.state.read{$0.events.lastIndex(of:"lease:end")! < $0.events.lastIndex(of:"flag:off")!})
            groups+=1
        }
        for status:Int32 in [1,32,-1,-100,-101]{let f=Fixture();f.state.update{$0.status=status};let r=await f.finish(f.start());precondition(!r.succeeded && f.controller.hidden[.dock]==nil && f.controller.needsRecovery.contains(.dock));groups+=1}
        var guards:[(Fixture)->Void]=[{$0.major=26},{$0.major=28},{$0.manager.preparedEngineIdentifier="other"},{$0.manager.dsready=false},{$0.manager.hasOffsets=false},{$0.manager.vfsready=false},{$0.manager.sbxready=false},{$0.manager.rcSafetyLocked=true},{$0.manager.accessAvailable=false},{$0.manager.fileopinprogress=true},{$0.manager.dsrunning=true},{$0.manager.vfsrunning=true},{$0.manager.sbxrunning=true},{_ in UIApplication.shared.applicationState = .background},{$0.manager.reservationAvailable=false}]
        #if !DISABLE_REMOTECALL
        guards.append{$0.manager.rcrunning=true}
        #endif
        for change in guards{let f=Fixture();change(f);let prior=f.manager.fileopinprogress;let r=await f.controller.setHidden(true,for:.dock);precondition(!r.succeeded && f.scheduler.count==0 && f.state.read{$0.calls.isEmpty && $0.begins==0} && f.manager.fileopinprogress==prior);if prior{f.manager.fileopinprogress=false};groups+=1}
        do{let f=Fixture();let t=f.start();await f.waitQueued();f.state.update{$0.generation+=1};f.scheduler.run();let r=await t.value;precondition(!r.succeeded && f.state.read{$0.calls.isEmpty && $0.begins==0} && !f.controller.isOperating);groups+=1}
        do{let f=Fixture();f.state.update{$0.leaseAllowed=false};let r=await f.finish(f.start());precondition(!r.succeeded && f.state.read{$0.calls.isEmpty && $0.begins==1 && $0.ends==0});groups+=1}
        do{let f=Fixture();let t=f.start();await f.waitQueued();t.cancel();precondition(f.controller.isOperating && f.manager.fileopinprogress);f.scheduler.run();let r=await t.value;precondition(!r.succeeded && !r.shouldNotify && f.state.read{$0.calls.isEmpty && $0.begins==0});groups+=1}
        do{let f=Fixture();let owner=UUID();let t=f.start(owner:owner);await f.waitQueued();f.controller.cancelPendingWork(ownerID:owner);f.scheduler.run();let r=await t.value;precondition(!r.succeeded && !r.shouldNotify && f.state.read{$0.calls.isEmpty});groups+=1}
        do{let f=Fixture();let owner=UUID();let t=f.start(owner:owner);await f.waitQueued();f.controller.cancelPendingWork(ownerID:UUID());f.scheduler.run();let r=await t.value;precondition(r.succeeded && r.shouldNotify);groups+=1}
        do{let f=Fixture();let t=f.start();await f.waitQueued();f.manager.rcSafetyLocked=true;f.scheduler.run();let r=await t.value;precondition(!r.succeeded && f.state.read{$0.calls.isEmpty && $0.begins==0});groups+=1}
        do{let f=Fixture();let t=f.start();await f.waitQueued();UIApplication.shared.applicationState = .background;NotificationCenter.default.post(name:UIApplication.willResignActiveNotification,object:nil);f.scheduler.run();let r=await t.value;precondition(!r.succeeded && !r.shouldNotify && f.state.read{$0.calls.isEmpty});groups+=1}
        for cancellation in 0..<4 {
            let f=Fixture();let hold=DispatchSemaphore(value:0);f.state.update{$0.hold=hold};let owner=UUID();let t=f.start(owner:owner);await f.waitQueued();f.scheduler.run();await until{f.state.read{$0.calls.count}==1}
            if cancellation==0{t.cancel()};if cancellation==1{f.controller.cancelPendingWork(ownerID:owner)};if cancellation==2{UIApplication.shared.applicationState = .background;NotificationCenter.default.post(name:UIApplication.willResignActiveNotification,object:nil)};if cancellation==3{UIApplication.shared.expire();UIApplication.shared.expire();await until{UIApplication.shared.assertions==0}}
            precondition(f.controller.isOperating && f.manager.fileopinprogress && f.state.read{$0.active}==1 && UIApplication.shared.assertions==(cancellation==3 ? 0:1))
            hold.signal();let r=await t.value;precondition(r.succeeded && !r.shouldNotify && f.controller.hidden[.dock]==true && !f.controller.isOperating && !f.manager.fileopinprogress && UIApplication.shared.assertions==0);groups+=1
        }
        do{let f=Fixture();let a=UUID();let first=await f.finish(f.start(owner:a));precondition(first.succeeded);let b=UUID();let t=f.start(true,.island,owner:b);await f.waitQueued();f.controller.cancelPendingWork(ownerID:a);f.scheduler.run();let r=await t.value;precondition(r.succeeded && r.shouldNotify && f.controller.hidden[.island]==true);groups+=1}
        do{let f=Fixture();let hold=DispatchSemaphore(value:0);f.state.update{$0.hold=hold};let t=f.start();await f.waitQueued();f.scheduler.run();await until{f.state.read{$0.calls.count}==1};let other=await f.controller.setHidden(false,for:.island);precondition(!other.succeeded && f.controller.isOperating && f.manager.fileopinprogress);hold.signal();let r=await t.value;precondition(r.succeeded && f.state.read{$0.calls.count}==1);groups+=1}
        do{let f=Fixture();let r=await f.finish(f.start(),duplicate:true);precondition(r.succeeded && f.state.read{$0.calls.count==1 && $0.begins==1 && $0.ends==1});groups+=1}
        do{let f=Fixture();let a=await f.finish(f.start());precondition(a.succeeded);f.state.update{$0.pids=[-2]};let b=await f.finish(f.start(false));precondition(!b.succeeded && f.controller.hidden[.dock]==true && !f.controller.needsRecovery.contains(.dock));f.controller.reconcile(knownPID:-2);precondition(f.controller.hidden[.dock]==true);groups+=1}
        do{let f=Fixture();f.state.update{$0.pids=[10,-2]};let a=await f.finish(f.start());precondition(!a.succeeded && f.controller.hidden[.dock]==nil && f.controller.needsRecovery.contains(.dock));let b=await f.finish(f.start(false));precondition(b.succeeded && f.controller.hidden[.dock]==false);groups+=1}
        do{let f=Fixture();let a=await f.finish(f.start(true,.island));precondition(a.succeeded);f.state.update{$0.pids=[10,11]};let b=await f.finish(f.start());precondition(!b.succeeded && f.controller.hidden.isEmpty);groups+=1}
        do{let f=Fixture();let a=await f.finish(f.start());precondition(a.succeeded);let before=f.state.read{$0.calls.count};f.state.update{$0.generation+=1};f.controller.reconcile();precondition(f.controller.hidden.isEmpty && f.controller.needsRecovery.contains(.dock) && f.state.read{$0.calls.count}==before);f.controller.reconcile(knownPID:99);precondition(f.controller.needsRecovery.isEmpty);groups+=1}
        do{let f=Fixture();let hold=DispatchSemaphore(value:0);f.state.update{$0.hold=hold};let t=f.start();await f.waitQueued();f.scheduler.run();await until{f.state.read{$0.calls.count}==1};f.state.update{$0.generation+=1};f.manager.preparedEngineIdentifier="other";hold.signal();let r=await t.value;precondition(!r.succeeded && !r.shouldNotify && f.controller.hidden[.dock]==nil && f.controller.needsRecovery.contains(.dock));groups+=1}
        do{let f=Fixture();let name=UIApplication.willResignActiveNotification;f.state.update{$0.onPID={NotificationCenter.default.post(name:name,object:nil)}};let r=await f.finish(f.start());precondition(!r.succeeded && !r.shouldNotify && f.state.read{$0.calls.isEmpty && $0.begins==1 && $0.ends==1});groups+=1}
        do{let f=Fixture();let before=f.controller.stateRevision;let hold=DispatchSemaphore(value:0);f.state.update{$0.hold=hold};let t=f.start();await f.waitQueued();let during=f.controller.stateRevision;precondition(during != before);f.scheduler.run();await until{f.state.read{$0.calls.count}==1};hold.signal();let r=await t.value;precondition(r.succeeded && f.controller.stateRevision != during);if f.controller.stateRevision==before{f.controller.reconcile(knownPID:99)};if f.controller.stateRevision==during{f.controller.reconcile(knownPID:99)};precondition(f.controller.hidden[.dock]==true);let revision=f.controller.stateRevision;f.controller.reconcile(knownPID:-2);precondition(f.controller.stateRevision==revision);f.controller.reconcile(knownPID:99);precondition(f.controller.hidden.isEmpty && f.controller.stateRevision != revision);groups+=1}
        precondition(UIApplication.shared.assertions==0)
        print("PASS: \(groups) actual controller groups; owner-scoped cancel, generation/PID, current commit receipt after cancellation, no early flag release, strict0success and unknown/recovery")
    }
}
'''
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--output-dir',type=Path);a=p.parse_args()
    if a.output_dir:verify(a.output_dir.resolve())
    else:
        with tempfile.TemporaryDirectory(prefix='eagle-native-background-controller-') as t:verify(Path(t))
