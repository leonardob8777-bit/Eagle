#!/usr/bin/env python3
"""Exercise extracted View routing with inert queues, never a device/provider."""
from pathlib import Path
import hashlib, json, subprocess

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build/native-background-view-153"
SOURCE = ROOT / "EagleSources/views/new/HideDockIslandView.swift"

def declaration(text, marker):
    start = text.index(marker)
    end = text.index("{", start) + 1
    depth = 1
    while depth:
        depth += (text[end] == "{") - (text[end] == "}")
        end += 1
    return text[start:end]

PREFIX = r'''
import Foundation
@MainActor final class Cell<T>{var value:T;init(_ value:T){self.value=value}}
@MainActor @propertyWrapper struct FakeState<T>{
 let box:Cell<T>;init(wrappedValue:T){box=Cell(wrappedValue)}
 var wrappedValue:T{get{box.value} nonmutating set{box.value=newValue}}
}
enum Phase{case active,background}
enum AppState{case active,background}
@MainActor final class UIApplication{static let shared=UIApplication();var applicationState=AppState.active}
@MainActor final class Queue{
 var jobs: [@MainActor () -> Void] = []
 func async(_ body: @escaping @MainActor () -> Void){jobs.append(body)}
 func drain(){while !jobs.isEmpty{jobs.removeFirst()()}}
}
@MainActor enum DispatchQueue{
 enum QoS{case userInitiated};static let worker=Queue();static let main=Queue()
 static func global(qos:QoS)->Queue{worker}
}
@MainActor enum FakeTasks{
 static var jobs: [@MainActor () async -> Void] = []
 static func enqueue(_ body: @escaping @MainActor () async -> Void){jobs.append(body)}
 static func drain()async{while !jobs.isEmpty{await jobs.removeFirst()()}}
}
struct Reservation{let generation:UInt64}
struct Snapshot{let nativeReservation:Reservation?}
@MainActor final class Manager{
 var preparedEngineIdentifier:String?="lara"
 var dsready=true;var hasOffsets=true;var vfsready=true;var sbxready=true
 var preparedSpringBoardAuraAccess:Int?=1;var rcSafetyLocked=false
 var fileopinprogress=false;var dsrunning=false;var rcrunning=false
 var vfsrunning=false;var sbxrunning=false;var generation:UInt64?=3
 func fileBrowserReadSnapshot()->Snapshot{Snapshot(nativeReservation:generation.map{Reservation(generation:$0)})}
}
@MainActor enum EagleAuraStudioAccess{
 static var calls=0;static var pid:Int32=10
 static func currentSpringBoardPID()->Int32{calls+=1;return pid}
}
@MainActor final class EagleNativeBackgroundController{
 enum Surface:Int32{case island=0,dock=1}
 struct Result{let succeeded:Bool;let message:String;let shouldNotify:Bool}
 static let shared=EagleNativeBackgroundController()
 var hidden:[Surface:Bool]=[:];var needsRecovery:Set<Surface>=[]
 var isOperating=false;var stateRevision:UInt64=0
 var calls:[(Bool,Surface,UUID)]=[];var reconciled:[Int32?]=[]
 var cancelledOwners:[UUID]=[];var onNative:(@MainActor ()->Void)?
 var succeed=true;var notify=true
 func setHidden(_ value:Bool,for surface:Surface,ownerID:UUID)async->Result{
  calls.append((value,surface,ownerID));stateRevision &+= 1
  if succeed{hidden[surface]=value}
  onNative?()
  return Result(succeeded:succeed,message:"native",shouldNotify:notify)
 }
 func cancelPendingWork(ownerID:UUID){cancelledOwners.append(ownerID)}
 func reconcile(knownPID:Int32?=nil){reconciled.append(knownPID)}
}
struct LegacyResult{let succeeded:Bool;let message:String;let offersRespring:Bool}
@MainActor final class EagleDockBackgroundController{
 static let shared=EagleDockBackgroundController();var calls:[Bool]=[];var reconciles=0
 func setHidden(_ value:Bool)async->LegacyResult{
  calls.append(value);return LegacyResult(succeeded:true,message:"legacy",offersRespring:true)
 }
 func reconcileProcessIdentity(){reconciles+=1}
}
enum FeedbackKind{case success}
struct UINotificationFeedbackGenerator{func notificationOccurred(_ kind:FeedbackKind){}}
enum EagleLocalization{static func text(en:String,es:String)->String{en}}
struct HideSurfacesNotice{let message:String;var offersRespring=false}
@MainActor final class EagleNotifications{
 static let shared=EagleNotifications();var results:[Bool]=[]
 func result(_ success:Bool,title:String,message:String){results.append(success)}
}
struct Admission{var canStartOperation=true}
@MainActor struct Fixture{
 let mgr=Manager();let liveBackgroundController=EagleNativeBackgroundController.shared
 let dockBackgroundController=EagleDockBackgroundController.shared
 @FakeState var runtimeMajor=27
 @FakeState var scenePhase=Phase.active
 @FakeState var isUpdatingDockBackground=false
 @FakeState var isUpdatingIslandSetting=false
 @FakeState var isInspectingIslandCutouts=false
 @FakeState var isInspectingDockBackground=false
 @FakeState var isUpdatingLiveIsland=false
 @FakeState var islandHidden=true
 @FakeState var dockHidden=true
 @FakeState var dockSupported=true
 @FakeState var islandControlAvailable=true
 @FakeState var showAccess=false
 @FakeState var liveBackgroundOwnerID=UUID()
 @FakeState var liveBackgroundRequestID:UUID?=nil
 @FakeState var liveReconciliationID:UUID?=nil
 @FakeState var islandInspectionStatus:String?="prior"
 @FakeState var dockInspectionStatus:String?="prior"
 @FakeState var notice:HideSurfacesNotice?=nil
 var dockAdmission=Admission()
'''

