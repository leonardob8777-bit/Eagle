import Foundation

@main
private enum BatteryAuraRestoreChecks {
    static func main() {
        let english: (String, String) -> String = { en, _ in en }
        let spanish: (String, String) -> String = { _, es in es }
        for count: Int32 in [1, 2, 32] {
            let en = BatteryAuraRestoreFeedback.message(for: count, localizedText: english)
            let es = BatteryAuraRestoreFeedback.message(for: count, localizedText: spanish)
            precondition(en == "Battery views processed by Restore: \(count). Eagle did not read back their original colors. Check every visible battery view.")
            precondition(es == "Vistas de batería procesadas por Restaurar: \(count). Eagle no volvió a leer sus colores originales. Comprueba todas las vistas de batería visibles.")
            precondition(en?.contains("restored.") == false)
        }
        for result: Int32 in [0, -1, -2, -7, Int32.min] {
            precondition(BatteryAuraRestoreFeedback.message(for: result, localizedText: english) == nil)
            precondition(BatteryAuraRestoreFeedback.message(for: result, localizedText: spanish) == nil)
        }
        print("PASS: positive Battery Aura Restore counts remain scoped; zero and failure results cannot produce success copy")
    }
}
