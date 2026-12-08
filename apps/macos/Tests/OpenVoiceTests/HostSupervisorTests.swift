import Testing
@testable import OpenVoice

struct HostSupervisorTests {
    @Test func onlyThisAppsPythonIsTakenForALeftover() {
        let prefix = "/Applications/OpenVoice.app/Contents/Resources/host/python/"
        #expect(HostSupervisor.isPython(prefix + "bin/python3.12", under: prefix))
        #expect(!HostSupervisor.isPython("/Users/me/OpenVoice/.venv/bin/python3", under: prefix))
        #expect(!HostSupervisor.isPython("/Volumes/OpenVoice/OpenVoice.app/Contents/Resources/host/python/bin/python3.12", under: prefix))
    }
}
