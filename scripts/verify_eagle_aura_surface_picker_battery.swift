// Exercises the production picker after Battery was retired. Old stored
// Battery state cannot add a control or change any of the remaining actions.
@MainActor func makePicker(_ context: Context) -> EagleAuraStudioSurfacePicker {
    EagleAuraStudioSurfacePicker(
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
}

@main struct RetiredBatteryPickerChecks {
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
            let picker = makePicker(context)
            let snapshot = context.snapshot
            let row = picker.surfaceProfilesCard.recorded
            precondition(row.controls.count == 3 && context.snapshot == snapshot)
            precondition(!context.events.contains { $0.hasPrefix("write") || $0.contains("Battery") })
            for index in 0..<3 {
                precondition(row.controls[index].disabled == (context.busy || (index == 0 && !context.available)))
            }
            for index in [2, 1, 0, 2, 0, 1] where !row.controls[index].disabled {
                context.events = []
                let batteryBefore = context.editingBattery
                row.controls[index].action()
                precondition(context.events == (index == 2
                    ? ["writeIcons.true"]
                    : ["writeIcons.false", "writeTarget.\(index + 1)"]))
                precondition(context.editingBattery == batteryBefore)
                actions += 1
            }
            cases += 1
        }
        print("PASS: \(cases) retired-Battery states retain exactly three controls and \(actions) unchanged ordered actions")
    }
}