CHECKS = r'''
@MainActor func reset()->Fixture{
 let native=EagleNativeBackgroundController.shared
 native.hidden=[:];native.isOperating=false;native.stateRevision=0;native.calls=[]
 native.reconciled=[];native.succeed=true;native.notify=true
 native.needsRecovery=[];native.cancelledOwners=[];native.onNative=nil
 EagleDockBackgroundController.shared.calls=[];EagleDockBackgroundController.shared.reconciles=0
 EagleNotifications.shared.results=[];UIApplication.shared.applicationState = .active
 DispatchQueue.worker.jobs=[];DispatchQueue.main.jobs=[];FakeTasks.jobs=[]
 EagleAuraStudioAccess.calls=0;EagleAuraStudioAccess.pid=10
 return Fixture()
}
@MainActor func require(_ value:Bool,_ label:String){precondition(value,label)}
@main struct Run{
 @MainActor static func main()async{
  var groups=0
  for major in [18,26,27,28]{
   let f=reset();f.runtimeMajor=major
   require(f.usesLiveBackgrounds == (major==27),"exact major27")
   require(f.islandPreviewSeparated == (major != 27),"legacy preview preserved")
   require(f.dockPreviewHidden == (major != 27),"recipe preview never claims live state")
  };groups+=1
  let preview=reset();preview.liveBackgroundController.hidden[.island]=true
  preview.liveBackgroundController.hidden[.dock]=false
  require(preview.islandPreviewSeparated && !preview.dockPreviewHidden,"live receipts drive previews");groups+=1
  let modern=reset();modern.updateDockBackgroundVisibility(true)
  require(modern.isUpdatingDockBackground && modern.busy,"busy before async admission")
  await FakeTasks.drain()
  require(modern.liveBackgroundController.calls.count==1,"one live call")
  require(modern.liveBackgroundController.calls[0].1 == .dock,"dock mapping")
  require(modern.liveBackgroundController.calls[0].2==modern.liveBackgroundOwnerID,"owner forwarded")
  require(modern.dockBackgroundController.calls.isEmpty && modern.dockHidden,"no recipe/cache mutation")
  require(modern.notice==nil && EagleNotifications.shared.results==[true],"live has no respring notice")
  require(!modern.busy && modern.dockPreviewHidden,"verified state ends busy");groups+=1
  let legacy=reset();legacy.runtimeMajor=18;legacy.updateDockBackgroundVisibility(false)
  await FakeTasks.drain()
  require(legacy.liveBackgroundController.calls.isEmpty && legacy.dockBackgroundController.calls==[false],"18 uses recipe")
  require(legacy.notice?.offersRespring==true,"legacy reload flow preserved");groups+=1
  let missing=reset();missing.mgr.preparedSpringBoardAuraAccess=nil
  missing.updateLiveBackgroundVisibility(true,surface:.island);await FakeTasks.drain()
  require(missing.showAccess && missing.liveBackgroundController.calls.isEmpty,"unprepared asks access only");groups+=1
  let hardware=reset();hardware.islandControlAvailable=false
  hardware.updateLiveBackgroundVisibility(true,surface:.island);await FakeTasks.drain()
  require(hardware.liveBackgroundController.calls.isEmpty,"hardware gate");groups+=1
  for surface in [EagleNativeBackgroundController.Surface.island,.dock]{
   for state in 0..<3{
    let f=reset();f.islandControlAvailable=false;f.dockSupported=false
    if state==0{f.liveBackgroundController.hidden[surface]=true}
    if state==1{f.liveBackgroundController.needsRecovery.insert(surface)}
    f.updateLiveBackgroundVisibility(false,surface:surface);await FakeTasks.drain()
    require(f.liveBackgroundController.calls.count==1 && !f.liveBackgroundController.calls[0].0,
            "OFF reaches owned native restore despite uncertain metadata")
   }
  };groups+=1
  let busy=reset();busy.liveBackgroundController.isOperating=true
  busy.updateLiveBackgroundVisibility(true,surface:.dock);await FakeTasks.drain()
  require(busy.liveBackgroundController.calls.isEmpty,"duplicate/busy gate");groups+=1
  let island=reset();island.updateLiveBackgroundVisibility(true,surface:.island);await FakeTasks.drain()
  require(island.liveBackgroundController.calls.first?.1 == .island && island.islandHidden,"island leaves suppression preference alone")
  require(island.islandPreviewSeparated && !island.isUpdatingLiveIsland,"separate preview after native receipt");groups+=1
  let failure=reset();failure.liveBackgroundController.succeed=false
  failure.updateLiveBackgroundVisibility(true,surface:.island);await FakeTasks.drain()
  require(!failure.islandPreviewSeparated && EagleNotifications.shared.results==[false],"no success from failed native call");groups+=1
  for suppression in 0..<3{
   let f=reset();f.updateLiveBackgroundVisibility(true,surface:.island)
   if suppression==0{f.liveBackgroundController.notify=false}
   if suppression==1{f.scenePhase = .background}
   if suppression==2{f.liveBackgroundOwnerID=UUID()}
   await FakeTasks.drain()
   require(EagleNotifications.shared.results.isEmpty,"stale/background/cancel notice suppressed")
  };groups+=1
  let departed=reset();departed.updateLiveBackgroundVisibility(true,surface:.island)
  departed.invalidateLiveBackgroundPresentation();await FakeTasks.drain()
  require(departed.liveBackgroundController.calls.isEmpty && !departed.busy,
          "leaving before queued task starts prevents native entry");groups+=1
  let replaced=reset();replaced.updateLiveBackgroundVisibility(true,surface:.island)
  replaced.invalidateLiveBackgroundPresentation()
  replaced.updateLiveBackgroundVisibility(true,surface:.dock)
  let newerRequest=replaced.liveBackgroundRequestID
  await FakeTasks.jobs.removeFirst()()
  require(replaced.isUpdatingDockBackground && replaced.liveBackgroundRequestID==newerRequest,
          "old queued task never clears newer flags")
  await FakeTasks.drain()
  require(replaced.liveBackgroundController.calls.count==1 && replaced.liveBackgroundController.calls[0].1 == .dock,
          "only newer request enters native");groups+=1
  let committed=reset();committed.updateLiveBackgroundVisibility(true,surface:.island)
  committed.liveBackgroundController.onNative={committed.invalidateLiveBackgroundPresentation()}
  await FakeTasks.drain()
  require(committed.liveBackgroundController.hidden[.island]==true && EagleNotifications.shared.results.isEmpty,
          "committed receipt survives departure with no stale notice");groups+=1
  let reconcile=reset();reconcile.reconcileDockBackgroundState()
  require(reconcile.liveBackgroundController.calls.isEmpty && reconcile.dockBackgroundController.reconciles==0,"refresh opens no renderer and reads no recipes")
  DispatchQueue.worker.drain();DispatchQueue.main.drain()
  require(reconcile.liveBackgroundController.reconciled.count==2 && EagleAuraStudioAccess.calls==1,"PID-only reconciliation");groups+=1
  for stale in 0..<6{
   let f=reset();f.reconcileDockBackgroundState();DispatchQueue.worker.drain()
   if stale==0{f.liveBackgroundController.stateRevision &+= 1}
   if stale==1{f.mgr.generation=4}
   if stale==2{f.liveReconciliationID=nil}
   if stale==3{f.scenePhase = .background}
   if stale==4{f.mgr.fileopinprogress=true}
   if stale==5{f.mgr.preparedEngineIdentifier="other"}
   DispatchQueue.main.drain()
   require(f.liveBackgroundController.reconciled.count==1,"stale PID cannot invalidate new state")
  };groups+=1
  let old=reset();old.runtimeMajor=18;old.reconcileDockBackgroundState()
  require(old.dockBackgroundController.reconciles==1 && DispatchQueue.worker.jobs.isEmpty,"legacy reconcile unchanged");groups+=1
  print("PASS: \(groups) View routing/preview/ownership/reconciliation groups")
 }
}
'''

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    source = SOURCE.read_text()
    before = (OUT / "source-before/HideDockIslandView.swift").read_text()
    markers = ["private var busy:", "private var usesLiveBackgrounds:",
               "private var liveBackgroundReady:", "private var islandPreviewSeparated:",
               "private var dockPreviewHidden:", "private func updateDockBackgroundVisibility(",
               "private func reconcileDockBackgroundState()", "private func updateLiveBackgroundVisibility(",
               "private func finishLiveBackgroundRequest(", "private func invalidateLiveBackgroundPresentation()"]
    members = []
    for marker in markers:
        member = declaration(source, marker).replace("private var", "var", 1).replace("private func", "func", 1)
        member = member.replace("ProcessInfo.processInfo.operatingSystemVersion.majorVersion", "runtimeMajor")
        member = member.replace("Task { @MainActor in", "FakeTasks.enqueue {")
        members.append(member)
    code = PREFIX + "\n".join(members) + "\n}\n" + CHECKS
    fixture = OUT / "ViewChecks.swift"
    fixture.write_text(code)
    for marker in ["private func updateSystemIslandSuppression(", "private func readSystemIslandSetting()",
                   "private func inspectIslandCutouts()", "private func inspectDockBackground()",
                   "private func presentIslandInspectionResult(", "private func presentDockInspectionResult("]:
        assert declaration(source, marker) == declaration(before, marker), marker
    assert source.split("struct HideDockIslandView:")[0] == before.split("struct HideDockIslandView:")[0]
    legacy = declaration(source, "private func updateDockBackgroundVisibility(")
    branch = "        if usesLiveBackgrounds {\n            updateLiveBackgroundVisibility(enabled, surface: .dock)\n            return\n        }\n"
    assert legacy.replace(branch, "", 1) == declaration(before, "private func updateDockBackgroundVisibility(")
    for marker in ["private func refreshState()", ".onAppear {", ".onChange(of: scenePhase) { phase in"]:
        assert "setHidden(" not in declaration(source, marker)
    for name, flags in [("debug", ["-Onone"]), ("release", ["-O"])]:
        binary = OUT / ("view-" + name)
        subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-strict-concurrency=complete",
                        "-warnings-as-errors", "-parse-as-library", *flags, str(fixture), "-o", str(binary)], check=True)
        subprocess.run([str(binary)], check=True)
    receipt = {"status": "PASS", "sourceSHA256": hashlib.sha256(SOURCE.read_bytes()).hexdigest(),
               "legacyControllerAndPreferenceWritersByteIdentical": True,
               "legacyDockActionIdenticalAfterRemovingExact27Branch": True,
               "existingReadOnlyDiagnosticsByteIdentical": True,
               "noAutomaticRendererSetter": True,
               "limits": ["Actual extracted View methods run with inert queues, managers and controller contracts.",
                          "The production controller and renderer have separate suites; this is not a phone or pixel test."]}
    (OUT / "validation.json").write_text(json.dumps(receipt, indent=2) + "\n")

if __name__ == "__main__":
    main()
