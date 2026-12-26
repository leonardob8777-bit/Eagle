// Exercises the actual four-tab production navigation members against the
// recording framework. Only tile drawing and button styling are substituted.
@MainActor func makePicker(_ context: Context, battery: Bool) -> EagleAuraStudioSurfacePicker {
    // Keep this initializer in its legacy form: optional Battery arguments are
    // omitted, proving existing Island/Dock/Icons callers remain source-compatible.
    var picker = EagleAuraStudioSurfacePicker(
        readEditingIcons: { context.events.append("readIcons"); return context.editing },
        writeEditingIcons: { value in
            context.events.append("writeIcons.\(value)"); context.editing = value
            if context.flipTargetOnIconWrite { context.target = context.target == .island ? .dock : .island }
        },
        readTarget: { context.events.append("readTarget"); return context.target },
        writeTarget: { context.events.append("writeTarget.\($0.rawValue)"); context.target = $0 },
        islandAvailable: { context.events.append("available"); return context.available },
        operationInProgress: { context.events.append("busy"); return context.busy },
        modeTitle: { context.events.append("mode.\($0.rawValue)"); return context.modes[$0.rawValue - 1] },
        localizedText: { en, es in context.events.append("localized"); return context.spanish ? es : en }
    )
    if battery {
        picker.readEditingBattery = { context.events.append("readBattery"); return context.editingBattery }
        picker.writeEditingBattery = { context.events.append("writeBattery.\($0)"); context.editingBattery = $0 }
    }
    return picker
}

@main struct BatteryPickerChecks {
    @MainActor static func main() {
        var cases = 0, actions = 0
        for bits in 0..<128 {
            let context = Context()
            context.editing = bits & 1 != 0
            context.editingBattery = bits & 2 != 0
            context.target = bits & 4 != 0 ? .dock : .island
            context.available = bits & 8 != 0
            context.busy = bits & 16 != 0
            context.spanish = bits & 32 != 0
            context.flipTargetOnIconWrite = bits & 64 != 0
            World.context = context
            let picker = makePicker(context, battery: true)
            let snapshot = context.snapshot
            let row = picker.surfaceProfilesCard.recorded
            let trace = context.events
            precondition(row.controls.count == 4 && context.snapshot == snapshot)
            precondition(!trace.contains { $0.hasPrefix("write") })
            precondition(trace.filter { $0 == "readTarget" }.count == (!context.editing && !context.editingBattery ? 2 : 0))
            precondition(trace.filter { $0 == "readBattery" }.count == (context.editing ? 1 : 3))
            precondition(trace.filter { $0 == "busy" }.count == 4)
            precondition(trace.filter { $0 == "available" }.count == 1)
            let selectedSurface = !context.editing && !context.editingBattery
            precondition(trace.contains("tile.Island.\(selectedSurface && context.target == .island)"))
            precondition(trace.contains("tile.Dock.\(selectedSurface && context.target == .dock)"))
            precondition(trace.contains("tile.\(context.spanish ? "Iconos" : "Icons").\(context.editing)"))
            precondition(trace.contains("tile.\(context.spanish ? "Batería" : "Battery").\(context.editingBattery)"))
            precondition(trace.contains("label.\(context.spanish ? "Apariencia de batería" : "Battery appearance")"))
            for index in 0..<4 {
                precondition(row.controls[index].disabled == (context.busy || (index == 0 && !context.available)))
            }
            // Even a legacy persisted combination with both editor booleans
            // true becomes exclusive after the first permitted navigation tap.
            for index in [3, 2, 1, 0, 3, 0, 2, 1] where !row.controls[index].disabled {
                context.events = []
                let oldTarget = context.target
                row.controls[index].action()
                let expected: [String]
                if index == 3 {
                    expected = ["writeIcons.false", "writeBattery.true"]
                    precondition(context.editingBattery && !context.editing)
                } else if index == 2 {
                    expected = ["writeBattery.false", "writeIcons.true"]
                    precondition(context.editing && !context.editingBattery)
                } else {
                    expected = ["writeBattery.false", "writeIcons.false", "writeTarget.\(index + 1)"]
                    precondition(!context.editing && !context.editingBattery && context.target.rawValue == index + 1)
                }
                precondition(context.events == expected)
                if index >= 2 {
                    precondition(context.target == (context.flipTargetOnIconWrite
                        ? (oldTarget == .island ? .dock : .island) : oldTarget))
                }
                actions += 1
            }
            cases += 1
        }
        let legacy = Context()
        legacy.available = true
        legacy.editingBattery = true
        World.context = legacy
        let picker = makePicker(legacy, battery: false)
        precondition(picker.readEditingBattery == nil && picker.writeEditingBattery == nil)
        let oldRow = picker.surfaceProfilesCard.recorded
        precondition(oldRow.controls.count == 3 && !legacy.events.contains("readBattery"))
        for index in [2, 1, 0] {
            legacy.events = []
            oldRow.controls[index].action()
            precondition(legacy.events == (index == 2 ? ["writeIcons.true"] : ["writeIcons.false", "writeTarget.\(index + 1)"]))
            precondition(legacy.editingBattery, "Unprovided Battery state must not be written")
        }
        var readerOnly = makePicker(legacy, battery: false)
        readerOnly.readEditingBattery = { legacy.editingBattery }
        precondition(readerOnly.surfaceProfilesCard.recorded.controls.count == 3)
        var writerOnly = makePicker(legacy, battery: false)
        writerOnly.writeEditingBattery = { legacy.editingBattery = $0 }
        let writerRow = writerOnly.surfaceProfilesCard.recorded
        precondition(writerRow.controls.count == 4)
        writerRow.controls[3].action()
        precondition(legacy.editingBattery && !legacy.editing)
        print("PASS: \(cases) four-tab states, \(actions) exclusive ordered actions; Battery/Icons/profile callbacks, availability/busy guards, nil defaults and legacy initializer retained")
    }
}
