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
                    .disabled(!access.isEngineReady)
''')
    source = once(source, '''                Button {
                    toggleaslr()
                    isaslr = aslrstate
                } label: {
                    Text("Toggle ASLR")
                }
''', '''                Button {
                    if toggleaslr() == 0 {
                        isaslr = aslrstate
                    } else {
                        isaslr = getaslrstate() ? aslrstate : nil
                        status = "ASLR change could not be verified. Check the current state before trying again."
                    }
                } label: {
                    Text("Toggle ASLR")
                }
                .disabled(!access.isEngineReady)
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
            if access.isEngineReady {
                refreshASLR()
            }
        }
    }

    private func refreshASLR() {
        if getaslrstate() {
            isaslr = aslrstate
        } else {
            isaslr = nil
            status = "ASLR state could not be verified."
        }
    }
}
''')
    return source
