import Foundation
@main private enum BatteryAuraRestoreChecks {
    static func main() {
        let en:(String,String)->String={ value, _ in value }, es:(String,String)->String={ _, value in value }
        for count:Int32 in [1,2,32] {
            precondition(BatteryAuraRestoreFeedback.message(for:count,localizedText:en)=="Original appearance was restored and read back on \(count) SpringBoard battery view.")
            precondition(BatteryAuraRestoreFeedback.message(for:count,localizedText:es)=="Se restauró y se comprobó el aspecto original en \(count) vista de batería de SpringBoard.")
        }
        for value:Int32 in [0,-1,-2,-7,Int32.min] {
            precondition(BatteryAuraRestoreFeedback.message(for:value,localizedText:en)==nil)
            precondition(BatteryAuraRestoreFeedback.message(for:value,localizedText:es)==nil)
        }
        let native:Int32=1<<16, more:Int32=1<<17
        for value:Int32 in [-24,-12,-11,-10,-7,-1,0,1,2,32,native|1,native|2,more|1,native|more|1,1<<20,Int32.max] {
            precondition(BatteryAuraNativeResult.isVerified(value,restoring:false)==[1,native|1].contains(value))
            precondition(BatteryAuraNativeResult.isVerified(value,restoring:true)==[0,1,more|1].contains(value))
        }
        var cases=0
        for expected:Int32 in [0,42] {for current:Int32 in [0,42,43] {for healthy in [false,true] {for timedOut in [false,true] {for value:Int32 in [-24,-23,-12,-10,-7,0,1,native|1] {
            let uncertain=BatteryAuraNativeResult.needsQuarantine(result:value,expectedPID:expected,currentPID:current,healthy:healthy,timedOut:timedOut)
            if expected==42&&current==42&&healthy && !timedOut {precondition(uncertain==[-24,-23,-7].contains(value))}
            else {precondition(uncertain)}
            cases+=1
        }}}}}
        print("PASS: direct Battery scoped Restore/readback copy, strict native flags and \(cases) PID/health/timeout admission cases")
    }
}
