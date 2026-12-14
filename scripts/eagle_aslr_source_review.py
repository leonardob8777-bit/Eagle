"""Exact reviewed ToolsView ASLR delta shared by historical source gates."""


def once(source: str, old: str, new: str) -> str:
    assert source.count(old) == 1, "Reviewed ASLR UI boundary changed: " + old[:80]
    return source.replace(old, new, 1)


def reviewed_tools_aslr(source: str) -> str:
    source = once(source, "    @State private var isaslr: Bool = aslrstate\n",
                  "    @State private var isaslr: Bool?\n")
    source = once(source, '''                    Text(isaslr ? "enabled" : "disabled")
                        .foregroundColor(isaslr ? Color.red : Color.green)
''', '''                    Text(isaslr.map { $0 ? "enabled" : "disabled" } ?? "unknown")
                        .foregroundColor(isaslr.map { $0 ? Color.red : Color.green } ?? .secondary)
''')
    source = once(source, '''                    Button {
                        isaslr = aslrstate
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
''', '''                    Button {
                        refreshASLR()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(!access.isASLRAvailable)
''')
    source = once(source, '''                Button {
                    toggleaslr()
                    isaslr = aslrstate
                } label: {
                    Text("Toggle ASLR")
                }
''', '''                Button {
                    if let state = access.requestASLRToggle() {
                        isaslr = state
                    } else {
                        isaslr = access.currentASLRState()
                        status = "ASLR change could not be verified. Check the current state before trying again."
                    }
                } label: {
                    Text("Toggle ASLR")
                }
                .disabled(!access.isASLRAvailable)
''')
    source = once(source, '''                Text("Address Space Layout Randomization. Probably not useful for you.")
''', '''                Text(access.isEngineReady && !access.isASLRAvailable
                     ? "ASLR is unavailable with this access engine."
                     : "Address Space Layout Randomization. Probably not useful for you.")
''')
    source = once(source, '''        .onAppear {
            if access.isEngineReady {
                getaslrstate()
                isaslr = aslrstate
            }
        }
    }
}
''', '''        .onAppear {
            if access.isASLRAvailable {
                refreshASLR()
            }
        }
        .onChange(of: access.isASLRAvailable) { available in
            if available { refreshASLR() }
            else { isaslr = nil }
        }
    }

    private func refreshASLR() {
        if let state = access.currentASLRState() {
            isaslr = state
        } else {
            isaslr = nil
            status = "ASLR state could not be verified."
        }
    }
}
''')
    return source
