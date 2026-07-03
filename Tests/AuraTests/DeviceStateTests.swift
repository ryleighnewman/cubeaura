import Testing
import Foundation
@testable import AuraKit

@Suite("Device protocol decoding")
struct DeviceStateTests {
    @Test("config response decodes")
    func config() throws {
        let json = #"{"config":{"intensity":0.60,"readout_period":1000}}"#
        let env = try JSONDecoder().decode(ConfigEnvelope.self, from: Data(json.utf8))
        #expect(env.config.intensity == 0.60)
        #expect(env.config.readout_period == 1000)
    }

    @Test("history-info response decodes")
    func info() throws {
        let json = #"{"history_info":{"entries":650,"capacity":2016,"slot_bytes":32,"window_us":300000000}}"#
        let env = try JSONDecoder().decode(HistoryInfoEnvelope.self, from: Data(json.utf8))
        #expect(env.history_info.entries == 650)
        #expect(env.history_info.capacity == 2016)
        #expect(env.history_info.window_us == 300_000_000)
    }

    @Test("history page decodes and temperature scales by 100")
    func page() throws {
        let json = #"{"history":[{"seq":1,"t_a":2260,"t_n":2173,"t_x":2402,"h_a":4301,"h_n":4016,"h_x":5390,"q_a":1,"q_n":0,"q_x":17,"c_a":415,"c_n":0,"c_x":618,"v_a":5,"v_n":0,"v_x":78}],"start":0,"count":1}"#
        let env = try JSONDecoder().decode(HistoryPageEnvelope.self, from: Data(json.utf8))
        #expect(env.count == 1)
        let slot = env.history[0]
        #expect(slot.seq == 1)
        #expect(Double(slot.t_a) / 100 == 22.60)   // x100 fixed-point decode
        #expect(Double(slot.h_a) / 100 == 43.01)
        #expect(slot.q_x == 17)
        #expect(slot.c_x == 618)
        #expect(slot.v_x == 78)
    }
}
